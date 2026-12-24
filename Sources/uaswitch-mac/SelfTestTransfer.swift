import Cocoa
import CryptoKit

/// Дочірній процес перевірки переривання: `UASWITCH_CRASH_IMPORT` = крок, домен, тека даних, файл (по рядку). Лише тимчасові дані.
func crashImportChild(_ spec: String, detector: Detector, layouts: Layouts) -> Never {
    let a = spec.components(separatedBy: "\n")
    guard a.count == 4, TestDefaults.isTestSuite(a[1]), let ud = CrashingDefaults(suiteName: a[1]) else { exit(2) }
    let stage = a[0]
    let m = Monitor(detector: detector, layouts: layouts, dataDir: URL(fileURLWithPath: a[2], isDirectory: true))
    let store = SettingsStore(defaults: ud), c = SettingsController(monitor: m, store: store, applyHotkeys: { _ in [] }, unregisterHotkeys: {})
    store.load(into: m)
    guard let package = try? Transfer.read(URL(fileURLWithPath: a[3]), currentKeys: m.toolKeys) else { exit(3) }
    var writes = 0
    if stage == "settings" { ud.writesLeft = 5 } // посеред запису налаштувань
    if stage == "committing" { c.addObserver { kill(getpid(), SIGKILL) } } // усе записано, журнал ще не прибрано
    do {
        try Transfer.apply(package, to: c) { text, url in
            if stage == "\(writes)" { kill(getpid(), SIGKILL) }
            let done = FileStamp.write(text, to: url)
            writes += 1
            if stage == "hold", writes == 1 { // імпорт завмер посередині, доки батьківський процес не дозволить
                FileManager.default.createFile(atPath: a[3] + ".ready", contents: nil)
                let limit = Date().addingTimeInterval(30)
                while !FileManager.default.fileExists(atPath: a[3] + ".go"), Date() < limit { usleep(20_000) }
            }
            if stage == "3", writes == 3 { kill(getpid(), SIGKILL) }
            return done
        }
    } catch { exit(4) }
    exit(0)
}

/// Убиває процес після заданої кількості записів перемикачів.
private final class CrashingDefaults: UserDefaults {
    var writesLeft = Int.max
    override func set(_ value: Bool, forKey defaultName: String) {
        super.set(value, forKey: defaultName)
        writesLeft -= 1
        if writesLeft == 0 { synchronize(); kill(getpid(), SIGKILL) }
    }
}

/// M7.7: імпорт і експорт на ізольованих теках і тестовому домені налаштувань.
func selfTestTransfer(detector: Detector, layouts: Layouts, tmp: URL, check: (String, Bool, String) -> Void) {
    func ok(_ name: String, _ v: Bool, _ detail: String = "") { check("M7.7: " + name, v, detail) }
    let suite = TestDefaults.suite("selftest-m77-\(ProcessInfo.processInfo.processIdentifier)")
    var number = 0
    func fresh() -> (Monitor, SettingsController, SettingsStore) {
        number += 1
        let ud = UserDefaults(suiteName: "\(suite).\(number)")!
        ud.removePersistentDomain(forName: "\(suite).\(number)")
        let m = Monitor(detector: detector, layouts: layouts, dataDir: tmp.appendingPathComponent("t\(number)", isDirectory: true))
        let store = SettingsStore(defaults: ud)
        return (m, SettingsController(monitor: m, store: store, applyHotkeys: { _ in [] }, unregisterHotkeys: {}), store)
    }
    defer {
        for i in 1...max(number, 1) {
            TestDefaults.remove("\(suite).\(i)")
        }
    }
    func read(_ url: URL) -> String { (try? String(contentsOf: url, encoding: .utf8)) ?? "<немає>" }
    func files(_ m: Monitor) -> [String] { Transfer.listURLs(m).map(read) }
    func state(_ m: Monitor) -> String {
        SettingsStore.items.map { "\(m[keyPath: $0.path])" }.joined() + SettingsStore.toolKeyNames.map { "\(m.toolKeys.key($0.0))" }.joined(separator: ",") + "|\(m.excluded.joined)|\(m.appLanguages.joined)"
    }
    /// Рядки експорту без заголовка з датою.
    func body(_ s: String) -> String { s.components(separatedBy: "\r\n").dropFirst().joined(separator: "\n") }
    func parse(_ s: String, _ m: Monitor) -> Transfer.Package? { try? Transfer.parse(Data(s.utf8), currentKeys: m.toolKeys) }
    func failure(_ data: Data) -> String? {
        do { _ = try Transfer.parse(data, currentKeys: TextToolKeys()); return nil } catch { return (error as? Transfer.Failure)?.text ?? "\(error)" }
    }
    func fill(_ m: Monitor, _ c: SettingsController) {
        m.exceptions.setAll(["ghbd", "шт"]); m.force.setAll(["gta", "пеф"])
        m.replacements.setAll([("спс", "Дякую!\nЗ повагою\t\\o/"), (".дата", "{дата}")])
        c.set(\.fixG, false); c.set(\.autoMode, false); c.setToolKey(.translit, 89); c.setExcluded("com.example.secret", true); c.setAppLanguage("com.apple.TextEdit", .ua)
    }

    // експорт
    let (a, ac, _) = fresh(); fill(a, ac)
    guard let text = try? Transfer.export(a, windowsLines: []) else { ok("експорт створено", false); return }
    let order = ["@@@ settings.ini", "@@@ exceptions.txt", "@@@ autoreplace.txt", "@@@ force.txt"].compactMap { text.range(of: $0)?.lowerBound }
    ok("формат Windows: BOM, CRLF, чотири секції по порядку", text.hasPrefix("\u{FEFF}# UaSwitch") && order.count == 4 && order == order.sorted() && !text.replacingOccurrences(of: "\r\n", with: "").contains("\n"))
    ok("ключі як у Settings.cs; macOS-програми — окремими ключами", ["\r\nFixG=false\r\n", "\r\nEnabled=true\r\n", "\r\nTranslitKey=89\r\n", "\r\nMacExcludedApps=", "\r\nMacAppLanguages=com.apple.TextEdit=UA\r\n"].allSatisfy(text.contains)
       && !text.contains("\r\nExcludedApps=") && !text.contains("\r\nAppLanguages="))

    // повторний імпорт власного експорту
    let (b, bc, _) = fresh()
    let pa = parse(text, b)!
    let initial = (state(b), b.replacements.all().map(\.key)) // порожній стан: лише готові скорочення
    ok("перегляд показує зміни й нічого не застосовує", !Transfer.preview(pa, b).isEmpty && b.exceptions.all.isEmpty && b.fixG && pa.warnings.isEmpty, "\(pa.warnings)")
    let copy = try? Transfer.apply(pa, to: bc)
    ok("імпорт у порожній стан відновлює все", copy != nil && state(b) == state(a) && b.exceptions.all == a.exceptions.all && b.force.all == a.force.all
       && b.replacements.all().map { "\($0.key)=\($0.text)" } == a.replacements.all().map { "\($0.key)=\($0.text)" })
    ok("повторний експорт ідентичний", (try? Transfer.export(b, windowsLines: [])).map(body) == body(text))
    ok("повторний імпорт того самого — змін немає, файли не переписуються", Transfer.preview(pa, b).isEmpty && Transfer.preview(pa, b).files.isEmpty)
    ok("резервна копія перед імпортом — попередній (порожній) стан, її можна імпортувати", copy.map { u in
        let p = parse(read(u), b); return p != nil && p!.values.flags["FixG"] == true && p!.lists["exceptions.txt"] == [] } == true)
    var restoreError = ""
    do { try Transfer.apply(parse(read(copy!), b)!, to: bc) } catch { restoreError = "\(error)" }
    ok("відновлення з копії повертає попередній стан", restoreError.isEmpty && b.exceptions.all.isEmpty && b.force.all.isEmpty && b.replacements.all().map(\.key) == initial.1 && state(b) == initial.0,
       "\(restoreError) \(b.replacements.all().map(\.key))")

    // секції, яких у файлі немає, не чіпаються
    let (c, cc, _) = fresh(); fill(c, cc)
    let before = (state(c), files(c))
    _ = try? Transfer.apply(parse("@@@ force.txt\nновеслово\n", c)!, to: cc)
    ok("відсутні секції й ключі лишають наявне", state(c) == before.0 && c.force.all == ["новеслово"] && files(c)[0] == before.1[0] && files(c)[1] == before.1[1])

    // пошкоджені файли
    ok("порожній, сторонній, бінарний, не UTF-8, повтор секції, завеликий — відхиляються з поясненням",
       [Data(), Data("просто текст\n".utf8), Data([0x50, 0x4B, 3, 4, 0, 0]), Data([0xC0, 0xC1, 0xFF]), Data("@@@ force.txt\na\n@@@ force.txt\nb\n".utf8), Data(count: Transfer.maxBytes + 1)]
        .allSatisfy { failure($0) != nil })
    let (d, dc, _) = fresh(); fill(d, dc)
    let bad = parse("@@@ settings.ini\nFixG=так\nTranslitKey=7000\nмотлох\nEarlySwitch=false\nTranslitKey=83\n@@@ autoreplace.txt\nбез табуляції\n@@@ junk.txt\nx\n", d)!
    ok("некоректні значення й збіг клавіш пропускаються з попередженнями", bad.values.flags == ["EarlySwitch": false] && bad.values.keys.isEmpty && bad.warnings.count == 4, "\(bad.warnings)")

    // збій запису
    let (e, ec, _) = fresh(); fill(e, ec)
    let (src, srcc, _) = fresh(); src.exceptions.setAll(["інше"]); src.force.setAll(["друге"]); src.replacements.setAll([("x", "y")]); srcc.set(\.earlySwitch, false)
    let incoming = parse(try! Transfer.export(src, windowsLines: []), e)!
    let kept = (state(e), files(e))
    var writes = 0, message = ""
    do { _ = try Transfer.apply(incoming, to: ec) { text, url in writes += 1; return writes < 3 && FileStamp.write(text, to: url) } } catch { message = (error as? Transfer.Failure)?.text ?? "" }
    ok("збій на третьому списку: перші два повернуто, налаштування не чіпались", writes == 3 && message.contains("Усе повернуто") && state(e) == kept.0 && files(e) == kept.1, "\(writes) \(message)")
    try? Data([0xFF, 0xFE, 0x00]).write(to: e.force.url)
    var refused = false
    do { _ = try Transfer.apply(incoming, to: ec) } catch { refused = true }
    ok("нечитаний наявний список: імпорт відмовляється, нічого не змінено", refused && state(e) == kept.0 && read(e.exceptions.url) == kept.1[0])
    var exportRefused = false
    do { _ = try Transfer.export(e, windowsLines: []) } catch { exportRefused = true }
    ok("нечитаний список: експорт відмовляється", exportRefused)
    let (g, _, _) = fresh(); try? FileManager.default.createDirectory(at: g.exceptions.url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try? "слово\n@@@ хитрість\n".write(to: g.exceptions.url, atomically: true, encoding: .utf8)
    ok("рядок-маркер у списку: експорт відмовляється, а не губить слова", (try? Transfer.export(g, windowsLines: [])) == nil)

    // файл із Windows
    let windows = "\u{FEFF}# UaSwitch — експорт\r\n@@@ settings.ini\r\nEnabled=true\r\nPauseKey=19\r\nDoubleShift=false\r\nTheme=dark\r\n# Мова для програм:\r\nAppLanguages=Telegram=UA\r\nExcludedApps=mstsc,KeePass\r\n@@@ exceptions.txt\r\n# коментар\r\nшт\r\n@@@ autoreplace.txt\r\n@@@ force.txt\r\n"
    let (w, wc, ws) = fresh(); wc.setExcluded("com.example.mine", true)
    let wp = parse(windows, w)!
    let excluded = w.excluded.joined
    _ = try? Transfer.apply(wp, to: wc)
    ok("Windows-файл: спільні налаштування застосовано, програми macOS не чіпано", wp.warnings.isEmpty && !w.doubleShift && w.excluded.joined == excluded && w.exceptions.all == ["шт"], "\(wp.warnings)")
    let back = (try? Transfer.export(w, windowsLines: ws.windowsLines)) ?? ""
    ok("рядки лише для Windows повертаються в експорт", ["\r\nPauseKey=19\r\n", "\r\nTheme=dark\r\n", "\r\nAppLanguages=Telegram=UA\r\n", "\r\nExcludedApps=mstsc,KeePass\r\n"].allSatisfy(back.contains))

    // аварійне переривання: окремий процес виконує імпорт і вбиває себе SIGKILL на заданому кроці
    let (seed, seedc, _) = fresh(); seed.exceptions.setAll(["інше"]); seed.force.setAll(["друге"]); seed.replacements.setAll([("x", "y")])
    seedc.set(\.earlySwitch, false); seedc.set(\.fixCaps, false); seedc.setToolKey(.amount, 72); seedc.setAppLanguage("com.apple.Safari", .en); seedc.setIconStyle("flags")
    let file = tmp.appendingPathComponent("crash.uaswitch")
    _ = FileStamp.write(try! Transfer.export(seed, windowsLines: ["Theme=dark"]), to: file)
    for stage in ["0", "1", "2", "3", "settings", "committing", "done"] {
        let name = "\(suite).crash-\(stage)", dir = tmp.appendingPathComponent("crash-\(stage)", isDirectory: true)
        let ud = UserDefaults(suiteName: name)!; ud.removePersistentDomain(forName: name)
        defer {
            TestDefaults.remove(name)
        }
        let m = Monitor(detector: detector, layouts: layouts, dataDir: dir), store = SettingsStore(defaults: ud)
        fill(m, SettingsController(monitor: m, store: store, applyHotkeys: { _ in [] }, unregisterHotkeys: {}))
        try? "# мій коментар\r\nghbd\r\nшт\r\n".write(to: m.exceptions.url, atomically: true, encoding: .utf8)
        try? FileManager.default.removeItem(at: m.force.url) // списку не було — після відновлення його знов не має бути
        func bytes() -> [Data?] { Transfer.listURLs(m).map { try? Data(contentsOf: $0) } }
        func stored() -> NSDictionary { store.snapshot() as NSDictionary }
        let before = (bytes(), stored())
        let child = Process()
        child.executableURL = Bundle.main.executableURL
        child.arguments = ["--selftest"]
        child.environment = ProcessInfo.processInfo.environment.merging(["UASWITCH_CRASH_IMPORT": [stage, name, dir.path, file.path].joined(separator: "\n")]) { _, new in new }
        child.standardOutput = FileHandle.nullDevice; child.standardError = FileHandle.nullDevice
        do { try child.run() } catch { ok("переривання \(stage): процес запущено", false, "\(error)"); continue }
        child.waitUntilExit()
        let journal = dir.appendingPathComponent(Transfer.journalName)
        let changed = bytes() != before.0 || stored() != before.1
        let result = Transfer.recover(dir: dir, store: SettingsStore(defaults: ud))
        if stage == "done" { // контроль: без переривання імпорт лишається, журналу немає
            ok("імпорт без переривання: журналу немає, відновлювати нічого", child.terminationReason == .exit && child.terminationStatus == 0 && result == nil && changed)
            continue
        }
        let killed = child.terminationReason == .uncaughtSignal && child.terminationStatus == SIGKILL
        var restored = false; if case .restored = result { restored = true }
        ok("переривання на кроці «\(stage)»: стан був частковий, відновлено байт у байт разом із налаштуваннями",
           killed && restored && (stage == "0" || changed) && bytes() == before.0 && stored() == before.1 && !FileManager.default.fileExists(atPath: journal.path),
           "killed=\(killed) \(String(describing: result)) changed=\(changed) files=\(bytes() == before.0) settings=\(stored() == before.1)")
        ok("повторне відновлення після «\(stage)» нічого не робить", Transfer.recover(dir: dir, store: SettingsStore(defaults: ud)) == nil && bytes() == before.0)
    }
    // аудит M7: два процеси одночасно — другий імпорт не починається, журнал першого не перезаписується
    for end in ["finish", "kill"] {
        let name = "\(suite).hold-\(end)", dir = tmp.appendingPathComponent("hold-\(end)", isDirectory: true)
        let ud = UserDefaults(suiteName: name)!; ud.removePersistentDomain(forName: name)
        defer {
            TestDefaults.remove(name)
        }
        let m = Monitor(detector: detector, layouts: layouts, dataDir: dir), store = SettingsStore(defaults: ud)
        let c = SettingsController(monitor: m, store: store, applyHotkeys: { _ in [] }, unregisterHotkeys: {})
        fill(m, c)
        func bytes() -> [Data?] { Transfer.listURLs(m).map { try? Data(contentsOf: $0) } }
        func stored() -> NSDictionary { store.snapshot() as NSDictionary }
        let before = (bytes(), stored())
        let ready = URL(fileURLWithPath: file.path + ".ready"), go = URL(fileURLWithPath: file.path + ".go")
        for u in [ready, go] { try? FileManager.default.removeItem(at: u) }
        let child = Process()
        child.executableURL = Bundle.main.executableURL
        child.arguments = ["--selftest"]
        child.environment = ProcessInfo.processInfo.environment.merging(["UASWITCH_CRASH_IMPORT": ["hold", name, dir.path, file.path].joined(separator: "\n")]) { _, new in new }
        child.standardOutput = FileHandle.nullDevice; child.standardError = FileHandle.nullDevice
        do { try child.run() } catch { ok("два процеси (\(end)): процес запущено", false, "\(error)"); continue }
        let limit = Date().addingTimeInterval(30)
        while !FileManager.default.fileExists(atPath: ready.path), child.isRunning, Date() < limit { usleep(20_000) }
        let journal = dir.appendingPathComponent(Transfer.journalName)
        let held = try? Data(contentsOf: journal), during = bytes()
        let other = parse("@@@ force.txt\nчужий\n", m)!
        var message = ""
        do { _ = try Transfer.apply(other, to: c) } catch { message = (error as? Transfer.Failure)?.text ?? "\(error)" }
        ok("два процеси (\(end)): другий імпорт відхилено, журнал і списки першого не змінені",
           held != nil && message.contains("уже виконується") && (try? Data(contentsOf: journal)) == held && bytes() == during,
           "held=\(held != nil) «\(message)»")
        ok("два процеси (\(end)): відновлення чекає, поки перший живий", Transfer.recover(dir: dir, store: SettingsStore(defaults: ud)) == nil && (try? Data(contentsOf: journal)) == held)
        if end == "finish" {
            FileManager.default.createFile(atPath: go.path, contents: nil)
            child.waitUntilExit()
            ok("два процеси: перший завершив свій імпорт повністю", child.terminationReason == .exit && child.terminationStatus == 0 && read(m.force.url) == read(seed.force.url) && !FileManager.default.fileExists(atPath: journal.path), "\(child.terminationStatus) «\(read(m.force.url))»")
            ok("два процеси: після нього другий імпорт проходить", (try? Transfer.apply(other, to: c)) != nil && m.force.all == ["чужий"])
        } else {
            kill(child.processIdentifier, SIGKILL); child.waitUntilExit()
            var restored = false; if case .restored = Transfer.recover(dir: dir, store: SettingsStore(defaults: ud)) { restored = true }
            ok("два процеси: перший убитий — блокування знято, його стан відновлено байт у байт", restored && bytes() == before.0 && stored() == before.1, "restored=\(restored)")
        }
    }

    // аудит M7: журнал перевіряється повністю ще до першої зміни
    let (k, _, ks) = fresh(); k.exceptions.setAll(["лишити"]); k.force.setAll(["теж"])
    let kdir = k.exceptions.url.deletingLastPathComponent(), kjournal = kdir.appendingPathComponent(Transfer.journalName)
    let sound: [String: Any] = ["files": ["exceptions.txt": Data("з журналу\n".utf8)], "absent": ["force.txt"], "settings": ["FixG": false], "backup": "backup-x.uaswitch"]
    func put(_ record: [String: Any]) { try? PropertyListSerialization.data(fromPropertyList: record, format: .binary, options: 0).write(to: kjournal) }
    let damages: [(String, String, Any?)] = [
        ("немає absent", "absent", nil), ("absent — не масив", "absent", "force.txt"), ("в absent чужий файл", "absent", ["../force.txt"]),
        ("немає files", "files", nil), ("у files не дані", "files", ["exceptions.txt": "текст"]), ("у files чужий файл", "files", ["junk.txt": Data()]),
        ("файл і в files, і в absent", "absent", ["exceptions.txt"]), ("немає settings", "settings", nil), ("backup — не рядок", "backup", 5),
    ]
    let untouched = files(k)
    for (label, key, value) in damages {
        var record = sound; record[key] = value
        put(record)
        var refused = false; if case .failed = Transfer.recover(dir: kdir, store: ks) { refused = true }
        ok("пошкоджена структура журналу (\(label)): нічого не змінено, журнал відкладено",
           refused && files(k) == untouched && ks.snapshot().isEmpty && !FileManager.default.fileExists(atPath: kjournal.path), "refused=\(refused) \(files(k) == untouched)")
    }
    // контроль: цілий журнал відновлює; два відновлення поспіль не перезаписують відкладене
    let aside0 = kdir.appendingPathComponent("backups")
    put(sound)
    var sane = false; if case .restored = Transfer.recover(dir: kdir, store: ks) { sane = true }
    ok("цілий журнал відновлюється", sane && read(k.exceptions.url) == "з журналу\n" && !FileManager.default.fileExists(atPath: k.force.url.path))
    k.exceptions.setAll(["пізніше"]); put(sound); _ = Transfer.recover(dir: kdir, store: ks)
    let kept2 = ((try? FileManager.default.contentsOfDirectory(atPath: aside0.path)) ?? []).filter { $0.hasPrefix("interrupted-") && $0.hasSuffix("exceptions.txt") }
    ok("два відновлення поспіль: обидва перервані стани збережено", kept2.count == 2 && Set(kept2.map { read(aside0.appendingPathComponent($0)) }).count == 2, "\(kept2)")

    // аудит M7: той самий список програм в іншому порядку — не зміна
    let (o, _, _) = fresh(); o.excluded = ExcludedApps(["com.example.a", "com.example.b"])
    let reordered = Transfer.preview(parse("@@@ settings.ini\nMacExcludedApps=com.example.b,com.example.a\n", o)!, o)
    ok("інший порядок програм-винятків не дає порожнього блоку й попередження", reordered.isEmpty && reordered.listWarnings.isEmpty, "\(reordered.lists)")

    // журнал, який тримає живий процес, не чіпається; пошкоджений — повідомляється
    let (j, _, js) = fresh(); j.exceptions.setAll(["лишити"])
    let jdir = j.exceptions.url.deletingLastPathComponent(), journal = jdir.appendingPathComponent(Transfer.journalName)
    try? Data("не plist".utf8).write(to: journal)
    var held = try? Transfer.ImportLock(jdir)
    ok("імпорт іншого процесу триває — відновлення чекає", held != nil && Transfer.recover(dir: jdir, store: js) == nil)
    held = nil
    var reported = false; if case .failed = Transfer.recover(dir: jdir, store: js) { reported = true }
    let aside = (try? FileManager.default.contentsOfDirectory(atPath: jdir.appendingPathComponent("backups").path))?.filter { $0.hasPrefix("broken-") } ?? []
    ok("пошкоджений журнал: повідомлення, дані не чіпаються, журнал відкладено в backups", reported && j.exceptions.all == ["лишити"] && !FileManager.default.fileExists(atPath: journal.path) && aside.count == 1, "\(aside)")
    try? Data("не plist".utf8).write(to: journal)
    let jc = SettingsController(monitor: j, store: js, applyHotkeys: { _ in [] }, unregisterHotkeys: {})
    var firstRefused = false
    do { _ = try Transfer.apply(parse("@@@ force.txt\nперше\n", j)!, to: jc) } catch { firstRefused = true }
    let second = (try? Transfer.apply(parse("@@@ force.txt\nдруге\n", j)!, to: jc)) != nil
    ok("пошкоджений журнал не блокує імпорт назавжди: перша спроба повідомляє, друга проходить", firstRefused && second && j.force.all == ["друге"])

    // попередження в перегляді
    let (v, vc, _) = fresh(); fill(v, vc)
    let replace = Transfer.preview(parse("@@@ exceptions.txt\nнове\n@@@ force.txt\n", v)!, v)
    ok("перегляд попереджає про заміну й повне очищення", replace.listWarnings.count == 2 && replace.listWarnings[0].contains("замінять поточні, а не доповнять") && replace.listWarnings[1] == "Буде повністю очищено: Примусове виправлення (записів: 2).", "\(replace.listWarnings)")
    ok("без змін у списках попереджень немає", Transfer.preview(parse("@@@ settings.ini\nFixCaps=false\n", v)!, v).listWarnings.isEmpty)

    // M8.1: вигляд значка в меню-барі
    func m81(_ name: String, _ v: Bool, _ detail: String = "") { check("M8.1: " + name, v, detail) }
    func styleLines(_ m: Monitor, _ s: SettingsStore) -> [String] { ((try? Transfer.export(m, windowsLines: s.windowsLines)) ?? "").components(separatedBy: "\r\n").filter { $0.hasPrefix("IconStyle=") } }
    let (s, sc, ss) = fresh()
    m81("стандартний вигляд — однотонний, як «text» у Windows", s.iconStyle == "text" && styleLines(s, ss) == ["IconStyle=text"])
    sc.setIconStyle("flags"); sc.setIconStyle("сміття")
    let again = Monitor(detector: detector, layouts: layouts, dataDir: s.exceptions.url.deletingLastPathComponent()); ss.load(into: again)
    m81("вибір зберігається після перезапуску, невідоме значення ігнорується", s.iconStyle == "flags" && again.iconStyle == "flags" && styleLines(s, ss) == ["IconStyle=flags"])
    sc.reset()
    m81("скидання повертає однотонний", s.iconStyle == "text")
    // рядок, який імпорт M7.7 запам'ятав «лише для Windows»
    let (old, oc, os) = fresh(); os.windowsLines = []
    let olddefaults = UserDefaults(suiteName: "\(suite).\(number)")!
    olddefaults.set(["Theme=dark", "IconStyle=flags"], forKey: "WindowsSettings"); os.load(into: old)
    m81("старий імпортований рядок IconStyle діє, в експорті він один", old.iconStyle == "flags" && styleLines(old, os) == ["IconStyle=flags"] && os.windowsLines == ["Theme=dark"])
    oc.setIconStyle("text"); os.load(into: old)
    m81("новий вибір не перекривається старим рядком", old.iconStyle == "text" && styleLines(old, os) == ["IconStyle=text"])
    let (w81, wc81, ws81) = fresh()
    let mono = parse("@@@ settings.ini\nIconStyle=mono\n", w81)!
    m81("«mono» з Windows виглядає як однотонний: у перегляді змін немає", mono.warnings.isEmpty && mono.values.iconStyle == "mono" && Transfer.preview(mono, w81).isEmpty)
    wc81.apply(mono.values)
    m81("«mono» зберігається й повертається в експорт без змін", w81.iconStyle == "mono" && styleLines(w81, ws81) == ["IconStyle=mono"])
    let toFlags = parse("@@@ settings.ini\nIconStyle=flags\n", w81)!
    m81("перегляд називає зміну вигляду", Transfer.preview(toFlags, w81).settings == ["Значок у меню-барі: Однотонний UA / EN → Кольорові прапори"], "\(Transfer.preview(toFlags, w81).settings)")
    m81("невідомий вигляд у файлі — попередження, значення не застосовується", parse("@@@ settings.ini\nIconStyle=zzz\n", w81).map { $0.values.iconStyle == nil && $0.warnings.count == 1 } == true)

    // значок: стани меню-бару
    let button = NSButton(title: "", target: nil, action: nil)
    func shown(_ style: String, _ base: String, paused: Bool = false, excluded: Bool = false, auto: Bool = false) -> String {
        StatusIcon.show(on: button, style: style, base: base, paused: paused, excluded: excluded, autoPaused: auto)
        return (button.image?.accessibilityDescription.map { "прапор \($0) " } ?? "") + button.title
    }
    m81("однотонний: мова, виняток, автопауза, пауза", [shown("text", "UA"), shown("mono", "EN"), shown("text", "UA", excluded: true), shown("text", "EN", auto: true), shown("text", "UA", paused: true)] == ["UA", "EN", "UA×", "EN⏸", "⏸"])
    let flagStates = [shown("flags", "UA"), shown("flags", "EN"), shown("flags", "UA", excluded: true), shown("flags", "EN", auto: true), shown("flags", "UA", paused: true), shown("flags", "··")]
    m81("прапори: ті самі позначки; пауза без мови; інша мова — текстом", flagStates == ["прапор UA ", "прапор EN ", "прапор UA ×", "прапор EN ⏸", "⏸", "··"], "\(flagStates)")
    func pixels(_ base: String) -> ((Int, Int) -> [Int]) {
        let w = Int(StatusIcon.flagSize.width) * 10, h = Int(StatusIcon.flagSize.height) * 10
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!.retagging(with: .sRGB)!
        NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        StatusIcon.flag(base)!.draw(in: NSRect(x: 0, y: 0, width: w, height: h))
        NSGraphicsContext.restoreGraphicsState()
        return { x, y in var p = [Int](repeating: 0, count: 4); rep.getPixel(&p, atX: x, y: y); return p[3] == 0 ? [] : Array(p.prefix(3)) }
    }
    func near(_ a: [Int], _ b: [Int]) -> Bool { a.count == b.count && zip(a, b).allSatisfy { abs($0 - $1) <= 3 } }
    let ua = pixels("UA"), uk = pixels("EN")
    m81("прапори одного розміру 2:3, без порожніх полів", StatusIcon.flagSize == NSSize(width: 18, height: 12) && ["UA", "EN"].allSatisfy { StatusIcon.flag($0)!.size == StatusIcon.flagSize } && [ua, uk].allSatisfy { p in [(1, 1), (178, 1), (1, 118), (178, 118)].allSatisfy { !p($0.0, $0.1).isEmpty } })
    m81("український прапор: синій зверху, жовтий знизу", near(ua(90, 20), [0, 87, 183]) && near(ua(90, 100), [255, 215, 0]) && near(ua(1, 1), [0, 87, 183]) && near(ua(178, 118), [255, 215, 0]), "\(ua(90, 20)) \(ua(90, 100))")
    m81("британський прапор: червоний хрест, біла облямівка, синє поле, зміщені діагоналі",
        near(uk(90, 60), [200, 16, 46]) && near(uk(5, 60), [200, 16, 46]) && near(uk(74, 10), [255, 255, 255]) && near(uk(60, 4), [1, 33, 105]) && near(uk(1, 60), [200, 16, 46])
        && near(uk(30, 24), [200, 16, 46]) && near(uk(30, 16), [255, 255, 255]), "\(uk(30, 24)) \(uk(30, 16)) \(uk(60, 4))")
    // вертикальна й горизонтальна смуги однакової товщини: прапор не стиснутий по одній осі
    let armX = (0..<180).filter { near(uk($0, 30), [200, 16, 46]) && (60..<120).contains($0) }.count, armY = (0..<120).filter { near(uk(45, $0), [200, 16, 46]) && (40..<80).contains($0) }.count
    m81("британський прапор: смуги хреста однакової товщини по обох осях", armX == armY && armX == 24, "\(armX) \(armY)")
    m81("прапорів інших мов немає", StatusIcon.flag("··") == nil && StatusIcon.flag("RU") == nil)

    // M8.2: сигнал виправлення — одна подія, ті самі випадки, що `Converter.Corrected` у Windows
    func m82(_ name: String, _ v: Bool, _ detail: String = "") { check("M8.2: " + name, v, detail) }
    if let en = layouts.en {
        func spin(_ t: Double) { let end = Date().addingTimeInterval(t); while Date() < end { RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.005)) } }
        func key(_ code: CGKeyCode) -> CGEvent { let e = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: true)!; e.flags = []; return e }
        let word: [UInt16] = [5, 4, 11, 2, 1, 45] // «ghbdsn» → «привіт»
        var events = 0, typed = 0
        func watched() -> Monitor {
            let (m, _, _) = fresh()
            m.hidIdle = { 1.0 }; m.frontBundleID = { "com.example.allowed" }; m.excluded = ExcludedApps(["com.example.excluded"])
            m.currentSource = { en }; m.selectSource = { _ in }; m.earlySwitch = false
            events = 0; typed = 0; m.dryRun = { _, _ in typed += 1 }; m.onCorrected = { _ in events += 1 }
            return m
        }
        func auto(_ m: Monitor) { m.primeWord(codes: word, layout: en); m.handle(.keyDown, key(49)); spin(0.05) }
        var m = watched(); auto(m)
        m82("автовиправлення — одна подія", typed == 1 && events == 1, "\(typed)/\(events)")
        auto(m); auto(m)
        m82("повторні виправлення рахуються кожне", events == 3, "\(events)")
        m = watched(); auto(m); m.handle(.keyDown, key(51)); spin(0.05)
        m82("скасування Backspace — без події", typed == 2 && events == 1, "\(typed)/\(events)")
        m = watched(); auto(m); m.manualConvert()
        m82("повернення автовиправлення вручну — без події", typed == 2 && events == 1, "\(typed)/\(events)")
        m.manualConvert()
        m82("наступне ручне перемикання того самого слова — знову подія", typed == 3 && events == 2, "\(typed)/\(events)")
        m = watched(); m.primeWord(codes: word, layout: en); m.manualConvert(); m.manualConvert()
        m82("ручне виправлення й повтор — по одній події", events == 2, "\(events)")
        m = watched(); m.primeWord(codes: word, layout: en); let cycled = m.cycleWordCase()
        m82("регістр по колу для щойно набраного слова — подія", cycled && events == 1, "\(events)")
        m = watched(); m.paused = true; auto(m); m.manualConvert()
        m82("пауза: ні виправлення, ні події", typed == 0 && events == 0, "\(typed)/\(events)")
        m = watched(); m.frontBundleID = { "com.example.excluded" }; auto(m); m.primeWord(codes: word, layout: en); m.manualConvert()
        m82("програма-виняток: ні виправлення, ні події", typed == 0 && events == 0, "\(typed)/\(events)")
    } else { m82("англійська розкладка доступна", false) }

    // перемикачі, сигнал і сумісність
    let (f, fc, fs) = fresh()
    var sounds = 0, lit: [Bool] = []
    let feedback = Feedback(monitor: f); feedback.play = { sounds += 1 }; feedback.redraw = { [unowned feedback] in lit.append(feedback.flashing) }
    func wait(_ t: Double) { let end = Date().addingTimeInterval(t); while Date() < end { RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01)) } }
    func signal() -> (Int, [Bool]) { sounds = 0; lit = []; feedback.corrected(); wait(0.6); return (sounds, lit) }
    m82("стандартно: звук вимкнений, позначка ввімкнена", !f.sound && f.flash && signal() == (0, [true, false]))
    fc.set(\.sound, true)
    m82("увімкнені обидва: один звук і позначка на 450 мс", signal() == (1, [true, false]))
    sounds = 0; lit = []; feedback.corrected(); wait(0.3); feedback.corrected(); wait(0.3)
    let stillLit = lit; wait(0.4)
    m82("повторне виправлення продовжує позначку на повні 450 мс", stillLit == [true, true] && lit == [true, true, false] && sounds == 2, "\(stillLit) \(lit)")
    fc.set(\.sound, false)
    m82("без звуку блимає", signal() == (0, [true, false]))
    fc.set(\.sound, true); fc.set(\.flash, false)
    m82("без блимання звучить", signal() == (1, []))
    fc.set(\.sound, false)
    m82("обидва вимкнені — тиша", signal() == (0, []))
    let wav = Feedback.soundURL.flatMap { try? Data(contentsOf: $0) } ?? Data()
    let digest = SHA256.hash(data: wav).map { String(format: "%02x", $0) }.joined()
    m82("клацання — байт у байт те, що генерує Feedback.cs", wav.count == 1586 && digest == "8b3b1d0ef985df5d5ec03aad86a2780c41cc8047bf3c16885b33f65e7c2b6fcb", "\(wav.count) \(digest)")
    m82("NSSound: 35 мс, гучність не змінена", abs((Feedback.sample?.duration ?? 0) - 0.035) < 0.001 && Feedback.sample?.volume == 1, "\(Feedback.sample?.duration ?? -1) \(Feedback.sample?.volume ?? -1)")
    let icon = NSButton(title: "", target: nil, action: nil)
    func dot() -> NSImageView? { icon.subviews.first { $0.identifier == StatusIcon.signalID && !$0.isHidden } as? NSImageView }
    func content() -> [String] { [icon.title, icon.image?.accessibilityDescription ?? "", "\(icon.intrinsicContentSize.width)"] }
    for style in [StatusIcon.text, StatusIcon.flags] {
        func show(_ flash: Bool, paused: Bool = false) { StatusIcon.show(on: icon, style: style, base: "UA", paused: paused, excluded: false, autoPaused: false, flash: flash) }
        show(false); let plain = content()
        show(true); let lit = dot()?.contentTintColor == .systemGreen && content() == plain
        show(true); let single = icon.subviews.filter { $0.identifier == StatusIcon.signalID }.count == 1
        show(false)
        m82("позначка «\(style)»: системна зелена, значок і ширина ті самі", lit && single && dot() == nil && content() == plain, "\(plain) \(content())")
        show(true, paused: true)
        m82("позначка «\(style)»: на паузі її немає", dot() == nil && icon.title == "⏸")
    }
    func signalLines(_ m: Monitor, _ s: SettingsStore) -> [String] { ((try? Transfer.export(m, windowsLines: s.windowsLines)) ?? "").components(separatedBy: "\r\n").filter { $0.hasPrefix("Sound=") || $0.hasPrefix("Flash=") } }
    let relaunch = Monitor(detector: detector, layouts: layouts, dataDir: f.exceptions.url.deletingLastPathComponent()); fs.load(into: relaunch)
    m82("вибір переживає перезапуск і йде в експорт ключами Windows", !relaunch.sound && !relaunch.flash && signalLines(f, fs) == ["Sound=false", "Flash=false"], "\(signalLines(f, fs))")
    let (o82, _, os82) = fresh()
    UserDefaults(suiteName: "\(suite).\(number)")!.set(["Sound=false", "Theme=dark", "Flash=true"], forKey: "WindowsSettings"); os82.load(into: o82)
    m82("запам'ятовані імпортом M7.7 рядки діють і не дублюються", !o82.sound && o82.flash && os82.windowsLines == ["Theme=dark"] && signalLines(o82, os82) == ["Sound=false", "Flash=true"], "\(signalLines(o82, os82))")
    let (w82, wc82, _) = fresh()
    wc82.set(\.sound, true)
    let off = parse("@@@ settings.ini\nSound=false\nFlash=false\n", w82)!
    let names = Transfer.preview(off, w82).settings; wc82.apply(off.values)
    m82("імпорт із Windows застосовує й називає обидва перемикачі", names.count == 2 && names.allSatisfy { $0.contains("увімкнено → вимкнено") } && !w82.sound && !w82.flash, "\(names)")
    let (imp, ic, ims) = fresh()
    ic.apply(parse("@@@ settings.ini\nSound=true\nFlash=false\n", imp)!.values)
    let impAgain = Monitor(detector: detector, layouts: layouts, dataDir: imp.exceptions.url.deletingLastPathComponent()); ims.load(into: impAgain)
    m82("явно імпортовані значення, відмінні від стандартних, зберігаються", impAgain.sound && !impAgain.flash && signalLines(imp, ims) == ["Sound=true", "Flash=false"], "\(signalLines(imp, ims))")
    let silent = parse("@@@ settings.ini\nAutoMode=true\n", imp)!; ic.apply(silent.values)
    m82("файл без Sound і Flash їх не змінює", imp.sound && !imp.flash)
    ic.reset()
    m82("скидання: звук вимкнений, позначка ввімкнена", !imp.sound && imp.flash)

    // відтворення: головний потік не чекає, черга не накопичується
    let realSound = Feedback.sound
    let lock = NSLock(); var played = 0
    Feedback.sound = { Thread.sleep(forTimeInterval: 0.2); lock.lock(); played += 1; lock.unlock() }
    wait(0.1)
    let started = Date(); for _ in 0..<50 { Feedback.click() }
    let blocked = Date().timeIntervalSince(started); wait(0.6)
    m82("50 сигналів поспіль: головний потік не чекає, відтворення одне", blocked < 0.05 && played == 1, "\(Int(blocked * 1000)) мс, \(played)")
    Feedback.click(); wait(0.4)
    m82("після завершення наступний сигнал знову звучить", played == 2, "\(played)")
    Feedback.sound = realSound
    let volume = Feedback.sample?.volume ?? 0; Feedback.sample?.volume = 0 // без звуку в тесті
    var worst = 0.0
    for _ in 0..<5 { let t = Date(); Feedback.click(); worst = max(worst, Date().timeIntervalSince(t)); wait(0.1) }
    wait(0.5); Feedback.sample?.volume = volume
    m82("справжній NSSound не тримає головний потік", worst < 0.01, "\(worst * 1000) мс")

    // скидання
    let (r, rc, rs) = fresh(); fill(r, rc); rs.windowsLines = ["Theme=dark"]
    let lists = files(r)
    rc.reset()
    ok("скидання: стандартні налаштування, списки слів і автозаміна на місці", r.fixG && r.autoMode && r.appLanguages.isEmpty && r.excluded.joined == ExcludedApps().joined && r.toolKeys.key(.translit) == TextToolKeys().key(.translit)
       && files(r) == lists && rs.windowsLines.isEmpty)

    // обмін зі справжнім кодом Windows (tools/transfer-parity/run.sh)
    if let dir = ProcessInfo.processInfo.environment["UASWITCH_TRANSFER_PARITY"].map({ URL(fileURLWithPath: $0, isDirectory: true) }) {
        let (p, pc, ps) = fresh()
        do {
            let package = try Transfer.read(dir.appendingPathComponent("win.uaswitch"), currentKeys: p.toolKeys)
            try Transfer.apply(package, to: pc)
            ok("Windows-паритет: файл Windows прочитано без попереджень і застосовано", package.warnings.isEmpty && !p.autoMode && !p.fixG && p.fixUaInRu && p.toolKeys.key(.translit) == 89
               && p.iconStyle == "flags" && !p.sound && !p.flash && p.exceptions.all == ["ghbd", "комп'ютер", "шт"] && p.force.all == ["gta", "пеф"] && p.replacements.count == 2, "\(package.warnings)")
            ok("Windows-паритет: експорт macOS записано", FileStamp.write(try Transfer.export(p, windowsLines: ps.windowsLines), to: dir.appendingPathComponent("mac.uaswitch")))
        } catch { ok("Windows-паритет", false, "\(error)") }
    }
}
