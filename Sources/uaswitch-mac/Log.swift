import Foundation

/// Усе, що може потрапити у файл журналу (еталон — `Log.cs` у Windows). Довільного тексту тут немає навмисно: набране, паролі,
/// буфер обміну, словники й шляхи з іменем користувача передати в журнал нічим. Нова подія — новий випадок цього переліку.
enum LogEvent {
    case launch, quit, secondInstance, instanceLockUnavailable
    case dictionaries(ua: Int, en: Int, milliseconds: Int), dictionariesMissing
    case layouts(ua: Bool, en: Bool)
    case permissions(accessibility: Bool, inputMonitoring: Bool, postEvent: Bool, secureInput: Bool)
    case permissionWindow(Permission)
    /// Вихід під час запуску: людина не видала «Контроль вводу».
    case noInputMonitoring
    case writeDelivery(Bool)
    case listenerFailed
    case listenerDisabled(LogListener, byTimeout: Bool)
    case saveFailed(LogFile, NSError)
    case statsUnreadable
    case importRestored, importRecoveryFailed
    case hotkeyRejected(TextTool, status: Int32?)
    case autostart(Bool), autostartRequiresApproval, autostartRepaired, autostartMigrated, autostartFailed(enable: Bool, NSError)
    /// `latest == nil` — новішої немає. Версії — лише числа, тож тексту з відповіді тут бути не може.
    case updateChecked(latest: AppVersion?, current: AppVersion), updateNoReleases, updateFailed(UpdateFailure, NSError?)
    case uncaughtException(NSExceptionName)

    /// `packaged` — запуск із `.app`; інакше (бінарник зі збірки) це видно в рядку старту.
    static func launchText(packaged: Bool) -> String {
        let os = ProcessInfo.processInfo.operatingSystemVersion
        #if arch(arm64)
        let arch = "arm64"
        #else
        let arch = "x86_64"
        #endif
        return "--- Старт UaSwitch \(Product.version)\(packaged ? "" : " (без пакета)"), macOS \(os.majorVersion).\(os.minorVersion).\(os.patchVersion), \(arch) ---"
    }

    var text: String {
        switch self {
        case .launch: return Self.launchText(packaged: Bundle.main.bundleURL.pathExtension == "app")
        case .quit: return "Вихід"
        case .secondInstance: return "Друга копія — вихід"
        case .instanceLockUnavailable: return "ПОМИЛКА: не вдалося створити замок однієї копії, запуск без нього"
        case .dictionaries(let ua, let en, let ms): return "Словники: UA \(ua), EN \(en), \(ms) мс"
        case .dictionariesMissing: return "ПОМИЛКА: словники не завантажено"
        case .layouts(let ua, let en): return "Розкладки: UA \(ua ? "є" : "немає"), EN \(en ? "є" : "немає")"
        case .permissions(let ax, let input, let post, let secure):
            return "Дозволи: Accessibility=\(ax) InputMonitoring=\(input) PostEvent=\(post) SecureInput=\(secure)"
        case .permissionWindow(let p): return "Показано вікно: немає дозволу «\(p.title)»"
        case .noInputMonitoring: return "Без дозволу «Контроль вводу» — вихід"
        case .writeDelivery(let ok): return ok ? "Пробна подія знову доходить: запис увімкнено" : "ПОМИЛКА: пробна подія не доходить, запис вимкнено"
        case .listenerFailed: return "ПОМИЛКА: слухач клавіатури не створено"
        case .listenerDisabled(let l, let timeout): return "Система вимкнула \(l.rawValue) (\(timeout ? "тайм-аут" : "введення користувача")), вмикаємо знову"
        case .saveFailed(let file, let e): return "ПОМИЛКА: не вдалося зберегти \(file.rawValue) (\(e.domain) \(e.code))"
        case .statsUnreadable: return "ПОМИЛКА: stats.txt не читається"
        case .importRestored: return "Перерваний імпорт скасовано, попередній стан повернуто"
        case .importRecoveryFailed: return "ПОМИЛКА: не вдалося відновити дані після перерваного імпорту"
        case .hotkeyRejected(let tool, let status): return "Гаряча клавіша «\(tool.title)» не зареєстрована\(status.map { " (код \($0))" } ?? "")"
        case .autostart(let on): return "Автозапуск \(on ? "увімкнено" : "вимкнено")"
        case .autostartRequiresApproval: return "Автозапуск чекає на погодження в системних параметрах"
        case .autostartMigrated: return "Автозапуск перенесено з LaunchAgent в об'єкти входу"
        case .autostartRepaired: return "Автозапуск спрямовано на нове місце застосунку"
        case .autostartFailed(let enable, let e): return "ПОМИЛКА: автозапуск не \(enable ? "увімкнено" : "вимкнено") (\(e.domain) \(e.code))"
        case .updateChecked(let latest, let current): return "Перевірка оновлень: \(latest.map { "є версія \($0)" } ?? "нових версій немає"), у вас \(current)"
        case .updateNoReleases: return "Перевірка оновлень: опублікованих релізів немає"
        case .updateFailed(let why, let e):
            let reason: String
            switch why {
            case .offline: reason = "немає з'єднання"
            case .timeout: reason = "тайм-аут"
            case .rateLimited: reason = "обмеження запитів GitHub"
            case .badResponse: reason = "незрозуміла відповідь"
            case .network: reason = "помилка мережі"
            case .http(let status): reason = "відповідь \(status)"
            }
            return "ПОМИЛКА: оновлення не перевірено — \(reason)\(e.map { " (\($0.domain) \($0.code))" } ?? "")"
        case .uncaughtException(let name): return "ПОМИЛКА: необроблений виняток \(name.rawValue)"
        }
    }
}

enum LogListener: String { case keyboard = "слухач клавіатури", probe = "слухач пробної події" }

/// Лише власні файли програми; будь-яка інша назва записується як «інший файл».
enum LogFile: String {
    case exceptions = "exceptions.txt", force = "force.txt", autoReplace = "autoreplace.txt", stats = "stats.txt", other = "інший файл"
    init(_ url: URL) { self = LogFile(rawValue: url.lastPathComponent) ?? .other }
}

/// `uaswitch.log` у теці даних: до 512 КіБ і один попередній файл `uaswitch.log.1`. Пише окрема черга; будь-яка помилка
/// мовчки губить рядок і більше ні на що не впливає. Нікуди не надсилається.
final class FileLog: @unchecked Sendable {
    static let limit = 512 * 1024
    static let fileName = "uaswitch.log"
    let url: URL, previous: URL
    private let queue = DispatchQueue(label: "ua.uaswitch.log", qos: .utility)
    private let stamp: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        return f
    }()
    /// Лише для тестів: викликається на черзі запису перед кожним рядком.
    var willWrite: () -> Void = {}

    init(dir: URL) {
        url = dir.appendingPathComponent(Self.fileName)
        previous = dir.appendingPathComponent(Self.fileName + ".1")
    }

    func add(_ event: LogEvent) {
        let date = Date(), text = event.text
        queue.async { [self] in
            willWrite()
            append(Data("\(stamp.string(from: date))  \(text)\n".utf8))
        }
    }

    /// Дочекатися вже доданих рядків, але не довше `timeout`: вихід із програми не залежить від диска.
    @discardableResult
    func flush(timeout: Double = 0.5) -> Bool {
        let done = DispatchSemaphore(value: 0)
        queue.async { done.signal() }
        return done.wait(timeout: .now() + timeout) == .success
    }

    private func append(_ line: Data) {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        // Наявні файли (і попередній) теж лише для власника
        for path in [previous.path, url.path] { if let fd = openPrivate(path, O_RDONLY) { close(fd) } }
        let writing = O_WRONLY | O_APPEND | O_CREAT
        guard var fd = openPrivate(url.path, writing) else { return }
        defer { close(fd) }
        var info = stat()
        if fstat(fd, &info) == 0, Int(info.st_size) + line.count > Self.limit {
            if rename(url.path, previous.path) == 0 {
                guard let new = openPrivate(url.path, writing) else { return }
                close(fd); fd = new
            } else {
                ftruncate(fd, 0) // попередній не замінити: межа важливіша за старі рядки
            }
        }
        line.withUnsafeBytes { _ = write(fd, $0.baseAddress, $0.count) }
    }

    /// Лише звичайний файл (не посилання на чужий і не канал, який заблокував би чергу) з правами 0600.
    private func openPrivate(_ path: String, _ flags: Int32) -> Int32? {
        let fd = open(path, flags | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC, 0o600)
        guard fd >= 0 else { return nil }
        var info = stat()
        if fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, fchmod(fd, 0o600) == 0 { return fd }
        close(fd)
        return nil
    }
}

/// Журнал звичайного запуску з меню-баром. У тестах і службових режимах `nil`: справжній файл вони не чіпають.
nonisolated(unsafe) var appLog: FileLog?

func journal(_ event: LogEvent) { appLog?.add(event) }

/// `true` — цей процес уже записав причину виходу (друга копія).
nonisolated(unsafe) var quitJournaled = false

/// Увімкнути журнал: рядок старту зараз і рівно один «Вихід» на будь-якому шляху `exit`, зокрема з відкритим стартовим
/// вікном дозволу, коли сповіщення про завершення ще ніхто не слухає.
func startJournal(dir: URL) {
    appLog = FileLog(dir: dir)
    atexit {
        if !quitJournaled { journal(.quit) }
        appLog?.flush()
    }
    journal(.launch)
}
