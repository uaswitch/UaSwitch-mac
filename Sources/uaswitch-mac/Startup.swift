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

    /// Чекає на «Моніторинг введення»: `true` — слухач запущено, `false` — людина обрала вихід.
    static func awaitInputMonitoring(start: () -> Bool, request: () -> Void, ask: () -> PermissionChoice, openSettings: () -> Void) -> Bool {
        if start() { return true }
        request() // штатний системний запит; він же додає програму до списку в налаштуваннях
        while true {
            switch ask() {
            case .openSettings: openSettings()
            case .retry: if start() { return true }
            case .quit: return false
            }
        }
    }

    /// Системне вікно повідомлення; повертає номер натиснутої кнопки.
    @discardableResult
    static func alert(_ title: String, _ text: String, _ buttons: [String]) -> Int {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        buttons.forEach { alert.addButton(withTitle: $0) }
        log("\(title). \(text)")
        NSApplication.shared.activate(ignoringOtherApps: true)
        return alert.runModal().rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
    }

    static func askInputMonitoring() -> PermissionChoice {
        let choice = alert("UaSwitch потрібен дозвіл «Моніторинг введення»",
                           "Без нього програма не бачить набраного й не може виправляти текст. Увімкніть UaSwitch у «Приватність і безпека → Моніторинг введення», а потім натисніть «Перевірити знову». Якщо дозвіл уже ввімкнено, а вікно з'являється знову, вийдіть і запустіть UaSwitch ще раз.",
                           ["Відкрити системні параметри", "Перевірити знову", "Вийти"])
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
