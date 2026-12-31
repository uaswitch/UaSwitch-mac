import Foundation

/// Номер версії з тегу релізу: «v1.2.3» чи «1.2.3», від двох до чотирьох чисел (як `System.Version` у Windows). Суфікси
/// («-beta», «+build») не приймаються, тож у журнал і вікна з тегу потрапляють лише цифри.
struct AppVersion: Comparable, CustomStringConvertible {
    let parts: [Int]
    init?(_ text: String) {
        let digits = text.hasPrefix("v") || text.hasPrefix("V") ? text.dropFirst() : Substring(text)
        let pieces = digits.split(separator: ".", omittingEmptySubsequences: false)
        guard (2...4).contains(pieces.count), pieces.allSatisfy({ !$0.isEmpty && $0.count <= 9 && $0.utf8.allSatisfy { (48...57).contains($0) } }) else { return nil }
        parts = pieces.map { Int($0)! }
    }
    private var padded: [Int] { parts + Array(repeating: 0, count: 4 - parts.count) }
    static func < (a: AppVersion, b: AppVersion) -> Bool { a.padded.lexicographicallyPrecedes(b.padded) }
    static func == (a: AppVersion, b: AppVersion) -> Bool { a.padded == b.padded }
    var description: String { parts.map(String.init).joined(separator: ".") }
}

struct Release: Equatable {
    let version: AppVersion
    /// Опис релізу звичайним текстом.
    let notes: String
    /// Лише сторінка в офіційному репозиторії.
    let url: URL
    /// Пряме посилання на універсальний DMG цього релізу; `nil` — перевіреного файла в релізі немає.
    var dmg: URL? = nil
}

enum UpdateFailure: Equatable {
    case offline, timeout, rateLimited, badResponse, network
    case http(Int)
}

enum UpdateOutcome: Equatable {
    case newer(Release), current, noReleases
    case failed(UpdateFailure)
}

/// Відповідь транспорту; у тестах складається вручну, тож мережа їм не потрібна.
struct HTTPReply {
    var data: Data?
    var status: Int?
    /// `x-ratelimit-remaining`.
    var remaining: String?
    var error: NSError?
}

/// Лише перевірка наявності нової версії (еталон — `Updater.cs`): один запит опису останнього релізу. Нічого не
/// завантажує й не встановлює: DMG за посиланням з `assets` отримує браузер.
enum UpdateCheck {
    static let releasesPage = Product.repository.appendingPathComponent("releases/latest")
    static let api = URL(string: "https://api.github.com/repos/uaswitch/UaSwitch-mac/releases/latest")!
    static let timeout: TimeInterval = 10
    static let maxBytes = 1 << 20

    static var request: URLRequest {
        var r = URLRequest(url: api, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        r.setValue("UaSwitch/\(Product.version)", forHTTPHeaderField: "User-Agent")
        r.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        return r
    }

    /// Без кешу й cookies; `done` — на фоновій черзі.
    static func network(_ request: URLRequest, _ done: @escaping (HTTPReply) -> Void) {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = timeout; config.timeoutIntervalForResource = timeout
        config.httpShouldSetCookies = false; config.urlCache = nil
        let session = URLSession(configuration: config)
        session.dataTask(with: request) { data, response, error in
            let http = response as? HTTPURLResponse
            done(HTTPReply(data: data, status: http?.statusCode, remaining: http?.value(forHTTPHeaderField: "x-ratelimit-remaining"), error: error as NSError?))
        }.resume()
        session.finishTasksAndInvalidate()
    }

    static func outcome(_ reply: HTTPReply, current: AppVersion) -> UpdateOutcome {
        if let e = reply.error {
            if e.domain == NSURLErrorDomain && e.code == NSURLErrorTimedOut { return .failed(.timeout) }
            let offline = [NSURLErrorNotConnectedToInternet, NSURLErrorNetworkConnectionLost, NSURLErrorCannotFindHost, NSURLErrorDNSLookupFailed, NSURLErrorDataNotAllowed]
            return .failed(e.domain == NSURLErrorDomain && offline.contains(e.code) ? .offline : .network)
        }
        guard let status = reply.status else { return .failed(.network) }
        if status == 404 { return .noReleases } // `releases/latest` без жодного опублікованого релізу
        if status == 429 || (status == 403 && reply.remaining == "0") { return .failed(.rateLimited) }
        if status != 200 { return .failed(.http(status)) }
        guard let data = reply.data, data.count <= maxBytes, let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let tag = json["tag_name"] as? String else { return .failed(.badResponse) }
        // `releases/latest` чернеток і попередніх релізів не віддає; перевіряємо все одно
        if json["draft"] as? Bool == true || json["prerelease"] as? Bool == true { return .noReleases }
        guard let version = AppVersion(tag) else { return .failed(.badResponse) }
        guard version > current else { return .current }
        return .newer(Release(version: version, notes: plainText(json["body"] as? String ?? ""), url: page(json["html_url"] as? String), dmg: dmg(json["assets"], tag: tag)))
    }

    /// Чужа адреса з відповіді не відкривається: замість неї — сторінка релізів репозиторію.
    static func page(_ text: String?) -> URL {
        guard let text, let url = URL(string: text), url.scheme == "https", url.host == "github.com", url.user == nil, url.port == nil,
              url.path.hasPrefix(Product.repository.path + "/releases/"), !url.pathComponents.contains("..") else { return releasesPage }
        return url
    }

    /// Пряме посилання на DMG з `assets`: рівно один файл `UaSwitch-<версія>.dmg`, повністю вивантажений (`state` —
    /// «uploaded», `size` — ціле понад нуль), адреса якого — HTTPS-завантаження саме з цього релізу офіційного
    /// репозиторію. Будь-яка інша відповідь — `nil`, інші файли замість нього не вибираються.
    static func dmg(_ assets: Any?, tag: String) -> URL? {
        guard AppVersion(tag) != nil else { return nil } // тег стає частиною адреси: лише `vX.Y[.Z[.W]]`
        let name = "UaSwitch-\(tag.hasPrefix("v") || tag.hasPrefix("V") ? String(tag.dropFirst()) : tag).dmg"
        let named = (assets as? [Any] ?? []).compactMap { $0 as? [String: Any] }.filter { $0["name"] as? String == name }
        let address = "\(Product.repository.absoluteString)/releases/download/\(tag)/\(name)"
        // `true` у JSON інакше читався б як 1
        guard named.count == 1, named[0]["browser_download_url"] as? String == address, named[0]["state"] as? String == "uploaded",
              let size = named[0]["size"] as? NSNumber, CFGetTypeID(size) != CFBooleanGetTypeID(), let bytes = size as? Int, bytes > 0 else { return nil }
        return URL(string: address)
    }

    /// Markdown опису релізу → звичайний текст для вікна.
    static func plainText(_ markdown: String) -> String {
        let rules = [("^#+\\s*", ""), ("^\\s*[-*]\\s+", "•  "), ("\\*\\*|`", ""), ("\\[([^\\]]+)\\]\\([^)]+\\)", "$1")]
        return String(markdown.prefix(20_000)).replacingOccurrences(of: "\r", with: "").components(separatedBy: "\n").map { line in
            rules.reduce(line) { $0.replacingOccurrences(of: $1.0, with: $1.1, options: .regularExpression) }
        }.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// Стан перевірки оновлень: коли перевіряти, що вже знайдено, кому показати результат. Усе — на головному потоці.
final class Updates {
    static let changed = Notification.Name("ua.uaswitch.updates.changed")
    /// Перший раз — через хвилину після запуску, далі щогодини звіряється дата.
    static let firstDelay: TimeInterval = 60, interval: TimeInterval = 3600

    let current: AppVersion
    private let controller: SettingsController
    private let transport: (URLRequest, @escaping (HTTPReply) -> Void) -> Void
    private let today: () -> String
    /// Відповідь транспорту приходить не на головному потоці; у тестах — одразу.
    private let onMain: (@escaping () -> Void) -> Void

    /// Знайдена й не пропущена нова версія: про неї нагадує пункт меню.
    private(set) var available: Release? { didSet { if available != oldValue { notify() } } }
    private(set) var checking = false
    private var manual = false

    /// Вікно «Що нового» після ручної перевірки (з фокусом).
    var showRelease: (Release) -> Void = { _ in }
    /// Нова версія, знайдена автоматично: те саме вікно, але без захоплення фокуса.
    var announceRelease: (Release) -> Void = { _ in }
    /// Повідомлення про результат ручної перевірки без нової версії.
    var showResult: (UpdateOutcome) -> Void = { _ in }
    var onChange: () -> Void = {}

    init(controller: SettingsController, current: AppVersion = AppVersion(Product.version)!,
         transport: @escaping (URLRequest, @escaping (HTTPReply) -> Void) -> Void = UpdateCheck.network,
         today: @escaping () -> String = Updates.day, onMain: @escaping (@escaping () -> Void) -> Void = { later($0) }) {
        self.controller = controller; self.current = current; self.transport = transport; self.today = today; self.onMain = onMain
    }

    static func day() -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"
        return f.string(from: Date())
    }

    /// Такт таймера: запит лише коли людина це ввімкнула й сьогодні ще не пробували.
    func automaticTick() {
        guard controller.monitor.checkUpdates, controller.lastUpdateCheck != today() else { return }
        check(manual: false)
    }

    /// Поки триває запит, другий не починається; ручний виклик лише перетворює поточний на ручний.
    func check(manual byHand: Bool) {
        if byHand { manual = true }
        guard !checking else { return }
        checking = true
        // Автоматична спроба рахується, навіть невдала: не частіше разу на добу
        if !byHand { controller.lastUpdateCheck = today() }
        notify()
        transport(UpdateCheck.request) { [weak self] reply in
            self?.onMain { self?.finish(reply) }
        }
    }

    private func finish(_ reply: HTTPReply) {
        let outcome = UpdateCheck.outcome(reply, current: current), byHand = manual
        checking = false; manual = false
        switch outcome {
        case .newer(let r): journal(.updateChecked(latest: r.version, current: current))
        case .current: journal(.updateChecked(latest: nil, current: current))
        case .noReleases: journal(.updateNoReleases)
        case .failed(let why): journal(.updateFailed(why, reply.error))
        }
        if case .failed = outcome {} else { controller.lastUpdateCheck = today() }
        var open: Release?, announce: Release?
        switch outcome {
        case .newer(let release):
            if byHand { available = release; open = release }
            else if controller.skippedVersion != release.version.description { available = release; announce = release }
        case .current, .noReleases: available = nil
        case .failed: break // знайдене раніше лишається в меню
        }
        notify() // до вікон: інтерфейс уже знає, що запит закінчився
        if let open { showRelease(open) }
        else if byHand { showResult(outcome) }
        else if let announce { announceRelease(announce) } // не частіше разу на добу: стільки ж, скільки перевірка
    }

    func skip(_ release: Release) {
        controller.skippedVersion = release.version.description
        available = nil
    }

    private func notify() {
        onChange()
        NotificationCenter.default.post(name: Self.changed, object: self)
    }
}
