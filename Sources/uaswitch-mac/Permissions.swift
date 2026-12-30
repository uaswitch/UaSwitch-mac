import Cocoa
import Carbon

/// Системні дозволи: без «Контролю вводу» UaSwitch не чує клавіш, без «Доступності» не має права нічого писати в чужі програми.
enum Permission: CaseIterable {
    case inputMonitoring, accessibility

    /// Єдине джерело стану дозволів; у тестах підміняється.
    nonisolated(unsafe) static var probe: (Permission) -> Bool = { $0 == .inputMonitoring ? CGPreflightListenEventAccess() : AXIsProcessTrusted() }
    var granted: Bool { Self.probe(self) && !(self == .accessibility && Self.undeliverable) }

    /// Чи доходить надіслана подія (`PostProbe`); у тестах підміняється.
    nonisolated(unsafe) static var delivery: (_ recheck: Bool) -> Bool = { PostProbe.shared.delivers(recheck: $0) }
    /// Скільки після відмови не перевіряти знову (і не писати).
    static let retryAfter = 2.0
    nonisolated(unsafe) static var clock: () -> Double = { ProcessInfo.processInfo.systemUptime }
    nonisolated(unsafe) private static var failedAt = 0.0
    nonisolated(unsafe) static var secureInput: () -> Bool = { IsSecureEventInputEnabled() }
    /// Дозвіл «ніби є», а події не доходять: запис прибрано під час роботи.
    nonisolated(unsafe) private(set) static var undeliverable = false
    nonisolated(unsafe) static var onDeliveryChange: () -> Void = {}

    /// Єдиний дозвіл на запис: викликається безпосередньо перед клавішами, AX-записом чи зміною буфера.
    static func verifyWrite() -> Bool {
        guard probe(.accessibility) else { undeliverable = false; return false } // звичайна відмова: її видно й без перевірки
        if secureInput() { return !undeliverable } // Secure Input ховає події від слухачів: перевіряти нічим (і писати не можна)
        let recheck = undeliverable
        // Щойно не дійшло: не тримаємо головний потік удруге. Без підтвердження писати все одно не можна
        if recheck, clock() - failedAt < retryAfter { return false }
        let lost = !delivery(recheck)
        if lost { failedAt = clock() }
        if lost != undeliverable { undeliverable = lost; journal(.writeDelivery(!lost)); onDeliveryChange() }
        return !lost
    }
    static var missing: [Permission] { allCases.filter { !$0.granted } }

    var title: String { self == .inputMonitoring ? "Контроль вводу" : "Доступність" }
    var settingsURL: URL { self == .inputMonitoring ? SettingsEnvironment.inputMonitoringURL : SettingsEnvironment.accessibilityURL }
    var missingTitle: String { "Немає дозволу «\(title)»" }
    var explanation: String {
        let need = self == .inputMonitoring ? "Без нього програма не бачить набраного й не може виправляти текст."
            : "Без нього програма не виправляє й не змінює текст."
        return "\(need) Увімкніть UaSwitch у «Приватність і безпека → \(title)». \(Self.updateHint)"
    }
    /// Перевірено наживо: ad-hoc підпис змінюється з кожною збіркою, і старий увімкнений запис на нову версію не діє.
    static let updateHint = "Після оновлення старий дозвіл не діє, навіть якщо перемикач увімкнений: виберіть UaSwitch у списку, натисніть «−», потім «+», додайте UaSwitch із «Програм» і запустіть його знову."
}

/// Стежить за дозволами під час роботи: їх можуть відкликати чи видати будь-якої миті, а сповіщення про це немає.
final class PermissionWatch {
    static let interval = 2.0
    private let read: () -> [Permission]
    private(set) var missing: [Permission] = []
    var onChange: ([Permission]) -> Void = { _ in }
    private var timer: Timer?
    init(read: @escaping () -> [Permission] = { Permission.missing }) { self.read = read }
    deinit { timer?.invalidate() }

    func check() {
        let now = read()
        guard now != missing else { return }
        missing = now
        onChange(now)
    }
    func start() {
        check()
        timer?.invalidate()
        let t = Timer(timeInterval: Self.interval, repeats: true) { [weak self] _ in self?.check() }
        t.tolerance = Self.interval / 5
        RunLoop.main.add(t, forMode: .common); timer = t
    }
}
