import Cocoa

/// M9.6, блок E1: файловий журнал. Лише тимчасова тека; справжній `uaswitch.log` і загальний буфер обміну не чіпаються.
func selfTestLog(tmp: URL, check: (String, Bool, String) -> Void) {
    func ok(_ name: String, _ value: Bool, _ detail: String = "") { check("M9.6 E1: " + name, value, detail) }
    let fm = FileManager.default
    func dir(_ name: String) -> URL { tmp.appendingPathComponent(name, isDirectory: true) }
    func read(_ url: URL) -> String { (try? String(contentsOf: url, encoding: .utf8)) ?? "" }
    func lines(_ url: URL) -> [String] { read(url).split(separator: "\n").map(String.init) }
    func size(_ url: URL) -> Int { ((try? fm.attributesOfItem(atPath: url.path))?[.size] as? Int) ?? -1 }
    func makeDir(_ url: URL) { try? fm.createDirectory(at: url, withIntermediateDirectories: true) }
    let stamped = "^[0-9]{4}-[0-9]{2}-[0-9]{2} [0-9]{2}:[0-9]{2}:[0-9]{2}\\.[0-9]{3}  "
    func whole(_ line: String, _ tail: String) -> Bool { line.range(of: stamped + tail + "$", options: .regularExpression) != nil }

    ok("у тестах журнал застосунку вимкнений", appLog == nil)

    // створення й дописування
    do {
        let d = dir("new").appendingPathComponent("UaSwitch", isDirectory: true)
        let a = FileLog(dir: d)
        a.add(.quit)
        ok("тека й файл створюються з першим рядком", a.flush(timeout: 5) && lines(a.url).count == 1 && whole(lines(a.url).first ?? "", "Вихід"), read(a.url))
        let mode = (try? fm.attributesOfItem(atPath: a.url.path))?[.posixPermissions] as? Int
        ok("файл доступний лише власнику", mode == 0o600, "\(mode ?? -1)")
        let b = FileLog(dir: d)
        b.add(.secondInstance); b.flush(timeout: 5)
        ok("наступний запуск дописує, а не перезаписує", lines(a.url).count == 2 && a.url.lastPathComponent == "uaswitch.log", read(a.url))
    }

    // ротація
    do {
        let d = dir("rotate"); makeDir(d)
        let log = FileLog(dir: d)
        ok("межа — 512 КіБ", FileLog.limit == 512 * 1024)
        for (n, fill) in ["a", "b"].enumerated() {
            let old = String(repeating: fill, count: FileLog.limit - 10)
            try? old.write(to: log.url, atomically: false, encoding: .utf8)
            log.add(.quit); log.flush(timeout: 5)
            ok("ротація \(n + 1): попередній файл замінено, поточний почато наново", read(log.previous) == old && lines(log.url).count == 1,
               "\(size(log.previous)) / \(size(log.url))")
        }
        for _ in 0..<20_000 { log.add(.dictionaries(ua: 1, en: 2, milliseconds: 3)) }
        let flushed = log.flush(timeout: 60)
        let files = ((try? fm.contentsOfDirectory(atPath: d.path)) ?? []).sorted()
        ok("після багатьох записів — два файли, обидва в межах", flushed && files == ["uaswitch.log", "uaswitch.log.1"] && size(log.url) <= FileLog.limit && size(log.previous) <= FileLog.limit,
           "\(files) \(size(log.url)) \(size(log.previous))")
    }

    // паралельний запис, зокрема через ротацію
    for (name, prefill) in [("parallel", 0), ("parallel-rotate", FileLog.limit - 20_000)] {
        let d = dir(name); makeDir(d)
        let log = FileLog(dir: d)
        if prefill > 0 { try? (String(repeating: "x", count: prefill - 1) + "\n").write(to: log.url, atomically: false, encoding: .utf8) }
        DispatchQueue.concurrentPerform(iterations: 8) { t in
            for i in 0..<250 { log.add(.dictionaries(ua: t, en: i, milliseconds: 0)) }
        }
        log.flush(timeout: 30)
        let all = (lines(log.previous) + lines(log.url)).filter { !$0.hasPrefix("x") }
        let unique = Set(all.map { String($0.dropFirst(25)) })
        ok("паралельний запис\(prefill > 0 ? " із ротацією" : ""): 2000 цілих рядків без втрат",
           all.count == 2000 && unique.count == 2000 && all.allSatisfy { whole($0, "Словники: UA [0-7], EN [0-9]+, 0 мс") } && (prefill > 0) == fm.fileExists(atPath: log.previous.path),
           "\(all.count) / \(unique.count)")
    }

    // запис поза головним потоком
    do {
        let log = FileLog(dir: dir("thread"))
        let gate = DispatchSemaphore(value: 0)
        var onMain = true
        log.willWrite = { onMain = Thread.isMainThread; gate.wait() }
        let t0 = Date()
        log.add(.quit)
        let waited = Date().timeIntervalSince(t0)
        ok("завислий запис не тримає головний потік, а вихід чекає обмежено", waited < 0.1 && !log.flush(timeout: 0.1), "\(waited)")
        gate.signal()
        ok("запис іде поза головним потоком і завершується", log.flush(timeout: 5) && !onMain && lines(log.url).count == 1)
    }

    // помилки: рядок губиться, програма працює далі
    do {
        makeDir(tmp)
        let notDir = tmp.appendingPathComponent("not-a-dir")
        try? "чужий файл".write(to: notDir, atomically: true, encoding: .utf8)
        let a = FileLog(dir: notDir)
        a.add(.quit)
        ok("замість теки — файл: без збою, файл не змінено", a.flush(timeout: 5) && read(notDir) == "чужий файл")

        let b = FileLog(dir: dir("is-dir")); makeDir(b.url)
        b.add(.quit)
        ok("замість файлу — тека: без збою", b.flush(timeout: 5) && ((try? fm.contentsOfDirectory(atPath: b.url.path)) ?? ["?"]).isEmpty)

        let c = FileLog(dir: dir("locked"))
        c.add(.quit); c.flush(timeout: 5)
        let flagged = chflags(c.url.path, UInt32(UF_IMMUTABLE)) == 0
        c.add(.quit); c.flush(timeout: 5)
        let locked = lines(c.url).count
        _ = chflags(c.url.path, 0)
        c.add(.quit); c.flush(timeout: 5)
        ok("файл заблоковано для запису: рядок губиться, далі журнал працює", flagged && locked == 1 && lines(c.url).count == 2, "\(locked) → \(lines(c.url).count)")

        let e = FileLog(dir: dir("link")); makeDir(dir("link"))
        let target = tmp.appendingPathComponent("target.txt")
        try? "чужий вміст".write(to: target, atomically: true, encoding: .utf8)
        try? fm.createSymbolicLink(at: e.url, withDestinationURL: target)
        e.add(.quit)
        ok("символічне посилання: чужий файл не змінюється", e.flush(timeout: 5) && read(target) == "чужий вміст")

        let f = FileLog(dir: dir("fifo")); makeDir(dir("fifo"))
        let made = mkfifo(f.url.path, 0o600) == 0
        f.add(.quit)
        ok("замість файлу — канал: черга не блокується", made && f.flush(timeout: 2))

        let g = FileLog(dir: dir("stuck")); makeDir(g.previous.appendingPathComponent("inside", isDirectory: true))
        try? String(repeating: "a", count: FileLog.limit - 10).write(to: g.url, atomically: false, encoding: .utf8)
        g.add(.quit); g.flush(timeout: 5)
        ok("ротація неможлива: файл обрізається, межа тримається", lines(g.url).count == 1 && size(g.url) < 100, "\(size(g.url))")
    }

    // права 0600 і для файлів, які вже були
    do {
        func mode(_ url: URL) -> Int { ((try? fm.attributesOfItem(atPath: url.path))?[.posixPermissions] as? Int) ?? -1 }
        func put(_ text: String, _ url: URL, _ permissions: Int) {
            try? text.write(to: url, atomically: false, encoding: .utf8)
            try? fm.setAttributes([.posixPermissions: permissions], ofItemAtPath: url.path)
        }
        for permissions in [0o644, 0o444] {
            let d = dir("mode-\(permissions)"); makeDir(d)
            let log = FileLog(dir: d)
            put("старий\n", log.url, permissions); put("попередній\n", log.previous, permissions)
            log.add(.quit); log.flush(timeout: 5)
            ok("наявні файли з правами \(String(permissions, radix: 8)) стають 0600, вміст лишається",
               mode(log.url) == 0o600 && mode(log.previous) == 0o600 && lines(log.url).count == 2 && read(log.previous) == "попередній\n",
               "\(mode(log.url)) \(mode(log.previous))")
        }
        let d = dir("mode-rotate"); makeDir(d)
        let log = FileLog(dir: d)
        put(String(repeating: "a", count: FileLog.limit - 10), log.url, 0o644)
        log.add(.quit); log.flush(timeout: 5)
        ok("після ротації обидва файли 0600", mode(log.url) == 0o600 && mode(log.previous) == 0o600 && size(log.previous) == FileLog.limit - 10,
           "\(mode(log.url)) \(mode(log.previous))")

        let l = FileLog(dir: dir("link-previous")); makeDir(dir("link-previous"))
        let target = tmp.appendingPathComponent("previous-target.txt")
        put("чужий вміст", target, 0o644)
        try? fm.createSymbolicLink(at: l.previous, withDestinationURL: target)
        l.add(.quit); l.flush(timeout: 5)
        ok("посилання замість попереднього файлу: чужі права й вміст не змінюються", mode(target) == 0o644 && read(target) == "чужий вміст", "\(mode(target))")
    }

    // рядок старту й назва інструмента
    do {
        let inside = LogEvent.launchText(packaged: true), outside = LogEvent.launchText(packaged: false)
        ok("старт: версія з Product, поза .app — «без пакета»", inside.contains("UaSwitch \(Product.version), macOS") && !inside.contains("без пакета")
           && outside.contains("UaSwitch \(Product.version) (без пакета), macOS"), "\(inside) | \(outside)")
        ok("відхилена клавіша: українська назва інструмента", LogEvent.hotkeyRejected(.translit, status: nil).text == "Гаряча клавіша «Транслітерація виділеного» не зареєстрована",
           LogEvent.hotkeyRejected(.translit, status: nil).text)
    }

    // конфіденційність: справжні шляхи помилок і дозволів із «маркерними» даними
    let saved = (Permission.probe, Permission.delivery, Permission.secureInput, Permission.onDeliveryChange, Permission.clock)
    defer {
        (Permission.probe, Permission.delivery, Permission.secureInput, Permission.onDeliveryChange, Permission.clock) = saved
        appLog = nil
    }
    let log = FileLog(dir: dir("privacy"))
    appLog = log
    func added(_ run: () -> Void) -> [String] {
        log.flush(timeout: 5)
        let before = lines(log.url).count
        run()
        log.flush(timeout: 5)
        return lines(log.url).dropFirst(before).map { String($0.dropFirst(25)) }
    }
    do {
        let blocker = tmp.appendingPathComponent("СЕКРЕТ-тека")
        try? "x".write(to: blocker, atomically: true, encoding: .utf8)
        var saved = true
        var got = added { saved = FileStamp.write("секретслово", to: blocker.appendingPathComponent("exceptions.txt")) }
        ok("помилка збереження списку записується без шляху й вмісту", !saved && got.count == 1 && got[0].hasPrefix("ПОМИЛКА: не вдалося зберегти exceptions.txt (NSCocoaErrorDomain "), "\(got)")
        got = added { _ = FileStamp.write("секретслово", to: blocker.appendingPathComponent("СЕКРЕТ.txt")) }
        ok("назва стороннього файлу в журнал не потрапляє", got.count == 1 && got[0].contains("інший файл"), "\(got)")

        let sd = dir("stats"); makeDir(sd)
        try? Data([0xFF, 0xFE, 0xFF]).write(to: sd.appendingPathComponent("stats.txt"))
        got = added { _ = Stats(dir: sd) }
        ok("нечитана статистика записується", got == ["ПОМИЛКА: stats.txt не читається"], "\(got)")

        var delivered = false, tick = 0.0
        Permission.probe = { _ in true }
        Permission.secureInput = { false }
        Permission.clock = { tick += 10; return tick }
        Permission.delivery = { _ in delivered }
        got = added { _ = Permission.verifyWrite(); _ = Permission.verifyWrite() }
        ok("втрата доставки — один рядок", got == [LogEvent.writeDelivery(false).text], "\(got)")
        delivered = true
        got = added { _ = Permission.verifyWrite(); _ = Permission.verifyWrite() }
        ok("відновлення доставки — один рядок", got == [LogEvent.writeDelivery(true).text], "\(got)")

        let probe = PostProbe()
        probe.reenable = { _ in }
        let e = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: true)!
        let m = Monitor(detector: detector, layouts: layouts, dataDir: dir("monitor"))
        got = added { probe.handle(.tapDisabledByTimeout, e); m.handle(.tapDisabledByUserInput, e) }
        ok("вимкнення обох слухачів записується", got == [LogEvent.listenerDisabled(.probe, byTimeout: true).text, LogEvent.listenerDisabled(.keyboard, byTimeout: false).text], "\(got)")

        // набір і виправлення самі по собі в журнал не пишуть нічого
        if let en = layouts.en, layouts.ua != nil {
            var written: [String] = [], current = en
            m.frontBundleID = { "com.example.СЕКРЕТ" }; m.hidIdle = { 1 }; m.earlySwitch = false; m.verbose = true
            m.dryRun = { written.append($1) }
            m.currentSource = { current }; m.selectSource = { current = $0 }
            got = added {
                for ch in "ghbdsn " {
                    let code = ch == " " ? 49 : Layouts.charKeys.first { layouts.char(key: $0, shift: false, caps: false, in: en) == ch }!
                    let k = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: true)!; k.flags = []
                    m.handle(.keyDown, k); settle(0.05)
                }
            }
            ok("виправлення набраного в журнал не потрапляє", !written.isEmpty && got.isEmpty, "\(written) \(got)")
        }

        let text = read(log.url)
        let secrets = ["ghbdsn", "привіт", "СЕКРЕТ", "секрет", "/Users", NSHomeDirectory(), tmp.path]
        ok("у файлі немає набраного, вмісту списків і шляхів", secrets.allSatisfy { !text.contains($0) }, text)

        let every: [LogEvent] = [.launch, .quit, .secondInstance, .instanceLockUnavailable, .dictionaries(ua: 1, en: 1, milliseconds: 1), .dictionariesMissing,
            .layouts(ua: true, en: false), .permissions(accessibility: true, inputMonitoring: false, postEvent: true, secureInput: false),
            .permissionWindow(.accessibility), .noInputMonitoring, .writeDelivery(true), .listenerFailed, .listenerDisabled(.keyboard, byTimeout: true),
            .saveFailed(.force, NSError(domain: NSPOSIXErrorDomain, code: 13, userInfo: [NSFilePathErrorKey: "/Users/СЕКРЕТ", NSLocalizedDescriptionKey: "СЕКРЕТ"])),
            .statsUnreadable, .importRestored, .importRecoveryFailed, .hotkeyRejected(.translit, status: -9878), .uncaughtException(.genericException)]
        ok("жодна подія переліку не містить шляхів чи подробиць помилки", every.allSatisfy { !$0.text.isEmpty && !$0.text.contains("/") && !$0.text.contains("СЕКРЕТ") && !$0.text.contains("\n") },
           every.map(\.text).joined(separator: " | "))
    }
}
