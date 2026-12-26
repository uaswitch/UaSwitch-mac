import Foundation

/// Локальна статистика (`Stats.cs` у Windows): скільки разів виправлено слово чи текст, по днях. `stats.txt` поруч зі списками,
/// рядки «рррр-мм-дд число». Лише дати й числа: жодного тексту, нічого нікуди не надсилається.
/// Рахує подію `Monitor.onCorrected`; не входить в експорт і не стирається скиданням (як у Windows). Лише з головного потоку.
final class Stats {
    static let fileName = "stats.txt"
    /// Лічильники чи стан запису змінились. Надсилається з головного потоку; підписників може бути скільки завгодно.
    static let changed = Notification.Name("ua.uaswitch.stats.changed")
    /// Що пішло не так із файлом уже під час роботи: рахунок триває в пам'яті.
    enum Problem: Equatable { case unreadable, writeFailed }
    private(set) var problem: Problem?
    let url: URL
    /// Наявний файл не читається як UTF-8: нічого не рахуємо й не пишемо поверх нього.
    private(set) var unreadable = false
    private var byDay: [String: Int] = [:]
    /// Незрозумілі рядки пошкодженого файлу: Windows їх відкидає при записі, тут вони лишаються.
    private var other: [String] = []

    var clock: () -> Date = Date.init
    /// Григоріанський незалежно від системного календаря: дати мають збігатися з Windows.
    var calendar: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = .autoupdatingCurrent; return c }()
    var write: (String, URL) -> Bool = FileStamp.write
    /// Запис — поза головним потоком: подія приходить звідти ж, де обробляються клавіші.
    private let queue = DispatchQueue(label: "ua.uaswitch.stats", qos: .utility)
    /// Вміст, який ще не вдалося записати. Лише з `queue`.
    private var pending: String?

    init(dir: URL) {
        url = dir.appendingPathComponent(Self.fileName)
        load()
    }

    private func load() {
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        guard var text = try? String(contentsOf: url, encoding: .utf8) else { unreadable = true; journal(.statsUnreadable); log("не вдалося прочитати \(Self.fileName)"); return }
        if text.hasPrefix("\u{FEFF}") { text.removeFirst() }
        for line in text.split(whereSeparator: \.isNewline).map(String.init) {
            let parts = line.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: false)
            // число — 32-бітне, як у Windows: сума за всі дні не переповниться
            if parts.count == 2, parts[0].range(of: "^[0-9]{4}-[0-9]{2}-[0-9]{2}$", options: .regularExpression) != nil,
               let n = Int32(parts[1].trimmingCharacters(in: .whitespaces)), n >= 0 {
                byDay[String(parts[0])] = Int(n)
            } else { other.append(line) }
        }
    }

    var total: Int { byDay.values.reduce(0, +) }
    var firstDay: String? { byDay.keys.min() }
    var daysUsed: Int { byDay.count }

    func day(_ date: Date) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
    }

    /// Останні `days` днів (найстаріший перший), разом із днями без виправлень.
    func recent(_ days: Int = 14) -> [(day: String, count: Int)] {
        let now = clock()
        return (0..<days).reversed().map { back in
            let d = day(calendar.date(byAdding: .day, value: -back, to: now)!)
            return (d, byDay[d] ?? 0)
        }
    }

    /// Ще одне виправлення. Денний лічильник не виходить за 32 біти: Windows не прочитав би такий рядок.
    func record() {
        guard !unreadable else { return }
        let today = day(clock())
        byDay[today] = min((byDay[today] ?? 0) + 1, Int(Int32.max))
        let text = Self.text(byDay, other)
        queue.async { [self] in report(store(text)) }
        NotificationCenter.default.post(name: Self.changed, object: self)
    }

    /// Лише з `queue`. Нечитаний файл (зіпсований уже після запуску) не замінюється; невдалий вміст лишається в `pending`.
    private func store(_ text: String) -> Problem? {
        pending = text
        if FileManager.default.fileExists(atPath: url.path), (try? String(contentsOf: url, encoding: .utf8)) == nil { return .unreadable }
        guard write(text, url) else { return .writeFailed }
        pending = nil
        return nil
    }

    /// Стан запису — на головний потік, у порядку самих записів.
    private func report(_ new: Problem?) {
        DispatchQueue.main.async { [self] in
            guard new != problem else { return }
            problem = new
            if new == .unreadable { journal(.statsUnreadable) }
            if let new { log("\(Self.fileName): \(new == .unreadable ? "файл не читається, не перезаписується" : "не вдалося зберегти")") }
            NotificationCenter.default.post(name: Self.changed, object: self)
        }
    }

    /// Дочекатись запису й ще раз спробувати те, що не записалось (вихід із програми, тести).
    func flush() { queue.sync { if let text = pending { report(store(text)) } } }

    static func text(_ counts: [String: Int], _ other: [String]) -> String {
        (counts.keys.sorted().map { "\($0) \(counts[$0]!)" } + other).map { $0 + "\r\n" }.joined()
    }
}
