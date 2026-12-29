import Cocoa

/// Підставний системний об'єкт входу: справжні реєстрації тести не чіпають.
final class FakeLoginItem: LoginItem {
    var state: AutostartState = .off
    var registered = 0, unregistered = 0
    /// Що станеться під час реєстрації: новий стан і, можливо, помилка.
    var onRegister: (state: AutostartState, fails: Bool) = (.on, false)
    var unregisterFails = false
    let error = NSError(domain: "SMAppServiceErrorDomain", code: 1, userInfo: [NSLocalizedDescriptionKey: "СЕКРЕТ /Users/хтось"])
    func register() throws { registered += 1; state = onRegister.state; if onRegister.fails { throw error } }
    func unregister() throws { unregistered += 1; if unregisterFails { throw error }; state = .off }
}

/// M9.6, блок D: автозапуск. LaunchAgent — лише в тимчасовій теці, об'єкт входу — підставний.
func selfTestAutostart(tmp: URL, check: (String, Bool, String) -> Void) {
    func ok(_ name: String, _ value: Bool, _ detail: String = "") { check("M9.6 D: " + name, value, detail) }
    let fm = FileManager.default
    let real = LaunchAgent().url, realBefore = try? Data(contentsOf: real)
    let app = URL(fileURLWithPath: "/Applications/UaSwitch.app")
    let moved = URL(fileURLWithPath: "/Users/x/Tools/UaSwitch.app")
    var present: Set<String> = [app.path]
    var n = 0
    func agent() -> LaunchAgent { n += 1; return LaunchAgent(folder: tmp.appendingPathComponent("a\(n)/LaunchAgents", isDirectory: true)) }
    func auto(_ a: LaunchAgent, _ service: LoginItem? = nil, app url: URL = app) -> Autostart {
        Autostart(app: { url }, service: service, agent: a, exists: { present.contains($0) })
    }
    func files(_ a: LaunchAgent) -> [String] { (try? fm.contentsOfDirectory(atPath: a.url.deletingLastPathComponent().path)) ?? [] }

    // де дозволено реєструвати
    for (name, path) in [("бінарник збірки", "/Users/x/UaSwitch-mac/.build/release"), ("образ диска", "/Volumes/UaSwitch/UaSwitch.app"),
                         ("App Translocation", "/private/var/folders/ab/T/AppTranslocation/1/d/UaSwitch.app"), ("тимчасова тека", "/private/tmp/UaSwitch.app")] {
        let a = agent(), item = FakeLoginItem(), url = URL(fileURLWithPath: path)
        let done13 = auto(a, item, app: url).set(true), done12 = auto(a, app: url).set(true)
        var refused = false
        if case .unavailable = auto(a, item, app: url).state { refused = true }
        ok("\(name): нічого не реєструється", refused && !done13 && !done12 && item.registered == 0 && !a.exists)
    }
    if Bundle.main.bundleURL.pathExtension != "app" {
        var refused = false
        if case .unavailable = Autostart.system().state { refused = true }
        ok("тестовий бінарник: автозапуск недоступний", refused)
    } else { print("SKIP тестовий бінарник: автозапуск недоступний — перевірка лише поза .app") }

    // macOS 12: LaunchAgent
    do {
        let a = agent(), s = auto(a)
        ok("macOS 12: на чистому встановленні вимкнено", s.state == .off && !a.exists)
        s.refresh()
        ok("macOS 12: запуск програми сам нічого не вмикає", !a.exists)
        let first = s.set(true), second = s.set(true)
        let plist = (try? Data(contentsOf: a.url)).flatMap { try? PropertyListSerialization.propertyList(from: $0, format: nil) as? [String: Any] }
        ok("macOS 12: увімкнення — один файл, відкриває застосунок під час входу", first && second && s.state == .on && files(a) == [LaunchAgent.label + ".plist"]
           && plist?["ProgramArguments"] as? [String] == ["/usr/bin/open", app.path] && plist?["RunAtLoad"] as? Bool == true && plist?["KeepAlive"] == nil, "\(files(a)) \(plist ?? [:])")
        let off = s.set(false), again = s.set(false)
        ok("macOS 12: вимкнення прибирає файл, повторне — без помилки", off && again && s.state == .off && !a.exists)

        s.set(true)
        present = [moved.path] // застосунок перемістили
        ok("переміщення: запис, що веде в нікуди, показується вимкненим", s.state == .off && a.target == app.path)
        auto(a, app: moved).refresh()
        ok("переміщення: наступний запуск спрямовує запис на нове місце", a.target == moved.path && auto(a, app: moved).state == .on && files(a).count == 1, a.target ?? "—")
        present = [moved.path, app.path]
        auto(a, app: app).refresh()
        ok("копія в «Програмах» забирає запис собі (оновлення)", a.target == app.path)
        auto(a, app: moved).refresh()
        ok("інша копія не забирає робочий запис", a.target == app.path)
        present = []
        auto(a, app: URL(fileURLWithPath: "/Volumes/UaSwitch/UaSwitch.app")).refresh()
        ok("запуск із образу диска запис не переписує", a.target == app.path)
        ok("видалення застосунку: запис нічого не запускає й показується вимкненим", s.state == .off && a.exists)
        present = [app.path]
        ok("повторне встановлення на те саме місце: знову увімкнено", s.state == .on)
    }
    do {
        let a = agent()
        try? fm.createDirectory(at: a.url, withIntermediateDirectories: true)
        try? "x".write(to: a.url.appendingPathComponent("x"), atomically: true, encoding: .utf8)
        let blocked = tmp.appendingPathComponent("blocked")
        try? "файл".write(to: blocked, atomically: true, encoding: .utf8)
        let b = LaunchAgent(folder: blocked)
        ok("macOS 12: помилка запису — відмова без збою, стан «вимкнено»", !auto(a).set(true) && !auto(b).set(true) && auto(b).state == .off)
    }

    // macOS 13+: системний об'єкт входу
    do {
        let a = agent(), item = FakeLoginItem(), s = auto(a, item)
        s.refresh()
        ok("macOS 13+: вимкнено за замовчуванням, запуск не реєструє", s.state == .off && item.registered == 0)
        let first = s.set(true), second = s.set(true)
        ok("увімкнення — одна реєстрація, LaunchAgent не створюється", first && second && s.state == .on && item.registered == 1 && !a.exists, "\(item.registered)")
        item.state = .off
        ok("вимкнули в системних параметрах — видно одразу", s.state == .off)
        s.refresh()
        ok("і запуск не вмикає назад", item.registered == 1)
        item.state = .on
        let off = s.set(false), again = s.set(false)
        ok("вимкнення — одне скасування", off && again && s.state == .off && item.unregistered == 1, "\(item.unregistered)")

        item.onRegister = (.requiresApproval, true)
        let pending = s.set(true)
        ok("потрібне погодження — не помилка, стан про це каже", pending && s.state == .requiresApproval)
        let registered = item.registered
        s.set(true)
        ok("очікування погодження не реєструє вдруге", item.registered == registered)
        ok("вимкнення знімає й непогоджену реєстрацію", s.set(false) && s.state == .off)
        item.onRegister = (.off, true)
        ok("відмова системи: увімкнення не вдалося, стан «вимкнено»", !s.set(true) && s.state == .off)
        item.state = .on; item.unregisterFails = true
        ok("помилка вимкнення: стан лишається справжнім", !s.set(false) && s.state == .on)
    }
    do { // macOS оновили з 12, де лишився LaunchAgent
        let a = agent(), item = FakeLoginItem()
        auto(a).set(true)
        let s = auto(a, item)
        ok("старий LaunchAgent вважається увімкненим автозапуском", s.state == .on)
        s.refresh()
        ok("переносу в системний об'єкт — без дубля", item.registered == 1 && !a.exists && s.state == .on)
        auto(a).set(true); item.state = .off; item.onRegister = (.off, true)
        s.refresh()
        ok("перенос не вдався — старий запис лишається", a.exists && s.state == .on)
        ok("вимкнення прибирає й старий файл", s.set(false) && !a.exists && s.state == .off)
    }

    // пошкоджений, нечитаний, чужий чи вимкнений файл нічого не вмикає й не переноситься
    do {
        func plist(_ extra: [String: Any], _ drop: String? = nil) -> Data {
            var p: [String: Any] = ["Label": LaunchAgent.label, "ProgramArguments": ["/usr/bin/open", app.path], "RunAtLoad": true]
            extra.forEach { p[$0.key] = $0.value }
            if let drop { p[drop] = nil }
            return (try? PropertyListSerialization.data(fromPropertyList: p, format: .xml, options: 0)) ?? Data()
        }
        let bad: [(String, Data, Int)] = [
            ("пошкоджений", Data("<plist><dict><key>Label".utf8), 0o644), ("порожній", Data(), 0o644), ("нечитаний", plist([:]), 0o000),
            ("чужа мітка", plist(["Label": "com.example.other"]), 0o644), ("чужа команда", plist(["ProgramArguments": ["/bin/sh", app.path]]), 0o644),
            ("не застосунок", plist(["ProgramArguments": ["/usr/bin/open", "/etc/hosts"]]), 0o644), ("без RunAtLoad", plist([:], "RunAtLoad"), 0o644),
            ("вимкнений", plist(["Disabled": true]), 0o644)]
        present = [app.path, "/etc/hosts"]
        for (name, data, mode) in bad {
            let a = agent(), item = FakeLoginItem()
            try? fm.createDirectory(at: a.url.deletingLastPathComponent(), withIntermediateDirectories: true)
            fm.createFile(atPath: a.url.path, contents: data, attributes: [.posixPermissions: mode])
            auto(a, item).refresh(); auto(a, app: moved).refresh()
            let off = auto(a, item).state == .off && auto(a).state == .off
            try? fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: a.url.path)
            ok("файл «\(name)»: не вмикає, не переноситься й не переписується", off && item.registered == 0 && (try? Data(contentsOf: a.url)) == data,
               "\(item.registered)")
        }
        present = [app.path]
        let a = agent(), item = FakeLoginItem(), foreign = plist(["Label": "com.example.other"])
        try? fm.createDirectory(at: a.url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? foreign.write(to: a.url)
        auto(a, item).set(true); auto(a, item).set(false)
        ok("файл із чужою міткою не видаляється", (try? Data(contentsOf: a.url)) == foreign && item.state == .off)
    }

    // старий LaunchAgent, вимкнений людиною в системних параметрах, після оновлення macOS нічого не вмикає
    do {
        let a = agent(), item = FakeLoginItem()
        try? a.install(app: app.path)
        var s = auto(a, item); s.legacyDisabled = { $0 == a.url }
        s.refresh()
        ok("вимкнений у фоновому режимі LaunchAgent не переноситься й показується вимкненим", item.registered == 0 && s.state == .off && a.exists)
        let on = s.set(true)
        ok("увімкнення перемикачем реєструє й прибирає старий файл", on && s.state == .on && item.registered == 1 && !a.exists)
    }

    // журнал
    do {
        let saved = appLog
        defer { appLog = saved }
        let log = FileLog(dir: tmp.appendingPathComponent("log", isDirectory: true))
        appLog = log
        let item = FakeLoginItem(), s = auto(agent(), item)
        s.set(true); s.set(false)
        item.onRegister = (.off, true); s.set(true)
        item.onRegister = (.requiresApproval, false); s.set(true)
        log.flush(timeout: 5)
        let text = (try? String(contentsOf: log.url, encoding: .utf8)) ?? ""
        let lines = text.split(separator: "\n").map { String($0.dropFirst(25)) }
        ok("увімкнення, вимкнення, відмова й очікування погодження — у журналі без подробиць", lines == [LogEvent.autostart(true).text, LogEvent.autostart(false).text,
           "ПОМИЛКА: автозапуск не увімкнено (SMAppServiceErrorDomain 1)", LogEvent.autostartRequiresApproval.text] && !text.contains("СЕКРЕТ") && !text.contains("/Users"), "\(lines)")

        func added(_ run: () -> Void) -> [String] {
            log.flush(timeout: 5)
            let before = ((try? String(contentsOf: log.url, encoding: .utf8)) ?? "").split(separator: "\n").count
            run()
            log.flush(timeout: 5)
            return ((try? String(contentsOf: log.url, encoding: .utf8)) ?? "").split(separator: "\n").dropFirst(before).map { String($0.dropFirst(25)) }
        }
        func legacy() -> LaunchAgent { let a = agent(); try? a.install(app: app.path); return a }
        var got = added { auto(legacy(), FakeLoginItem()).refresh() }
        ok("перенесення з macOS 12 записується як перенесення", got == [LogEvent.autostartMigrated.text], "\(got)")
        let waiting = FakeLoginItem(); waiting.onRegister = (.requiresApproval, true)
        got = added { auto(legacy(), waiting).refresh() }
        ok("перенесення з очікуванням погодження — обидва рядки", got == [LogEvent.autostartMigrated.text, LogEvent.autostartRequiresApproval.text], "\(got)")
        let refused = FakeLoginItem(); refused.onRegister = (.off, true)
        got = added { auto(legacy(), refused).refresh() }
        ok("невдале перенесення — помилка", got == ["ПОМИЛКА: автозапуск не увімкнено (SMAppServiceErrorDomain 1)"], "\(got)")
        got = added { auto(legacy(), app: moved).refresh() }
        present = [moved.path]
        let repaired = added { auto(legacy(), app: moved).refresh() }
        present = [app.path]
        ok("виправлення шляху записується, відсутність змін — ні", got.isEmpty && repaired == [LogEvent.autostartRepaired.text], "\(got) \(repaired)")
    }

    ok("справжній LaunchAgent не створювався й не змінювався", (try? Data(contentsOf: real)) == realBefore && !SettingsStore.items.contains { $0.key.lowercased().contains("autostart") })
}
