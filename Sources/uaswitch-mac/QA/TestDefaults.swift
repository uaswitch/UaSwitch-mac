import Foundation

/// Тестові домени налаштувань. Задаються повним шляхом у власній тимчасовій теці: домен за іменем жив би в
/// `~/Library/Preferences`, а `cfprefsd` через кілька секунд після прибирання записує туди порожній файл знову.
/// Шлях — звичайне ім'я домену для `UserDefaults`, тож дочірні процеси тестів бачать ті самі значення.
enum TestDefaults {
    private static let prefix = "ua.uaswitch.mac."

    /// Тека цього процесу; прибирається разом з усім вмістом при виході (після `SIGKILL` лишається в тимчасовій теці системи).
    static let folder: URL = {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("uaswitch-defaults-\(ProcessInfo.processInfo.processIdentifier)", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        atexit { TestDefaults.removeFolder() }
        return url
    }()

    static func removeFolder() { try? FileManager.default.removeItem(at: folder) }

    static func suite(_ name: String) -> String { folder.appendingPathComponent(prefix + name).path }

    static func remove(_ suite: String) {
        if let ud = UserDefaults(suiteName: suite) { ud.removePersistentDomain(forName: suite); ud.synchronize() }
        try? FileManager.default.removeItem(atPath: suite + ".plist")
    }

    /// Чи це тестовий домен (для режимів, які отримують його ззовні й не мають права писати деінде).
    static func isTestSuite(_ suite: String) -> Bool {
        let url = URL(fileURLWithPath: suite), temp = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().path + "/"
        return suite.hasPrefix("/") && url.deletingLastPathComponent().resolvingSymlinksInPath().path.hasPrefix(temp) && url.lastPathComponent.hasPrefix(prefix + "selftest-")
    }
}
