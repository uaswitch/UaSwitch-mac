import Cocoa

/// M8.4: статистика. Усі файли — у тимчасовій теці `tmp`.
func selfTestStats(detector: Detector, layouts: Layouts, tmp: URL, check: (String, Bool, String) -> Void) {
    func ok(_ name: String, _ v: Bool, _ detail: String = "") { check("M8.4: " + name, v, detail) }
    let fm = FileManager.default
    var number = 0
    func dir() -> URL {
        number += 1
        let d = tmp.appendingPathComponent("s\(number)", isDirectory: true)
        try! fm.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }
    func read(_ d: URL) -> String? { try? String(contentsOf: d.appendingPathComponent(Stats.fileName), encoding: .utf8) }
    func put(_ d: URL, _ text: String) { try! Data(text.utf8).write(to: d.appendingPathComponent(Stats.fileName)) }
    var calendar = Calendar(identifier: .gregorian); calendar.timeZone = TimeZone(identifier: "Europe/Kyiv")!
    func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 12, _ min: Int = 0, _ s: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min, second: s))!
    }
    var now = date(2026, 3, 28, 23, 59, 59) // наступної ночі — перехід на літній час
    func open(_ d: URL) -> Stats { let s = Stats(dir: d); s.calendar = calendar; s.clock = { now }; return s }

    // немає файлу й порожній файл
    var d = dir(), s = open(d)
    ok("файлу немає: порожньо й нічого не створено", s.total == 0 && s.firstDay == nil && s.daysUsed == 0 && !s.unreadable && read(d) == nil)
    ok("14 днів без даних: усі нулі, сьогодні останній", s.recent().count == 14 && s.recent().allSatisfy { $0.count == 0 } && s.recent().last?.day == "2026-03-28" && s.recent().first?.day == "2026-03-15", "\(s.recent().first?.day ?? "") \(s.recent().last?.day ?? "")")
    put(d, ""); s = open(d)
    ok("порожній файл — порожня статистика", s.total == 0 && !s.unreadable)

    // запис, формат Windows, перехід через північ, перезапуск
    s.record(); s.record(); now = now.addingTimeInterval(1); s.record(); s.flush()
    ok("формат Windows «рррр-мм-дд число», CRLF", read(d) == "2026-03-28 2\r\n2026-03-29 1\r\n", read(d).map { $0.debugDescription } ?? "nil")
    ok("перехід через північ: два дні", s.total == 3 && s.daysUsed == 2 && s.firstDay == "2026-03-28" && s.recent().suffix(2).map(\.count) == [2, 1])
    let again = open(d)
    ok("перезапуск: ті самі числа", again.total == 3 && again.daysUsed == 2 && again.firstDay == "2026-03-28")
    again.record(); again.flush()
    ok("після перезапуску лічильник продовжується", read(d) == "2026-03-28 2\r\n2026-03-29 2\r\n")
    now = date(2026, 4, 11, 0, 30)
    ok("через 13 днів старіший день ще в графіку, ще старіший — ні, усього не змінюється", again.recent().first?.day == "2026-03-29" && again.recent().first?.count == 2 && again.recent().map(\.count).reduce(0, +) == 2 && again.total == 4, "\(again.recent().first?.day ?? "")")

    // файл із Windows і пошкоджений
    d = dir(); put(d, "\u{FEFF}2026-01-05 7\r\nсміття\r\n2026-01-06 abc\r\n\r\n2026-01-02  3 \r\n2026-01-07 -4\r\n2026-01-08 99999999999\r\n")
    s = open(d)
    ok("читаються лише правильні рядки (BOM, CRLF, зайві пробіли)", s.total == 10 && s.daysUsed == 2 && s.firstDay == "2026-01-02" && !s.unreadable, "\(s.total) \(s.daysUsed)")
    s.record(); s.flush()
    ok("незрозумілі рядки при записі не губляться", ["сміття", "2026-01-06 abc", "2026-01-07 -4", "2026-01-08 99999999999", "2026-04-11 1", "2026-01-05 7"].allSatisfy { read(d)!.contains($0 + "\r\n") }, read(d)!.debugDescription)
    ok("повторне читання дає те саме", open(d).total == 11)

    d = dir(); let bytes = Data([0xFF, 0xFE, 0x00, 0xD8, 0x31])
    try! bytes.write(to: d.appendingPathComponent(Stats.fileName))
    s = open(d); s.record(); s.flush()
    ok("нечитаний файл: позначений, не рахується й не перезаписується", s.unreadable && s.total == 0 && (try? Data(contentsOf: d.appendingPathComponent(Stats.fileName))) == bytes)
    d = dir(); s = open(d); s.record(); s.flush()
    try! bytes.write(to: d.appendingPathComponent(Stats.fileName)); s.record(); s.flush()
    ok("файл зіпсований уже після запуску — теж не перезаписується", (try? Data(contentsOf: d.appendingPathComponent(Stats.fileName))) == bytes)

    // стеля денного лічильника
    d = dir(); put(d, "2026-04-11 \(Int32.max)\r\n"); s = open(d); s.record(); s.record(); s.flush()
    ok("денний лічильник не виходить за Int32.max і читається знову", s.total == Int(Int32.max) && read(d) == "2026-04-11 \(Int32.max)\r\n" && open(d).total == Int(Int32.max), "\(s.total) \(read(d) ?? "nil")")

    // збої вже після запуску: дані лишаються в пам'яті, про збій відомо
    func settle() { let end = Date().addingTimeInterval(0.1); while Date() < end { RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.005)) } }
    var told = [0, 0]
    let observers = (0..<2).map { i in NotificationCenter.default.addObserver(forName: Stats.changed, object: nil, queue: nil) { _ in told[i] += 1 } }
    d = dir(); s = open(d); s.record(); s.flush(); settle()
    try! bytes.write(to: d.appendingPathComponent(Stats.fileName))
    told = [0, 0]; s.record(); s.flush(); settle()
    ok("файл зіпсували після запуску: про це відомо, файл цілий, рахунок триває", s.problem == .unreadable && !s.unreadable && s.total == 2 && (try? Data(contentsOf: d.appendingPathComponent(Stats.fileName))) == bytes, "\(String(describing: s.problem)) \(s.total)")
    ok("обидва підписники отримують і виправлення, і збій", told[0] >= 2 && told[0] == told[1], "\(told)")
    try! fm.removeItem(at: d.appendingPathComponent(Stats.fileName)); s.record(); s.flush(); settle()
    ok("зіпсований файл прибрали: записано все, попередження знято", s.problem == nil && read(d) == "2026-04-11 3\r\n", "\(String(describing: s.problem)) \(read(d) ?? "nil")")
    observers.forEach { NotificationCenter.default.removeObserver($0) }
    var fails = true
    s.write = { text, url in fails ? false : FileStamp.write(text, to: url) }
    s.record(); settle()
    ok("запис не вдався: про це відомо, старий файл цілий, число в пам'яті", s.problem == .writeFailed && s.total == 4 && read(d) == "2026-04-11 3\r\n", "\(String(describing: s.problem)) \(read(d) ?? "nil")")
    fails = false; s.flush(); settle()
    ok("вихід повторює невдалий запис: нічого не загублено", s.problem == nil && read(d) == "2026-04-11 4\r\n", read(d) ?? "nil")

    // ліцензія й «Про UaSwitch» називають тих самих правовласників
    // LICENSE: у `.app` — з Resources, інакше вгору від програми до кореня репозиторію
    var places = [Bundle.main.resourceURL].compactMap { $0 }, parent = Bundle.main.executableURL?.resolvingSymlinksInPath()
    while let p = parent, p.path != "/" { parent = p.deletingLastPathComponent(); places.append(parent!) }
    let license = places.lazy.compactMap { try? String(contentsOf: $0.appendingPathComponent("LICENSE"), encoding: .utf8) }.first ?? ""
    let holders = license.split(separator: "\n").filter { $0.hasPrefix("Copyright (c) 2026 ") }.map { String($0.dropFirst("Copyright (c) 2026 ".count)) }
    ok("правовласники в LICENSE і «Про UaSwitch» збігаються", holders == ["Ruslan Pichkar", "uaswitch"] && Product.license.hasSuffix("© 2026 " + holders.joined(separator: ", ")) && Product.original.name == holders.first, "\(holders)")

    // запис не тримає головний потік
    d = dir(); s = open(d)
    s.write = { text, url in Thread.sleep(forTimeInterval: 0.05); return FileStamp.write(text, to: url) }
    let t0 = Date(); for _ in 0..<10 { s.record() }
    let spent = Date().timeIntervalSince(t0)
    s.flush()
    ok("повільний диск не тримає головний потік; записано останній стан", spent < 0.05 && read(d) == "2026-04-11 10\r\n", "\(Int(spent * 1000)) мс \(read(d) ?? "nil")")

    // подія виправлення → статистика (те саме підключення, що в main.swift)
    let suite = TestDefaults.suite("selftest-m84-\(ProcessInfo.processInfo.processIdentifier)")
    let ud = UserDefaults(suiteName: suite)!
    ud.removePersistentDomain(forName: suite)
    defer { TestDefaults.remove(suite) }
    d = dir()
    let m = Monitor(detector: detector, layouts: layouts, dataDir: d)
    let c = SettingsController(monitor: m, store: SettingsStore(defaults: ud), applyHotkeys: { _ in [] }, unregisterHotkeys: {})
    ok("статистика лежить поруч зі списками (тимчасова тека)", c.stats.url == d.appendingPathComponent("stats.txt"))
    if let en = layouts.en {
        func spin(_ t: Double) { let end = Date().addingTimeInterval(t); while Date() < end { RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.005)) } }
        func key(_ code: CGKeyCode) -> CGEvent { let e = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: true)!; e.flags = []; return e }
        let word: [UInt16] = [5, 4, 11, 2, 1, 45] // «ghbdsn» → «привіт»
        m.hidIdle = { 1.0 }; m.frontBundleID = { "com.example.allowed" }; m.excluded = ExcludedApps(["com.example.excluded"])
        m.currentSource = { en }; m.selectSource = { _ in }; m.earlySwitch = false; m.dryRun = { _, _ in }
        m.sound = false; m.flash = false // не залежить від перемикачів сигналу
        m.onCorrected = { _ in c.stats.record() }
        func auto() { m.primeWord(codes: word, layout: en); m.handle(.keyDown, key(49)); spin(0.05) }
        auto(); auto()
        ok("кожне автовиправлення — один запис", c.stats.total == 2, "\(c.stats.total)")
        auto(); m.handle(.keyDown, key(51)); spin(0.05)
        ok("скасування Backspace нічого не додає й не віднімає", c.stats.total == 3, "\(c.stats.total)")
        m.paused = true; auto(); m.manualConvert(); m.paused = false
        m.frontBundleID = { "com.example.excluded" }; auto()
        ok("пауза й програма-виняток не рахуються", c.stats.total == 3, "\(c.stats.total)")
    } else { ok("англійська розкладка доступна", false) }
    c.stats.flush()

    // поза експортом і скиданням, без тексту
    let saved = read(d) ?? ""
    ok("у файлі лише дати й числа", !saved.isEmpty && saved.range(of: "^([0-9]{4}-[0-9]{2}-[0-9]{2} [0-9]+\r\n)+$", options: .regularExpression) != nil, saved.debugDescription)
    let export = (try? Transfer.export(m, windowsLines: [])) ?? ""
    ok("не входить в експорт", !export.isEmpty && !export.contains("stats") && !export.contains(String(saved.prefix(10))))
    c.reset()
    ok("скидання не стирає", read(d) == saved && c.stats.total == 3)

    ok("дата на сторінці — як у Windows", StatsPaneViewController.date("2026-12-05") == "05.12.2026")
}
