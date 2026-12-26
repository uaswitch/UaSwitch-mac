import Foundation

/// Імпорт і експорт (M7.7). Файл — той самий, що в Windows (`Settings.Export` / `Settings.Import`): текст UTF-8 з BOM,
/// секції «@@@ settings.ini», «@@@ exceptions.txt», «@@@ autoreplace.txt», «@@@ force.txt».
///
/// Налаштування зі спільними назвами читаються обома системами. Програми на macOS задаються bundle id, тому пишуться
/// окремими ключами `MacExcludedApps` / `MacAppLanguages` (Windows невідомі ключі пропускає). Рядки, які розуміє лише Windows,
/// під час імпорту запам'ятовуються й повертаються в наступний експорт.
enum Transfer {
    static let marker = "@@@ "
    static let settingsFile = "settings.ini"
    static let listFiles = ["exceptions.txt", "autoreplace.txt", "force.txt"]
    static let fileExtension = "uaswitch"
    static let maxBytes = 4 * 1024 * 1024
    static let excludedKey = "MacExcludedApps", languagesKey = "MacAppLanguages"
    /// Ключі `Settings.cs`, яких немає на macOS.
    static let windowsKeys: Set<String> = ["PauseHotkeys", "PauseKey", "CapsSwitch", "Theme", "WelcomeShown", "SkippedVersion",
        "LastUpdateCheck", "IndicatorNumLock", "NoStickyPrompt",
        "AppLanguages", "ReplaceDefaultsAdded", "ExcludedApps"]

    struct Failure: Error, Equatable { let text: String; init(_ text: String) { self.text = text } }

    /// Те, що з файлу можна застосувати на macOS. Чого у файлі немає, лишається як є.
    struct Values: Equatable {
        var flags: [String: Bool] = [:]          // ключ `SettingsStore.items` → значення у файлі
        var keys: [TextTool: Int] = [:]
        var excluded: ExcludedApps?
        var languages: AppLanguages?
        var iconStyle: String?
        var indicatorMode: String?
        var windowsLines: [String] = []
    }

    struct Package {
        var values = Values()
        /// Вміст списків, які є у файлі (ім'я → рядки).
        var lists: [String: [String]] = [:]
        var warnings: [String] = []
    }

    // MARK: експорт

    static func export(_ m: Monitor, windowsLines: [String], now: Date = Date()) throws -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "dd.MM.yyyy HH:mm"
        var lines = ["# UaSwitch — експорт налаштувань " + f.string(from: now), marker + settingsFile]
        lines += SettingsStore.items.map { "\($0.key)=\($0.inverted ? !m[keyPath: $0.path] : m[keyPath: $0.path])" }
        lines += SettingsStore.toolKeyNames.map { "\($0.1)=\(m.toolKeys.key($0.0))" }
        lines.append("\(StatusIcon.key)=\(m.iconStyle)")
        lines.append("\(IndicatorMode.key)=\(m.indicatorMode)")
        lines.append("# Лише macOS (Windows ці рядки пропускає): програми за bundle id")
        lines.append("\(excludedKey)=\(m.excluded.joined)")
        lines.append("\(languagesKey)=\(m.appLanguages.joined)")
        lines += windowsLines
        for (name, url) in zip(listFiles, listURLs(m)) {
            lines.append(marker + name)
            guard FileManager.default.fileExists(atPath: url.path) else { continue }
            guard let content = try? String(contentsOf: url, encoding: .utf8) else { throw Failure("Не вдалося прочитати \(name): файл пошкоджений або немає доступу.") }
            let own = split(content)
            // такий рядок у списку зсунув би секції під час імпорту, і частина слів зникла б
            if let bad = own.first(where: { $0.hasPrefix(marker) }) { throw Failure("У \(name) є рядок «\(bad)», який зламав би файл експорту. Приберіть його.") }
            lines += own
        }
        return "\u{FEFF}" + lines.joined(separator: "\r\n") + "\r\n"
    }

    static func listURLs(_ m: Monitor) -> [URL] { [m.exceptions.url, m.replacements.url, m.force.url] }

    /// Рядки тексту без BOM і кінцевого порожнього рядка (як `File.ReadAllLines`).
    private static func split(_ text: String) -> [String] {
        var t = text
        if t.hasPrefix("\u{FEFF}") { t.removeFirst() }
        var lines = AutoReplace.normalize(t).components(separatedBy: "\n")
        if lines.last == "" { lines.removeLast() }
        return lines
    }

    // MARK: читання й перевірка

    static func read(_ url: URL, currentKeys: TextToolKeys) throws -> Package {
        let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? nil
        if let size, size > maxBytes { throw Failure("Файл завеликий для експорту UaSwitch (понад 4 МБ).") }
        guard let data = try? Data(contentsOf: url) else { throw Failure("Не вдалося прочитати файл.") }
        return try parse(data, currentKeys: currentKeys)
    }

    static func parse(_ data: Data, currentKeys: TextToolKeys) throws -> Package {
        if data.count > maxBytes { throw Failure("Файл завеликий для експорту UaSwitch (понад 4 МБ).") }
        guard let text = String(data: data, encoding: .utf8), !text.contains("\0") else { throw Failure("Це не текстовий файл UTF-8: він пошкоджений або не є експортом UaSwitch.") }
        var sections: [String: [String]] = [:]
        var current: String?
        var unknown: [String] = []
        for line in split(text) {
            if line.hasPrefix(marker) {
                let name = String(line.dropFirst(marker.count)).trimmingCharacters(in: .whitespaces)
                if name != settingsFile, !listFiles.contains(name) { current = nil; unknown.append(name); continue }
                if sections[name] != nil { throw Failure("Секція \(name) повторюється: файл пошкоджений.") }
                sections[name] = []; current = name
            } else if let current { sections[current]!.append(line) }
        }
        if sections.isEmpty { throw Failure("Це не файл експорту UaSwitch.") }

        var p = Package()
        if !unknown.isEmpty { p.warnings.append("Невідомі секції пропущено: \(unknown.joined(separator: ", ")).") }
        if let lines = sections[settingsFile] { parseSettings(lines, currentKeys: currentKeys, into: &p) }
        for name in listFiles {
            guard let lines = sections[name] else { continue }
            p.lists[name] = lines
            let ignored = lines.filter { line in
                let t = line.trimmingCharacters(in: .whitespaces)
                if t.isEmpty || t.hasPrefix("#") { return false }
                return name == "autoreplace.txt" ? AutoReplace.parse(line).isEmpty : WordList.entry(line) == nil || t.contains(where: \.isWhitespace)
            }.count
            if ignored > 0 { p.warnings.append("\(name): рядків, які UaSwitch не застосує, — \(ignored).") }
        }
        return p
    }

    private static func parseSettings(_ lines: [String], currentKeys: TextToolKeys, into p: inout Package) {
        var bad: [String] = []
        for line in lines {
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.isEmpty || t.hasPrefix("#") { continue }
            guard let eq = t.firstIndex(of: "="), eq != t.startIndex else { bad.append(t); continue }
            let key = String(t[..<eq]).trimmingCharacters(in: .whitespaces), raw = String(t[t.index(after: eq)...]).trimmingCharacters(in: .whitespaces)
            if SettingsStore.items.contains(where: { $0.key == key }) {
                // Windows вважає все, крім «true», за «false»; тут незрозуміле значення не застосовується
                if let v = ["true": true, "false": false][raw.lowercased()] { p.values.flags[key] = v } else { bad.append(t) }
            } else if let tool = SettingsStore.toolKeyNames.first(where: { $0.1 == key })?.0 {
                if let k = Int(raw), TextToolKeys.isValid(k) { p.values.keys[tool] = k } else { bad.append(t) }
            } else if key == IndicatorMode.key {
                if IndicatorMode.all.contains(raw) { p.values.indicatorMode = raw } else { bad.append(t) }
            } else if key == StatusIcon.key {
                if StatusIcon.windowsStyles.contains(raw) { p.values.iconStyle = raw } else { bad.append(t) }
            } else if key == excludedKey { p.values.excluded = ExcludedApps.parse(raw) }
            else if key == languagesKey { p.values.languages = AppLanguages.parse(raw) }
            else if windowsKeys.contains(key) { p.values.windowsLines.append(t) }
            else { bad.append(t) }
        }
        if !bad.isEmpty { p.warnings.append("Нерозпізнані чи некоректні налаштування пропущено: \(bad.prefix(5).joined(separator: "; "))\(bad.count > 5 ? " і ще \(bad.count - 5)" : "").") }
        let resulting = TextTool.hotkeyTools.map { p.values.keys[$0] ?? currentKeys.key($0) }
        if Set(resulting).count != resulting.count {
            p.values.keys = [:]
            p.warnings.append("Клавіші інструментів у файлі збігаються між собою, тому їх не змінено.")
        }
    }

    // MARK: що зміниться

    struct Change: Equatable { let title: String; var added: [String] = [], removed: [String] = [], changed: [String] = []; var cleared = 0 } // cleared: скільки записів зникне разом з усім списком
    struct Preview: Equatable {
        var settings: [String] = []
        var lists: [Change] = []
        /// Списки, вміст яких треба переписати.
        var files: [String] = []
        var isEmpty: Bool { settings.isEmpty && lists.isEmpty }
        /// Явні попередження про списки: заміна (не об'єднання) та повне очищення.
        var listWarnings: [String] {
            if lists.isEmpty { return [] }
            var out = ["Списки з файлу замінять поточні, а не доповнять їх: \(lists.map(\.title).joined(separator: ", "))."]
            let cleared = lists.filter { $0.cleared > 0 }
            if !cleared.isEmpty { out.append("Буде повністю очищено: \(cleared.map { "\($0.title) (записів: \($0.cleared))" }.joined(separator: ", ")).") }
            return out
        }
    }

    static let titles: [String: String] = [
        "Enabled": "UaSwitch увімкнено", "AutoMode": "Виправляти слова після пробілу", "EarlySwitch": "Виправлення під час введення",
        "AutoComma": "Коми перед сполучниками", "SpaceAfterPunct": "Пробіл після розділових знаків", "FixApostrophe": "Апостроф", "FixG": "Літера «ґ»",
        "FixCaps": "Випадковий Caps Lock", "FixTwoCaps": "Дві великі літери на початку", "SentenceCaps": "Велика літера на початку речення",
        "SkipPasswords": "Не виправляти слова, схожі на паролі", "Sound": "Тихий звук при виправленні", "Flash": "Підсвічувати значок при виправленні", "IndicatorBig": "Більша мітка біля курсора", "IndicatorHideFullScreen": "Ховати мітку в повноекранному режимі", "PauseInGames": "Пауза у повноекранних програмах", "CheckUpdates": "Перевіряти оновлення автоматично", "AutoReplace": "Автозаміна",
        "RespectManual": "Не виправляти перше слово після ручної зміни розкладки", "FixOtherCyrillic": "Виправляти англійські слова (RU/BE)",
        "FixUaInRu": "Виправляти українські слова (RU/BE, бета)", "HotkeyTranslit": "Гаряча клавіша транслітерації", "HotkeyAmount": "Гаряча клавіша суми прописом",
        "HotkeyCase": "Гаряча клавіша регістру", "HotkeyConvert": "Гаряча клавіша виправлення", "DoubleShift": "Подвійний Shift", "DoubleCtrl": "Подвійний Control",
        "BackspaceUndo": "Backspace скасовує автовиправлення", "UndoAddsException": "Запам'ятовувати скасовані слова",
        "ConvertKey": "Клавіша виправлення", "TranslitKey": "Клавіша транслітерації", "AmountKey": "Клавіша суми прописом", "CaseKey": "Клавіша регістру",
    ]

    static func preview(_ p: Package, _ m: Monitor) -> Preview {
        var out = Preview()
        func state(_ on: Bool) -> String { on ? "увімкнено" : "вимкнено" }
        for item in SettingsStore.items {
            let now = item.inverted ? !m[keyPath: item.path] : m[keyPath: item.path]
            if let new = p.values.flags[item.key], new != now { out.settings.append("\(titles[item.key] ?? item.key): \(state(now)) → \(state(new))") }
        }
        for (tool, name) in SettingsStore.toolKeyNames {
            let now = m.toolKeys.key(tool)
            if let new = p.values.keys[tool], new != now { out.settings.append("\(titles[name] ?? name): ⌃⌥\(letter(now)) → ⌃⌥\(letter(new))") }
        }
        // «mono» й «dot» виглядають тут так само, як «text»: таку заміну показувати нема чим
        if let new = p.values.indicatorMode, new != m.indicatorMode { out.settings.append("Мітка біля курсора: \(IndicatorMode.title(m.indicatorMode)) → \(IndicatorMode.title(new))") }
        if let new = p.values.iconStyle, StatusIcon.isFlags(new) != StatusIcon.isFlags(m.iconStyle) { out.settings.append("Значок у меню-барі: \(StatusIcon.title(m.iconStyle)) → \(StatusIcon.title(new))") }
        /// Той самий вміст в іншому порядку — не зміна: порожній блок лякав би попередженням про заміну.
        func differs(_ c: Change) -> Bool { !(c.added.isEmpty && c.removed.isEmpty && c.changed.isEmpty) }
        if let e = p.values.excluded {
            let old = Set(m.excluded.list), new = Set(e.list)
            let change = Change(title: "Програми-винятки", added: new.subtracting(old).sorted(), removed: old.subtracting(new).sorted(), cleared: new.isEmpty ? old.count : 0)
            if differs(change) { out.lists.append(change) }
        }
        if let a = p.values.languages {
            let change = diff("Розкладки програм", old: pairs(m.appLanguages.joined), new: pairs(a.joined))
            if differs(change) { out.lists.append(change) }
        }
        for (name, title) in zip(listFiles, ["Слова-винятки", "Автозаміна", "Примусове виправлення"]) {
            guard let lines = p.lists[name] else { continue }
            let change: Change
            if name == "autoreplace.txt" {
                func map(_ list: [(key: String, text: String)]) -> [String: String] { Dictionary(list.map { ($0.key.lowercased(), $0.text) }, uniquingKeysWith: { _, b in b }) }
                change = diff(title, old: map(m.replacements.all()), new: map(AutoReplace.parse(lines.joined(separator: "\n"))))
            } else {
                let old = Set((name == "force.txt" ? m.force : m.exceptions).all), new = Set(lines.compactMap(WordList.entry))
                change = Change(title: title, added: new.subtracting(old).sorted(), removed: old.subtracting(new).sorted(), cleared: new.isEmpty ? old.count : 0)
            }
            if differs(change) { out.lists.append(change); out.files.append(name) }
        }
        return out
    }

    private static func letter(_ k: Int) -> String { String(UnicodeScalar(UInt8(k))) }
    private static func pairs(_ joined: String) -> [String: String] {
        Dictionary(joined.split(separator: ";").compactMap { part in part.firstIndex(of: "=").map { (String(part[..<$0]), String(part[part.index(after: $0)...])) } }, uniquingKeysWith: { _, b in b })
    }
    private static func diff(_ title: String, old: [String: String], new: [String: String]) -> Change {
        Change(title: title, added: new.keys.filter { old[$0] == nil }.sorted(), removed: old.keys.filter { new[$0] == nil }.sorted(),
               changed: new.keys.filter { old[$0] != nil && old[$0] != new[$0] }.sorted(), cleared: new.isEmpty ? old.count : 0)
    }

    // MARK: резервна копія й застосування

    /// Тека копій для показу людині.
    static func backupsFolder(_ dir: URL) -> String { (dir.appendingPathComponent("backups").path as NSString).abbreviatingWithTildeInPath }
    private static func stamp(_ date: Date = Date()) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyyMMdd-HHmmss"
        return f.string(from: date)
    }

    /// Ім'я, якого в теці ще немає: кілька копій за одну секунду не перезаписують одна одну.
    private static func unused(in folder: URL, _ base: String, _ tail: String) -> URL {
        var url = folder.appendingPathComponent(base + tail), n = 1
        while FileManager.default.fileExists(atPath: url.path) { n += 1; url = folder.appendingPathComponent("\(base)-\(n)\(tail)") }
        return url
    }

    /// Копія поточного стану у форматі експорту: її можна імпортувати назад.
    static func backup(_ m: Monitor, windowsLines: [String], now: Date = Date()) throws -> URL {
        let dir = m.exceptions.url.deletingLastPathComponent().appendingPathComponent("backups", isDirectory: true)
        let url = unused(in: dir, "backup-\(stamp(now))", ".\(fileExtension)")
        guard FileStamp.write(try export(m, windowsLines: windowsLines, now: now), to: url) else { throw Failure("Не вдалося створити резервну копію, тому нічого не змінено.") }
        return url
    }

    /// Застосувати: резервна копія → журнал → списки → налаштування → прибрати журнал. Поки журнал є, імпорт не завершений:
    /// помилка запису повертає все одразу, а аварійне переривання — під час наступного запуску (`recover`). `write` підміняється в тестах.
    @discardableResult
    static func apply(_ p: Package, to controller: SettingsController, write: (String, URL) -> Bool = FileStamp.write) throws -> URL {
        let m = controller.monitor, dir = m.exceptions.url.deletingLastPathComponent()
        let lock = try ImportLock(dir) // від перевірки журналу до його прибирання імпортує лише один процес
        defer { withExtendedLifetime(lock) {} }
        if case .failed(let why) = controller.recoverImport(holding: lock) { throw Failure(why) }
        let files = preview(p, m).files
        let copy = try backup(m, windowsLines: controller.windowsLines) // читає всі списки: нечитаний файл зупиняє імпорт тут
        let targets = zip(listFiles, listURLs(m)).filter { files.contains($0.0) }.map { (name: $0.0, url: $0.1.resolvingSymlinksInPath()) }
        var originals: [String: Data] = [:]
        for t in targets where FileManager.default.fileExists(atPath: t.url.path) {
            guard let data = try? Data(contentsOf: t.url) else { throw Failure("Не вдалося прочитати \(t.name), тому нічого не змінено.") }
            originals[t.name] = data
        }
        let journal = dir.appendingPathComponent(journalName)
        let absent = targets.map(\.name).filter { originals[$0] == nil }
        let record: [String: Any] = ["files": originals, "absent": absent, "settings": controller.settingsSnapshot(), "backup": copy.lastPathComponent]
        guard let data = try? PropertyListSerialization.data(fromPropertyList: record, format: .binary, options: 0),
              (try? data.write(to: journal, options: .atomic)) != nil else {
            throw Failure("Не вдалося записати журнал відновлення, тому нічого не змінено.")
        }
        for t in targets {
            let lines = p.lists[t.name]!
            if write(lines.isEmpty ? "" : lines.joined(separator: "\n") + "\n", t.url) { continue }
            let restored = restore(originals, absent: absent, dir: dir, keepCurrent: false)
            if restored { try? FileManager.default.removeItem(at: journal) }
            throw Failure("Не вдалося записати \(t.name). " + (restored ? "Усе повернуто як було." : "Повернути не вдалося: UaSwitch спробує ще раз під час запуску, копія — \(copy.lastPathComponent)."))
        }
        controller.apply(p.values)
        guard (try? FileManager.default.removeItem(at: journal)) != nil else { throw Failure("Не вдалося прибрати журнал імпорту: під час наступного запуску повернеться попередній стан.") }
        return copy
    }

    // MARK: відновлення після перерваного імпорту

    static let journalName = "import-journal.plist"
    enum Recovery: Equatable { case restored(backup: String), failed(String) }

    static let lockName = "import.lock"
    private static let busy = Failure("Імпорт уже виконується в іншому процесі UaSwitch.")

    /// Блокування на весь імпорт чи відновлення. Окремий файл, який ніколи не видаляють і не замінюють: журнал пишеться
    /// атомарно (новий inode), тож блокування на ньому самому другий запис обійшов би. Система знімає його сама, коли
    /// процес завершується будь-яким способом.
    final class ImportLock {
        private let fd: Int32
        init(_ dir: URL) throws {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            fd = open(dir.appendingPathComponent(Transfer.lockName).path, O_CREAT | O_RDWR | O_CLOEXEC, 0o644)
            if fd < 0 { throw Failure("Не вдалося створити файл блокування \(Transfer.lockName), тому нічого не змінено.") }
            if flock(fd, LOCK_EX | LOCK_NB) != 0 {
                let taken = errno == EWOULDBLOCK
                close(fd)
                throw taken ? Transfer.busy : Failure("Не вдалося заблокувати \(Transfer.lockName), тому нічого не змінено.")
            }
        }
        deinit { close(fd) }
    }

    /// Вміст журналу. Створюється лише з цілої структури — інакше відновлення не починається зовсім.
    private struct Journal {
        let files: [String: Data], absent: [String], settings: [String: Any], backup: String
        init?(_ data: Data) {
            guard let r = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any],
                  let files = r["files"] as? [String: Data], let absent = r["absent"] as? [String],
                  let settings = r["settings"] as? [String: Any], let backup = r["backup"] as? String,
                  Set(files.keys).union(absent).isSubset(of: listFiles), Set(files.keys).isDisjoint(with: absent) else { return nil }
            self.files = files; self.absent = absent; self.settings = settings; self.backup = backup
        }
    }

    /// Викликається під час запуску до читання налаштувань. `nil` — відновлювати нічого (або імпорт саме зараз виконує інший процес).
    /// `held` — блокування, яке викликач уже тримає.
    static func recover(dir: URL, store: SettingsStore, holding held: ImportLock? = nil) -> Recovery? {
        let journal = dir.appendingPathComponent(journalName)
        guard FileManager.default.fileExists(atPath: journal.path) else { return nil }
        let lock: ImportLock
        do { lock = try held ?? ImportLock(dir) } catch {
            let failure = error as? Failure
            return failure == busy ? nil : .failed(failure?.text ?? error.localizedDescription)
        }
        defer { withExtendedLifetime(lock) {} }
        // інший процес міг завершити імпорт, доки ми брали блокування
        guard FileManager.default.fileExists(atPath: journal.path) else { return nil }
        let folder = backupsFolder(dir), backups = dir.appendingPathComponent("backups", isDirectory: true)
        guard let data = try? Data(contentsOf: journal), let record = Journal(data) else {
            // Відновити з нього нічого не можна: відкладаємо вбік (не видаляємо), інакше він блокував би кожен наступний імпорт
            let aside = unused(in: backups, "broken-\(stamp())", "-\(journalName)")
            try? FileManager.default.createDirectory(at: backups, withIntermediateDirectories: true)
            let moved = (try? FileManager.default.moveItem(at: journal, to: aside)) != nil
            return .failed("Журнал перерваного імпорту пошкоджений, тому нічого не змінено. Перевірте списки й налаштування. Резервні копії\(moved ? " та пошкоджений журнал" : "") — у теці \(folder).")
        }
        guard restore(record.files, absent: record.absent, dir: dir, keepCurrent: true) else { return .failed("Не вдалося повернути стан перед перерваним імпортом. UaSwitch спробує ще раз під час наступного запуску. Копія — \(record.backup) у теці \(folder).") }
        store.restore(record.settings)
        guard (try? FileManager.default.removeItem(at: journal)) != nil else { return .failed("Не вдалося прибрати журнал імпорту \(journalName).") }
        return .restored(backup: record.backup)
    }

    /// Повернути списки з журналу байт у байт. `keepCurrent` — спершу зберегти те, що лежить зараз: файл могли редагувати вже після збою.
    private static func restore(_ originals: [String: Data], absent: [String], dir: URL, keepCurrent: Bool) -> Bool {
        let stamp = stamp(), backups = dir.appendingPathComponent("backups", isDirectory: true)
        var ok = true
        for name in listFiles where originals[name] != nil || absent.contains(name) {
            let url = dir.appendingPathComponent(name).resolvingSymlinksInPath()
            let exists = FileManager.default.fileExists(atPath: url.path), current = try? Data(contentsOf: url)
            if let original = originals[name] { if current == original { continue } } else if !exists { continue }
            if keepCurrent, let current {
                try? FileManager.default.createDirectory(at: backups, withIntermediateDirectories: true)
                if (try? current.write(to: unused(in: backups, "interrupted-\(stamp)", "-\(name)"), options: .atomic)) == nil { ok = false; continue }
            }
            if let original = originals[name] { ok = ((try? original.write(to: url, options: .atomic)) != nil) && ok }
            else { ok = ((try? FileManager.default.removeItem(at: url)) != nil) && ok }
        }
        return ok
    }
}
