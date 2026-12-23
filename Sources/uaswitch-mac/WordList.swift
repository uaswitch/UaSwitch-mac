import Cocoa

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
    private var loadedAt: Date?

    init(dir: URL, file: String, header: String) {
        url = dir.appendingPathComponent(file); self.header = header
        load()
    }

    /// Малими літерами й без розділових знаків у кінці: «Шт,» і «шт» — один запис.
    static func norm(_ w: String) -> String { Rules.trimEnd(w.trimmingCharacters(in: .whitespacesAndNewlines), ".,!?;:\"»)…").lowercased() }

    private var modified: Date? { (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date }

    func load() {
        set.removeAll()
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { loadedAt = nil; return }
        for line in text.split(whereSeparator: \.isNewline) {
            let w = line.trimmingCharacters(in: .whitespaces)
            if !w.isEmpty, !w.hasPrefix("#") { let n = Self.norm(w); if !n.isEmpty { set.insert(n) } }
        }
        loadedAt = modified
    }

    private func reloadIfChanged() { if FileManager.default.fileExists(atPath: url.path), modified != loadedAt { load() } }

    func contains(_ w: String) -> Bool { reloadIfChanged(); return set.contains(Self.norm(w)) }

    /// Слово заблоковане: точний запис або запис-префікс (4+ літери), який лишається при скасуванні за першими буквами.
    func blocks(_ w: String) -> Bool {
        reloadIfChanged()
        let n = Self.norm(w)
        return set.contains(n) || set.contains { $0.count >= 4 && n.hasPrefix($0) }
    }

    var all: [String] { reloadIfChanged(); return set.sorted() }

    func add(_ w: String) {
        reloadIfChanged()
        let n = Self.norm(w)
        guard !n.isEmpty, set.insert(n).inserted else { return }
        write(all: set.sorted())
    }

    func remove(_ w: String) { reloadIfChanged(); if set.remove(Self.norm(w)) != nil { write(all: set.sorted()) } }

    func setAll(_ words: [String]) {
        set = Set(words.map(Self.norm).filter { !$0.isEmpty })
        write(all: set.sorted())
    }

    private func write(all: [String]) {
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try ([header] + all).joined(separator: "\n").appending("\n").write(to: url, atomically: true, encoding: .utf8)
            loadedAt = modified
        } catch { log("не вдалося зберегти \(url.lastPathComponent): \(error.localizedDescription)") }
    }

    /// Відкрити файл у редакторі за замовчуванням (створює порожній зі заголовком, якщо його ще немає).
    func openInEditor() {
        if !FileManager.default.fileExists(atPath: url.path) { write(all: []) }
        NSWorkspace.shared.open(url)
    }
}
