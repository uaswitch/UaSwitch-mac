import Cocoa

/// M9.6, блок A: без дозволів нічого не слухається мовчки й нічого не пишеться. Дозволи — лише підмінені; справжні клавіші й
/// загальний буфер обміну не чіпаються (власний буфер, підставна відправка клавіш, `dryRun`).
func selfTestPermissions(tmp: URL, check: (String, Bool, String) -> Void) {
    let saved = (Permission.probe, Permission.delivery, Permission.secureInput, Permission.onDeliveryChange, Permission.clock)
    defer { (Permission.probe, Permission.delivery, Permission.secureInput, Permission.onDeliveryChange, Permission.clock) = saved }
    var denied: Set<Permission> = []
    Permission.probe = { !denied.contains($0) }
    func ok(_ name: String, _ value: Bool, _ detail: String = "") { check("M9.6 A: " + name, value, detail) }
    guard let en = layouts.en, layouts.ua != nil else { ok("потрібні розкладки UA та EN", false); return }

    var n = 0
    final class Out { var got: [String] = []; var cur: Layouts.Source; init(_ c: Layouts.Source) { cur = c } }
    func monitor() -> (Monitor, Out) {
        n += 1
        let m = testMonitor(tmp.appendingPathComponent("m\(n)", isDirectory: true))
        let out = Out(en)
        m.frontBundleID = { "com.example.app" }; m.hidIdle = { 1 }; m.earlySwitch = false; m.sentenceCaps = false
        m.dryRun = { out.got.append($1) }
        m.currentSource = { out.cur }; m.selectSource = { out.cur = $0 }
        return (m, out)
    }
    /// Набрати латиницею в англійській розкладці.
    func type(_ m: Monitor, _ text: String) {
        for ch in text {
            if ch == " " { key(m, 49); settle(0.05); continue }
            if let code = Layouts.charKeys.first(where: { layouts.char(key: $0, shift: false, caps: false, in: en) == ch }) { key(m, code) }
        }
        settle(0.05)
    }

    // «Контроль вводу»: слухач не створюється, запуск не мовчазний
    denied = [.inputMonitoring]
    do {
        let (m, _) = monitor()
        ok("без «Контролю вводу» слухач не створюється", !m.start() && !m.listening)
        var asked = 0
        let started = Startup.awaitInputMonitoring(start: { m.start() }, request: {}, ask: { asked += 1; return .quit }, openSettings: {})
        ok("без «Контролю вводу» запуск показує вікно", !started && asked == 1, "\(asked)")
        m.syncTap()
        ok("syncTap без дозволу слухача не створює", !m.listening)
    }

    // «Доступність»: кожен шлях запису в Monitor. Спершу з дозволом — інакше нуль записів нічого не доводив би
    typealias Path = (name: String, run: (Monitor) -> Void)
    let paths: [Path] = [
        ("виправлення після пробілу", { type($0, "ghbdsn ") }),
        ("раннє виправлення", { $0.earlySwitch = true; type($0, "ghbd"); settle(0.15) }),
        ("ручне виправлення", { $0.autoMode = false; type($0, "ghbdsn"); $0.manualConvert(); settle(0.05) }),
        ("регістр по колу", { $0.autoMode = false; type($0, "hello"); _ = $0.cycleWordCase() }),
        ("автозаміна", { $0.replacements.setAll([(key: "zz", text: "повний текст")]); type($0, "zz ") }),
    ]
    for p in paths {
        denied = []
        let (m1, o1) = monitor(); p.run(m1)
        denied = [.accessibility]
        let (m2, o2) = monitor(); p.run(m2)
        ok("без «Доступності» немає запису: \(p.name)", !o1.got.isEmpty && o2.got.isEmpty && m2.stats.auto + m2.stats.manual == 0, "з дозволом \(o1.got), без \(o2.got)")
    }
    do {
        denied = []
        let (m, o) = monitor(); type(m, "ghbdsn ")
        let before = o.got.count
        denied = [.accessibility]
        key(m, 51); settle(0.05)
        ok("відкликано після виправлення: Backspace нічого не повертає", before == 1 && o.got.count == 1, "\(o.got)")
        o.cur = en; type(m, "ghbdsn ")
        ok("відкликано під час роботи: далі не виправляє", o.got.count == 1, "\(o.got)")
        denied = []
        o.cur = en; type(m, "ghbdsn ")
        ok("повернуто дозвіл: знову виправляє без перезапуску", o.got.count == 2, "\(o.got)")
    }

    // виділений текст
    final class FakeIO: SelectionIO {
        var reads = 0, writes = 0
        var duringRead: () -> Void = {}
        func focus() -> SelectionFocus? { SelectionFocus(pid: 1, el: nil) }
        func read(_ done: @escaping (SelectionRead) -> Void) { reads += 1; duringRead(); done(.text("Привіт")) }
        func write(_ text: String, original: String, _ done: @escaping (Bool) -> Void) { writes += 1; done(true) }
        func abort() {}
    }
    func tools(_ io: FakeIO) -> SelectionTools {
        let t = SelectionTools(monitor: monitor().0, io: io); t.isSecure = { false }; t.switchLayout = { _ in true }
        return t
    }
    do {
        denied = [.accessibility]
        for tool in TextTool.hotkeyTools {
            let io = FakeIO(), t = tools(io)
            var out: Outcome?, notes: [String] = []
            t.onNotify = { title, _ in notes.append(title) }
            t.run(tool, viaMenu: false) { out = $0 }
            ok("без «Доступності» \(tool.title): не читає, не пише, пояснює", out == .blocked(SelectionTools.noAccess) && io.reads == 0 && io.writes == 0
               && notes == [Permission.accessibility.missingTitle], "\(String(describing: out)) \(notes)")
        }
        denied = []
        let io = FakeIO(), t = tools(io)
        io.duringRead = { denied = [.accessibility] }
        var out: Outcome?
        t.run(.translit, viaMenu: true) { out = $0 }
        ok("відкликано між читанням і записом: запису немає", out == .blocked(SelectionTools.noAccess) && io.reads == 1 && io.writes == 0, "\(String(describing: out))")
    }

    // системне читання й запис: власний буфер обміну, клавіші лише рахуються
    do {
        let pb = NSPasteboard(name: NSPasteboard.Name("ua.uaswitch.selftest.permissions.\(ProcessInfo.processInfo.processIdentifier)"))
        defer { pb.releaseGlobally() }
        pb.clearContents(); pb.setString("чужий вміст", forType: .string)
        let io = SystemSelectionIO(pasteboard: pb); io.useAX = false
        var posted = 0
        io.chord = { _, _ in posted += 1 }; io.keys = { _, _, _ in posted += 1 }
        denied = [.accessibility]
        let count = pb.changeCount
        var read: SelectionRead?, wrote: Bool?, extended: ExtendRead?
        io.read { read = $0 }
        io.write("нове", original: "старе") { wrote = $0 }
        io.extendLeft(tail: "а", caret: nil) { extended = $0 }
        io.collapseSelection(caret: nil)
        settle(0.4)
        ok("без «Доступності» буфер і клавіші не чіпаються", read == .unavailable && wrote == false && extended == .failed && posted == 0
           && pb.changeCount == count && pb.string(forType: .string) == "чужий вміст", "\(posted) \(pb.changeCount - count)")
        denied = []
        io.collapseSelection(caret: nil)
        var done = false
        io.write("нове", original: "старе") { _ in done = true }
        _ = waitFor(timeout: 3) { done }
        ok("з дозволом той самий шлях діє (клавіші підставні)", posted == 2 && done && pb.string(forType: .string) == "чужий вміст", "\(posted)")

        // порожній ⌘C і повернення буфера
        func put(_ s: String) { pb.clearContents(); pb.setString(s, forType: .string) }
        func readSelection(timeout: Double = 3) -> SelectionRead? { var r: SelectionRead?; io.read { r = $0 }; _ = waitFor(timeout: timeout) { r != nil }; return r }
        put("чужий вміст"); var before = pb.changeCount
        io.chord = { _, _ in }
        // 0,7 с очікування в `read` — це десятки таймерів поспіль: на повільному runner вони спізнюються. Без відповіді `nothing == nil` — FAIL
        let nothing = readSelection(timeout: 10); io.abort()
        ok("порожній ⌘C: буфер не переписується", nothing == .empty && pb.changeCount == before && pb.string(forType: .string) == "чужий вміст", "\(pb.changeCount - before)")
        before = pb.changeCount; io.read { _ in }; settle(0.1); io.abort()
        ok("перерване очікування порожнього ⌘C: буфер не переписується", pb.changeCount == before, "\(pb.changeCount - before)")
        settle(0.9) // перерване читання доходить до свого кінця
        io.chord = { _, _ in put("виділене") }
        let copied = readSelection(); io.abort()
        ok("після копіювання виділеного буфер повертається", copied == .text("виділене") && pb.string(forType: .string) == "чужий вміст", pb.string(forType: .string) ?? "nil")
        _ = readSelection(); put("нова копія людини"); before = pb.changeCount; io.abort()
        ok("нова копія людини після нашої не затирається", pb.changeCount == before && pb.string(forType: .string) == "нова копія людини")
        put("чужий вміст"); io.chord = { _, _ in } // ⌘V нічого не копіює
        // Без паузи: модифікатори не затиснуті, тож `write` кладе текст у буфер ще під час виклику, а таймер повернення (0,25 с) не встигає
        io.write("нове", original: "старе") { _ in }
        let pasted = pb.string(forType: .string); io.abort()
        ok("перервана вставка повертає буфер", pasted == "нове" && pb.string(forType: .string) == "чужий вміст", "\(pasted ?? "nil") \(pb.string(forType: .string) ?? "nil")")
        settle(0.4)
    }

    // Запис прибрано з «Доступності» під час роботи: macOS і далі відповідає «дозвіл є», але події не доходять
    do {
        denied = []
        var delivered = false, probes = 0, changes = 0
        Permission.delivery = { _ in probes += 1; return delivered }
        // Кожне звернення — вже після паузи повторної перевірки; саму паузу перевіряє окремий блок нижче
        var tick = 0.0
        Permission.clock = { tick += 10; return tick }
        Permission.secureInput = { false }
        Permission.onDeliveryChange = { changes += 1 }
        for p in paths {
            delivered = true
            let (m1, o1) = monitor(); p.run(m1)
            delivered = false
            let (m2, o2) = monitor(); p.run(m2)
            ok("події не доходять — немає запису й перемикання: \(p.name)", !o1.got.isEmpty && o2.got.isEmpty && o2.cur.id == en.id && m2.stats.auto + m2.stats.manual == 0,
               "доходять \(o1.got), ні \(o2.got), розкладка \(o2.cur.id)")
        }
        ok("прибраний запис видно як відсутній дозвіл", !Permission.accessibility.granted && Permission.missing == [.accessibility] && changes > 0, "\(Permission.missing) \(changes)")

        let io = FakeIO(), t = tools(io)
        var out: Outcome?
        t.run(.translit, viaMenu: true) { out = $0 }
        ok("події не доходять: виділений текст не читається й не пишеться", out == .blocked(SelectionTools.noAccess) && io.reads == 0 && io.writes == 0, "\(String(describing: out))")
        let pb = NSPasteboard(name: NSPasteboard.Name("ua.uaswitch.selftest.delivery.\(ProcessInfo.processInfo.processIdentifier)"))
        defer { pb.releaseGlobally() }
        pb.clearContents(); pb.setString("чужий вміст", forType: .string)
        let system = SystemSelectionIO(pasteboard: pb); system.useAX = false
        var posted = 0
        system.chord = { _, _ in posted += 1 }; system.keys = { _, _, _ in posted += 1 }
        let count = pb.changeCount
        var wrote: Bool?
        system.read { _ in }; system.write("нове", original: "старе") { wrote = $0 }
        system.collapseSelection(caret: nil)
        settle(0.4)
        ok("події не доходять: буфер і клавіші не чіпаються", wrote == false && posted == 0 && pb.changeCount == count, "\(posted) \(pb.changeCount - count)")

        delivered = true
        let (m, o) = monitor(); type(m, "ghbdsn ")
        ok("запис повернуто: виправляє без перезапуску, дозвіл знову видно", o.got.count == 1 && Permission.accessibility.granted, "\(o.got)")

        probes = 0
        Permission.secureInput = { true }
        ok("під час Secure Input перевірка не надсилається й дозвіл не вважається втраченим", Permission.verifyWrite() && probes == 0 && !Permission.undeliverable)
        Permission.secureInput = { false }
        delivered = false; _ = Permission.verifyWrite()
        denied = [.accessibility]; probes = 0
        let refused = !Permission.verifyWrite()
        denied = []
        ok("звичайна відмова не надсилає подій і скидає позначку", refused && probes == 0 && Permission.accessibility.granted)

        let (mp, _) = monitor(); type(mp, "ghbdsn")
        let e = keyEvent(49)
        e.setIntegerValueField(.eventSourceUserData, value: PostProbe.tag << 16 | 7)
        let generation = mp.generation
        mp.handle(.keyDown, e)
        ok("подію перевірки Monitor пропускає", mp.generation == generation)
        Permission.delivery = { _ in true }
    }

    // Пауза після відмови: головний потік не блокується щоразу, а писати без підтвердження не можна
    do {
        denied = []
        var now = 100.0, delivered = false, calls: [Bool] = []
        Permission.clock = { now }
        Permission.secureInput = { false }
        Permission.delivery = { calls.append($0); return delivered }
        _ = Permission.verifyWrite() // скинути стан попереднього блоку
        delivered = true; now += 10; _ = Permission.verifyWrite(); calls = []
        delivered = false
        let first = Permission.verifyWrite()
        delivered = true // дозвіл уже повернули, але пауза не минула
        let during = (0..<20).map { _ in Permission.verifyWrite() }
        ok("під час паузи повторної перевірки немає й запис заборонений", !first && during.allSatisfy { !$0 } && calls == [false] && !Permission.accessibility.granted,
           "\(calls)")
        let (m, o) = monitor(); type(m, "ghbdsn ")
        let io = FakeIO(), t = tools(io)
        var out: Outcome?
        t.run(.translit, viaMenu: true) { out = $0 }
        ok("під час паузи не пишуть ні виправлення, ні інструменти", o.got.isEmpty && o.cur.id == en.id && out == .blocked(SelectionTools.noAccess) && io.writes == 0 && calls.count == 1,
           "\(o.got) \(calls)")
        delivered = false; now += Permission.retryAfter + 0.1
        let still = Permission.verifyWrite()
        now += 0.5
        let again = Permission.verifyWrite()
        ok("після паузи — одна коротка перевірка, далі знову пауза", !still && !again && calls == [false, true], "\(calls)")
        delivered = true; now += Permission.retryAfter + 0.1
        ok("після паузи підтверджена доставка повертає запис", Permission.verifyWrite() && calls == [false, true, true] && Permission.accessibility.granted, "\(calls)")
        calls = []; _ = Permission.verifyWrite()
        ok("доки все доходить, паузи немає", calls == [false], "\(calls)")
        Permission.delivery = { _ in true }
    }

    // Слухач перевірки: вимкнення системою (за тайм-аутом чи введенням) вмикає його знову
    do {
        let probe = PostProbe()
        var enabled = 0
        probe.reenable = { _ in enabled += 1 }
        let e = CGEvent(keyboardEventSource: nil, virtualKey: PostProbe.keyCode, keyDown: false)!
        e.setIntegerValueField(.eventSourceUserData, value: PostProbe.tag << 16 | 3)
        probe.handle(.tapDisabledByTimeout, e)
        probe.handle(.tapDisabledByUserInput, e)
        ok("слухач перевірки вмикається після обох вимкнень", enabled == 2 && probe.lastSeen == 0, "\(enabled)")
        probe.handle(.keyUp, e)
        ok("позначену подію слухач приймає", probe.lastSeen == PostProbe.tag << 16 | 3 && enabled == 2)
    }

    // спостереження, меню, значок
    do {
        denied = []
        let watch = PermissionWatch()
        var changes: [[Permission]] = []
        watch.onChange = { changes.append($0) }
        watch.check()
        denied = [.accessibility]; watch.check(); watch.check()
        denied = []; watch.check()
        ok("спостерігач повідомляє лише про зміни", changes == [[.accessibility], []], "\(changes)")

        let t = Target(SettingsController(monitor: monitor().0, store: SettingsStore(defaults: UserDefaults(suiteName: TestDefaults.suite("permissions"))!),
                                          applyHotkeys: { _ in [] }, unregisterHotkeys: {}))
        let menu = buildMenu(t)
        let plain = menu.items.map { $0.title }
        t.showWarnings([.inputMonitoring, .accessibility], in: menu)
        t.showWarnings([.accessibility], in: menu)
        ok("меню: одне попередження вгорі, без дублів", menu.items.map { $0.title } == ["⚠︎ Немає дозволу «Доступність»…", ""] + plain && menu.items[1].isSeparatorItem,
           "\(menu.items.map { $0.title })")
        var explained: [Permission] = []
        t.explainPermission = { explained.append($0) }
        menu.performActionForItem(at: 0)
        ok("меню: пункт-попередження пояснює свій дозвіл", explained == [.accessibility])
        t.showWarnings([], in: menu)
        ok("меню: дозволи є — меню як було", menu.items.map { $0.title } == plain)
        TestDefaults.remove(TestDefaults.suite("permissions"))

        let button = NSButton()
        StatusIcon.show(on: button, style: StatusIcon.flags, base: "UA", paused: false, excluded: false, autoPaused: false, warning: true)
        ok("значок без дозволу — «⚠︎», а не прапор", button.title == "⚠︎ UA" && button.image == nil, button.title)
        StatusIcon.show(on: button, style: StatusIcon.flags, base: "UA", paused: false, excluded: false, autoPaused: false)
        ok("значок із дозволами повертається", button.title.isEmpty && button.image != nil, button.title)
    }

    // вікно «Доступність» і пояснення
    do {
        func explain(_ trusted: [Bool], _ answers: [Startup.AccessChoice]) -> [String] {
            var trusted = trusted, answers = answers, seen: [String] = []
            Startup.explainAccessibility(trusted: { seen.append("check"); return trusted.removeFirst() }, request: { seen.append("request") },
                                         ask: { seen.append("ask"); return answers.removeFirst() }, openSettings: { seen.append("open") })
            return seen
        }
        ok("«Доступність» є: без вікон", explain([true], []) == ["check"])
        ok("«Доступності» немає: запит і вікно, повтор, параметри", explain([false, false, true], [.openSettings, .retry, .retry]) == ["check", "ask", "request", "open", "ask", "check", "ask", "check"])
        ok("«Доступності» немає: можна продовжити без виправлень", explain([false], [.proceed]) == ["check", "ask"])
        var requests = 0
        var twice: [Startup.AccessChoice] = [.openSettings, .openSettings, .proceed]
        Startup.explainAccessibility(trusted: { false }, request: { requests += 1 }, ask: { twice.removeFirst() }, openSettings: {})
        ok("системний запит — лише за натиском і один раз", requests == 1, "\(requests)")
        ok("обидва пояснення кажуть, як відновити дозвіл після оновлення", Permission.allCases.allSatisfy { $0.explanation.contains("«−»") && $0.explanation.contains("«+»") })
    }
}
