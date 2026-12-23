import Cocoa

/// Автозаміна: скорочення → текст. Порт `AutoReplace.cs` з Windows.
/// Файл `autoreplace.txt` у `~/Library/Application Support/UaSwitch/` (або в `$UASWITCH_DATA`): рядок «скорочення<TAB>текст»,
/// перенесення рядка в тексті записується як `\n`, табуляція як `\t`, зворотна скісна риска як `\\`; `#` — коментар.
/// Формат той самий, що в Windows: файл можна переносити між системами. Скорочення шукається без урахування регістру.
/// Ручні зміни файлу підхоплюються без перезапуску. Лише локально, нікуди не передається.
final class AutoReplace {
    static let header = "# Автозаміна UaSwitch: скорочення<TAB>текст (\\n — новий рядок)"
    /// Розділові знаки в кінці набраного слова («спс,»): вони не входять у скорочення й зберігаються після заміни.
    static let trailPunct: Set<Character> = [".", ",", "!", "?", ";", ":"]
    /// Готові скорочення, які додаються один раз (`AddDefaults` у Windows).
    static let defaults: [(key: String, text: String)] = [(".дата", "{дата}"), (".час", "{час}")]

    let url: URL
    private let marker: URL
    /// Ключ — скорочення малими літерами; `key` зберігає написання, з яким його вперше додали (як словник з OrdinalIgnoreCase у Windows).
    private var map: [String: (key: String, text: String)] = [:]
    private var stamp: FileStamp?
    private var revision = 0
    /// Файл є, але не читається (права, не UTF-8): запис заборонено, щоб не затерти вміст.
    private(set) var unreadable = false

    init(dir: URL, file: String = "autoreplace.txt") {
        url = dir.appendingPathComponent(file)
        marker = dir.appendingPathComponent(".autoreplace-defaults")
        load()
    }

    // MARK: формат файлу

    static func normalize(_ s: String) -> String { s.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n") }
    static func escape(_ s: String) -> String {
        s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\n", with: "\\n").replacingOccurrences(of: "\t", with: "\\t")
    }
    /// `\n` → новий рядок, `\t` → табуляція, `\x` → `x` (зокрема `\\` → `\`); одинока `\` в кінці лишається як є.
    static func unescape(_ s: String) -> String {
        var out = String.UnicodeScalarView()
        var it = s.unicodeScalars.makeIterator()
        while let c = it.next() {
            if c == "\\", let n = it.next() { out.append(n == "n" ? "\n" : n == "t" ? "\t" : n) } else { out.append(c) }
        }
        return String(out)
    }

    /// Розбір вмісту файлу: коментарі (`#`) і рядки без табуляції (або з табуляцією на початку) пропускаються, як у Windows.
    static func parse(_ content: String) -> [(key: String, text: String)] {
        var text = content
        if text.hasPrefix("\u{FEFF}") { text.removeFirst() } // BOM із Windows
        var out: [(String, String)] = []
        for line in normalize(text).components(separatedBy: "\n") { if let e = entry(line) { out.append(e) } }
        return out
    }

    /// Запис у рядку файлу; `nil` — коментар чи рядок, який записом не є.
    private static func entry(_ line: String) -> (String, String)? {
        if line.hasPrefix("#") { return nil }
        guard let tab = line.firstIndex(of: "\t"), tab != line.startIndex else { return nil }
        let key = line[line.startIndex..<tab].trimmingCharacters(in: .whitespaces)
        let value = unescape(String(line[line.index(after: tab)...]))
        return key.isEmpty || value.isEmpty ? nil : (key, value)
    }

    // MARK: список

    private static func put(_ key: String, _ text: String, into map: inout [String: (key: String, text: String)]) {
        let k = key.lowercased()
        map[k] = (map[k]?.key ?? key, text) // повторний запис міняє текст, написання скорочення лишається першим
    }

    func load() {
        let old = (map.mapValues { [$0.key, $0.text] }, unreadable)
        defer { if old != (map.mapValues { [$0.key, $0.text] }, unreadable) { revision &+= 1 } }
        stamp = FileStamp(url)
        unreadable = false
        guard stamp != nil else { map = [:]; return } // файл видалили вручну
        guard let content = try? String(contentsOf: url, encoding: .utf8) else { unreadable = true; return }
        var new: [String: (key: String, text: String)] = [:]
        for (k, t) in Self.parse(content) { Self.put(k, t, into: &new) }
        map = new
    }

    private func reloadIfChanged() { if unreadable || FileStamp(url) != stamp { load() } }

    /// Номер стану списку: змінюється після запису чи зовнішньої зміни файлу.
    var version: Int { reloadIfChanged(); return revision }

    /// Усі пари, за скороченням (без урахування регістру).
    func all() -> [(key: String, text: String)] {
        reloadIfChanged()
        return map.values.sorted { $0.key.lowercased() < $1.key.lowercased() }
    }

    var count: Int { reloadIfChanged(); return map.count }

    /// Замінює список цілком і зберігає файл (`SetAll` у Windows): порожні скорочення й тексти відкидаються, перенесення рядка нормалізується.
    /// Усі зміни повертають `false`, якщо записати не вдалося: тоді список лишається таким, як був.
    @discardableResult
    func setAll(_ items: [(key: String, text: String)]) -> Bool {
        reloadIfChanged()
        var new: [String: (key: String, text: String)] = [:]
        for (k, t) in items {
            let key = k.trimmingCharacters(in: .whitespaces)
            if !key.isEmpty, !t.isEmpty { Self.put(key, Self.normalize(t), into: &new) }
        }
        return commit(new)
    }

    /// Додати чи змінити один запис; `old` — скорочення, яке редагували (може змінитись і на інше).
    @discardableResult
    func set(_ key: String, _ text: String, replacing old: String? = nil) -> Bool {
        reloadIfChanged()
        let key = key.trimmingCharacters(in: .whitespaces)
        guard !key.isEmpty, !text.isEmpty else { return false }
        var new = map
        if let old { new[old.lowercased()] = nil }
        new[key.lowercased()] = (key, Self.normalize(text))
        return commit(new)
    }

    @discardableResult
    func remove(_ keys: [String]) -> Bool {
        reloadIfChanged()
        var new = map
        for k in keys { new[k.lowercased()] = nil }
        return new.count == map.count || commit(new)
    }

    private func commit(_ new: [String: (key: String, text: String)]) -> Bool {
        guard !unreadable, write(new) else { return false }
        map = new; revision &+= 1
        return true
    }

    private func write(_ map: [String: (key: String, text: String)]) -> Bool {
        let lines = map.sorted { $0.key < $1.key }.map { (key: $0.key, line: $0.value.key + "\t" + Self.escape($0.value.text)) }
        guard FileStamp.save(lines, to: url, header: Self.header, key: { Self.entry($0)?.0.lowercased() }) else { return false }
        stamp = FileStamp(url)
        return true
    }

    /// Створити файл із заголовком і готовими скороченнями, якщо його ще немає.
    @discardableResult
    func ensureFile() -> Bool {
        if !FileManager.default.fileExists(atPath: url.path) { addDefaultsOnce() }
        return FileManager.default.fileExists(atPath: url.path) || write([:])
    }

    /// Готові `.дата` і `.час`: додаються один раз за весь час (мітка в теці даних); видалені людиною більше не повертаються.
    /// Існуючі записи з таким самим скороченням не перезаписуються.
    func addDefaultsOnce() {
        guard !FileManager.default.fileExists(atPath: marker.path) else { return }
        reloadIfChanged()
        var items = all()
        var changed = !FileManager.default.fileExists(atPath: url.path)
        for d in Self.defaults where !items.contains(where: { $0.key.lowercased() == d.key.lowercased() }) { items.append(d); changed = true }
        if unreadable || (changed && !setAll(items)) { return } // без мітки: спробуємо наступного разу
        try? FileManager.default.createDirectory(at: marker.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Data().write(to: marker)
    }

    // MARK: пошук

    /// Чи починається якесь скорочення з цього тексту (щоб не перемикати розкладку посеред скорочення).
    func isPrefix(_ text: String) -> Bool {
        reloadIfChanged()
        let t = text.lowercased()
        return map.keys.contains { $0.hasPrefix(t) }
    }

    func contains(_ abbr: String) -> Bool { reloadIfChanged(); return map[abbr.lowercased()] != nil }

    /// Заміна для набраного слова. Розділові знаки в кінці («спс,») зберігаються в `suffix`.
    /// Якщо скорочення набрано з великої, а текст починається з малої — текст теж з великої.
    func tryMatch(_ typed: String) -> (repl: String, suffix: String)? {
        reloadIfChanged()
        var core = typed
        while let l = core.last, Self.trailPunct.contains(l) { core.removeLast() }
        guard let first = core.first, let hit = map[core.lowercased()] else { return nil }
        let suffix = String(typed.dropFirst(core.count))
        var repl = hit.text
        if first.isUppercase, let f = repl.first, f.isLowercase { repl = f.uppercased() + repl.dropFirst() }
        return (repl, suffix)
    }

    /// Підбір скорочення за порядком Windows (`TryAutoReplace`): спершу набране як є; потім те саме слово в іншій розкладці
    /// («lfnf» ↔ «дата»), якщо в ньому немає кінцевих знаків; потім із крапкою на початку («.дата», крапка набрана клавішею поточної розкладки).
    func resolve(typed: String, alt: String?) -> (repl: String, suffix: String)? {
        if let m = tryMatch(typed) { return m }
        guard let alt else { return nil }
        let altBody = alt.hasPrefix(".") ? alt.dropFirst() : Substring(alt)
        if !altBody.contains(where: Self.trailPunct.contains), let m = tryMatch(alt) { return m }
        if typed.hasPrefix("."), alt.count > 1 {
            let dotAlt = "." + alt.dropFirst()
            if !dotAlt.dropFirst().contains(where: Self.trailPunct.contains), let m = tryMatch(dotAlt) { return m }
        }
        return nil
    }

    /// Слово набирається як початок скорочення (в одній із двох розкладок): раннє виправлення не втручається.
    func isTypingAbbreviation(cur: String, alt: String) -> Bool {
        isPrefix(cur) || isPrefix(alt) || (cur.hasPrefix(".") && isPrefix("." + alt.dropFirst()))
    }

    /// Скільки разів натиснути Backspace, щоб стерти текст (перенесення рядка — одне натискання, символ — одне).
    static func eraseCount(_ s: String) -> Int { normalize(s).count }

    // MARK: змінні

    /// {дата} (дд.мм.рррр), {час} (гг:хх), {буфер}; англійською: {date}, {time}, {clipboard}. Буфер читається лише якщо змінна є в тексті.
    static func expand(_ text: String, now: Date = Date(), clipboard: () -> String? = { NSPasteboard.general.string(forType: .string) }) -> String {
        guard text.contains("{") else { return text }
        let d = DateFormatter(); d.locale = Locale(identifier: "en_US_POSIX")
        d.dateFormat = "dd.MM.yyyy"; let date = d.string(from: now)
        d.dateFormat = "HH:mm"; let time = d.string(from: now)
        var t = text.replacingOccurrences(of: "{дата}", with: date).replacingOccurrences(of: "{date}", with: date)
            .replacingOccurrences(of: "{час}", with: time).replacingOccurrences(of: "{time}", with: time)
        if t.contains("{буфер}") || t.contains("{clipboard}") {
            let clip = clipboard() ?? ""
            t = t.replacingOccurrences(of: "{буфер}", with: clip).replacingOccurrences(of: "{clipboard}", with: clip)
        }
        return t
    }

    /// Відкрити файл у редакторі за замовчуванням (створює зі заголовком і готовими скороченнями, якщо його ще немає).
    func openInEditor() {
        ensureFile()
        NSWorkspace.shared.open(url)
    }
}
