import Cocoa

/// Відповідь `releases/latest`, складена вручну: у мережу тести не ходять.
func fakeRelease(_ tag: String, body: String = "", url: String? = nil, draft: Bool = false, prerelease: Bool = false, status: Int = 200, assets: [[String: Any]]? = nil) -> HTTPReply {
    var json: [String: Any] = ["tag_name": tag, "body": body, "html_url": url ?? "https://github.com/uaswitch/UaSwitch-mac/releases/tag/\(tag)", "draft": draft, "prerelease": prerelease]
    json["assets"] = assets // без значення ключа у відповіді немає
    return HTTPReply(data: try? JSONSerialization.data(withJSONObject: json), status: status)
}

/// Запис `assets` з тим самим виглядом, що у відповіді GitHub.
func fakeAsset(_ name: String, tag: String, url: String? = nil) -> [String: Any] {
    ["name": name, "browser_download_url": url ?? "https://github.com/uaswitch/UaSwitch-mac/releases/download/\(tag)/\(name)", "state": "uploaded", "size": 3_551_011]
}

/// Підставний транспорт: запити накопичуються, відповідь дає тест.
final class FakeTransport {
    var requests: [URLRequest] = []
    private var waiting: [(HTTPReply) -> Void] = []
    func send(_ r: URLRequest, _ done: @escaping (HTTPReply) -> Void) { requests.append(r); waiting.append(done) }
    func reply(_ r: HTTPReply) { if !waiting.isEmpty { waiting.removeFirst()(r) } }
}

/// M9.6, блок C: перевірка оновлень. Транспорт, годинник і вікна підставні; домен налаштувань тимчасовий.
func selfTestUpdates(detector: Detector, layouts: Layouts, tmp: URL, check: (String, Bool, String) -> Void) {
    func ok(_ name: String, _ value: Bool, _ detail: String = "") { check("M9.6 C: " + name, value, detail) }
    let current = AppVersion("0.9.0")!
    func version(_ s: String) -> AppVersion { AppVersion(s)! }
    func outcome(_ r: HTTPReply) -> UpdateOutcome { UpdateCheck.outcome(r, current: current) }
    func isNewer(_ o: UpdateOutcome, _ v: String) -> Bool { if case .newer(let r) = o { return r.version == version(v) }; return false }

    // версії
    ok("версія Product читається", AppVersion(Product.version) != nil, Product.version)
    ok("0.10.0 новіша за 0.9.0, 1.0 — та сама, що 1.0.0", version("v0.10.0") > version("0.9.0") && version("0.9.1") > version("0.9.0") && version("1.0") == version("1.0.0")
       && !(version("1.0.0") > version("1.0")) && version("V2.0.0.1") > version("2.0.0") && version("v0.2.0").description == "0.2.0")
    let bad = ["", "v", "1", "1.2.3.4.5", "0.2.0-beta", "0.2.0+5", "1..2", "1.a", " 1.2", "١.٢", "1.-2", "1.99999999999"].filter { AppVersion($0) != nil }
    ok("незрозумілі й попередні теги не версії", bad.isEmpty, "\(bad)")

    // запит
    let request = UpdateCheck.request
    ok("запит: лише API репозиторію, тайм-аут 10 с, лише назва й версія програми", request.url?.absoluteString == "https://api.github.com/repos/uaswitch/UaSwitch-mac/releases/latest"
       && request.timeoutInterval == 10 && request.httpBody == nil
       && request.allHTTPHeaderFields == ["User-Agent": "UaSwitch/\(Product.version)", "Accept": "application/vnd.github+json"], "\(request.allHTTPHeaderFields ?? [:])")

    // відповіді
    ok("новіша", isNewer(outcome(fakeRelease("v0.10.0")), "0.10.0"))
    ok("та сама й старіша — оновлень немає", outcome(fakeRelease("v0.9.0")) == .current && outcome(fakeRelease("0.8.9")) == .current)
    ok("чернетка й попередній реліз ігноруються", outcome(fakeRelease("v1.0.0", draft: true)) == .noReleases && outcome(fakeRelease("v1.0.0", prerelease: true)) == .noReleases)
    ok("404 — релізів ще немає", outcome(HTTPReply(status: 404)) == .noReleases)
    ok("обмеження GitHub", outcome(HTTPReply(status: 403, remaining: "0")) == .failed(.rateLimited) && outcome(HTTPReply(status: 429)) == .failed(.rateLimited))
    ok("інші коди", outcome(HTTPReply(status: 403, remaining: "12")) == .failed(.http(403)) && outcome(HTTPReply(status: 500)) == .failed(.http(500)))
    let garbage = [Data("<html>".utf8), Data("[1]".utf8), Data("{}".utf8), Data("{\"tag_name\": 5}".utf8), Data("{\"tag_name\": \"nightly\"}".utf8), Data(), Data(count: UpdateCheck.maxBytes + 1)]
    ok("некоректна чи завелика відповідь", garbage.allSatisfy { outcome(HTTPReply(data: $0, status: 200)) == .failed(.badResponse) } && outcome(HTTPReply(status: 200)) == .failed(.badResponse))
    func error(_ code: Int, _ domain: String = NSURLErrorDomain) -> UpdateOutcome { outcome(HTTPReply(error: NSError(domain: domain, code: code))) }
    ok("тайм-аут, немає інтернету, інша помилка мережі", error(NSURLErrorTimedOut) == .failed(.timeout) && error(NSURLErrorNotConnectedToInternet) == .failed(.offline)
       && error(NSURLErrorCannotFindHost) == .failed(.offline) && error(NSURLErrorSecureConnectionFailed) == .failed(.network) && error(1, "x") == .failed(.network) && outcome(HTTPReply()) == .failed(.network))

    // адреса й опис
    let good = "https://github.com/uaswitch/UaSwitch-mac/releases/tag/v1.0.0"
    let foreign = ["http://github.com/uaswitch/UaSwitch-mac/releases/tag/v1", "https://github.com.example.org/uaswitch/UaSwitch-mac/releases/", "https://github.com/other/UaSwitch-mac/releases/tag/v1",
                   "https://a@github.com/uaswitch/UaSwitch-mac/releases/tag/v1", "https://github.com:8443/uaswitch/UaSwitch-mac/releases/tag/v1",
                   "https://github.com/uaswitch/UaSwitch-mac/releases/../../../x", "file:///Applications/Calculator.app", "x-apple.systempreferences:", ""]
    ok("відкривається лише сторінка релізу офіційного репозиторію", UpdateCheck.page(good).absoluteString == good && UpdateCheck.page(nil) == UpdateCheck.releasesPage
       && foreign.allSatisfy { UpdateCheck.page($0) == UpdateCheck.releasesPage }, "\(foreign.filter { UpdateCheck.page($0) != UpdateCheck.releasesPage })")
    // пряме посилання на DMG
    func dmg(_ assets: [[String: Any]]?, tag: String = "v1.2.0") -> String? {
        if case .newer(let r) = outcome(fakeRelease(tag, assets: assets)) { return r.dmg?.absoluteString }
        return "не новіша"
    }
    let name = "UaSwitch-1.2.0.dmg", direct = "https://github.com/uaswitch/UaSwitch-mac/releases/download/v1.2.0/UaSwitch-1.2.0.dmg"
    let file = fakeAsset(name, tag: "v1.2.0")
    ok("DMG з assets: рівно потрібний файл серед інших", dmg([fakeAsset(name + ".sha256", tag: "v1.2.0"), fakeAsset("UaSwitch-1.1.0.dmg", tag: "v1.2.0"), file]) == direct)
    ok("DMG: тег без «v»", dmg([fakeAsset(name, tag: "1.2.0")], tag: "1.2.0") == direct.replacingOccurrences(of: "/v1.2.0/", with: "/1.2.0/"))
    let otherNames = ["UaSwitch.dmg", "UaSwitch-1.2.dmg", "UaSwitch-v1.2.0.dmg", "uaswitch-1.2.0.dmg", "UaSwitch-1.1.0.dmg", "UaSwitch-1.2.0-arm64.dmg", "UaSwitch-1.2.0.zip"]
    ok("DMG: немає assets чи назва не тієї версії — немає посилання", dmg(nil) == nil && dmg([]) == nil && dmg([["name": name]]) == nil
       && otherNames.allSatisfy { dmg([fakeAsset($0, tag: "v1.2.0")]) == nil })
    let wrong = [direct.replacingOccurrences(of: "https", with: "http"), direct.replacingOccurrences(of: "github.com", with: "example.org"),
                 direct.replacingOccurrences(of: "github.com", with: "github.com.example.org"), direct.replacingOccurrences(of: "github.com", with: "github.com:8443"),
                 direct.replacingOccurrences(of: "github.com", with: "a@github.com"), direct.replacingOccurrences(of: "uaswitch/", with: "other/"),
                 direct.replacingOccurrences(of: "/v1.2.0/", with: "/v1.1.0/"), direct.replacingOccurrences(of: "/v1.2.0/", with: "/v1.2.0/../v1.1.0/"),
                 direct + "?x=1", direct + "#x", "file:///tmp/" + name, ""]
    let accepted = wrong.filter { dmg([fakeAsset(name, tag: "v1.2.0", url: $0)]) != nil }
    ok("DMG: лише HTTPS-завантаження з цього релізу офіційного репозиторію", accepted.isEmpty, "\(accepted)")
    ok("DMG: два файли з тією самою назвою — не вибирається жоден", dmg([file, file]) == nil && dmg([fakeAsset(name, tag: "v1.2.0", url: "https://example.org/x.dmg"), file]) == nil)

    let disguised = [direct.replacingOccurrences(of: "https://github.com", with: "HTTPS://GitHub.com"), direct.replacingOccurrences(of: "uaswitch/", with: "UaSwitch/"),
                     direct.replacingOccurrences(of: name, with: "%55aSwitch-1.2.0.dmg"), direct.replacingOccurrences(of: "github.com/", with: "github.com@example.org/"),
                     direct.replacingOccurrences(of: "github.com/", with: "github.com\\@example.org/"), direct + "/", " " + direct, direct + "\n",
                     "//github.com/uaswitch/UaSwitch-mac/releases/download/v1.2.0/" + name]
    let passed = disguised.filter { dmg([fakeAsset(name, tag: "v1.2.0", url: $0)]) != nil }
    ok("DMG: замаскована адреса не приймається", passed.isEmpty, "\(passed)")
    let junk: [Any] = [1, "x", NSNull(), ["name": 5], file]
    ok("DMG: зайві записи в assets не заважають, а неправильні типи не дають посилання", UpdateCheck.dmg(junk, tag: "v1.2.0")?.absoluteString == direct
       && UpdateCheck.dmg("x", tag: "v1.2.0") == nil && UpdateCheck.dmg(file, tag: "v1.2.0") == nil && UpdateCheck.dmg(NSNull(), tag: "v1.2.0") == nil
       && UpdateCheck.dmg([["name": name, "browser_download_url": 5]], tag: "v1.2.0") == nil)
    // повністю вивантажений файл: без цих полів чи з іншими значеннями посилання немає
    func changed(_ key: String, _ value: Any?) -> [String: Any] { var a = file; a[key] = value; return a }
    let states: [Any?] = [nil, "open", "starter", "new", "Uploaded", "uploaded ", "", 1, true, NSNull()]
    let badStates = states.filter { dmg([changed("state", $0)]) != nil }
    ok("DMG: state лише «uploaded»", badStates.isEmpty, "\(badStates)")
    let sizes: [Any?] = [nil, 0, -1, "5", "", true, false, 1.5, 1e30, NSNull()]
    let badSizes = sizes.filter { dmg([changed("size", $0)]) != nil }
    ok("DMG: size лише ціле понад нуль", badSizes.isEmpty && dmg([changed("size", 1)]) == direct && dmg([changed("size", 5_000_000_000)]) == direct, "\(badSizes)")
    // формат тега перевіряє сама функція: файл і адреса під такий тег складені «правильно»
    func own(_ tag: String) -> URL? {
        let file = "UaSwitch-\(tag.hasPrefix("v") || tag.hasPrefix("V") ? String(tag.dropFirst()) : tag).dmg"
        return UpdateCheck.dmg([fakeAsset(file, tag: tag)], tag: tag)
    }
    let tags = ["", "v", "1", "nightly", "v1.2.0-beta", "v1.2.0+5", "v1.2.0/..", "../v1.2.0", "v1.2.0?x=1", "v1.2.0#x", " v1.2.0", "v1.2.0\n", "vv1.2.0"]
    let badTags = tags.filter { own($0) != nil }
    ok("DMG: тег не у форматі версії відхиляється", badTags.isEmpty && own("v1.2.0") != nil && own("V1.2") != nil && own("1.2.3.4") != nil, "\(badTags)")

    let plain = UpdateCheck.plainText("## Що нового\r\n- **Перше** `x`\r\n  * [друге](https://example.org)\r\n")
    ok("Markdown → текст", plain == "Що нового\n•  Перше x\n•  друге", plain)

    // справжній транспорт: лише локальна адреса, де ніхто не слухає
    // відповідь приходить із чужого потоку: спільний стан — лише під замком
    let lock = NSLock()
    var reply: (value: HTTPReply, onMain: Bool)?
    func received() -> (value: HTTPReply, onMain: Bool)? { lock.lock(); defer { lock.unlock() }; return reply }
    UpdateCheck.network(URLRequest(url: URL(string: "http://127.0.0.1:1/")!)) { r in
        let main = Thread.isMainThread
        lock.lock(); reply = (r, main); lock.unlock()
    }
    let deadline = Date().addingTimeInterval(15)
    while received() == nil && Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.02)) }
    let got = received()
    ok("транспорт: відповідь асинхронно, не на головному потоці, помилка без падіння", got?.value.error != nil && got?.onMain == false, "\(String(describing: got?.value.error?.code))")

    // стан: коли перевіряти й що показувати
    let suite = TestDefaults.suite("selftest-m96c-\(ProcessInfo.processInfo.processIdentifier)")
    let ud = UserDefaults(suiteName: suite)!
    ud.removePersistentDomain(forName: suite)
    defer { TestDefaults.remove(suite) }
    let store = SettingsStore(defaults: ud)
    var n = 0
    func fresh() -> Monitor { n += 1; return testMonitor(tmp.appendingPathComponent("m\(n)", isDirectory: true)) }
    let monitor = fresh()
    let controller = SettingsController(monitor: monitor, store: store, applyHotkeys: { _ in [] }, unregisterHotkeys: {})
    let net = FakeTransport()
    var day = "2026-01-01"
    let updates = Updates(controller: controller, current: current, transport: net.send, today: { day }, onMain: { $0() })
    var shown: [Release] = [], results: [UpdateOutcome] = [], changes = 0
    var announced: [Release] = []
    updates.showRelease = { shown.append($0) }; updates.showResult = { results.append($0) }; updates.onChange = { changes += 1 }
    updates.announceRelease = { announced.append($0) }

    ok("стандартно увімкнено й без запису", monitor.checkUpdates && ud.object(forKey: "CheckUpdates") == nil)
    controller.set(\.checkUpdates, false)
    updates.automaticTick()
    let kept = fresh(); store.load(into: kept)
    ok("вимкнена людиною лишається вимкненою: жодного запиту", !kept.checkUpdates && ud.object(forKey: "CheckUpdates") as? Bool == false && net.requests.isEmpty)
    controller.set(\.checkUpdates, true)
    updates.automaticTick()
    ok("увімкнено: один запит, дата записана одразу", net.requests.count == 1 && updates.checking && store.lastUpdateCheck == day)
    updates.automaticTick()
    ok("поки триває запит, другий не починається, інтерфейс не чекає", net.requests.count == 1 && updates.checking && shown.isEmpty && results.isEmpty)
    net.reply(HTTPReply(error: NSError(domain: NSURLErrorDomain, code: NSURLErrorNotConnectedToInternet)))
    updates.automaticTick()
    ok("невдала автоматична: без вікон, і того ж дня не повторюється", !updates.checking && net.requests.count == 1 && results.isEmpty && updates.available == nil)
    day = "2026-01-02"
    updates.automaticTick(); net.reply(fakeRelease("v1.0.0"))
    ok("наступного дня: нова версія — у меню й автоматичним вікном", net.requests.count == 2 && updates.available?.version == version("1.0.0") && announced.map(\.version) == [version("1.0.0")] && shown.isEmpty && results.isEmpty && changes > 0)
    updates.check(manual: true); net.reply(HTTPReply(status: 500))
    ok("невдала ручна: повідомлення, знайдена версія лишається", results == [.failed(.http(500))] && updates.available != nil)
    day = "2026-01-03"
    updates.check(manual: true); net.reply(HTTPReply(status: 500))
    updates.automaticTick()
    ok("невдала ручна не забирає денну автоматичну", net.requests.count == 5)
    net.reply(fakeRelease("v1.0.0"))
    updates.skip(updates.available!)
    ok("пропущена: прибрана й записана", updates.available == nil && store.skippedVersion == "1.0.0")
    day = "2026-01-04"
    updates.automaticTick(); net.reply(fakeRelease("v1.0.0"))
    ok("пропущена автоматично не нагадує", updates.available == nil && announced.count == 2)
    updates.check(manual: true); net.reply(fakeRelease("v1.0.0"))
    ok("ручна перевірка показує й пропущену", updates.available != nil && shown.map(\.version) == [version("1.0.0")])
    day = "2026-01-05"
    updates.automaticTick(); net.reply(fakeRelease("v1.1.0"))
    ok("новіша за пропущену нагадує", updates.available?.version == version("1.1.0") && shown.count == 1 && announced.map(\.version) == [version("1.0.0"), version("1.0.0"), version("1.1.0")])
    results = []
    updates.check(manual: true); net.reply(fakeRelease("v0.9.0"))
    ok("ручна без оновлень: повідомлення, нагадування прибрано", results == [.current] && updates.available == nil && store.lastUpdateCheck == day)
    day = "2026-01-06"; results = []; shown = []
    let before = net.requests.count
    updates.automaticTick(); updates.check(manual: true); updates.check(manual: true)
    net.reply(fakeRelease("v1.2.0"))
    ok("ручна під час автоматичної: той самий запит, результат показано один раз", net.requests.count == before + 1 && shown.map(\.version) == [version("1.2.0")] && results.isEmpty && announced.count == 3)
    controller.set(\.checkUpdates, false); day = "2026-01-07"
    updates.automaticTick()
    ok("вимкнули: запитів більше немає", net.requests.count == before + 1)

    // автоматичне вікно: справжні `UpdateUI` й кнопки, без жодної дії людини до появи
    do {
        store.reset(); store.skippedVersion = ""; store.lastUpdateCheck = ""
        let c = SettingsController(monitor: fresh(), store: store, applyHotkeys: { _ in [] }, unregisterHotkeys: {})
        let net = FakeTransport()
        var day = "2026-02-01", opened: [URL] = []
        let u = Updates(controller: c, current: current, transport: net.send, today: { day }, onMain: { $0() })
        let ui = UpdateUI(u); ui.open = { opened.append($0) }
        let box = ui.releaseWindow
        let tag = "v1.0.0", asset = fakeAsset("UaSwitch-1.0.0.dmg", tag: tag)
        func found() { u.automaticTick(); net.reply(fakeRelease(tag, assets: [asset])) }
        found()
        let first = box.window
        ok("автоматичне вікно: відкрилось саме, не стало ключовим", first?.isVisible == true && first?.isKeyWindow == false && box.release?.version == version("1.0.0"))
        day = "2026-02-02"; found()
        ok("автоматичне вікно: друге не створюється, поки відкрите", first != nil && box.window === first)
        box.buttons["later"]?.performClick(nil)
        u.automaticTick()
        ok("«Нагадати пізніше»: того ж дня не повертається, пункт меню лишається", box.window == nil && net.requests.count == 2 && u.available != nil)
        day = "2026-02-03"; found()
        ok("«Нагадати пізніше»: наступного дня показує знову", box.window?.isVisible == true)
        box.buttons["download"]?.performClick(nil)
        ok("«Завантажити DMG»: адреса файла в браузер, вікно закрите", opened.map(\.absoluteString) == ["\(Product.repository.absoluteString)/releases/download/v1.0.0/UaSwitch-1.0.0.dmg"] && box.window == nil, "\(opened)")
        day = "2026-02-04"; found()
        box.buttons["skip"]?.performClick(nil)
        day = "2026-02-05"; found()
        ok("«Пропустити цю версію»: більше не відкривається", box.window == nil && u.available == nil && store.skippedVersion == "1.0.0" && net.requests.count == 5)
        box.window?.close()
    }

    // журнал: фіксовані рядки, з відповіді — лише числа версії
    let secret = NSError(domain: NSURLErrorDomain, code: -1009, userInfo: [NSLocalizedDescriptionKey: "СЕКРЕТ /Users/хтось"])
    let lines = [LogEvent.updateChecked(latest: version("v1.0.0"), current: current).text, LogEvent.updateChecked(latest: nil, current: current).text,
                 LogEvent.updateNoReleases.text, LogEvent.updateFailed(.offline, secret).text, LogEvent.updateFailed(.http(500), nil).text]
    ok("рядки журналу", lines == ["Перевірка оновлень: є версія 1.0.0, у вас 0.9.0", "Перевірка оновлень: нових версій немає, у вас 0.9.0", "Перевірка оновлень: опублікованих релізів немає",
                                  "ПОМИЛКА: оновлення не перевірено — немає з'єднання (NSURLErrorDomain -1009)", "ПОМИЛКА: оновлення не перевірено — відповідь 500"], "\(lines)")

    // повідомлення ручної перевірки
    let failures: [UpdateFailure] = [.offline, .timeout, .rateLimited, .badResponse, .network, .http(500)]
    let texts = failures.map { UpdateText.message(.failed($0), current: current) }
    ok("невдача: зрозуміла причина й кнопка сторінки релізів", Set(texts.map(\.text)).count == failures.count && texts.allSatisfy { $0.title == "Не вдалося перевірити оновлення" && $0.buttons == ["Відкрити сторінку релізів", "Закрити"] })
    ok("оновлень немає / релізів немає", UpdateText.message(.current, current: current).text == "У вас остання версія — 0.9.0."
       && UpdateText.message(.noReleases, current: current).text.contains("ще немає"))

    // меню
    let target = Target(controller)
    let menu = buildMenu(target)
    let plainTitles = menu.items.map(\.title)
    target.showAvailable(version("1.0.0"), in: menu); target.showAvailable(version("1.1.0"), in: menu)
    let at = plainTitles.firstIndex(of: "Перевірити оновлення…") ?? -1
    var expected = plainTitles; if at >= 0 { expected.insert("Доступна версія 1.1.0…", at: at) }
    ok("меню: один пункт «Доступна версія» над «Перевірити оновлення…»", at >= 0 && menu.items.map(\.title) == expected, "\(menu.items.map(\.title))")
    target.showAvailable(nil, in: menu)
    ok("меню: пропонувати нічого — пункт зникає", menu.items.map(\.title) == plainTitles)

    // імпорт із Windows
    func parse(_ lines: String, _ m: Monitor) -> Transfer.Package? {
        try? Transfer.parse(Data(("@@@ settings.ini\r\n" + lines).utf8), currentKeys: m.toolKeys)
    }
    store.reset()
    let imported = fresh()
    imported.checkUpdates = false // щоб зміна від імпорту була видимою
    let target2 = SettingsController(monitor: imported, store: store, applyHotkeys: { _ in [] }, unregisterHotkeys: {})
    let package = parse("CheckUpdates=true\r\nSkippedVersion=9.9.9\r\nLastUpdateCheck=2030-01-01\r\n", imported)
    ok("імпорт із Windows: CheckUpdates видно в переліку змін", package.map { Transfer.preview($0, imported).settings } == ["Перевіряти оновлення автоматично: вимкнено → увімкнено"])
    store.skippedVersion = ""; store.lastUpdateCheck = ""
    if let package { target2.apply(package.values) }
    ok("імпорт із Windows: CheckUpdates=true застосовується й зберігається", imported.checkUpdates && ud.object(forKey: "CheckUpdates") as? Bool == true)
    ok("пропущена версія й дата Windows не переносяться на macOS, а повертаються в експорт", store.skippedVersion == "" && store.lastUpdateCheck == ""
       && store.windowsLines == ["SkippedVersion=9.9.9", "LastUpdateCheck=2030-01-01"], "\(store.windowsLines)")
    let exported = (try? Transfer.export(imported, windowsLines: store.windowsLines)) ?? ""
    ok("експорт: CheckUpdates один раз, власного стану macOS немає", exported.components(separatedBy: "CheckUpdates=").count == 2 && exported.contains("CheckUpdates=true") && !exported.contains("MacSkippedVersion") && !exported.contains("MacLastUpdateCheck"))
    store.reset()
    ud.set(["CheckUpdates=true", "Theme=dark"], forKey: "WindowsSettings")
    let old = fresh(); store.load(into: old)
    ok("рядок, запам'ятований ранішим імпортом, тепер діє", old.checkUpdates && store.windowsLines == ["Theme=dark"])
    store.reset(); let clean = fresh(); store.load(into: clean)
    ok("скидання: перевірка знову увімкнена", clean.checkUpdates)
}
