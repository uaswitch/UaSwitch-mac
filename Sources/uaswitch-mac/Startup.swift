import Cocoa

/// Запуск програми: лише одна копія перехоплює клавіатуру, і жодна причина незапуску не лишається мовчазною.
enum Startup {
    /// Замок на весь час роботи процесу; звільняється системою при будь-якому його завершенні.
    final class InstanceLock {
        private let fd: Int32
        private init(_ fd: Int32) { self.fd = fd }
        deinit { close(fd) }

        /// Одне місце для `.app` і бінарника з `.build`; від `$UASWITCH_DATA` не залежить, бо клавіатура в користувача одна.
        static var defaultURL: URL {
            FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("UaSwitch/instance.lock")
        }

        enum Result {
            case acquired(InstanceLock)
            /// Замок тримає інша копія.
            case busy
            /// Файл не створити чи не замкнути: запуску це не забороняє.
            case unavailable
        }

        static func acquire(_ url: URL = defaultURL) -> Result {
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let fd = open(url.path, O_CREAT | O_RDWR | O_CLOEXEC, 0o644)
            if fd < 0 { return .unavailable }
            if flock(fd, LOCK_EX | LOCK_NB) == 0 { return .acquired(InstanceLock(fd)) }
            let busy = errno == EWOULDBLOCK
            close(fd)
            return busy ? .busy : .unavailable
        }
    }

    enum PermissionChoice { case openSettings, retry, quit }

    /// Чекає на «Контроль вводу»: `true` — слухач запущено, `false` — людина обрала вихід.
    static func awaitInputMonitoring(start: () -> Bool, request: () -> Void, ask: () -> PermissionChoice, openSettings: () -> Void) -> Bool {
        if start() { return true }
        var requested = false
        while true {
            switch ask() {
            case .openSettings:
                // Штатний системний запит (він же додає програму до списку) — лише тут: під час запуску видно тільки наше вікно
                if !requested { requested = true; request() }
                openSettings()
            case .retry: if start() { return true }
            case .quit: return false
            }
        }
    }

    enum AccessChoice { case openSettings, retry, proceed }

    /// Без «Доступності» програма лишається в меню-барі з попередженням, але людина про це дізнається одразу.
    static func explainAccessibility(trusted: () -> Bool, request: () -> Void, ask: () -> AccessChoice, openSettings: () -> Void) {
        if trusted() { return }
        var requested = false
        while true {
            switch ask() {
            case .openSettings:
                if !requested { requested = true; request() }
                openSettings()
            case .retry: if trusted() { return }
            case .proceed: return
            }
        }
    }

    static func askAccessibility(activate: Bool = true) -> AccessChoice {
        let p = Permission.accessibility
        journal(.permissionWindow(p))
        let choice = alert("UaSwitch потрібен дозвіл «\(p.title)»", p.explanation,
                           ["Відкрити системні параметри", "Перевірити знову", "Продовжити без виправлень"],
                           permission: true, activate: activate)
        return [.openSettings, .retry, .proceed][max(0, min(choice, 2))]
    }

    /// Пояснення з пункту меню-попередження. `true` — відкрити системні параметри; `nil` — якесь вікно повідомлення вже
    /// відкрите (меню доступне й поверх нього), тож друге не створюється.
    static func explain(_ permission: Permission) -> Bool? {
        if let open = NSApp.modalWindow { NSApp.activate(ignoringOtherApps: true); open.makeKeyAndOrderFront(nil); return nil }
        let policy = NSApp.activationPolicy()
        defer { NSApp.setActivationPolicy(policy) }
        return alert(permission.missingTitle, permission.explanation + " Якщо дозвіл уже ввімкнено, вийдіть і запустіть UaSwitch ще раз.",
                     ["Відкрити системні параметри", "Закрити"], permission: true) == 0
    }

    private final class QuitHandler: NSObject {
        @objc func quit(_ event: NSAppleEventDescriptor, reply: NSAppleEventDescriptor) { NSApp.terminate(nil) }
    }
    nonisolated(unsafe) private static let quitHandler = QuitHandler()

    /// Системне вікно повідомлення; повертає номер натиснутої кнопки.
    /// `permission` — вікно про дозвіл: людина з ним іде в «Системні параметри», тому воно не тримається поверх інших вікон,
    /// а на цей час у програми є значок у Dock, щоб повернутися до вікна. `activate: false` — щойно відкрито параметри, фокус їхній.
    @discardableResult
    static func alert(_ title: String, _ text: String, _ buttons: [String], permission: Bool = false, activate: Bool = true) -> Int {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        buttons.forEach { alert.addButton(withTitle: $0) }
        log("\(title). \(text)")
        // Без цього macOS («Quit & Reopen») і «Вийти» з меню не можуть закрити програму, поки відкрите вікно.
        // Вікна запуску показуються ще до `NSApp.run()`, тобто без обробника запиту на вихід; `run()` згодом ставить свій
        if !NSApp.isRunning, !holdsTermination {
            NSAppleEventManager.shared().setEventHandler(quitHandler, andSelector: #selector(QuitHandler.quit(_:reply:)),
                                                         forEventClass: AEEventClass(kCoreEventClass), andEventID: AEEventID(kAEQuitApplication))
        }
        alert.window.preventsApplicationTerminationWhenModal = holdsTermination
        if permission { NSApplication.shared.setActivationPolicy(.regular) }
        if activate { NSApplication.shared.activate(ignoringOtherApps: true) }
        // `runModal` піднімає вікно над усіма, а під час першого запуску ще й повторює це пізніше: тримаємо звичайний рівень, доки воно відкрите
        var first = true
        let shown = Timer(timeInterval: 0.05, repeats: true) { _ in
            if permission, alert.window.level != .normal { (alert.window as? NSPanel)?.isFloatingPanel = false; alert.window.level = .normal }
            guard first else { return }
            first = false
            if activate { NSApp.activate(ignoringOtherApps: true); alert.window.makeKeyAndOrderFront(nil) }
#if UASWITCH_QA
            onAlertShown(alert.window)
#endif
        }
        RunLoop.main.add(shown, forMode: .modalPanel)
        defer { shown.invalidate() }
        return alert.runModal().rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
    }

#if UASWITCH_QA
    /// Лише для тестів: контроль колишньої поведінки (вихід не приймається) і спостереження за показаним вікном.
    nonisolated(unsafe) static var holdsTermination = false
    nonisolated(unsafe) static var onAlertShown: (NSWindow) -> Void = { _ in }
#else
    private static let holdsTermination = false
#endif

    static func askInputMonitoring(activate: Bool = true) -> PermissionChoice {
        let p = Permission.inputMonitoring
        journal(.permissionWindow(p))
        let choice = alert("UaSwitch потрібен дозвіл «\(p.title)»",
                           p.explanation + " Потім натисніть «Перевірити знову». Якщо дозвіл уже ввімкнено, а вікно з'являється знову, вийдіть і запустіть UaSwitch ще раз.",
                           ["Відкрити системні параметри", "Перевірити знову", "Вийти"],
                           permission: true, activate: activate)
        return [.openSettings, .retry, .quit][max(0, min(choice, 2))]
    }

    static func reportAlreadyRunning() {
        alert("UaSwitch уже запущено", "Його значок — у меню-барі. Ця копія закривається, щоб текст не виправлявся двічі.", ["Гаразд"])
    }

    static func reportModelFailure(dictionaries: Bool) {
        if !dictionaries {
            alert("UaSwitch не може запуститися", "Не знайдено словників: програму пошкоджено. Встановіть UaSwitch ще раз.", ["Вийти"])
        } else if alert("UaSwitch потребує дві розкладки", "Додайте українську та англійську (ABC або U.S.) розкладки в параметрах клавіатури й запустіть UaSwitch знову.",
                        ["Відкрити параметри клавіатури", "Вийти"]) == 0 {
            NSWorkspace.shared.open(SettingsEnvironment.keyboardURL)
        }
    }
}
