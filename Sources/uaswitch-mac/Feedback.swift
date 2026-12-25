import Cocoa

/// Сигнал виправлення (`OnCorrected` і `Feedback.cs` у Windows): клацання з Windows-версії і зелена позначка біля значка на 450 мс.
/// Подія одна — `Monitor.onCorrected`; статистика (`Stats`, M8.4) рахує ту саму подію, а не заводить власну.
final class Feedback {
    static let flashTime = 0.45
    private let monitor: Monitor
    /// У тестах підміняється: без звуку.
    var play: () -> Void = Feedback.click
    /// Перемалювати значок: чи горить сигнал, читати з `flashing`.
    var redraw: () -> Void = {}
    private(set) var flashing = false
    private var timer: Timer?

    init(monitor: Monitor) { self.monitor = monitor }

    func corrected() {
        if monitor.sound { play() }
        guard monitor.flash else { return }
        timer?.invalidate() // наступне виправлення продовжує позначку, а не обриває його
        flashing = true
        redraw()
        timer = after(Self.flashTime) { [weak self] in self?.flashing = false; self?.redraw() }
    }

    /// `Sounds/click.wav` — байти, які генерує `Feedback.MakeWav()` у Windows (35 мс, 22050 Гц, моно). Гучність не змінюється.
    /// Шукається там само, де й словники: пакет поруч із програмою → Resources застосунку → вихідники.
    static let soundURL: URL? = [Bundle.main.executableURL?.resolvingSymlinksInPath().deletingLastPathComponent().appendingPathComponent("uaswitch-mac_uaswitch-mac.bundle"),
                                 Bundle.main.resourceURL, URL(fileURLWithPath: #filePath).deletingLastPathComponent()]
        .compactMap { $0?.appendingPathComponent("Sounds/click.wav") }.first { FileManager.default.fileExists(atPath: $0.path) }
    static let sample: NSSound? = soundURL.flatMap { NSSound(contentsOf: $0, byReference: false) }
    /// `play()` блокує потік на десятки (перший раз — сотні) мілісекунд, тому не з головного, де обробляються клавіші.
    private static let queue = DispatchQueue(label: "ua.uaswitch.feedback", qos: .userInitiated)
    /// Лише з головного потоку.
    nonisolated(unsafe) private static var playing = false
    /// Саме відтворення; у тестах підміняється.
    nonisolated(unsafe) static var sound: () -> Void = {
        sample?.stop() // звук, що ще триває, починається спочатку
        sample?.play()
    }
    /// Поки попередній запуск не завершився, нові сигнали пропускаються: черга звуків не накопичується.
    static func click() {
        guard !playing else { return }
        playing = true
        let work = sound
        queue.async {
            work()
            DispatchQueue.main.async { playing = false }
        }
    }
}
