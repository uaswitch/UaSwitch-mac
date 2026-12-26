import Cocoa
import ServiceManagement

/// Стан автозапуску так, як його зараз бачить система.
enum AutostartState: Equatable {
    case off, on
    /// Зареєстровано, але macOS не запустить, доки людина не дозволить у «Системних параметрах».
    case requiresApproval
    /// Звідси реєструвати не можна; пояснення для людини.
    case unavailable(String)
}

/// Системний об'єкт входу (macOS 13+); у тестах підміняється.
protocol LoginItem {
    /// Лише `.off`, `.on` чи `.requiresApproval`.
    var state: AutostartState { get }
    func register() throws
    func unregister() throws
}

@available(macOS 13, *)
struct MainAppLoginItem: LoginItem {
    var state: AutostartState {
        switch SMAppService.mainApp.status {
        case .enabled: return .on
        case .requiresApproval: return .requiresApproval
        default: return .off // `.notRegistered`, а також `.notFound` — ще не реєструвався чи застосунок замінено
        }
    }
    func register() throws { try SMAppService.mainApp.register() }
    func unregister() throws { try SMAppService.mainApp.unregister() }
}

/// macOS 12: власний файл у `~/Library/LaunchAgents`. Один файл зі сталою назвою, тож дублікатів не буває. `launchd` читає його
/// під час наступного входу; програма відкривається через `open`, як з Finder, тому друга копія не стартує.
struct LaunchAgent {
    static let label = "ua.uaswitch.mac.autostart"
    static var userFolder: URL { FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/LaunchAgents", isDirectory: true) }
    let url: URL
    init(folder: URL = userFolder) { url = folder.appendingPathComponent(Self.label + ".plist") }

    var exists: Bool { FileManager.default.fileExists(atPath: url.path) }
    private var contents: [String: Any]? {
        (try? Data(contentsOf: url)).flatMap { try? PropertyListSerialization.propertyList(from: $0, format: nil) as? [String: Any] }
    }
    /// Шлях застосунку, який відкриє файл. `nil` — файлу немає або він не той, що пише UaSwitch (пошкоджений, нечитаний,
    /// чужий, вимкнений): такий файл не означає ввімкненого автозапуску.
    var target: String? {
        guard let p = contents, p["Label"] as? String == Self.label, p["RunAtLoad"] as? Bool == true, p["Disabled"] as? Bool != true,
              let args = p["ProgramArguments"] as? [String], args.count == 2, args[0] == "/usr/bin/open", args[1].hasSuffix(".app") else { return nil }
        return args[1]
    }
    func install(app: String) throws {
        let plist: [String: Any] = ["Label": Self.label, "ProgramArguments": ["/usr/bin/open", app], "RunAtLoad": true, "LimitLoadToSessionType": "Aqua"]
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0).write(to: url, options: .atomic)
    }
    /// Файл із чужою міткою під нашою назвою не видаляється.
    func remove() throws {
        if let label = contents?["Label"] as? String, label != Self.label { return }
        if exists { try FileManager.default.removeItem(at: url) }
    }
}

/// «Запускати разом із macOS». Власного прапорця немає: стан щоразу читається з системи, сам нічого не вмикає, в експорт не входить.
struct Autostart {
    let app: () -> URL
    /// `nil` — macOS 12.
    let service: LoginItem?
    let agent: LaunchAgent
    var exists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }
    /// macOS 13+: людина вимкнула старий LaunchAgent у «Дозволити у фоновому режимі». Тоді він нічого не запускає й не переноситься.
    var legacyDisabled: (URL) -> Bool = { url in
        guard #available(macOS 13, *) else { return false }
        return SMAppService.statusForLegacyPlist(at: url) == .requiresApproval
    }
    var openSystemSettings: () -> Void = { if #available(macOS 13, *) { SMAppService.openSystemSettingsLoginItems() } }

    static func system() -> Autostart {
        var service: LoginItem?
        if #available(macOS 13, *) { service = MainAppLoginItem() }
        return Autostart(app: { Bundle.main.bundleURL }, service: service, agent: LaunchAgent())
    }

    /// Чому з цього місця не реєструємо: бінарник поза `.app` (зокрема тестовий), образ диска чи тимчасова копія.
    static func problem(_ app: URL) -> String? {
        guard app.pathExtension == "app" else { return "Доступно лише у встановленій програмі UaSwitch.app." }
        let path = app.resolvingSymlinksInPath().path
        let temporary = ["/Volumes/", "/private/var/folders/", "/var/folders/", "/private/tmp/", "/tmp/"]
        if temporary.contains(where: path.hasPrefix) || path.contains("/AppTranslocation/") {
            return "Спершу перенесіть UaSwitch у теку «Програми» й запустіть звідти."
        }
        return nil
    }

    var state: AutostartState {
        if let why = Self.problem(app()) { return .unavailable(why) }
        let file = agent.target.map(exists) == true // файл, що веде в нікуди, нічого не запустить
        guard let service else { return file ? .on : .off }
        let s = service.state
        return s == .off && file && !legacyDisabled(agent.url) ? .on : s // файл, який лишився з macOS 12, досі запускає програму
    }

    /// `false` — не вдалося; причина (домен і код) — у журналі.
    @discardableResult
    func set(_ on: Bool) -> Bool {
        if on, Self.problem(app()) != nil { return false }
        do {
            if let service {
                if on {
                    if service.state == .off {
                        do { try service.register() } catch { if service.state != .requiresApproval { throw error } }
                    }
                } else if service.state != .off { try service.unregister() }
                try agent.remove() // другого запису про той самий запуск не лишається
            } else if on {
                try agent.install(app: app().path)
            } else { try agent.remove() }
        } catch {
            journal(.autostartFailed(enable: on, error as NSError))
            return false
        }
        journal(on && service?.state == .requiresApproval ? .autostartRequiresApproval : .autostart(on))
        return true
    }

    /// Під час запуску: не вмикає вимкнене, лише лагодить те, що людина вже ввімкнула (тобто лише за власним справним файлом).
    func refresh() {
        let app = self.app()
        guard let target = agent.target, Self.problem(app) == nil else { return }
        do {
            if let service { // macOS оновили з 12: переносимо в системний об'єкт входу
                guard !legacyDisabled(agent.url) else { return }
                if service.state == .off {
                    do { try service.register() } catch { if service.state != .requiresApproval { throw error } }
                }
                try agent.remove()
                journal(.autostartMigrated)
                if service.state == .requiresApproval { journal(.autostartRequiresApproval) }
                return
            }
            // Переміщена чи оновлена в іншому місці; тимчасова копія з іншої теки робочий запис не забирає
            let installed = app.deletingLastPathComponent().lastPathComponent == "Applications"
            guard target != app.path, installed || !exists(target) else { return }
            try agent.install(app: app.path)
            journal(.autostartRepaired)
        } catch { journal(.autostartFailed(enable: true, error as NSError)) }
    }
}
