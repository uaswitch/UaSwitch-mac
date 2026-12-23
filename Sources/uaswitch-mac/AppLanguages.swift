import Foundation

/// Мова для програм (`Settings.AppLanguages` у Windows): `імʼя=UA|EN;…`. На macOS ключ — bundle identifier програми
/// (у Windows — імʼя процесу), тож Windows-рядок не імпортується. Немає запису = «Автоматично» (розкладку не чіпаємо).
/// Нічого не запамʼятовується без явного вибору людини в меню.
struct AppLanguages: Equatable {
    enum Mode: String { case ua = "UA", en = "EN" }

    private(set) var map: [String: Mode] = [:]   // ключ — bundle id у нижньому регістрі (порівняння без урахування регістру)
    private(set) var names: [String: String] = [:] // як записано людиною/системою (для показу й збереження)

    init() {}
    init(_ pairs: [(String, Mode)]) { for (id, m) in pairs { set(id, m) } }

    var isEmpty: Bool { map.isEmpty }
    var count: Int { map.count }

    /// Розбір збереженого рядка: розділювачі `;` і `,`, регістр коду не важливий, некоректні елементи (без `=`, порожній id, невідомий код) пропускаються.
    static func parse(_ s: String) -> AppLanguages {
        var r = AppLanguages()
        for part in s.split(whereSeparator: { $0 == ";" || $0 == "," }) {
            guard let eq = part.firstIndex(of: "=") else { continue }
            let id = part[part.startIndex..<eq].trimmingCharacters(in: .whitespacesAndNewlines)
            let code = part[part.index(after: eq)...].trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            if !id.isEmpty, let m = Mode(rawValue: code) { r.set(id, m) }
        }
        return r
    }
    /// Рядок для збереження, відсортований (стабільний вигляд).
    var joined: String { map.keys.sorted().map { "\(names[$0] ?? $0)=\(map[$0]!.rawValue)" }.joined(separator: ";") }

    func mode(for id: String?) -> Mode? {
        guard let id, !id.isEmpty else { return nil } // програма без bundle id — «Автоматично»
        return map[id.lowercased()]
    }

    /// `nil` — «Автоматично» (запис прибирається).
    mutating func set(_ id: String, _ mode: Mode?) {
        let t = id.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        let k = t.lowercased()
        if let mode { map[k] = mode; names[k] = t } else { map[k] = nil; names[k] = nil }
    }
}
