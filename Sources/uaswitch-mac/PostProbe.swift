import CoreGraphics
import Foundation

/// Чи доходять синтетичні клавіші насправді. `AXIsProcessTrusted` і `CGPreflightPostEventAccess` відповідають із пам'яті процесу:
/// якщо запис UaSwitch прибрано з «Доступності» («−») під час роботи, вони й далі кажуть «так», а система мовчки відкидає події.
/// Тому перед записом надсилаємо тим самим шляхом безпечну позначену подію (відпускання неіснуючої клавіші) і чекаємо її у власному
/// слухачі, який лише читає. Слухач живе на окремому потоці, щоб чекати можна було з головного.
final class PostProbe: @unchecked Sendable {
    static let shared = PostProbe()
    static let tag: Int64 = 0x55415052
    static let keyCode: CGKeyCode = 255
    static let timeout = 0.15
    /// Повторна перевірка після відмови: одна спроба з коротким очікуванням, щоб не тримати головний потік.
    static let recheckTimeout = 0.05
    /// Події перевірки `Monitor` пропускає так само, як власні заміни.
    static func isProbe(_ userData: Int64) -> Bool { userData >> 16 == tag }

    private let arrived = DispatchSemaphore(value: 0)
    private let lock = NSLock()
    private var seen: Int64 = 0, sequence: Int64 = 0
    private var tap: CFMachPort?
    /// Знову ввімкнути слухач, який вимкнула система; у тестах підміняється.
    var reenable: (PostProbe) -> Void = { p in if let t = p.tap { CGEvent.tapEnable(tap: t, enable: true) } }

    /// Колбек слухача (на його потоці). Повідомлення про вимкнення приходять поза маскою подій.
    func handle(_ type: CGEventType, _ event: CGEvent) {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            journal(.listenerDisabled(.probe, byTimeout: type == .tapDisabledByTimeout))
            reenable(self); return
        }
        let mark = event.getIntegerValueField(.eventSourceUserData)
        guard Self.isProbe(mark) else { return }
        lock.lock(); seen = mark; lock.unlock()
        arrived.signal()
    }
    var lastSeen: Int64 { lock.lock(); defer { lock.unlock() }; return seen }
#if UASWITCH_QA
    /// Лише для тестів `--uitest-system`: вимкнути справжній слухач, як це робить система.
    func disableTapForTest() { if let t = tap { CGEvent.tapEnable(tap: t, enable: false) } }
#endif

    /// Лише з головного потоку. `false` — подія не повернулася (двічі поспіль; `recheck` — один раз і коротко) або слухач не створився.
    func delivers(recheck: Bool = false) -> Bool {
        guard start() else { return false }
        return recheck ? attempt(Self.recheckTimeout) : attempt(Self.timeout) || attempt(Self.timeout)
    }

    private func attempt(_ timeout: Double) -> Bool {
        sequence = (sequence + 1) & 0xFFFF
        let mark = Self.tag << 16 | sequence
        guard let e = CGEvent(keyboardEventSource: CGEventSource(stateID: .privateState), virtualKey: Self.keyCode, keyDown: false) else { return false }
        e.flags = []
        e.setIntegerValueField(.eventSourceUserData, value: mark)
        e.post(tap: .cghidEventTap)
        let deadline = DispatchTime.now() + timeout
        while arrived.wait(timeout: deadline) == .success {
            if lastSeen == mark { return true } // запізнілі відповіді попередніх спроб не враховуються
        }
        return false
    }

    private func start() -> Bool {
        if let t = tap {
            if CFMachPortIsValid(t) { if !CGEvent.tapIsEnabled(tap: t) { reenable(self) }; return true }
            tap = nil // порт знищено системою: створюємо слухач заново
        }
        let ready = DispatchSemaphore(value: 0)
        let thread = Thread { [self] in
            let callback: CGEventTapCallBack = { _, type, event, ref in
                Unmanaged<PostProbe>.fromOpaque(ref!).takeUnretainedValue().handle(type, event)
                return Unmanaged.passUnretained(event)
            }
            guard let t = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .listenOnly,
                                            eventsOfInterest: 1 << CGEventType.keyUp.rawValue, callback: callback,
                                            userInfo: Unmanaged.passUnretained(self).toOpaque()) else { ready.signal(); return }
            CFRunLoopAddSource(CFRunLoopGetCurrent(), CFMachPortCreateRunLoopSource(nil, t, 0), .commonModes)
            tap = t
            ready.signal()
            CFRunLoopRun()
        }
        thread.name = "ua.uaswitch.postprobe"
        thread.start()
        ready.wait()
        return tap != nil
    }
}
