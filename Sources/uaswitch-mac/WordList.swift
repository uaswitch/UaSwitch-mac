import Cocoa

/// Ознака стану файлу: якщо змінилось будь-що з цього, файл переписали (або видалили — тоді `nil`).
struct FileStamp: Equatable {
    let seconds: Int, nanoseconds: Int, size: Int64, node: UInt64
    /// Один виклик `stat` (він проходить посилання): перевіряється на кожному зверненні до списку, зокрема під час набору.
    init?(_ url: URL) {
        var s = stat()
        guard url.withUnsafeFileSystemRepresentation({ $0.map { stat($0, &s) == 0 } ?? false }) else { return nil }
        seconds = s.st_mtimespec.tv_sec; nanoseconds = s.st_mtimespec.tv_nsec; size = s.st_size; node = s.st_ino
    }

    /// Атомарний запис: або новий вміст цілком, або старий лишається. Символічне посилання не замінюється звичайним файлом.
    static func write(_ text: String, to url: URL) -> Bool {
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: url.resolvingSymlinksInPath(), atomically: true, encoding: .utf8)
            return true
        } catch { journal(.saveFailed(LogFile(url), error as NSError)); log("не вдалося зберегти \(url.lastPathComponent): \(error.localizedDescription)"); return false }
    }

    /// Переписати список, зберігши все, що записом не є (коментарі, порожні рядки): записи оновлюються на своїх місцях,
    /// видалені прибираються, нові дописуються в кінець. `key` повертає ключ запису в рядку або `nil`, якщо це не запис.
    /// Наявний файл, який не читається, не перезаписується.
    static func save(_ entries: [(key: String, line: String)], to url: URL, header: String, key: (String) -> String?) -> Bool {
        var lines = [header]
        if FileManager.default.fileExists(atPath: url.path) {
            guard var old = try? String(contentsOf: url, encoding: .utf8) else { return false }
            if old.hasPrefix("\u{FEFF}") { old.removeFirst() }
            var kept = AutoReplace.normalize(old).components(separatedBy: "\n")
            if kept.last == "" { kept.removeLast() }
            if !kept.isEmpty { lines = kept }
        }
        var pending = Dictionary(entries.map { ($0.key, $0.line) }, uniquingKeysWith: { a, _ in a })
        var out: [String] = []
        for line in lines {
            guard let k = key(line) else { out.append(line); continue }
            if let new = pending.removeValue(forKey: k) { out.append(new) }
        }
        for e in entries where pending[e.key] != nil { out.append(e.line) }
        return write(out.joined(separator: "\n") + "\n", to: url)
    }
}

/// Список слів у текстовому файлі: порт `Exceptions.cs` (слова-винятки) і `ForceList.cs` (примусовий переклад) з Windows.
/// Один рядок — одне слово, `#` — коментар. Файли лежать у `~/Library/Application Support/UaSwitch/` (або в `$UASWITCH_DATA`)
/// і не залежать від запусків; ручні зміни файлу підхоплюються без перезапуску. Лише локально, нікуди не передається.
final class WordList {
    static let exceptionsHeader = "# Слова, які UaSwitch не виправляє автоматично (по одному в рядку)"
    static let forceHeader = "# Слова, розкладку яких UaSwitch виправляє завжди (по одному в рядку)"

    static var defaultDir: URL {
        if let d = ProcessInfo.processInfo.environment["UASWITCH_DATA"] { return URL(fileURLWithPath: d, isDirectory: true) }
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("UaSwitch", isDirectory: true)
    }

    let url: URL
    private let header: String
    private var set = Set<String>()
    private var stamp: FileStamp?
    private var revision = 0
    /// Файл є, але не читається (права, не UTF-8): у пам'яті лишається прочитане раніше, а запис заборонено, щоб не затерти вміст.
    private(set) var unreadable = false

    init(dir: URL, file: String, header: String) {
        url = dir.appendingPathComponent(file); self.header = header
        load()
    }

    /// Малими літерами й без розділових знаків у кінці: «Шт,» і «шт» — один запис.
    static func norm(_ w: String) -> String { Rules.trimEnd(w.trimmingCharacters(in: .whitespacesAndNewlines), ".,!?;:\"»)…").lowercased() }

    func load() {
        let old = (set, unreadable)
        defer { if old != (set, unreadable) { revision &+= 1 } }
        stamp = FileStamp(url)
        unreadable = false
        guard stamp != nil else { set = []; return }
        guard var text = try? String(contentsOf: url, encoding: .utf8) else { unreadable = true; return }
        if text.hasPrefix("\u{FEFF}") { text.removeFirst() } // BOM із Windows
        var words = Set<String>()
        for line in text.split(whereSeparator: \.isNewline) { if let w = Self.entry(String(line)) { words.insert(w) } }
        set = words
    }

    /// Слово в рядку файлу; `nil` — порожній рядок чи коментар.
    static func entry(_ line: String) -> String? {
        let w = line.trimmingCharacters(in: .whitespaces)
        if w.isEmpty || w.hasPrefix("#") { return nil }
        let n = norm(w)
        return n.isEmpty ? nil : n
    }

    private func reloadIfChanged() { if unreadable || FileStamp(url) != stamp { load() } }

    /// Номер стану списку: змінюється після запису чи зовнішньої зміни файлу (за ним вікно оновлює таблицю).
    var version: Int { reloadIfChanged(); return revision }

    func contains(_ w: String) -> Bool { reloadIfChanged(); return set.contains(Self.norm(w)) }

    /// Слово заблоковане: точний запис або запис-префікс (4+ літери), який лишається при скасуванні за першими буквами.
    func blocks(_ w: String) -> Bool { blockingEntry(w) != nil }

    /// Запис, який блокує слово (точний — першим).
    func blockingEntry(_ w: String) -> String? {
        reloadIfChanged()
        return entry(blocking: Self.norm(w))
    }
    private func entry(blocking n: String) -> String? { set.contains(n) ? n : set.filter { $0.count >= 4 && n.hasPrefix($0) }.min() }

    /// Чи чекати ранньому виправленню: набране заблоковане (`blocks`) або це початок якогось запису, тобто людина, можливо,
    /// саме його й набирає (друге — свідомо не так, як у Windows). Для другого кінцеві знаки не відрізаються, як у `norm`:
    /// посеред слова «;» чи «.» — це ще й клавіші літер.
    func holdsEarly(_ typed: String) -> Bool {
        reloadIfChanged()
        let p = typed.lowercased()
        return entry(blocking: Self.norm(typed)) != nil || (!p.isEmpty && set.contains { $0.hasPrefix(p) })
    }

    var all: [String] { reloadIfChanged(); return set.sorted() }

    /// Усі зміни повертають `false`, якщо записати не вдалося: тоді список лишається таким, як був.
    @discardableResult
    func add(_ w: String) -> Bool {
        reloadIfChanged()
        let n = Self.norm(w)
        guard !n.isEmpty else { return false }
        return set.contains(n) || commit(set.union([n]))
    }

    @discardableResult
    func remove(_ w: String) -> Bool { remove([w]) }

    @discardableResult
    func remove(_ words: [String]) -> Bool {
        reloadIfChanged()
        let rest = set.subtracting(words.map(Self.norm))
        return rest == set || commit(rest)
    }

    @discardableResult
    func replace(_ old: String, with new: String) -> Bool {
        reloadIfChanged()
        let n = Self.norm(new)
        guard !n.isEmpty else { return false }
        return commit(set.subtracting([Self.norm(old)]).union([n]))
    }

    @discardableResult
    func setAll(_ words: [String]) -> Bool {
        reloadIfChanged()
        return commit(Set(words.map(Self.norm).filter { !$0.isEmpty }))
    }

    private func commit(_ words: Set<String>) -> Bool {
        guard !unreadable, write(words) else { return false }
        set = words; revision &+= 1
        return true
    }

    private func write(_ words: Set<String>) -> Bool {
        guard FileStamp.save(words.sorted().map { ($0, $0) }, to: url, header: header, key: Self.entry) else { return false }
        stamp = FileStamp(url)
        return true
    }

    /// Створити порожній файл із заголовком, якщо його ще немає (наявний не чіпається).
    @discardableResult
    func ensureFile() -> Bool { FileManager.default.fileExists(atPath: url.path) || write([]) }

}
