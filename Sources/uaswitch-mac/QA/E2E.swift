import Cocoa
import Carbon

/// Наскрізний тест на цій машині: власне вікно з текстовим полем і полем пароля; «користувач» — синтетичні натискання
/// клавіш через CGEventPost (ті самі HID-події, що й від клавіатури). Усе проходить через справжній event tap, TIS і AX.
/// Тестові рядки — вигадані; реального введення користувача програма не читає.
/// Код завершення E2E: успіх лише без провалів і без неочікуваних SKIP (пропущена перевірка — не PASS).
func e2eExitCode(fails: Int, unexpectedSkips: Int) -> Int32 { fails == 0 && unexpectedSkips == 0 ? 0 : 1 }
/// Диктування macOS зі скороченням «Control двічі» (символьна гаряча клавіша 164) спрацьовує на ті самі синтетичні тапи, що й
/// подвійний Ctrl: вмикається мікрофон і ламаються перевірки. `hotkeys` — `AppleSymbolicHotKeys` із com.apple.symbolichotkeys.
/// Без запису 164 (скорочення ніколи не міняли) конфлікт не визначається.
func dictationUsesControl(hotkeys: [String: Any]?, dictationEnabled: Bool) -> Bool {
    guard dictationEnabled, let key = hotkeys?["164"] as? [String: Any], (key["enabled"] as? NSNumber)?.boolValue == true,
          let value = key["value"] as? [String: Any], value["type"] as? String == "modifier",
          let mask = (value["parameters"] as? [NSNumber])?.first else { return false }
    return mask.uint64Value & CGEventFlags.maskControl.rawValue != 0
}
/// Одиниці CGEvent.timestamp (mach ticks) → наносекунди.
let stampScale: Double = { var t = mach_timebase_info_data_t(); mach_timebase_info(&t); return Double(t.numer) / Double(t.denom) }()
/// Незалежний пасивний tap тесту: що й коли отримала система (мітка події і момент отримання). Лише числа, без клавіш і тексту.
final class E2ERecorder {
    struct Rec { let own: Bool; let stamp: Double; let recv: Double }
    var recs: [Rec] = []
}

/// Діагностика секції 24 (лише E2E, production-код не змінюється): хронологічний лог із часовими мітками (мс від старту діагностики).
/// Рядки йдуть у stderr без буферизації, тому порядок у файлі збігається з порядком подій. У логу лише номери, прапорці й стани — без тексту користувача.
var e2eDiagOn = false
private var e2eDiagT0 = ProcessInfo.processInfo.systemUptime
func e2eDiag(_ s: @autoclosure () -> String) {
    guard e2eDiagOn else { return }
    let t = (ProcessInfo.processInfo.systemUptime - e2eDiagT0) * 1000
    FileHandle.standardError.write(Data(String(format: "[diag +%8.1f мс] ", t).utf8 + Data((s() + "\n").utf8)))
}

func runE2E(_ m: Monitor) {
    setvbuf(stdout, nil, _IOLBF, 0) // рядкова буферизація: порядок stdout і stderr у файлі достовірний
    // Режими з тапами Ctrl (повний прогін, секції 24 і 26, ctrlprobe); системні налаштування лише читаємо.
    if !["fast", "m64", "m65", "section25"].contains(ProcessInfo.processInfo.environment["UASWITCH_E2E_ONLY"] ?? ""),
       dictationUsesControl(hotkeys: UserDefaults(suiteName: "com.apple.symbolichotkeys")?.dictionary(forKey: "AppleSymbolicHotKeys"),
                            dictationEnabled: UserDefaults(suiteName: "com.apple.assistant.support")?.bool(forKey: "Dictation Enabled") ?? false) {
        log("e2e: диктування macOS увімкнене зі скороченням на Control — тести подвійного Ctrl запускали б його (і мікрофон). Тимчасово змініть скорочення: Системні параметри → Клавіатура → Диктування. Нічого не запускаю.")
        exit(6)
    }
    guard m.start() else { log("немає Input Monitoring: \(permissions())"); exit(3) }
    let win = NSWindow(contentRect: NSRect(x: 200, y: 300, width: 520, height: 220), styleMask: [.titled], backing: .buffered, defer: false)
    win.title = "UaSwitch e2e"
    let tv = NSTextView(frame: NSRect(x: 10, y: 150, width: 500, height: 55))
    let tv2 = NSTextView(frame: NSRect(x: 10, y: 85, width: 500, height: 55)) // друге поле того ж вікна: для перевірки зміни фокуса
    let secure = NSSecureTextField(frame: NSRect(x: 10, y: 20, width: 500, height: 24))
    win.contentView!.addSubview(tv); win.contentView!.addSubview(tv2); win.contentView!.addSubview(secure)
    win.makeKeyAndOrderFront(nil)
    NSApp.activate(ignoringOtherApps: true)

    NSApp.setActivationPolicy(.regular)
    let orig = layouts.current()
    let us = layouts.en!, ua = layouts.ua!
    // символ US-розкладки → (keycode, shift)
    var usKey: [Character: (UInt16, Bool)] = [:]
    for shift in [false, true] { for k in Layouts.charKeys { if let c = layouts.char(key: k, shift: shift, caps: false, in: us), usKey[c] == nil { usKey[c] = (k, shift) } } }
    usKey[" "] = (49, false)
    func pump(_ s: Double) {
        // NSEvent'и розбирає лише NSApp.nextEvent (вкладений RunLoop.run їх не доставляє у вікно)
        let end = Date().addingTimeInterval(s)
        while Date() < end { if let e = NSApp.nextEvent(matching: .any, until: Date().addingTimeInterval(0.004), inMode: .default, dequeue: true) { NSApp.sendEvent(e) } }
    }
    /// Запобіжник: синтетичні події йдуть у фронтальну програму, тож перед КОЖНОЮ подією перевіряємо, що активне саме наше вікно.
    /// Знімок фокуса: стан застосунку й вікна, фронтальна програма (pid і bundle id), першовідповідач.
    func focusSnapshot() -> String {
        let f = NSWorkspace.shared.frontmostApplication
        return "isActive=\(NSApp.isActive) keyWindow=\(win.isKeyWindow) front=\(f?.processIdentifier ?? -1)/\(f?.bundleIdentifier ?? "-") own=\(ProcessInfo.processInfo.processIdentifier) tvFirst=\(win.firstResponder === tv)"
    }
    /// Стан вікон на момент втрати key-статусу (лише діагностика E2E): вікна застосунку й усі екранні вікна вище за наше (власник, шар, прозорість, геометрія; назви вікон не читаємо).
    func windowDump() -> String {
        var out = "keyWindow=\(NSApp.keyWindow.map { "\($0.windowNumber)" } ?? "nil") mainWindow=\(NSApp.mainWindow.map { "\($0.windowNumber)" } ?? "nil") isActive=\(NSApp.isActive) modal=\(NSApp.modalWindow != nil)\n"
        for w in NSApp.windows { out += "    app-window #\(w.windowNumber) \(Swift.type(of: w)) key=\(w.isKeyWindow) main=\(w.isMainWindow) visible=\(w.isVisible) level=\(w.level.rawValue) canBecomeKey=\(w.canBecomeKey) occluded=\(!w.occlusionState.contains(.visible)) own=\(w === win)\n" }
        if let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] {
            let ours = Int(win.windowNumber)
            for (i, w) in list.enumerated() {
                let num = w[kCGWindowNumber as String] as? Int ?? -1
                let owner = w[kCGWindowOwnerName as String] as? String ?? "?"
                let layer = w[kCGWindowLayer as String] as? Int ?? 0
                let alpha = w[kCGWindowAlpha as String] as? Double ?? 1
                let b = w[kCGWindowBounds as String] as? [String: Any]
                let geo = b.map { "\($0["X"] ?? "?"),\($0["Y"] ?? "?") \($0["Width"] ?? "?")x\($0["Height"] ?? "?")" } ?? "?"
                out += "    z\(i) #\(num) owner=\(owner) pid=\(w[kCGWindowOwnerPID as String] as? Int ?? -1) layer=\(layer) alpha=\(alpha) \(geo)\(num == ours ? "  <== наше вікно" : "")\n"
                if num == ours { break }
            }
        }
        return out
    }
    func requireActive() {
        guard NSApp.isActive, win.isKeyWindow, NSWorkspace.shared.frontmostApplication?.processIdentifier == ProcessInfo.processInfo.processIdentifier else {
            log("e2e: вікно тесту втратило фокус — зупиняюсь, нічого більше не друкую; " + focusSnapshot())
            if e2eDiagOn { e2eDiag("втрата фокуса: " + windowDump()) }
            exit(4)
        }
    }
    func key(_ code: CGKeyCode, shift: Bool = false, caps: Bool = false) {
        for down in [true, false] {
            requireActive()
            let e = CGEvent(keyboardEventSource: CGEventSource(stateID: .hidSystemState), virtualKey: code, keyDown: down)
            var fl: CGEventFlags = []
            if shift { fl.insert(.maskShift) }
            if caps { fl.insert(.maskAlphaShift) }
            e?.flags = fl // явно: інакше Shift із попередньої події «залипає» в системному стані
            e?.post(tap: .cghidEventTap); pump(0.012)
        }
    }
    /// Набір «фізичними клавішами»: символи задано в термінах US-розкладки, а що з'явиться — визначає активна розкладка.
    func type(_ s: String) { for ch in s { if let (k, sh) = usKey[ch] { key(CGKeyCode(k), shift: sh) } } }
    /// Швидкий набір: між подіями лише `gap` секунд (0 — серія без пауз), pump робимо після всієї серії.
    func typeFast(_ s: String, gap: Double = 0, stallAfter: Int = -1, stall: Double = 0, onPost: ((Int) -> Void)? = nil,
                  tr: ((String) -> Void)? = nil, probe: ((_ pre: Double, _ post: Double) -> Void)? = nil) {
        var n = 0
        func nowMs() -> Double { ProcessInfo.processInfo.systemUptime * 1000 }
        func stampMs(_ e: CGEvent) -> Double { Double(e.timestamp) * stampScale / 1e6 }
        for ch in s { if let (k, sh) = usKey[ch] {
            n += 1
            if n == stallAfter + 1, stall > 0 { Thread.sleep(forTimeInterval: stall) } // імітація затримки головного потоку
            onPost?(n)
            for down in [true, false] {
                requireActive()
                let pre = nowMs()                                  // перед створенням CGEvent
                let e = CGEvent(keyboardEventSource: CGEventSource(stateID: .hidSystemState), virtualKey: CGKeyCode(k), keyDown: down)
                let created = nowMs(), stamp0 = e.map(stampMs) ?? 0 // після створення: мітка часу самої події
                e?.flags = sh ? .maskShift : []
                e?.post(tap: .cghidEventTap)
                let post = nowMs(), stamp1 = e.map(stampMs) ?? 0   // після CGEventPost
                tr?("ev#\(n)\(down ? "d" : "u") pre t=\(String(format: "%.1f", pre)) created t=\(String(format: "%.1f", created)) stamp0 t=\(String(format: "%.1f", stamp0)) postDone t=\(String(format: "%.1f", post)) stamp1 t=\(String(format: "%.1f", stamp1))")
                if down { probe?(pre, post) }
                if gap > 0 { pump(gap) }
            }
        } }
    }
    /// UA-текст клавішами US (як у «живому» наборі в UA-розкладці): що надрукується, визначає активна розкладка.
    func typeUa(_ ua: String) { type(layouts.convertText(ua)) }
    /// Набір, у якому Caps Lock вмикається посеред слова: клавіші від номера `capsFrom` (разом із пробілом) несуть прапор Caps.
    /// На macOS Shift+Caps дає ВЕЛИКУ літеру (як і самий Caps), тож «пРИВІТ» виникає лише так: перша літера без Caps, решта з ним.
    /// `shiftFirst` — Shift на першій літері (тоді вона велика і шаблон «пРИВІТ» не виходить).
    func typeCaps(_ s: String, capsFrom: Int = 1, shiftFirst: Bool = false) {
        for (i, ch) in s.enumerated() { if let (k, _) = usKey[ch] { key(CGKeyCode(k), shift: shiftFirst && i == 0, caps: i >= capsFrom) } }
    }
    func shiftTap() {
        for down in [true, false] {
            requireActive()
            let e = CGEvent(keyboardEventSource: CGEventSource(stateID: .hidSystemState), virtualKey: 56, keyDown: down)
            e?.type = .flagsChanged; e?.flags = down ? .maskShift : []
            e2eDiag("post Shift \(down ? "down" : "up") (\(focusSnapshot()))")
            e?.post(tap: .cghidEventTap); pump(0.04)
        }
    }
    func ctrlTap() {
        for down in [true, false] {
            requireActive()
            let e = CGEvent(keyboardEventSource: CGEventSource(stateID: .hidSystemState), virtualKey: 59, keyDown: down)
            e?.type = .flagsChanged; e?.flags = down ? .maskControl : []
            e2eDiag("post Ctrl \(down ? "down" : "up") (\(focusSnapshot()))")
            e?.post(tap: .cghidEventTap); pump(0.04)
        }
    }
    func setLayout(_ s: Layouts.Source) { layouts.select(s); pump(0.15) }
    /// Чекає (до 2 с), поки вікно активне, а фокус у `tv` (або в його field editor). Інакше — зупинка без жодного синтетичного введення.
    func requireFocusInTv() {
        func ok() -> Bool {
            let fr = win.firstResponder
            return NSApp.isActive && win.isKeyWindow && (fr === tv || (fr as? NSView).map { $0.isDescendant(of: tv) } == true)
        }
        let end = Date().addingTimeInterval(2)
        while !ok(), Date() < end {
            if !win.isKeyWindow { NSApp.activate(ignoringOtherApps: true); win.makeKeyAndOrderFront(nil) }
            win.makeFirstResponder(tv); pump(0.05)
        }
        guard ok() else { log("e2e: фокус не повернувся в tv за 2 с (firstResponder=\(String(describing: win.firstResponder))) — зупиняюсь без введення"); exit(5) }
    }
    func fresh(_ s: Layouts.Source, keepLists: Bool = false) {
        let leavingSecure = secure.currentEditor() != nil
        if !keepLists { m.exceptions.setAll([]); m.force.setAll([]); m.replacements.setAll([]); m.autoReplace = true; m.undoAddsException = true; m.respectManual = true; m.backspaceUndo = true };
        m.resetAll(); tv.string = ""; tv2.string = ""; win.makeFirstResponder(tv)
        // Після поля пароля macOS асинхронно повертає розкладку й перебиває щойно вибрану: чекаємо, перш ніж вибирати
        if leavingSecure { let end = Date().addingTimeInterval(2); while IsSecureEventInputEnabled(), Date() < end { pump(0.05) }; pump(0.5) }
        setLayout(s); requireFocusInTv(); pump(0.1)
    }

    var fails = 0
    func expect(_ name: String, _ got: String, _ want: String, layout wantLayout: Layouts.Source? = nil) {
        let cur = layouts.current()
        let ok = got == want && (wantLayout == nil || cur?.id == wantLayout!.id)
        if !ok { fails += 1 }
        print("\(ok ? "OK  " : "FAIL") \(name): «\(got)» (чекали «\(want)»), розкладка після: \(cur?.id.split(separator: ".").last ?? "?")")
    }

    /// Цільовий повторюваний тест швидкого EN→UA (`UASWITCH_E2E_ONLY=fast`, `UASWITCH_E2E_FAST_N` — повторів на темп, 40 за замовчуванням).
    /// При збої пишемо файл-слід: часові мітки (мс від старту) відправлених подій, подій tap із затримкою доставки, спрацювання таймера й заміни.
    /// Сліди містять лише номери, мілісекунди й лічильники — ні клавіш, ні набраного тексту.
    func runFast() {
        let n = Int(ProcessInfo.processInfo.environment["UASWITCH_E2E_FAST_N"] ?? "") ?? 40
        var lines: [String] = []
        m.trace = { lines.append($0) }
        func f(_ x: Double) -> String { String(format: "%.1f", x) }
        // Пасивний tap тесту: мітка події (stamp) і момент доставки (recv) для клавіш тесту й власних подій програми
        let rec = E2ERecorder()
        var tap2: CFMachPort?
        tap2 = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .tailAppendEventTap, options: .listenOnly,
                                 eventsOfInterest: CGEventMask(1 << CGEventType.keyDown.rawValue), callback: { _, type, ev, ref in
            guard type == .keyDown else { return Unmanaged.passUnretained(ev) }
            let r = Unmanaged<E2ERecorder>.fromOpaque(ref!).takeUnretainedValue()
            let own = ev.getIntegerValueField(.eventSourceUserData) == Monitor.magic
            r.recs.append(.init(own: own, stamp: Double(ev.timestamp) * stampScale / 1e6, recv: ProcessInfo.processInfo.systemUptime * 1000))
            return Unmanaged.passUnretained(ev)
        }, userInfo: Unmanaged.passUnretained(rec).toOpaque())
        if let t = tap2 { CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, t, 0), .commonModes) }
        let obs = NotificationCenter.default.addObserver(forName: NSTextStorage.didProcessEditingNotification, object: tv.textStorage, queue: nil) { _ in
            lines.append("text-change t=\(f(ProcessInfo.processInfo.systemUptime * 1000)) len=\(tv.textStorage?.length ?? -1)") // лише довжина
        }
        _ = obs
        let traceURL = FileManager.default.temporaryDirectory.appendingPathComponent("uaswitch-e2e-fast-\(ProcessInfo.processInfo.processIdentifier).trace")
        var out: [String] = []
        var failed = 0, total = 0
        func pct(_ a: [Double], _ p: Double) -> Double { a.isEmpty ? 0 : a.sorted()[min(a.count - 1, Int(Double(a.count) * p))] }
        func run(_ name: String, gap: Double, stallAfter: Int = -1, stall: Double = 0, reps: Int, diagnostic: Bool = false) {
            var bad = 0
            var toStamp: [Double] = [], toRecv: [Double] = [], missing = 0 // stamp−pre, recv−stamp (мс) по всіх клавішах сценарію
            for r in 1...reps {
                fresh(us); lines.removeAll(); rec.recs.removeAll()
                var probes: [(Double, Double)] = []
                typeFast("ghbdsn ", gap: gap, stallAfter: stallAfter, stall: stall,
                         onPost: { i in lines.append("post key#\(i) t=\(f(ProcessInfo.processInfo.systemUptime * 1000))") },
                         tr: { lines.append($0) }, probe: { probes.append(($0, $1)) })
                pump(0.7)
                let mine = rec.recs.filter { !$0.own }, own = rec.recs.filter { $0.own }
                if mine.count != probes.count { missing += 1 }
                var pipe: [String] = []
                for (i, p) in zip(mine.indices, probes) {
                    let a = mine[i].stamp - p.0, b = mine[i].recv - mine[i].stamp
                    toStamp.append(a); toRecv.append(b)
                    pipe.append("key#\(i + 1) recv t=\(f(mine[i].recv)) stamp t=\(f(mine[i].stamp)) stamp-pre=\(f(a))ms recv-stamp=\(f(b))ms post-stamp=\(f(mine[i].stamp - p.1))ms")
                }
                let ok = tv.string == "привіт " && layouts.current()?.id == ua.id
                total += 1
                if !ok {
                    bad += 1; if !diagnostic { failed += 1 }
                    out.append("# \(name) повтор \(r): довжина на екрані \(tv.string.count), очікувалось 7; розкладка UA: \(layouts.current()?.id == ua.id)")
                    out += (lines + pipe).map { l in l.replacingOccurrences(of: #"t=(\d+\.\d)"#, with: "t=+$1", options: .regularExpression) }
                    if let a = own.first, let z = own.last {
                        out.append("own-events count=\(own.count) first stamp t=+\(f(a.stamp)) recv t=+\(f(a.recv)) last stamp t=+\(f(z.stamp)) recv t=+\(f(z.recv))")
                    } else { out.append("own-events count=0") }
                    out.append("")
                }
            }
            print("\(bad == 0 ? "OK  " : (diagnostic ? "DIAG" : "FAIL")) швидко \(name): збоїв \(bad)/\(reps)")
            print("     затримки (мс), клавіш \(toStamp.count): stamp−pre p50=\(f(pct(toStamp, 0.5))) p99=\(f(pct(toStamp, 0.99))) max=\(f(toStamp.max() ?? 0)) >5=\(toStamp.filter { $0 > 5 }.count) >15=\(toStamp.filter { $0 > 15 }.count) | recv−stamp p50=\(f(pct(toRecv, 0.5))) p99=\(f(pct(toRecv, 0.99))) max=\(f(toRecv.max() ?? 0)) >5=\(toRecv.filter { $0 > 5 }.count) >15=\(toRecv.filter { $0 > 15 }.count); повторів з розбіжністю кількості подій: \(missing)")
        }
        for gap in [0.0, 0.001, 0.003, 0.006, 0.012] { run("gap=\(gap)", gap: gap, reps: n) }
        run("діагностика: затримка головного потоку 60 мс після 5-ї літери", gap: 0.003, stallAfter: 5, stall: 0.06, reps: n, diagnostic: true)
        run("діагностика: затримка 120 мс після 4-ї літери", gap: 0.003, stallAfter: 4, stall: 0.12, reps: n, diagnostic: true)
        if !out.isEmpty { try? out.joined(separator: "\n").write(to: traceURL, atomically: true, encoding: .utf8); print("сліди збоїв: \(traceURL.path)") }
        print("fast: \(total) прогонів, обов'язкових збоїв \(failed)")
        if let o = orig { layouts.select(o) }
        try? FileManager.default.removeItem(at: e2eData)
        exit(failed == 0 ? 0 : 1)
    }

    /// M6.4 (`UASWITCH_E2E_ONLY=m64`): лише сценарії російської й білоруської розкладок у власному вікні. Розкладки RU/BE й Polish Pro
    /// вмикає та потім вимикає `tools/e2e-m64/run.sh`; сам тест їх тільки вибирає. Буфер обміну, справжні налаштування й списки не використовуються.
    func runM64() {
        var skips = 0, unexpected = 0, passes = 0
        /// `expected` — пропуск через відому поведінку macOS; будь-який інший провалює прогін.
        func skip(_ name: String, _ why: String, expected: Bool = false) {
            skips += 1; if !expected { unexpected += 1 }
            print("SKIP \(name): \(why)\(expected ? " (очікуваний)" : " (неочікуваний)")")
        }
        func check(_ name: String, _ got: String, _ want: String, _ l: Layouts.Source? = nil) {
            let before = fails; expect(name, got, want, layout: l); if fails == before { passes += 1 }
        }
        func src(_ n: String) -> Layouts.Source? {
            guard let s = Layouts.installed("com.apple.keylayout." + n) else { return nil }
            layouts.select(s); pump(0.3)
            return layouts.current()?.id == s.id ? s : nil
        }
        /// Набір тексту клавішами конкретної розкладки (який символ дає клавіша — з її карти).
        func typeIn(_ l: Layouts.Source, _ text: String) {
            for ch in text {
                if ch == " " { key(49); continue }
                guard let k = Layouts.charKeys.first(where: { layouts.char(key: $0, shift: false, caps: false, in: l) == ch }) else { fails += 1; print("FAIL немає клавіші для «\(ch)»"); continue }
                key(CGKeyCode(k))
            }
        }
        func begin(_ l: Layouts.Source, other: Bool = true, uaInRu: Bool = false) {
            fresh(l); m.fixOtherCyrillic = other; m.fixUaInRu = uaInRu; m.paused = false; m.autoMode = true; m.skipPasswords = true
        }
        let ru = src("Russian"), ruWin = src("RussianWin"), phonetic = src("Russian-Phonetic"), be = src("Byelorussian")
        for (name, l) in [("Russian", ru), ("RussianWin", ruWin), ("Russian-Phonetic", phonetic), ("Byelorussian", be)] {
            guard let l else { skip("\(name): усі сценарії", "розкладку не вдалося вибрати"); continue }
            begin(l); type("hello "); pump(0.7)
            check("\(name): клавіші hello → EN", tv.string, "hello ", us)
            begin(l, uaInRu: true); type("ghbdsn "); pump(0.7)
            if name == "Russian-Phonetic" { check("\(name): клавіші ghbdsn (без ы/э/ъ/ё) не чіпаємо", tv.string, "гчбдсн ", l) }
            else { check("\(name): клавіші ghbdsn, FixUaInRu → UA", tv.string, "привіт ", ua) }
        }
        if let ru {
            begin(ru); type("ghbdsn "); pump(0.7)
            check("RU: FixUaInRu вимкнено (стандарт) — «привыт» лишається", tv.string, "привыт ", ru)
            begin(ru, uaInRu: true)
            for w in ["привет", "спасибо", "стороны", "этот", "сегодня", "объект", "был"] { typeIn(ru, w + " "); pump(0.35) }
            pump(0.4)
            check("RU: справжні російські слова без змін", tv.string, "привет спасибо стороны этот сегодня объект был ", ru)
            begin(ru, other: false, uaInRu: false); type("hello "); pump(0.7)
            check("RU: обидва вимкнені — hello не чіпаємо", tv.string, "руддщ ", ru)
            begin(ru, other: false, uaInRu: false); type("ghbdsn "); pump(0.7)
            check("RU: обидва вимкнені — ghbdsn не чіпаємо", tv.string, "привыт ", ru)

            begin(ru); type("hello "); pump(0.7); check("Backspace: передумова", tv.string, "hello ", us)
            key(51); pump(0.7)
            check("Backspace повертає «руддщ » і RU", tv.string, "руддщ ", ru)
            check("Backspace: слово у винятках (тимчасовий список)", String(m.exceptions.contains("руддщ")), "true")
            tv.string = ""; m.resetAll(); setLayout(ru); typeIn(ru, "руддщ "); pump(0.7)
            check("після скасування слово-виняток не виправляється", tv.string, "руддщ ", ru)

            begin(ru, uaInRu: true); type("ghbdsn "); pump(0.7); check("Backspace UA: передумова", tv.string, "привіт ", ua)
            key(51); pump(0.7)
            check("Backspace повертає «привыт » і RU", tv.string, "привыт ", ru)

            begin(ru); type("hello "); pump(0.7); shiftTap(); shiftTap(); pump(0.7)
            check("подвійний Shift повертає «руддщ » і RU", tv.string, "руддщ ", ru)
            begin(ru, uaInRu: true); type("ghbdsn "); pump(0.7); shiftTap(); shiftTap(); pump(0.7)
            check("подвійний Shift повертає «привыт » і RU", tv.string, "привыт ", ru)

            begin(us); type("hello "); pump(0.5); setLayout(ru); type("hello "); pump(0.7)
            check("RespectManual: перше слово після ручного перемикання не чіпаємо", tv.string, "hello руддщ ", ru)
            type("hello "); pump(0.7)
            check("RespectManual: друге слово виправляється", tv.string, "hello руддщ hello ", us)

            begin(ru); m.paused = true; type("hello "); pump(0.7)
            check("ручна пауза: не чіпаємо", tv.string, "руддщ ", ru)
            m.paused = false

            m.resetAll(); win.makeFirstResponder(secure); secure.stringValue = ""; layouts.select(ru); pump(0.4)
            if layouts.current()?.id != ru.id { skip("поле пароля з RU", "macOS не дозволяє російську розкладку в захищеному полі (розкладка після фокуса: \(layouts.current()?.id ?? "?"))", expected: true) }
            else {
                let on = IsSecureEventInputEnabled(); type("hello "); pump(0.7)
                check("поле пароля (SecureInput=\(on)): не чіпаємо", secure.stringValue, "руддщ ", ru)
            }
            secure.stringValue = ""; win.makeFirstResponder(tv); pump(0.2)
        }
        // регресія UA/EN
        begin(us, uaInRu: true); type("ghbdsn "); pump(0.7); check("регресія: EN→UA", tv.string, "привіт ", ua)
        begin(ua, uaInRu: true); type("hello "); pump(0.7); check("регресія: UA→EN", tv.string, "hello ", us)
        begin(us, uaInRu: true); type("hello world "); pump(0.7); check("регресія: правильний англійський текст", tv.string, "hello world ", us)
        begin(ua, uaInRu: true); typeUa("привіт "); pump(0.7); check("регресія: правильний український текст", tv.string, "привіт ", ua)
        if let pl = src("PolishPro") {
            begin(pl, uaInRu: true); type("hello ghbdsn "); pump(0.8)
            check("Polish Pro: нічого не чіпаємо", tv.string, "hello ghbdsn ", pl)
        } else { skip("Polish Pro", "розкладку не вдалося вибрати") }

        m.paused = true; m.resetAll()
        if let o = orig { layouts.select(o); pump(0.2) }
        try? FileManager.default.removeItem(at: e2eData)
        print("M6.4 E2E: PASS \(passes), FAIL \(fails), SKIP \(skips) (неочікуваних \(unexpected))")
        exit(e2eExitCode(fails: fails, unexpectedSkips: unexpected))
    }

    /// M6.5 (`UASWITCH_E2E_ONLY=m65`): «Мова для програми» й fullscreen. Без синтетичних клавіш. Справжні: вікно й його перехід
    /// у fullscreen, список вікон і дисплеїв, таймер гейта, перемикання UA/US через TIS. Підмінено: пробник рахує власне вікно
    /// (production власний процес пропускає), bundle id і сповіщення про активацію (`appActivated` викликається напряму).
    func runM65() {
        var passes = 0
        func check(_ name: String, _ ok: Bool, _ detail: String = "") {
            if ok { passes += 1 } else { fails += 1 }
            print("\(ok ? "OK  " : "FAIL") \(name) \(detail)")
        }
        let id = "ua.uaswitch.e2e.window"
        var probes = 0
        m.frontBundleID = { id }
        m.appLanguages = AppLanguages([(id, .ua)])
        m.startFullScreenWatch()
        m.fullScreenGate.probe = { probes += 1; return FullScreen.isFullScreen(frontPID: getpid(), windows: FullScreen.systemWindows(), displays: FullScreen.systemDisplays()) }
        win.styleMask = [.titled, .resizable]; win.collectionBehavior = [.fullScreenPrimary]
        func lay() -> String { layouts.current()?.id ?? "?" }
        func short() -> String { lay().replacingOccurrences(of: "com.apple.keylayout.", with: "") }
        func wait(_ seconds: Double, until: () -> Bool) -> Bool {
            let end = Date().addingTimeInterval(seconds)
            while Date() < end { if until() { return true }; pump(0.02) }
            return until()
        }
        func activate() { m.appActivated(bundleID: id) }
        var entered = 0, exited = 0
        let o1 = NotificationCenter.default.addObserver(forName: NSWindow.didEnterFullScreenNotification, object: win, queue: nil) { _ in entered += 1 }
        let o2 = NotificationCenter.default.addObserver(forName: NSWindow.didExitFullScreenNotification, object: win, queue: nil) { _ in exited += 1 }
        defer { NotificationCenter.default.removeObserver(o1); NotificationCenter.default.removeObserver(o2) }

        setLayout(us); pump(0.8)
        check("передумова: звичайне вікно, автопаузи немає, розкладка US", !m.autoPaused && lay() == us.id && probes > 0, "пробників \(probes)")
        let t0 = Date(); activate()
        let applied = wait(2) { lay() == ua.id }
        check("звичайне вікно: мову застосовано", applied, "за \(Int(Date().timeIntervalSince(t0) * 1000)) мс")

        setLayout(us); win.toggleFullScreen(nil)
        if !wait(6, until: { entered == 1 && m.autoPaused }) {
            print("SKIP fullscreen-сценарії: вікно не увійшло у fullscreen чи гейт його не визначив (entered=\(entered), autoPaused=\(m.autoPaused))")
        } else {
            check("fullscreen: гейт увімкнув автопаузу за справжньою геометрією вікна", true)
            activate(); pump(1.5)
            check("вхід (вікно вже fullscreen): мову не застосовано", lay() == us.id && m.autoPaused, short())
            // вихід без активації: мова задається один раз при активації, сам вихід її не перемикає
            exited = 0; win.toggleFullScreen(nil)
            let out = wait(6) { exited == 1 && !m.autoPaused }; pump(1.0)
            check("вихід без нової активації: автопаузу знято, мову не перемкнуто", out && lay() == us.id, short())
            activate()
            check("активація після виходу: мову застосовано", wait(2) { lay() == ua.id }, short())
            // переходи з активацією на самому початку анімації: лише спостереження
            setLayout(us); entered = 0; win.toggleFullScreen(nil); activate()
            _ = wait(6) { entered == 1 && m.autoPaused }; pump(0.5)
            print("INFO вхід з активацією на початку анімації: мову \(lay() == ua.id ? "ЗАСТОСОВАНО (перший пробник ще негативний)" : "не застосовано"); автопауза=\(m.autoPaused)")
            setLayout(us); exited = 0; win.toggleFullScreen(nil); activate()
            _ = wait(6) { exited == 1 && !m.autoPaused }; pump(1.0)
            print("INFO вихід з активацією на початку анімації: мову \(lay() == ua.id ? "застосовано" : "не застосовано (вікно ще визначалось як fullscreen)"); автопауза=\(m.autoPaused)")
        }
        m.appLanguages = AppLanguages(); m.paused = true; m.stop()
        if let o = orig { layouts.select(o); pump(0.3) }
        try? FileManager.default.removeItem(at: e2eData)
        print("M6.5 E2E: PASS \(passes), FAIL \(fails)")
        exit(fails == 0 && passes >= 6 ? 0 : 1)
    }

    DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
        // Запобіжник: синтетичні клавіші йдуть у фронтальну програму — друкуємо лише коли наше вікно справді активне.
        for _ in 0..<20 where !(NSApp.isActive && win.isKeyWindow) { NSApp.activate(ignoringOtherApps: true); win.makeKeyAndOrderFront(nil); pump(0.1) }
        guard NSApp.isActive, win.isKeyWindow else { log("e2e: вікно не стало активним — нічого не друкую"); exit(4) }
        if ProcessInfo.processInfo.environment["UASWITCH_E2E_ONLY"] == "fast" { runFast(); return }
        if ProcessInfo.processInfo.environment["UASWITCH_E2E_ONLY"] == "m64" { runM64(); return }
        if ProcessInfo.processInfo.environment["UASWITCH_E2E_ONLY"] == "m65" { Timer.scheduledTimer(withTimeInterval: 0, repeats: false) { _ in runM65() }; return } // поза блоком головної черги: інакше перехід у fullscreen не завершується
        // `UASWITCH_E2E_ONLY=section24`: лише секція 24 (подвійний Ctrl) з тією самою ініціалізацією (ізольований домен налаштувань, restart, підміна активної програми).
        let only25 = ProcessInfo.processInfo.environment["UASWITCH_E2E_ONLY"] == "section25"
        // `UASWITCH_E2E_ONLY=section26`: лише секція 26 (послідовне виправлення, M5.6); секції 24 і 25 у цьому режимі не виконуються.
        let only26 = ProcessInfo.processInfo.environment["UASWITCH_E2E_ONLY"] == "section26"
        let only24 = ["section24", "section25", "section26", "ctrlprobe"].contains(ProcessInfo.processInfo.environment["UASWITCH_E2E_ONLY"] ?? "")
        if only24 { print(only26 ? "e2e: ізольований запуск секції 26" : "e2e: ізольований запуск секції 24") }
        if !only24 {
        // 1. Автоматичне UA: ghbdsn␣ у US → привіт␣, розкладка → UA
        fresh(us); type("ghbdsn "); pump(0.5)
        expect("авто EN→UA ghbdsn", tv.string, "привіт ", layout: ua)
        // 2. Автоматичне EN: слово «hello», набране клавішами у UA-розкладці (руддщ) → hello
        fresh(ua); type("hello "); pump(0.5)
        expect("авто UA→EN руддщ", tv.string, "hello ", layout: us)
        // 3. Правильний текст не чіпаємо (обидві мови)
        fresh(us); type("hello world "); pump(0.4)
        expect("англ. текст у EN не чіпати", tv.string, "hello world ", layout: us)
        // 4. Кілька слів: дякую + як справи, друге слово без помилки
        fresh(us); type("lzre. ghbdsn "); pump(0.7)
        expect("два слова", tv.string, "дякую привіт ", layout: ua)
        // 5. Апостроф: vzcj␣ у UA-розкладці = «мясо» → «м'ясо»
        fresh(ua); type("vzcj "); pump(0.5)
        expect("апостроф мясо→м'ясо", tv.string, "м'ясо ")
        // 6. Ручне: ghbdsn (без пробілу) + подвійний Shift → привіт; ще раз → ghbdsn (повернення)
        fresh(us); m.earlySwitch = false; type("ghbdsn"); pump(0.1); shiftTap(); shiftTap(); pump(0.5)
        expect("ручне подвійний Shift", tv.string, "привіт", layout: ua)
        shiftTap(); shiftTap(); pump(0.5)
        expect("ручне ще раз = назад", tv.string, "ghbdsn", layout: us)
        m.earlySwitch = true
        // 7. Ручне, коли авто вимкнено (слово не виправилось саме)
        fresh(us); m.autoMode = false; type("ghbdsn"); pump(0.1); shiftTap(); shiftTap(); pump(0.4); type(" "); pump(0.2)
        expect("ручне при вимкненому авто", tv.string, "привіт ", layout: ua)
        m.autoMode = true
        // 8. Скасування автовиправлення: авто → подвійний Shift повертає
        fresh(us); type("ghbdsn "); pump(0.5); shiftTap(); shiftTap(); pump(0.5)
        expect("скасування авто подвійним Shift", tv.string, "ghbdsn ", layout: us)
        // 9. Захищене поле (NSSecureTextField вмикає системний Secure Input): нічого не виправляємо
        m.resetAll(); win.makeFirstResponder(secure); setLayout(us); pump(0.3)
        let secureOn = IsSecureEventInputEnabled()
        type("ghbdsn "); pump(0.5)
        expect("поле пароля: текст не чіпано (SecureInput=\(secureOn))", secure.stringValue, "ghbdsn ", layout: us)
        shiftTap(); shiftTap(); pump(0.3)
        expect("поле пароля: ручне теж не чіпає", secure.stringValue, "ghbdsn ")
        // 10. Раннє виправлення: на 4-й літері слово вже змінено, решту набираємо в новій розкладці, пробіл нічого не ламає
        fresh(us); type("ghbd"); pump(0.5)
        expect("рання EN→UA: після 4 літер", tv.string, "прив", layout: ua)
        type("sn"); pump(0.3)
        expect("рання EN→UA: слово дописано", tv.string, "привіт", layout: ua)
        type(" "); pump(0.4)
        expect("рання EN→UA: після пробілу", tv.string, "привіт ", layout: ua)
        fresh(ua); type("hello"); pump(0.5)
        expect("рання UA→EN руддщ", tv.string, "hello", layout: us)
        // 10b. Швидкий набір під час ранньої заміни: літери, що вже в черзі, не мають ламати слово (по 3 повтори на темп)
        for gap in [0.0, 0.001, 0.003, 0.006, 0.012] {
            for r in 1...3 {
                fresh(us); typeFast("ghbdsn", gap: gap); pump(0.6)
                expect("швидко EN→UA gap=\(gap) #\(r)", tv.string, "привіт", layout: ua)
            }
        }
        for r in 1...3 {
            fresh(ua); typeFast("hello ", gap: 0); pump(0.6)
            expect("швидко UA→EN з пробілом #\(r)", tv.string, "hello ", layout: us)
        }
        // 10c. Перемикання розкладки запізнилось (імітуємо: після заміни розкладка ще стара): хвіст дописується правильно (аналог FixTail)
        fresh(us); type("ghbd"); pump(0.12) // вікно запізнілих літер після заміни — 0.5 с, тож не чекаємо довше
        expect("запізнення: після 4 літер", tv.string, "прив", layout: ua)
        let tail0 = m.stats.tail
        layouts.select(us); pump(0.05); type("sn"); pump(0.5)
        expect("запізнення: хвіст «sn» дописано в UA", tv.string, "привіт", layout: ua)
        expect("запізнення: спрацював саме дописування хвоста", String(m.stats.tail - tail0), "1")
        type("!"); pump(0.3)
        fresh(us); type("ghbd"); pump(0.12); layouts.select(us); pump(0.05); typeFast("sn ", gap: 0.004); pump(0.6)
        expect("запізнення + пробіл одразу", tv.string, "привіт ", layout: ua)
        fresh(ua); type("hell"); pump(0.12); layouts.select(ua); pump(0.05); type("o"); pump(0.5)
        expect("запізнення UA→EN", tv.string, "hello", layout: us)
        // 10d. Продовження слова й ручне перемикання в обидва боки, без змішування символів
        fresh(us); type("ghbdsn"); pump(0.5)
        expect("ручне: слово після раннього", tv.string, "привіт", layout: ua)
        shiftTap(); shiftTap(); pump(0.5)
        expect("ручне UA→EN: усе слово", tv.string, "ghbdsn", layout: us)
        shiftTap(); shiftTap(); pump(0.5)
        expect("ручне EN→UA: усе слово", tv.string, "привіт", layout: ua)
        fresh(us); type("ghbd"); pump(0.5); shiftTap(); shiftTap(); pump(0.5)
        expect("ручне посеред слова: повернуто префікс", tv.string, "ghbd", layout: us)
        type("sn"); pump(0.5)
        expect("ручне посеред слова: допис без повторного авто", tv.string, "ghbdsn", layout: us)
        shiftTap(); shiftTap(); pump(0.5)
        expect("ручне посеред слова: усе слово в UA", tv.string, "привіт", layout: ua)
        type(" "); pump(0.4)
        expect("ручне посеред слова: пробіл нічого не ламає", tv.string, "привіт ", layout: ua)
        fresh(ua); type("hell"); pump(0.5); shiftTap(); shiftTap(); pump(0.5)
        expect("ручне посеред слова UA: префікс назад", tv.string, "рудд", layout: ua)
        type("o"); pump(0.4); shiftTap(); shiftTap(); pump(0.5)
        expect("ручне UA: після допису все слово в EN", tv.string, "hello", layout: us)
        // 10f. Коми (CommaRules): окремий перемикач; правила й винятки з Windows
        fresh(ua); typeUa("знаю що "); pump(0.7)
        expect("кома: «знаю що» → «знаю, що»", tv.string, "знаю, що ", layout: ua)
        fresh(ua); typeUa("знаю де він "); pump(0.7)
        expect("кома: «знаю де він» → «знаю, де він»", tv.string, "знаю, де він ")
        fresh(ua); typeUa("місто в якому "); pump(0.7)
        expect("кома: «місто в якому» → «місто, в якому»", tv.string, "місто, в якому ")
        fresh(ua); typeUa("такий як я тому що "); pump(0.7)
        expect("кома: винятки «такий як я», «тому що» без коми", tv.string, "такий як я тому що ")
        fresh(ua); m.autoComma = false; typeUa("знаю що "); pump(0.7); m.autoComma = true
        expect("кома: перемикач вимкнено", tv.string, "знаю що ")
        fresh(ua); typeUa("знаю що "); pump(0.7); shiftTap(); shiftTap(); pump(0.5)
        expect("кома + подвійний Shift: слово стає EN, кома лишається", tv.string, "знаю, " + layouts.convertText("що") + " ", layout: us)
        // Гілка 1 — ранню заміну дочекались ДО пробілу (до 1 с): тоді слово вже AutoConverted і після пробілу ставиться кома
        fresh(ua); typeUa("знаю "); let rm0 = m.respectManual; m.respectManual = false; setLayout(us) // перевіряємо ранню заміну й кому, а не RespectManual (його — блок 17)
        let a0 = m.stats.auto, c0 = m.stats.comma
        type(layouts.convertText("якщо"))
        let early = NSDate().addingTimeInterval(1)
        while Date() < early as Date, tv.string != "знаю якщо" { pump(0.02) }
        expect("рання заміна підтверджена до пробілу", tv.string, "знаю якщо", layout: ua)
        expect("рання заміна: рівно одна автозаміна, коми ще немає", "\(m.stats.auto - a0) \(m.stats.comma - c0)", "1 0")
        type(" "); pump(0.7)
        expect("кома після раннього виправлення: «знаю, якщо»", tv.string, "знаю, якщо ", layout: ua)
        expect("рання гілка: автозамін 1, ком 1", "\(m.stats.auto - a0) \(m.stats.comma - c0)", "1 1")
        m.respectManual = rm0
        // Гілка 2 — швидкий набір без паузи: пробіл приходить раніше за дебаунс раннього виправлення, слово конвертується після пробілу.
        // Як у Windows (AutoCheckCore), конвертація і кома в одному проході взаємовиключні — коми немає
        fresh(ua); typeUa("знаю "); let rm1 = m.respectManual; m.respectManual = false; setLayout(us)
        let a1 = m.stats.auto, c1 = m.stats.comma
        typeFast(layouts.convertText("якщо") + " ", gap: 0); pump(0.8)
        expect("швидкий набір без паузи: конвертація після пробілу, без коми", tv.string, "знаю якщо ", layout: ua)
        expect("швидка гілка: автозамін 1, ком 0", "\(m.stats.auto - a1) \(m.stats.comma - c1)", "1 0")
        m.respectManual = rm1
        // «zrof» — це «якща», не слово: розкладку посеред тексту змінили, а слово не чіпаємо (контекст між словами зберігається)
        fresh(ua); typeUa("знаю "); setLayout(us); type("zrof "); pump(0.8)
        expect("зміна розкладки між словами: не слово «zrof» лишається", tv.string, "знаю zrof ", layout: us)
        // 10g. Пробіл після розділового знака
        fresh(ua); typeUa("Привіт,як "); pump(0.7)
        expect("пробіл після коми: «Привіт,як» → «Привіт, як»", tv.string, "Привіт, як ")
        fresh(ua); m.spaceAfterPunct = false; typeUa("Привіт,як "); pump(0.7); m.spaceAfterPunct = true
        expect("пробіл після коми: перемикач вимкнено", tv.string, "Привіт,як ")
        // 10h. Caps Lock і дві великі літери
        fresh(ua); typeCaps("ghbdsn "); pump(0.7)
        expect("Caps Lock: «пРИВІТ» → «Привіт»", tv.string, "Привіт ", layout: ua)
        fresh(us); typeCaps("hello "); pump(0.7)
        expect("Caps Lock EN: «hELLO» → «Hello»", tv.string, "Hello ", layout: us)
        fresh(us); m.fixCaps = false; typeCaps("hello "); pump(0.7); m.fixCaps = true
        expect("Caps Lock: перемикач вимкнено", tv.string, "hELLO ")
        // Shift+Caps = велика літера (macOS): усе слово великими — це не «пРИВІТ», не чіпаємо
        fresh(ua); typeCaps("ghbdsn ", capsFrom: 0, shiftFirst: true); pump(0.7)
        expect("Caps Lock з Shift: «ПРИВІТ» не чіпає", tv.string, "ПРИВІТ ", layout: ua)
        fresh(us); typeCaps("hello ", capsFrom: 0); pump(0.7)
        expect("Caps Lock з самого початку: «HELLO» не чіпає", tv.string, "HELLO ", layout: us)
        fresh(ua); type("GHbdsn "); pump(0.7)
        expect("дві великі: «ПРивіт» → «Привіт»", tv.string, "Привіт ", layout: ua)
        fresh(us); type("HEllo "); pump(0.7)
        expect("дві великі EN: «HEllo» → «Hello»", tv.string, "Hello ")
        fresh(us); m.fixTwoCaps = false; type("HEllo "); pump(0.7); m.fixTwoCaps = true
        expect("дві великі: перемикач вимкнено", tv.string, "HEllo ")
        fresh(us); type("PFMEA NCR "); pump(0.6)
        expect("абревіатури не чіпає", tv.string, "PFMEA NCR ")
        // 10i. Велика літера на початку речення
        fresh(ua); typeUa("Як справи. добре "); pump(0.7)
        expect("речення UA: після крапки велика", tv.string, "Як справи. Добре ", layout: ua)
        fresh(us); type("How are you? fine "); pump(0.7)
        expect("речення EN: після «?» велика", tv.string, "How are you? Fine ")
        fresh(ua); typeUa("Київ вул. добре "); pump(0.7)
        expect("речення: після скорочення «вул.» без великої", tv.string, "Київ вул. добре ")
        fresh(us); m.sentenceCaps = false; type("How are you? fine "); pump(0.7); m.sentenceCaps = true
        expect("речення: перемикач вимкнено", tv.string, "How are you? fine ")
        fresh(us); type("Hello. ghbdsn "); pump(0.8)
        expect("рання + велика літера на початку речення", tv.string, "Hello. Привіт ", layout: ua)
        // 10j. Ручне перемикання скасовує саме те, що зробила автоматика
        fresh(us); type("How are you? fine "); pump(0.7); shiftTap(); shiftTap(); pump(0.5)
        expect("подвійний Shift після великої літери: повертає малу, мова та сама", tv.string, "How are you? fine ", layout: us)
        fresh(us); type("How are you? ghbdsn "); pump(0.9); shiftTap(); shiftTap(); pump(0.5)
        expect("подвійний Shift після раннього + великої: усе назад", tv.string, "How are you? ghbdsn ", layout: us)
        // Захист: у полі пароля правила ком і регістру не діють
        m.resetAll(); win.makeFirstResponder(secure); secure.stringValue = ""; setLayout(ua); pump(0.3)
        typeUa("Як справи. добре "); pump(0.6)
        expect("поле пароля: ком і регістру не чіпає", secure.stringValue, "Як справи. добре ")
        win.makeFirstResponder(tv)
        // 10k. Слова-винятки: заблоковані слова не змінюють розкладку (списки — у тимчасовій теці)
        fresh(us); m.earlySwitch = false; type("ghbdsn "); pump(0.6)
        expect("контроль без винятку: «ghbdsn» → «привіт»", tv.string, "привіт ", layout: ua)
        fresh(us); m.earlySwitch = false; m.exceptions.add("ghbdsn"); type("ghbdsn "); pump(0.6)
        expect("виняток: «ghbdsn» не змінює розкладку", tv.string, "ghbdsn ", layout: us)
        m.earlySwitch = true
        fresh(us); m.exceptions.add("ghbd"); type("ghbdsn"); pump(0.5)
        expect("виняток-префікс (4+ літери) блокує раннє виправлення", tv.string, "ghbdsn", layout: us)
        type(" "); pump(0.5)
        expect("виняток-префікс блокує й виправлення після пробілу", tv.string, "ghbdsn ", layout: us)
        fresh(us); m.exceptions.add("ghbdtn"); type("ghbd"); pump(0.5)
        expect("раннє виправлення чекає, поки набране є початком винятку (M9.6 G)", tv.string, "ghbd", layout: us)
        type("sn"); pump(0.5)
        expect("набране розійшлось із винятком — раннє виправлення діє", tv.string, "привіт", layout: ua)
        fresh(ua); m.exceptions.add("добре"); typeUa("Як справи. добре "); pump(0.7)
        expect("виняток не забороняє велику літеру на початку речення", tv.string, "Як справи. Добре ", layout: ua)
        fresh(ua); m.exceptions.add("що"); typeUa("знаю що "); pump(0.7)
        expect("виняток не забороняє кому", tv.string, "знаю, що ", layout: ua)
        fresh(us); m.exceptions.add("hello"); typeCaps("hello "); pump(0.7)
        expect("виняток забороняє виправлення Caps Lock", tv.string, "hELLO ", layout: us)
        // 10l. Примусовий переклад
        fresh(ua); type("gta "); pump(0.6)
        expect("контроль без списку: «пеф» (клавіші gta) не чіпає", tv.string, "пеф ", layout: ua)
        fresh(ua); m.force.add("gta"); type("gta "); pump(0.6)
        expect("примусово: запис «gta» → «пеф» у UA стає «gta»", tv.string, "gta ", layout: us)
        fresh(ua); m.force.add("пеф"); type("gta "); pump(0.6)
        expect("примусово: запис «пеф» (як набрано) → «gta»", tv.string, "gta ", layout: us)
        fresh(ua); m.force.add("gta"); m.exceptions.add("пеф"); type("gta "); pump(0.6)
        expect("виняток сильніший за примусовий список", tv.string, "пеф ", layout: ua)
        fresh(us); m.force.add("gta"); type("gta "); pump(0.6) // лише «gta»: у Windows запис «пеф» теж спрацював би на «gta» в EN (Contains(alt))
        expect("правильно набране «gta» в EN не стає «пеф»", tv.string, "gta ", layout: us)
        // 10m. Скасування автовиправлення подвійним Shift і виняток (прапорець за замовчуванням увімкнений, як у Windows)
        fresh(us); m.earlySwitch = false; m.undoAddsException = false; type("ghbdsn "); pump(0.6); shiftTap(); shiftTap(); pump(0.5)
        expect("скасування з вимкненим прапорцем слово у винятки НЕ додає", String(m.exceptions.contains("ghbdsn")), "false")
        fresh(us); m.earlySwitch = false; type("ghbdsn "); pump(0.6); shiftTap(); shiftTap(); pump(0.5)
        expect("скасування: слово повернуте", tv.string, "ghbdsn ", layout: us)
        expect("скасування за замовчуванням додає слово у винятки (як у Windows)", String(m.exceptions.contains("ghbdsn")), "true")
        m.earlySwitch = true // два попередні сценарії вимикали раннє виправлення — повертаємо для наступних
        let reread = WordList(dir: m.exceptions.url.deletingLastPathComponent(), file: "exceptions.txt", header: WordList.exceptionsHeader)
        expect("виняток записано у файл (зберігається між запусками)", String(reread.contains("ghbdsn")), "true")
        fresh(us, keepLists: true); type("ghbdsn "); pump(0.6)
        expect("засвоєне слово далі не виправляється", tv.string, "ghbdsn ", layout: us)
        fresh(us); type("ghbd"); pump(0.5); shiftTap(); shiftTap(); pump(0.5)
        expect("скасування раннього виправлення: слово назад", tv.string, "ghbd", layout: us)
        expect("скасування раннього виправлення запам'ятовує префікс", String(m.exceptions.contains("ghbd")), "true")
        fresh(us); type("How are you? fine "); pump(0.7); shiftTap(); shiftTap(); pump(0.5)
        expect("скасування лише великої літери слово у винятки не додає", String(m.exceptions.contains("fine")), "false")
        fresh(us)
        // 10e. Зміна фокуса без кліку й клавіші, поки заміна ще відкладена (earlyTimer / tailTimer): нічого не має потрапити в нове поле
        fresh(us); type("ghbd"); win.makeFirstResponder(tv2); pump(0.4)
        expect("фокус змінився до ранньої заміни: старе поле", tv.string, "ghbd")
        expect("фокус змінився до ранньої заміни: нове поле порожнє", tv2.string, "")
        fresh(us); type("ghbd"); pump(0.12); layouts.select(us); pump(0.05); type("sn"); win.makeFirstResponder(tv2); pump(0.4)
        expect("фокус змінився до дописування хвоста: нове поле порожнє", tv2.string, "")
        expect("фокус змінився до дописування хвоста: старе поле лишилось як було", tv.string, "привsn")
        // Клік мишею (власне вікно, у друге поле) скидає слово: відкладена заміна не виконується
        fresh(us); type("ghbd")
        let sh = NSScreen.screens[0].frame.height
        let p2 = win.convertPoint(toScreen: tv2.convert(NSPoint(x: 100, y: 20), to: nil))
        for down in [true, false] {
            requireActive()
            // клік лише всередині власного вікна
            guard win.frame.contains(p2) else { log("e2e: точка кліку поза вікном тесту"); exit(4) }
            let e = CGEvent(mouseEventSource: nil, mouseType: down ? .leftMouseDown : .leftMouseUp, mouseCursorPosition: CGPoint(x: p2.x, y: sh - p2.y), mouseButton: .left)
            // без pump між натисканням і відпусканням: отримавши mouseDown, NSTextView чекає mouseUp у власному циклі відстеження
            e?.post(tap: .cghidEventTap)
        }
        pump(0.44)
        expect("клік: старе поле без заміни", tv.string, "ghbd")
        expect("клік: нове поле порожнє", tv2.string, "")
        layouts.select(us); pump(0.1)
        // 11. Хибні спрацювання: правильні слова й назви в обох розкладках не змінюються
        fresh(us); type("stratoris uzhhorod hexcel kanban "); pump(0.6)
        expect("рання: англ. назви не чіпає", tv.string, "stratoris uzhhorod hexcel kanban ", layout: us)
        fresh(us); type("PFMEA GitHub iPhone "); pump(0.5)
        expect("рання: абревіатури/CamelCase не чіпає", tv.string, "PFMEA GitHub iPhone ", layout: us)
        fresh(ua); type(layouts.convertText("препрег автоклав закарпаття ")); pump(0.6)
        expect("рання: укр. слова в UA не чіпає", tv.string, "препрег автоклав закарпаття ", layout: ua)
        // 12. Подвійний Shift після раннього: повертає, і слово більше не виправляється саме (ні на льоту, ні після пробілу)
        fresh(us); type("ghbdsn"); pump(0.5); shiftTap(); shiftTap(); pump(0.5)
        expect("рання + подвійний Shift = назад", tv.string, "ghbdsn", layout: us)
        type(" "); pump(0.5)
        expect("після ручного повернення авто слово не чіпає", tv.string, "ghbdsn ", layout: us)
        // 13. Раннє вимкнено: до пробілу слово лишається, після пробілу виправляється як раніше
        fresh(us); m.earlySwitch = false; type("ghbdsn"); pump(0.5)
        expect("рання вимкнена: до пробілу без змін", tv.string, "ghbdsn", layout: us)
        type(" "); pump(0.5)
        expect("рання вимкнена: після пробілу як раніше", tv.string, "привіт ", layout: ua)
        m.earlySwitch = true
        // 14. Авто вимкнено повністю — раннє теж мовчить
        fresh(us); m.autoMode = false; type("ghbdsn"); pump(0.5)
        expect("авто вимкнене: рання не діє", tv.string, "ghbdsn", layout: us)
        m.autoMode = true
        // 16. Backspace одразу після автовиправлення скасовує його (BackspaceUndo у Windows)
        fresh(us); m.earlySwitch = false; type("ghbdsn "); pump(0.6); key(51); pump(0.6)
        expect("Backspace скасовує зміну розкладки: слово і пробіл як були", tv.string, "ghbdsn ", layout: us)
        expect("Backspace-скасування за замовчуванням додає виняток (UndoAddsException)", String(m.exceptions.contains("ghbdsn")), "true")
        key(51); pump(0.3)
        expect("наступний Backspace — звичайний", tv.string, "ghbdsn", layout: us)
        fresh(us); m.earlySwitch = false; m.undoAddsException = false; type("ghbdsn "); pump(0.6); key(51); pump(0.6)
        expect("Backspace-скасування з вимкненим прапорцем виняток не додає", String(m.exceptions.contains("ghbdsn")), "false")
        type(" "); pump(0.5)
        expect("після Backspace-скасування авто слово не чіпає", tv.string, "ghbdsn  ", layout: us)
        fresh(us); m.earlySwitch = false; type("ghbdsn "); pump(0.6); type("x"); key(51); pump(0.5)
        expect("Backspace після іншої клавіші — звичайний (скасування лише одразу)", tv.string, "привіт ", layout: ua)
        fresh(us); m.earlySwitch = false; m.backspaceUndo = false; type("ghbdsn "); pump(0.6); key(51); pump(0.5); m.backspaceUndo = true
        expect("перемикач вимкнено: Backspace звичайний", tv.string, "привіт", layout: ua)
        fresh(us); m.earlySwitch = false; type("hello "); pump(0.6); key(51); pump(0.4)
        expect("без автовиправлення Backspace працює як завжди", tv.string, "hello", layout: us)
        fresh(us); m.earlySwitch = false; type("ghbd"); pump(0.4); key(51); pump(0.4)
        expect("Backspace посеред слова — звичайний", tv.string, "ghb", layout: us)
        m.earlySwitch = true
        fresh(us); type("ghbd"); pump(0.5); key(51); pump(0.5)
        expect("Backspace після раннього виправлення повертає слово", tv.string, "ghbd", layout: us)
        type(" "); pump(0.5)
        expect("після скасування раннього авто слово не чіпає", tv.string, "ghbd ", layout: us)
        fresh(ua); typeUa("знаю що "); pump(0.7); key(51); pump(0.6)
        expect("Backspace скасовує кому", tv.string, "знаю що ", layout: ua)
        expect("скасування коми виняток не додає", String(m.exceptions.contains("що")), "false")
        fresh(ua); typeUa("Привіт,як "); pump(0.7); key(51); pump(0.6)
        expect("Backspace скасовує пробіл після коми", tv.string, "Привіт,як ", layout: ua)
        fresh(ua); type("vzcj "); pump(0.7); key(51); pump(0.6)
        expect("Backspace скасовує апостроф", tv.string, "мясо ", layout: ua)
        fresh(us); type("How are you? fine "); pump(0.7); key(51); pump(0.6)
        expect("Backspace скасовує велику літеру речення", tv.string, "How are you? fine ", layout: us)
        expect("велика літера речення виняток не додає", String(m.exceptions.contains("fine")), "false")
        fresh(us); m.earlySwitch = false; type("HEllo "); pump(0.7); key(51); pump(0.6)
        expect("Backspace скасовує «дві великі»", tv.string, "HEllo ", layout: us)
        m.earlySwitch = true
        m.resetAll(); win.makeFirstResponder(secure); secure.stringValue = ""; setLayout(us); pump(0.3)
        type("ghbdsn "); pump(0.6); key(51); pump(0.4)
        expect("поле пароля: Backspace звичайний, нічого не відновлює", secure.stringValue, "ghbdsn", layout: us)
        // 17. RespectManual: перше слово після ручної зміни розкладки не перекладається
        fresh(ua); typeUa("привіт "); pump(0.4); setLayout(us); type("ghbdsn "); pump(0.7)
        expect("ручна зміна мови: перше слово не перекладається", tv.string, "привіт ghbdsn ", layout: us)
        type("ghbdsn "); pump(0.7)
        expect("ручна зміна мови: друге слово вже перекладається", tv.string, "привіт ghbdsn привіт ", layout: ua)
        fresh(ua); typeUa("привіт "); pump(0.4); setLayout(us); type("ghbdsn"); pump(0.6)
        expect("ручна зміна мови: раннє виправлення мовчить", tv.string, "привіт ghbdsn", layout: us)
        fresh(ua); m.respectManual = false; typeUa("привіт "); pump(0.4); setLayout(us); type("ghbdsn "); pump(0.7)
        expect("перемикач вимкнено: перше слово перекладається", tv.string, "привіт привіт ", layout: ua)
        fresh(us); type("How are you? "); pump(0.4); setLayout(ua); typeUa("добре "); pump(0.7)
        expect("ручна зміна мови: велика літера речення все одно ставиться", tv.string, "How are you? Добре ", layout: ua)
        fresh(us); type("ghbdsn "); pump(0.7); type("hello "); pump(0.7)
        expect("автоматична зміна мови ручною не вважається", tv.string, "привіт hello ", layout: us)
        fresh(ua); typeUa("привіт "); pump(0.4); setLayout(us); type("ghbdsn "); pump(0.7); key(51); pump(0.4)
        expect("ручна зміна мови + Backspace без автодії: звичайний", tv.string, "привіт ghbdsn", layout: us)
        // 15. Поле пароля: раннє виправлення не діє
        m.resetAll(); win.makeFirstResponder(secure); secure.stringValue = ""; setLayout(us); pump(0.3)
        type("ghbdsn"); pump(0.5)
        expect("поле пароля: рання не чіпає", secure.stringValue, "ghbdsn", layout: us)
        m.resetAll(); win.makeFirstResponder(secure); secure.stringValue = ""; setLayout(us); pump(0.3)
        typeFast("ghbdsn", gap: 0); pump(0.6)
        expect("поле пароля: швидкий набір не чіпає", secure.stringValue, "ghbdsn", layout: us)
        // 18. Автозаміна (AutoReplace.cs): список задається тут, файл — у тимчасовій теці
        let dot = layouts.convertText("/") // що дає клавіша «/» в UA-розкладці (кінцевий знак після скорочення)
        fresh(ua); m.replacements.setAll([("спс", "дякую")]); typeUa("спс "); pump(0.6)
        expect("автозаміна UA: «спс » → «дякую »", tv.string, "дякую ", layout: ua)
        fresh(ua); m.replacements.setAll([("спс", "дякую")]); type("cgc/ "); pump(0.6)
        expect("автозаміна: кінцевий знак зберігається", tv.string, "дякую\(dot) ", layout: ua)
        fresh(ua); m.replacements.setAll([("спс", "дякую")]); typeUa("Спс "); pump(0.6)
        expect("автозаміна: Спс → Дякую (велика літера скорочення)", tv.string, "Дякую ", layout: ua)
        fresh(us); m.replacements.setAll([("спс", "дякую")]); type("cgc "); pump(0.6)
        expect("автозаміна: скорочення в іншій розкладці (EN) теж спрацьовує, розкладка не змінюється", tv.string, "дякую ", layout: us)
        fresh(us); m.replacements.setAll([(".дата", "{дата}")])
        let dBefore = AutoReplace.expand("{дата}"); type(".lfnf "); pump(0.6); let dAfter = AutoReplace.expand("{дата}")
        expect("автозаміна: .дата (набрано в EN) → поточна дата", [dBefore + " ", dAfter + " "].contains(tv.string) ? "дата" : tv.string, "дата")
        // вимкнення
        fresh(ua); m.replacements.setAll([("привіт", "вітаю")]); m.autoReplace = false; typeUa("привіт "); pump(0.6)
        expect("автозаміна вимкнена: слово не чіпається", tv.string, "привіт ", layout: ua)
        m.autoReplace = true; typeUa("привіт "); pump(0.6)
        expect("автозаміна знову ввімкнена", tv.string, "привіт вітаю ", layout: ua)
        fresh(ua); m.replacements.setAll([("спс", "дякую")]); m.autoMode = false; typeUa("спс "); pump(0.6)
        expect("автозаміна працює й при вимкненому автовиправленні", tv.string, "дякую ", layout: ua)
        m.autoMode = true
        fresh(ua); m.replacements.setAll([("спс", "дякую")]); m.autoReplace = false; m.autoMode = false; typeUa("спс "); pump(0.6)
        expect("обидва вимкнені: нічого не змінюється", tv.string, "спс ", layout: ua)
        m.autoMode = true; m.autoReplace = true
        // конфлікти й пріоритети
        fresh(us); m.earlySwitch = true; m.replacements.setAll([("ghbdsn", "hello world")]); type("ghbdsn "); pump(0.7)
        expect("пріоритет: автозаміна сильніша за переклад розкладки", tv.string, "hello world ", layout: us)
        fresh(us); m.replacements.setAll([("ghbdsn", "hi")]); type("ghbdsn"); pump(0.6)
        expect("пріоритет: поки набирається скорочення, раннє виправлення мовчить", tv.string, "ghbdsn", layout: us)
        type(" "); pump(0.6)
        expect("пріоритет: після пробілу скорочення замінюється", tv.string, "hi ", layout: us)
        fresh(us); m.replacements.setAll([("спс", "дякую")]); m.exceptions.add("спс"); type("cgc "); pump(0.6)
        expect("пріоритет: автозаміна сильніша за слово-виняток", tv.string, "дякую ", layout: us)
        fresh(ua); m.replacements.setAll([("що", "що саме")]); typeUa("знаю що "); pump(0.8)
        expect("пріоритет: після автозаміни кома не ставиться", tv.string, "знаю що саме ", layout: ua)
        fresh(us); m.replacements.setAll([("ty", "thank you")]); type("Hello? ty "); pump(0.7)
        expect("пріоритет: після автозаміни велика літера речення не ставиться", tv.string, "Hello? thank you ", layout: us)
        fresh(ua); m.replacements.setAll([("СПС", "перше"), ("спс", "друге")]); typeUa("спс "); pump(0.6)
        expect("конфлікт правил: однакові скорочення без урахування регістру — діє останнє", tv.string, "друге ", layout: ua)
        fresh(ua); m.replacements.setAll([("сп", "коротке"), ("спс", "довге")]); typeUa("спс "); pump(0.6)
        expect("конфлікт правил: скорочення-префікс не заважає довшому (точний збіг слова)", tv.string, "довге ", layout: ua)
        fresh(us); m.replacements.setAll([("спс", "дякую")]); type("cgc"); pump(0.3); key(36); pump(0.4)
        expect("Enter відразу після скорочення: заміни немає (відмінність від Windows)", tv.string, "cgc\n", layout: us)
        // багаторядковий текст і Backspace-скасування
        func flat(_ t: String) -> String { t.replacingOccurrences(of: "\u{2028}", with: "\n") }
        fresh(ua); m.replacements.setAll([("адр", "вул. Тестова\nм. Місто")]); typeUa("адр "); pump(0.7)
        expect("автозаміна: багаторядковий текст (Shift+Return)", flat(tv.string), "вул. Тестова\nм. Місто ", layout: ua)
        key(51); pump(0.8)
        expect("Backspace скасовує багаторядкову автозаміну", tv.string, "адр ", layout: ua)
        fresh(ua); m.replacements.setAll([("спс", "дякую")]); typeUa("спс "); pump(0.6); key(51); pump(0.6)
        expect("Backspace скасовує автозаміну: скорочення й пробіл як були", tv.string, "спс ", layout: ua)
        expect("скасування автозаміни виняток не додає", String(m.exceptions.contains("спс")), "false")
        type(" "); pump(0.5)
        expect("після скасування автозаміна цього слова не повторюється", tv.string, "спс  ", layout: ua)
        fresh(ua); m.replacements.setAll([("спс", "дякую")]); typeUa("спс "); pump(0.6); key(51); pump(0.5); key(51); pump(0.3)
        expect("наступний Backspace — звичайний", tv.string, "спс", layout: ua)
        fresh(ua); m.replacements.setAll([("спс", "дякую")]); typeUa("спс "); pump(0.6); type("x"); key(51); pump(0.4)
        expect("Backspace після іншої клавіші — звичайний", tv.string, "дякую ", layout: ua)
        fresh(ua); m.replacements.setAll([("спс", "дякую")]); m.backspaceUndo = false; typeUa("спс "); pump(0.6); key(51); pump(0.4); m.backspaceUndo = true
        expect("перемикач Backspace вимкнено: звичайний Backspace", tv.string, "дякую", layout: ua)
        // ручна правка файлу списку підхоплюється без перезапуску
        fresh(ua); m.replacements.setAll([("спс", "дякую")])
        try? "# x\nтест\tпрацює\n".write(to: m.replacements.url, atomically: true, encoding: .utf8); pump(0.2)
        typeUa("тест "); pump(0.6)
        expect("ручна правка файлу автозаміни підхоплюється", tv.string, "працює ", layout: ua)
        // захищені поля: пароль (Secure Input) — ні заміни, ні скасування
        m.resetAll(); m.replacements.setAll([("спс", "дякую")]); win.makeFirstResponder(secure); secure.stringValue = ""; setLayout(ua); pump(0.3)
        typeUa("спс "); pump(0.6)
        expect("поле пароля: автозаміна не діє", secure.stringValue, "спс ", layout: ua)
        key(51); pump(0.4)
        expect("поле пароля: Backspace звичайний", secure.stringValue, "спс", layout: ua)
        m.resetAll(); secure.stringValue = ""; setLayout(us); pump(0.2); type("cgc "); pump(0.6)
        expect("поле пароля: скорочення в іншій розкладці теж не діє", secure.stringValue, "cgc ", layout: us)
        // зміна фокуса між набором і заміною: заміна не потрапляє в інше поле
        fresh(ua); m.replacements.setAll([("спс", "дякую")]); typeUa("спс"); pump(0.2); win.makeFirstResponder(tv2); pump(0.1); type(" "); pump(0.6)
        expect("інше поле: заміни немає", tv2.string, " ")
        win.makeFirstResponder(tv)
        } // кінець секцій 1–18 (пропускаються в ізольованому запуску)
        // 19. Збережені налаштування (SettingsStore) справді керують поведінкою після «перезапуску»: save → новий Monitor → load.
        // Окремий домен UserDefaults: справжні налаштування не читаються й не змінюються. Старий Monitor ставимо на паузу, щоб його tap не діяв удруге.
        let suite = TestDefaults.suite("e2e-\(ProcessInfo.processInfo.processIdentifier)")
        let ud = UserDefaults(suiteName: suite)!
        ud.removePersistentDomain(forName: suite)
        let store = SettingsStore(defaults: ud)
        func restart(_ prev: Monitor) -> Monitor {
            if prev !== m { prev.stop() } else { prev.paused = true; prev.resetAll() } // старий tap знімаємо цілком (m лишається живим до кінця тесту) // уже збережено до цього: пауза старого не потрапляє у сховище
            let n = Monitor(detector: detector, layouts: layouts, dataDir: e2eData)
            n.verbose = true
            store.load(into: n)
            guard n.start() else { log("e2e: новий Monitor не запустив tap"); exit(3) }
            return n
        }
        func freshOn(_ mon: Monitor, _ l: Layouts.Source) { mon.exceptions.setAll([]); mon.force.setAll([]); mon.resetAll(); tv.string = ""; tv2.string = ""; win.makeFirstResponder(tv); setLayout(l); requireFocusInTv(); pump(0.1) }
        // Передумови тестів (секції 24–25): фактичне введення слова й розкладка перевіряються ДО перевірки ручного виправлення.
        // Не виконана передумова — це FAIL (рахується один раз), сама перевірка не виконується й не зараховується як PASS («SKIP»),
        // а стан заспокоюється (текст у полі перестає змінюватись), щоб запізнілі події не потрапили в наступний тест. Автоповторів немає.
        var skipped = 0
        func settleField() { // подія-орієнтоване очікування: текст незмінний 2 кроки по 50 мс, не довше 1 с
            var last = tv.string, same = 0; let end = Date().addingTimeInterval(1)
            while same < 2, Date() < end { pump(0.05); let now = tv.string; if now == last { same += 1 } else { same = 0; last = now } }
        }
        func skip(_ name: String) { skipped += 1; print("SKIP \(name): перевірку не виконано (передумова не виконана), НЕ зараховано як PASS") }
        func precondition(_ name: String, text want: String, layout l: Layouts.Source, selected: Bool = false) -> Bool {
            var bad: [String] = []
            if tv.string != want { bad.append("у полі «\(tv.string)» замість «\(want)»") }
            if layouts.current()?.id != l.id { bad.append("розкладка \(layouts.current()?.id.split(separator: ".").last.map(String.init) ?? "?") замість \(l.id.split(separator: ".").last.map(String.init) ?? "?")") }
            let fr = win.firstResponder
            if !(NSApp.isActive && win.isKeyWindow && (fr === tv || (fr as? NSView).map { $0.isDescendant(of: tv) } == true)) { bad.append("фокус не в полі") }
            if selected, tv.selectedRange() != NSRange(location: 0, length: (want as NSString).length) { bad.append("виділення не те") }
            if bad.isEmpty { return true }
            fails += 1
            print("FAIL передумова «\(name)» не виконана: \(bad.joined(separator: "; "))")
            skip(name); settleField(); return false
        }
        /// Чекає завершення виправлення виділеного: спершу запуск (лічильник), потім `!busy`; обидва очікування обмежені.
        func awaitSelection(_ t: SelectionTools, started: () -> Bool) {
            let e1 = Date().addingTimeInterval(1.5); while !started(), Date() < e1 { pump(0.02) }
            let e2 = Date().addingTimeInterval(5); while t.busy, Date() < e2 { pump(0.02) }
            if !started() || t.busy { print("діагностика: виправлення виділеного \(started() ? "не завершилось за 5 с" : "не запустилось за 1,5 с")") }
        }
        func defaultsOn(_ mon: Monitor) { SettingsStore(defaults: UserDefaults(suiteName: suite + ".blank")!).load(into: mon) } // усе стандартне

        let okApp = "test.allowed.app", exApp = "test.excluded.app"
        var fakeFront: String? = okApp
        func useFake(_ mon: Monitor) { mon.frontBundleID = { fakeFront } }
        var cur: Monitor = m
        if only24 {
            // та сама початкова стадія, що й після секцій 19–23: стандартні налаштування, новий Monitor, підміна активної програми
            defaultsOn(m); store.reset(); store.save(from: m); cur = restart(m); useFake(cur)
            // Контрольний експеримент (`UASWITCH_E2E_PROBE=A|B|C`): однакова послідовність Ctrl-тапів, лише фіксація стану вікна й розкладки.
            //  A: UA, Monitor працює, DoubleCtrl вимкнено; B: UA, Monitor не запущено; C: EN, Monitor не запущено. requireActive не послаблюється.
            if let sc = ProcessInfo.processInfo.environment["UASWITCH_E2E_PROBE"] {
                let wantUa = sc != "C"
                if sc == "A" { cur.doubleCtrl = false; cur.doubleShift = false } else { m.stop(); cur.stop() }
                fakeFront = okApp; cur.paused = false; useFake(cur)
                e2eDiagOn = true; e2eDiagT0 = ProcessInfo.processInfo.systemUptime
                var lostAt: Double?
                func lay() -> String { layouts.current()?.id.replacingOccurrences(of: "com.apple.keylayout.", with: "") ?? "?" }
                func st() -> String { "layout=\(lay()) isActive=\(NSApp.isActive) keyWindow=\(win.isKeyWindow) front=\(NSWorkspace.shared.frontmostApplication?.processIdentifier == ProcessInfo.processInfo.processIdentifier ? "own" : "other")" }
                e2eDiag("PROBE \(sc): старт; \(st()); monitor=\(sc == "A" ? "працює, doubleCtrl=false" : "не запущено")")
                var obs: [NSObjectProtocol] = []
                for (n, label) in [(NSWindow.didResignKeyNotification, "window.didResignKey"), (NSWindow.didBecomeKeyNotification, "window.didBecomeKey")] {
                    obs.append(NotificationCenter.default.addObserver(forName: n, object: win, queue: .main) { _ in
                        if label == "window.didResignKey", lostAt == nil { lostAt = (ProcessInfo.processInfo.systemUptime - e2eDiagT0) * 1000 }
                        e2eDiag("подія: \(label); \(st())")
                    })
                }
                obs.append(NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { _ in e2eDiag("подія: app.didResignActive; \(st())") })
                let ptap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .tailAppendEventTap, options: .listenOnly,
                    eventsOfInterest: CGEventMask(1 << CGEventType.flagsChanged.rawValue), callback: { _, _, ev, _ in
                        e2eDiag("session tap: flagsChanged keycode=\(ev.getIntegerValueField(.keyboardEventKeycode)) ctrl=\(ev.flags.contains(.maskControl)) raw=0x\(String(ev.flags.rawValue, radix: 16))")
                        return Unmanaged.passUnretained(ev)
                    }, userInfo: nil)
                var psrc: CFRunLoopSource?
                if let t = ptap { psrc = CFMachPortCreateRunLoopSource(nil, t, 0); CFRunLoopAddSource(CFRunLoopGetMain(), psrc, .commonModes); CGEvent.tapEnable(tap: t, enable: true) }
                freshOn(cur, wantUa ? ua : us); tv.string = "ghbdsn"
                e2eDiag("PROBE \(sc): після підготовки; \(st())")
                for round in 1...4 {
                    e2eDiag("PROBE \(sc): раунд \(round) (подвійний Ctrl, ті самі інтервали, що в секції 24); \(st())")
                    ctrlTap(); ctrlTap(); pump(0.5)
                    e2eDiag("PROBE \(sc): раунд \(round) завершено; \(st())")
                }
                e2eDiag("PROBE-RESULT \(sc): key-статус \(lostAt.map { "втрачено на +\(String(format: "%.1f", $0)) мс" } ?? "НЕ втрачено"); кінцевий стан: \(st())")
                for o in obs { NotificationCenter.default.removeObserver(o) }
                if let t = ptap { CGEvent.tapEnable(tap: t, enable: false) }
                if let src = psrc { CFRunLoopRemoveSource(CFRunLoopGetMain(), src, .commonModes) }
                e2eDiagOn = false
                TestDefaults.remove(suite); TestDefaults.remove(suite + ".blank")
                try? FileManager.default.removeItem(at: e2eData)
                if let o = orig { layouts.select(o) }
                exit(0)
            }
        } else {
        // 19.1 Вимкнене автовиправлення
        defaultsOn(m); m.autoMode = false; store.save(from: m)
        cur = restart(m)
        expect("збережене: автовиправлення вимкнено після перезапуску", String(cur.autoMode), "false")
        freshOn(cur, us); type("ghbdsn "); pump(0.7)
        expect("збережене вимкнене автовиправлення: слово не виправляється", tv.string, "ghbdsn ", layout: us)
        freshOn(cur, us); type("ghbdsn"); pump(0.6)
        expect("збережене вимкнене автовиправлення: раннє теж мовчить", tv.string, "ghbdsn", layout: us)

        // 19.2 Вимкнена автозаміна (автовиправлення лишається ввімкненим: слово перекладається замість заміни)
        defaultsOn(cur); cur.autoReplace = false; store.reset(); store.save(from: cur)
        cur = restart(cur)
        expect("збережене: автозаміну вимкнено, автовиправлення ввімкнено", String(cur.autoReplace) + String(cur.autoMode), "falsetrue")
        freshOn(cur, ua); cur.replacements.setAll([("привіт", "вітаю")]); typeUa("привіт "); pump(0.7)
        expect("збережена вимкнена автозаміна: скорочення не замінюється", tv.string, "привіт ", layout: ua)
        freshOn(cur, us); cur.replacements.setAll([("ghbdsn", "hello world")]); type("ghbdsn "); pump(0.7)
        expect("збережена вимкнена автозаміна: працює звичайний переклад розкладки", tv.string, "привіт ", layout: ua)

        // 19.3 Збережена пауза зупиняє автоматичні дії
        defaultsOn(cur); cur.paused = true; store.reset(); store.save(from: cur)
        cur = restart(cur)
        expect("збережене: пауза після перезапуску", String(cur.paused), "true")
        freshOn(cur, us); type("ghbdsn "); pump(0.7)
        expect("збережена пауза: слово не виправляється", tv.string, "ghbdsn ", layout: us)
        freshOn(cur, us); type("ghbd"); pump(0.6)
        expect("збережена пауза: раннє виправлення мовчить", tv.string, "ghbd", layout: us)
        freshOn(cur, ua); cur.replacements.setAll([("спс", "дякую")]); typeUa("спс "); pump(0.7)
        expect("збережена пауза: автозаміна не діє", tv.string, "спс ", layout: ua)
        freshOn(cur, us); type("ghbdsn"); pump(0.2); shiftTap(); shiftTap(); pump(0.5)
        expect("збережена пауза: подвійний Shift не діє", tv.string, "ghbdsn", layout: us)

        // 19.4 Повторне ввімкнення (пункт меню «Пауза» вимкнено → збережено → перезапуск): поведінка відновлюється
        cur.paused = false; store.save(from: cur)
        cur = restart(cur)
        expect("збережене: після повторного ввімкнення паузи немає", String(cur.paused) + String(cur.autoMode) + String(cur.autoReplace), "falsetruetrue")
        freshOn(cur, us); type("ghbdsn "); pump(0.7)
        expect("після повторного ввімкнення: автовиправлення працює", tv.string, "привіт ", layout: ua)
        freshOn(cur, ua); cur.replacements.setAll([("спс", "дякую")]); typeUa("спс "); pump(0.7)
        expect("після повторного ввімкнення: автозаміна працює", tv.string, "дякую ", layout: ua)
        // і окремо: автовиправлення й автозаміна знову ввімкнені після вимкнення
        cur.autoMode = false; cur.autoReplace = false; store.save(from: cur)
        cur.autoMode = true; cur.autoReplace = true; store.save(from: cur)
        cur = restart(cur)
        freshOn(cur, us); cur.replacements.setAll([("cgc", "дякую")]); type("ghbdsn cgc "); pump(0.9)
        expect("повторне ввімкнення автовиправлення й автозаміни: обидва працюють", tv.string, "привіт дякую ", layout: ua)
        // 20. Програми-виключення (IsExcludedApp): вводимо лише у власне вікно тесту, «активну програму» підміняємо через frontBundleID.
        // Ізольований домен, справжні налаштування не чіпаємо; після кожного «перезапуску» підміну ставимо заново.
        defaultsOn(cur); cur.excluded = ExcludedApps(); cur.excluded.set(exApp, excluded: true); store.reset(); store.save(from: cur)
        cur = restart(cur); useFake(cur)
        expect("виключення: список збережено й відновлено після перезапуску", String(cur.excluded.contains(exApp)) + String(cur.excluded.contains("com.apple.Terminal")), "truetrue")
        // 20.1 дозволена програма
        fakeFront = okApp; freshOn(cur, us); type("ghbdsn "); pump(0.7)
        expect("виключення: у дозволеній програмі автовиправлення працює", tv.string, "привіт ", layout: ua)
        // 20.2 виключена програма: ні автовиправлення, ні раннього, ні автозаміни, ні подвійного Shift
        fakeFront = exApp; cur.frontAppChanged(); freshOn(cur, us); type("ghbdsn "); pump(0.7)
        expect("виключення: у виключеній програмі слово не виправляється", tv.string, "ghbdsn ", layout: us)
        freshOn(cur, us); type("ghbdsn"); pump(0.6)
        expect("виключення: у виключеній програмі раннє виправлення мовчить", tv.string, "ghbdsn", layout: us)
        freshOn(cur, ua); cur.replacements.setAll([("спс", "дякую")]); typeUa("спс "); pump(0.7)
        expect("виключення: у виключеній програмі автозаміна не діє", tv.string, "спс ", layout: ua)
        freshOn(cur, us); type("ghbdsn"); pump(0.2); shiftTap(); shiftTap(); pump(0.5)
        expect("виключення: у виключеній програмі подвійний Shift не діє", tv.string, "ghbdsn", layout: us)
        // 20.3 перехід посеред слова: дозволена → виключена → дозволена
        fakeFront = okApp; cur.frontAppChanged(); freshOn(cur, us); type("ghb"); pump(0.1)
        fakeFront = exApp; cur.frontAppChanged(); type("dsn "); pump(0.7)
        expect("виключення: слово, що почалось у дозволеній програмі, у виключеній не чіпається", tv.string, "ghbdsn ", layout: us)
        fakeFront = okApp; cur.frontAppChanged(); type("ghbdsn "); pump(0.7)
        expect("виключення: після повернення в дозволену працює лише нове слово", tv.string, "ghbdsn привіт ", layout: ua)
        // 20.4 відкладена заміна не потрапляє у виключену програму: HID «не мовчить», тож дія чекає; за цей час «змінюємо програму»
        let realIdle = cur.hidIdle
        fakeFront = okApp; cur.frontAppChanged(); freshOn(cur, us); cur.hidIdle = { 0.0 }
        type("ghbdsn "); pump(0.1)
        fakeFront = exApp; cur.frontAppChanged(); cur.hidIdle = realIdle; pump(0.7)
        expect("виключення: відкладена заміна після переходу у виключену програму не виконується", tv.string, "ghbdsn ", layout: us)
        fakeFront = okApp; cur.frontAppChanged(); freshOn(cur, us); cur.hidIdle = { 0.0 }
        type("ghbdsn "); pump(0.1); cur.hidIdle = realIdle; pump(0.7)
        expect("виключення (контроль): без переходу та сама відкладена заміна виконується", tv.string, "привіт ", layout: ua)
        // 20.5 видалення зі списку (пункт меню) → збереження → перезапуск
        cur.excluded.set(exApp, excluded: false); store.save(from: cur)
        cur = restart(cur); useFake(cur); fakeFront = exApp
        expect("виключення: видалення зі списку збережено", String(cur.excluded.contains(exApp)), "false")
        freshOn(cur, us); type("ghbdsn "); pump(0.7)
        expect("виключення: після видалення зі списку програма знову обробляється", tv.string, "привіт ", layout: ua)
        // 20.6 додавання поточної програми (пункт меню) без перезапуску: діє одразу
        cur.excluded.set(exApp, excluded: true); cur.resetAll(); store.save(from: cur)
        freshOn(cur, us); type("ghbdsn "); pump(0.7)
        expect("виключення: щойно додана програма одразу не виправляється", tv.string, "ghbdsn ", layout: us)
        // 20.7 скидання до стандартного списку
        cur.excluded = ExcludedApps(); store.save(from: cur)
        cur = restart(cur); useFake(cur)
        expect("виключення: скидання до стандартного списку збережено", String(cur.excluded == ExcludedApps()) + String(cur.excluded.contains(exApp)), "truefalse")
        // 21. Текстові інструменти для виділеного (SelectionTools): вводимо лише у власне вікно тесту; «активна програма» — fakeFront.
        // Справжній буфер обміну людини на час перевірки зберігається й у кінці відновлюється; ізольовані налаштування не потрібні (інструменти їх не пишуть).
        do {
            let userClipboard = PasteboardBackup(.general) // відновимо наприкінці секції
            // Для ⌘C/⌘V застосунку потрібне головне меню з Edit (без нього responder chain не отримує copy/paste)
            let mainMenu = NSMenu(), appItem = NSMenuItem(), editItem = NSMenuItem()
            mainMenu.addItem(appItem); mainMenu.addItem(editItem)
            let edit = NSMenu(title: "Edit")
            edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
            edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
            edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
            edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
            editItem.submenu = edit; NSApp.mainMenu = mainMenu

            fakeFront = okApp; cur.excluded = ExcludedApps(["test.excluded.app"]); cur.paused = false; cur.resetAll()
            let axIO = SystemSelectionIO(), pbIO = SystemSelectionIO(); pbIO.useAX = false
            let tools = SelectionTools(monitor: cur, io: axIO)
            var notes: [String] = []
            tools.onNotify = { t, _ in notes.append(t) }
            func runTool(_ t: TextTool, menu: Bool = true, wait: Double = 2.0) -> Outcome? {
                var out: Outcome?; tools.run(t, viaMenu: menu) { out = $0 }
                let end = Date().addingTimeInterval(wait); while out == nil && Date() < end { pump(0.02) }
                return out
            }
            func select(_ text: String, in v: NSTextView) {
                win.makeFirstResponder(v); v.string = text; v.setSelectedRange(NSRange(location: 0, length: (text as NSString).length)); pump(0.2)
            }
            func sentinel() -> String { let sv = "sentinel-\(ProcessInfo.processInfo.processIdentifier)"; NSPasteboard.general.clearContents(); NSPasteboard.general.setString(sv, forType: .string); return sv }
            func outcome(_ o: Outcome?) -> String { o.map { "\($0)" } ?? "nil" }

            // 21.1 Accessibility: без буфера обміну
            func flagsNow() -> String { String(CGEventSource.flagsState(.combinedSessionState).rawValue, radix: 16) }
            print("діагностика: прапорці модифікаторів сесії на початку секції 21 = 0x\(flagsNow())")
            let sv0 = sentinel(); tools.io = axIO; freshOn(cur, us)
            select("Шевченко Олександр", in: tv)
            expect("виділене (AX): транслітерація — результат", outcome(runTool(.translit)) + "|" + tv.string, "done|Shevchenko Oleksandr")
            expect("виділене (AX): шлях читання й запису — Accessibility", axIO.lastReadPath + "/" + axIO.lastWritePath, "ax/ax")
            expect("виділене (AX): буфер обміну не чіпали", NSPasteboard.general.string(forType: .string) ?? "", sv0)
            select("1 250,50 грн", in: tv)
            expect("виділене (AX): сума прописом", outcome(runTool(.amount)) + "|" + tv.string, "done|Одна тисяча двісті п'ятдесят гривень 50 копійок")
            select("привіт світе", in: tv); _ = runTool(.cycleCase); let c1 = tv.string
            select(tv.string, in: tv); _ = runTool(.cycleCase); let c2 = tv.string
            select(tv.string, in: tv); _ = runTool(.cycleCase); let c3 = tv.string
            expect("виділене (AX): регістр по колу малі → ВЕЛИКІ → З Великої → малі", [c1, c2, c3].joined(separator: " / "), "ПРИВІТ СВІТЕ / Привіт Світе / привіт світе")
            select("hello", in: tv)
            expect("виділене: транслітерація без кирилиці — без змін, повідомлення", outcome(runTool(.translit)) + "|" + tv.string + "|" + (notes.last ?? ""), "unchanged|hello|Виділіть текст українською")
            select("", in: tv); notes.removeAll()
            let r0 = runTool(.cycleCase)
            expect("виділене: нічого не виділено — без змін", tv.string + "|" + ((r0 == .noSelection || r0 == .unchanged) ? "ok" : outcome(r0)), "|ok")

            // 21.2 буфер обміну (⌘C/⌘V) із резервною копією й відновленням
            print("діагностика: прапорці модифікаторів перед шляхом через буфер = 0x\(flagsNow())")
            let sv1 = sentinel(); tools.io = pbIO; freshOn(cur, us)
            select("Шевченко Олександр", in: tv)
            expect("виділене (буфер): транслітерація — результат", outcome(runTool(.translit, wait: 3)) + "|" + tv.string, "done|Shevchenko Oleksandr")
            print("діагностика: прапорці на момент тайм-ауту очікування = 0x\(String(SystemSelectionIO.lastHeldFlags, radix: 16))")
            expect("виділене (буфер): шлях — буфер обміну", pbIO.lastReadPath + "/" + pbIO.lastWritePath, "pasteboard/pasteboard")
            expect("виділене (буфер): буфер обміну людини відновлено", NSPasteboard.general.string(forType: .string) ?? "", sv1)
            select("", in: tv)
            expect("виділене (буфер): нічого не виділено — без змін, буфер цілий", outcome(runTool(.translit, wait: 3)) + "|" + tv.string + "|" + ((NSPasteboard.general.string(forType: .string) ?? "") == sv1 ? "clip-ok" : "clip-changed"), "noSelection||clip-ok")

            // 21.3 захист: поле пароля, виняток, пауза — обома шляхами
            for (name, io) in [("AX", axIO), ("буфер", pbIO)] {
                tools.io = io; let svx = sentinel(); freshOn(cur, us)
                secure.stringValue = "Привіт"; win.makeFirstResponder(secure); secure.selectText(nil); pump(0.2)
                expect("виділене (\(name)): поле пароля — нічого не читаємо й не міняємо", outcome(runTool(.translit)) + "|" + secure.stringValue + "|" + ((NSPasteboard.general.string(forType: .string) ?? "") == svx ? "clip-ok" : "clip-changed"), "blocked(\"поле пароля\")|Привіт|clip-ok")
                secure.stringValue = ""
                select("Шевченко", in: tv); fakeFront = exApp
                expect("виділене (\(name)): програма-виняток — без змін", outcome(runTool(.translit)) + "|" + tv.string, "blocked(\"програма-виняток\")|Шевченко")
                fakeFront = okApp; cur.paused = true
                expect("виділене (\(name)): пауза — без змін", outcome(runTool(.translit)) + "|" + tv.string, "blocked(\"пауза\")|Шевченко")
                cur.paused = false
            }

            // 21.4 фокус змінився під час операції (шлях через буфер асинхронний): у жоднє поле нічого не вставляється
            tools.io = pbIO; let svf = sentinel(); freshOn(cur, us); tv2.string = ""
            select("Шевченко Олександр", in: tv)
            var fo: Outcome?; tools.run(.translit, viaMenu: true) { fo = $0 }
            win.makeFirstResponder(tv2)
            let fend = Date().addingTimeInterval(3); while fo == nil && Date() < fend { pump(0.02) }
            expect("виділене: фокус змінився під час операції — поля не змінено, буфер відновлено", tv.string + "|" + tv2.string + "|" + ((NSPasteboard.general.string(forType: .string) ?? "") == svf ? "clip-ok" : "clip-changed") + "|" + (fo == .done ? "done" : "not-done"), "Шевченко Олександр||clip-ok|not-done")

            // 21.5 регістр по колу для щойно набраного слова (прямий виклик)
            tools.io = axIO; freshOn(cur, us); type("hello"); pump(0.3)
            var w: [String] = []
            for _ in 0..<3 { _ = runTool(.cycleCase, menu: false); pump(0.3); w.append(tv.string) }
            expect("слово: регістр по колу одразу після слова — HELLO / Hello / hello", w.joined(separator: " / "), "HELLO / Hello / hello")
            freshOn(cur, us); type("hello "); pump(0.3); _ = runTool(.cycleCase, menu: false); pump(0.3)
            expect("слово: пробіл після слова зберігається", tv.string, "HELLO ")

            // 21.6 глобальні гарячі клавіші ⌃⌥+клавіша (Carbon): літери-цифри 7/8/9, щоб не зіткнутись зі справжнім запущеним UaSwitch
            cur.toolKeys = TextToolKeys(translit: 55, amount: 56, cycleCase: 57)
            HotkeyCenter.shared.handler = { tool in tools.run(tool, viaMenu: false) }
            let failedKeys = HotkeyCenter.shared.apply(to: cur)
            expect("гарячі клавіші: ⌃⌥7/8/9 і ⌃⌥L зареєстровано", String(failedKeys.count) + "|" + String(cur.ownHotkeyCodes.count), "0|4")
            /// ⌃⌥+клавіша «як з клавіатури»: Control і Option натискаються й відпускаються окремими подіями, стан модифікаторів системи не «залипає»
            func chord(_ key: CGKeyCode) {
                func post(_ code: CGKeyCode, down: Bool, flags: CGEventFlags, flagsChanged: Bool = false) {
                    let e = CGEvent(keyboardEventSource: CGEventSource(stateID: .hidSystemState), virtualKey: code, keyDown: down)
                    if flagsChanged { e?.type = .flagsChanged }
                    e?.flags = flags; e?.post(tap: .cghidEventTap); pump(0.02)
                }
                post(0x3B, down: true, flags: .maskControl, flagsChanged: true)
                post(0x3A, down: true, flags: [.maskControl, .maskAlternate], flagsChanged: true)
                post(key, down: true, flags: [.maskControl, .maskAlternate]); post(key, down: false, flags: [.maskControl, .maskAlternate])
                post(0x3A, down: false, flags: .maskControl, flagsChanged: true)
                post(0x3B, down: false, flags: [], flagsChanged: true)
                pump(0.6)
            }
            tools.io = axIO; freshOn(cur, us); select("Шевченко Олександр", in: tv); chord(26)
            expect("гаряча клавіша ⌃⌥7: транслітерація виділеного", tv.string, "Shevchenko Oleksandr")
            select("1250,50", in: tv); chord(28)
            expect("гаряча клавіша ⌃⌥8: сума прописом", tv.string, "Одна тисяча двісті п'ятдесят гривень 50 копійок")
            freshOn(cur, us); type("hello"); pump(0.3); chord(25)
            expect("гаряча клавіша ⌃⌥9 одразу після слова: регістр слова", tv.string, "HELLO")
            // вимкнена гаряча клавіша й пауза знімають реєстрацію: натискання доходить до вікна, нічого не перетворюється
            cur.hotkeyTranslit = false; HotkeyCenter.shared.apply(to: cur)
            freshOn(cur, us); select("Шевченко", in: tv); chord(26)
            expect("гаряча клавіша: вимкнений перемикач — транслітерації немає (клавіша дійшла до вікна)", tv.string.contains("Shevchenko") ? "transliterated" : "not-transliterated", "not-transliterated")
            cur.hotkeyTranslit = true; cur.paused = true; HotkeyCenter.shared.apply(to: cur)
            freshOn(cur, us); select("Шевченко", in: tv); chord(26)
            expect("гаряча клавіша: на паузі реєстрацію знято — транслітерації немає (клавіша дійшла до вікна)", tv.string.contains("Shevchenko") ? "transliterated" : "not-transliterated", "not-transliterated")
            cur.paused = false
            HotkeyCenter.shared.unregisterAll(); cur.ownHotkeyCodes = []; HotkeyCenter.shared.handler = nil
            // 22. Ручне виправлення виділеного (TextTool.fixLayout, M5.2): справжні AX і буфер, перемикання розкладки, захисти, подвійний Shift
            do {
                func clip(_ sv: String) -> String { (NSPasteboard.general.string(forType: .string) ?? "") == sv ? "clip-ok" : "clip-changed" }
                // 22.1 AX: латиниця → кирилиця, розкладка → UA; буфер не чіпали
                let sa = sentinel(); tools.io = axIO; freshOn(cur, us)
                select("ghbdsn", in: tv)
                expect("виправити виділене (AX): латиниця → кирилиця, розкладка UA", outcome(runTool(.fixLayout)) + "|" + tv.string, "done|привіт", layout: ua)
                expect("виправити виділене (AX): шлях читання й запису — Accessibility", axIO.lastReadPath + "/" + axIO.lastWritePath, "ax/ax")
                expect("виправити виділене (AX): буфер обміну не чіпали", clip(sa), "clip-ok")
                // 22.2 AX: кирилиця → латиниця, розкладка → EN
                freshOn(cur, ua); select("руддщ", in: tv)
                expect("виправити виділене (AX): кирилиця → латиниця, розкладка EN", outcome(runTool(.fixLayout)) + "|" + tv.string, "done|hello", layout: us)
                // 22.3 змішаний текст: переважає латиниця → UA; кирилиця лишається
                freshOn(cur, us); select("ghbdsn руд", in: tv)
                let mixed = layouts.convertDirected("ghbdsn руд")
                expect("виправити виділене (AX): змішаний текст за переважанням", outcome(runTool(.fixLayout)) + "|" + tv.string, "done|" + mixed.text, layout: mixed.toUa ? ua : us)
                // 22.4 нічого змінювати: лише цифри — unchanged, розкладка не змінилась, повідомлення мовчить
                freshOn(cur, us); notes.removeAll(); select("12345", in: tv)
                expect("виправити виділене: unchanged — без змін, без повідомлення, розкладка EN", outcome(runTool(.fixLayout)) + "|" + tv.string + "|" + String(notes.count), "unchanged|12345|0", layout: us)
                // 22.5 шлях через буфер: фактично виконано pasteboard/pasteboard, буфер відновлено, розкладка перемкнута
                let sp = sentinel(); tools.io = pbIO; freshOn(cur, us); select("ghbdsn", in: tv)
                expect("виправити виділене (буфер): результат і розкладка UA", outcome(runTool(.fixLayout, wait: 3)) + "|" + tv.string, "done|привіт", layout: ua)
                expect("виправити виділене (буфер): шлях — буфер обміну (не пропущено)", pbIO.lastReadPath + "/" + pbIO.lastWritePath, "pasteboard/pasteboard")
                expect("виправити виділене (буфер): буфер обміну людини відновлено", clip(sp), "clip-ok")
                freshOn(cur, ua); select("руддщ", in: tv)
                expect("виправити виділене (буфер): кирилиця → латиниця, розкладка EN", outcome(runTool(.fixLayout, wait: 3)) + "|" + tv.string, "done|hello", layout: us)
                // 22.6 noSelection обома шляхами: поле й буфер цілі, розкладка не змінилась
                for (name, io) in [("AX", axIO), ("буфер", pbIO)] {
                    tools.io = io; let sn = sentinel(); freshOn(cur, us); notes.removeAll(); select("", in: tv)
                    let o = runTool(.fixLayout, wait: 3)
                    expect("виправити виділене (\(name)): нічого не виділено — без змін, буфер цілий, без повідомлення", ((o == .noSelection || (name == "AX" && o == .unchanged)) ? "ok" : outcome(o)) + "|" + tv.string + "|" + clip(sn) + "|" + String(notes.count), "ok||clip-ok|0", layout: us)
                }
                // 22.7 захисти: пароль, виняток, пауза — обома шляхами; ні тексту, ні розкладки, ні буфера
                for (name, io) in [("AX", axIO), ("буфер", pbIO)] {
                    tools.io = io; let sx = sentinel(); freshOn(cur, us)
                    secure.stringValue = "ghbdsn"; win.makeFirstResponder(secure); secure.selectText(nil); pump(0.2)
                    expect("виправити виділене (\(name)): поле пароля — нічого не робимо", outcome(runTool(.fixLayout)) + "|" + secure.stringValue + "|" + clip(sx), "blocked(\"поле пароля\")|ghbdsn|clip-ok", layout: us)
                    secure.stringValue = ""
                    select("ghbdsn", in: tv); fakeFront = exApp
                    expect("виправити виділене (\(name)): програма-виняток — без змін", outcome(runTool(.fixLayout)) + "|" + tv.string, "blocked(\"програма-виняток\")|ghbdsn", layout: us)
                    fakeFront = okApp; cur.paused = true
                    expect("виправити виділене (\(name)): пауза — без змін", outcome(runTool(.fixLayout)) + "|" + tv.string, "blocked(\"пауза\")|ghbdsn", layout: us)
                    cur.paused = false
                }
                // 22.8 фокус змінився під час операції (буфер асинхронний): нічого не вставлено, розкладку не змінено, буфер відновлено
                tools.io = pbIO; let sf = sentinel(); freshOn(cur, us); tv2.string = ""; select("ghbdsn", in: tv)
                var fo: Outcome?; tools.run(.fixLayout, viaMenu: true) { fo = $0 }
                win.makeFirstResponder(tv2)
                let fend = Date().addingTimeInterval(3); while fo == nil && Date() < fend { pump(0.02) }
                expect("виправити виділене: фокус змінився під час операції — поля не змінено, розкладка EN, буфер відновлено", tv.string + "|" + tv2.string + "|" + clip(sf) + "|" + (fo == .done ? "done" : "not-done"), "ghbdsn||clip-ok|not-done", layout: us)
                // 22.9 подвійний Shift: свіже слово має пріоритет, повторний — назад; без слова — виділений текст
                tools.io = axIO; cur.onManualSelection = { tools.run(.fixLayout, viaMenu: false) }
                let eSave = cur.earlySwitch, aSave = cur.autoMode; cur.earlySwitch = false; cur.autoMode = false
                freshOn(cur, us); type("ghbdsn"); pump(0.1); shiftTap(); shiftTap(); pump(0.5)
                expect("подвійний Shift: набране слово виправлено (пріоритет слова)", tv.string, "привіт", layout: ua)
                shiftTap(); shiftTap(); pump(0.5)
                expect("подвійний Shift: повторне ручне виправлення слова повертає назад", tv.string, "ghbdsn", layout: us)
                freshOn(cur, us); select("ghbdsn", in: tv); shiftTap(); shiftTap(); pump(0.8)
                expect("подвійний Shift без слова: виправлено виділений текст, розкладка UA", tv.string, "привіт", layout: ua)
                cur.earlySwitch = eSave; cur.autoMode = aSave; cur.onManualSelection = nil
            }
            print("діагностика: прапорці модифікаторів після секції 21 = 0x\(flagsNow())")
            userClipboard.restore(to: .general)
        }
        // 23. Налаштування ручних тригерів (M5.3): DoubleShift діє одразу й зберігається між запусками; DoubleCtrl зберігається (обробка — секція 24).
        // Ізольований домен налаштувань; справжні налаштування не чіпаємо.
        do {
            fakeFront = okApp; cur.paused = false; useFake(cur)
            func ds(_ name: String, _ m: Monitor, expectFixed: Bool) {
                m.earlySwitch = false; m.autoMode = false // слово без пробілу, лише ручне виправлення
                freshOn(m, us); type("ghbdsn"); pump(0.1); shiftTap(); shiftTap(); pump(0.5)
                if expectFixed { expect(name, tv.string, "привіт", layout: ua) } else { expect(name, tv.string, "ghbdsn", layout: us) }
            }
            expect("DoubleShift/DoubleCtrl: стандартно увімкнені", String(cur.doubleShift) + "|" + String(cur.doubleCtrl), "true|true")
            ds("DoubleShift увімкнений: подвійний Shift виправляє слово", cur, expectFixed: true)
            cur.doubleShift = false
            ds("DoubleShift вимкнений: подвійний Shift слово не чіпає", cur, expectFixed: false)
            freshOn(cur, us); type("ghbdsn"); pump(0.1); cur.manualConvert(); pump(0.5)
            expect("DoubleShift вимкнений: ручне виправлення з меню (manualConvert) працює", tv.string, "привіт", layout: ua)
            cur.doubleShift = true
            ds("DoubleShift увімкнений знову без перезапуску: виправляє слово", cur, expectFixed: true)
            shiftTap(); shiftTap(); pump(0.5)
            expect("DoubleShift: повторне ручне виправлення слова повертає назад", tv.string, "ghbdsn", layout: us)
            // збереження між запусками: вимкнений DoubleShift і DoubleCtrl
            cur.earlySwitch = true; cur.autoMode = true
            cur.doubleShift = false; cur.doubleCtrl = false; store.save(from: cur)
            cur = restart(cur); useFake(cur)
            expect("збережено: DoubleShift і DoubleCtrl вимкнені після перезапуску", String(cur.doubleShift) + "|" + String(cur.doubleCtrl), "false|false")
            ds("збережено: після перезапуску подвійний Shift не діє", cur, expectFixed: false)
            // повторне ввімкнення зберігається
            cur.earlySwitch = true; cur.autoMode = true
            cur.doubleShift = true; cur.doubleCtrl = true; store.save(from: cur)
            cur = restart(cur); useFake(cur)
            expect("збережено: повторне ввімкнення DoubleShift і DoubleCtrl після перезапуску", String(cur.doubleShift) + "|" + String(cur.doubleCtrl), "true|true")
            ds("збережено: після повторного ввімкнення подвійний Shift виправляє слово", cur, expectFixed: true)
            cur.earlySwitch = true; cur.autoMode = true
        }
        } // кінець секцій 19–23 (пропускаються в ізольованому запуску)
        // 24. Подвійний Ctrl (M5.4): той самий manualConvert, що й подвійний Shift; стани Shift і Ctrl незалежні.
        if !only25 && !only26 {
            fakeFront = okApp; cur.paused = false; useFake(cur)
            cur.earlySwitch = false; cur.autoMode = false // слово без пробілу, лише ручне виправлення
            // Діагностика (лише в E2E): trace Monitor, незалежний пасивний tap для flagsChanged, лічильники ручних дій (наявні `stats.manual`, `onCorrected`).
            let diag = ProcessInfo.processInfo.environment["UASWITCH_E2E_DIAG"] == "1" // розширена діагностика — лише за вимогою
            e2eDiagOn = diag; e2eDiagT0 = ProcessInfo.processInfo.systemUptime
            e2eDiag("секція 24 старт; \(focusSnapshot()); doubleShift=\(cur.doubleShift) doubleCtrl=\(cur.doubleCtrl) paused=\(cur.paused)")
            if diag { cur.trace = { e2eDiag("monitor: " + $0) } }
            var correctedCalls = 0, selectionCalls = 0
            if diag { cur.onCorrected = { auto in correctedCalls += 1; e2eDiag("monitor: onCorrected(auto=\(auto))") } }
            final class FlagsLog { var n = 0 }
            let flagsLog = FlagsLog()
            let diagTap = !diag ? nil : CGEvent.tapCreate(tap: .cgSessionEventTap, place: .tailAppendEventTap, options: .listenOnly,
                eventsOfInterest: CGEventMask(1 << CGEventType.flagsChanged.rawValue), callback: { _, _, ev, _ in
                    let f = ev.flags
                    e2eDiag("session tap: flagsChanged keycode=\(ev.getIntegerValueField(.keyboardEventKeycode)) ctrl=\(f.contains(.maskControl)) shift=\(f.contains(.maskShift)) alt=\(f.contains(.maskAlternate)) cmd=\(f.contains(.maskCommand)) raw=0x\(String(f.rawValue, radix: 16))")
                    return Unmanaged.passUnretained(ev)
                }, userInfo: nil)
            // Події вікна й застосунку, перемикання розкладки (системне сповіщення) з мітками часу.
            var diagObservers: [(NotificationCenter, NSObjectProtocol)] = []
            func observe(_ c: NotificationCenter, _ name: Notification.Name, _ object: Any?, _ label: String) {
                diagObservers.append((c, c.addObserver(forName: name, object: object, queue: .main) { _ in
                    e2eDiag("подія: \(label); keyWindow=\(NSApp.keyWindow.map { "#\($0.windowNumber)" } ?? "nil") mainWindow=\(NSApp.mainWindow.map { "#\($0.windowNumber)" } ?? "nil") isActive=\(NSApp.isActive) layout=\(layouts.current()?.id ?? "?")")
                }))
            }
            if diag {
            observe(.default, NSWindow.didResignKeyNotification, win, "window.didResignKey")
            observe(.default, NSWindow.didBecomeKeyNotification, win, "window.didBecomeKey")
            observe(.default, NSWindow.didResignMainNotification, win, "window.didResignMain")
            observe(.default, NSWindow.didBecomeMainNotification, win, "window.didBecomeMain")
            observe(.default, NSApplication.didResignActiveNotification, nil, "app.didResignActive")
            observe(.default, NSApplication.didBecomeActiveNotification, nil, "app.didBecomeActive")
            observe(.default, NSWindow.didChangeOcclusionStateNotification, win, "window.didChangeOcclusionState")
            observe(DistributedNotificationCenter.default(), Notification.Name("com.apple.Carbon.TISNotifySelectedKeyboardInputSourceChanged"), nil, "розкладку перемкнено (TIS)")
            }
            var diagSrc: CFRunLoopSource?
            if let t = diagTap { diagSrc = CFMachPortCreateRunLoopSource(nil, t, 0); CFRunLoopAddSource(CFRunLoopGetMain(), diagSrc, .commonModes); CGEvent.tapEnable(tap: t, enable: true) }
            else if diag { e2eDiag("діагностичний tap не створено") }
            @discardableResult
            func dc(_ name: String, expectFixed: Bool, taps: () -> Void) -> Bool {
                freshOn(cur, us); type("ghbdsn"); pump(0.1)
                guard precondition(name, text: "ghbdsn", layout: us) else { return false }
                let man0 = cur.stats.manual, cor0 = correctedCalls, sel0 = selectionCalls
                e2eDiag("«\(name)»: до тапів: \(focusSnapshot()) tv=\(tv.string.count) симв. manual=\(man0)")
                taps()
                e2eDiag("«\(name)»: після тапів: \(focusSnapshot())")
                pump(0.5)
                e2eDiag("«\(name)»: після очікування: \(focusSnapshot()) ΔstatsManual=\(cur.stats.manual - man0) Δcorrected=\(correctedCalls - cor0) Δselection=\(selectionCalls - sel0) doubleCtrl=\(cur.doubleCtrl) paused=\(cur.paused)")
                if expectFixed { expect(name, tv.string, "привіт", layout: ua) } else { expect(name, tv.string, "ghbdsn", layout: us) }
                return true
            }
            cur.doubleShift = true; cur.doubleCtrl = true
            let firstFixed = dc("DoubleCtrl: подвійний Ctrl виправляє слово", expectFixed: true, taps: { ctrlTap(); ctrlTap() })
            if firstFixed && tv.string == "привіт" { // повтор має сенс лише після успішного першого виправлення
                ctrlTap(); ctrlTap(); pump(0.5)
                expect("DoubleCtrl: повторне виправлення повертає слово назад", tv.string, "ghbdsn", layout: us)
            } else { skip("DoubleCtrl: повторне виправлення повертає слово назад") }
            dc("змішані тапи Ctrl→Shift слова не чіпають", expectFixed: false, taps: { ctrlTap(); shiftTap() })
            dc("змішані тапи Shift→Ctrl слова не чіпають", expectFixed: false, taps: { shiftTap(); ctrlTap() })
            dc("Ctrl, Shift, Ctrl: Shift між тапами скидає пару", expectFixed: false, taps: { ctrlTap(); shiftTap(); ctrlTap() })
            dc("регресія: подвійний Shift усе ще виправляє слово", expectFixed: true, taps: { shiftTap(); shiftTap() })
            // виділене за відсутності слова
            let tools24 = SelectionTools(monitor: cur, io: SystemSelectionIO()); cur.onManualSelection = { selectionCalls += 1; e2eDiag("monitor: onManualSelection (manualConvert без слова)"); tools24.run(.fixLayout, viaMenu: false) }
            freshOn(cur, us); win.makeFirstResponder(tv); tv.string = "ghbdsn"; tv.setSelectedRange(NSRange(location: 0, length: 6)); pump(0.2)
            if precondition("DoubleCtrl: виправлення виділеного за відсутності слова", text: "ghbdsn", layout: us, selected: true) {
                let sel0 = selectionCalls
                ctrlTap(); ctrlTap()
                awaitSelection(tools24, started: { selectionCalls > sel0 })
                expect("DoubleCtrl: виправлення виділеного за відсутності слова", tv.string, "привіт", layout: ua)
            }
            // вимкнений і повторно ввімкнений без перезапуску
            cur.doubleCtrl = false
            dc("DoubleCtrl вимкнений: подвійний Ctrl слова не чіпає", expectFixed: false, taps: { ctrlTap(); ctrlTap() })
            dc("DoubleCtrl вимкнений не блокує DoubleShift", expectFixed: true, taps: { shiftTap(); shiftTap() })
            freshOn(cur, us); type("ghbdsn"); pump(0.1)
            if precondition("DoubleCtrl вимкнений: ручне виправлення з меню працює", text: "ghbdsn", layout: us) {
                cur.manualConvert(); pump(0.5)
                expect("DoubleCtrl вимкнений: ручне виправлення з меню працює", tv.string, "привіт", layout: ua)
            }
            cur.doubleCtrl = true
            dc("DoubleCtrl увімкнений знову без перезапуску: виправляє слово", expectFixed: true, taps: { ctrlTap(); ctrlTap() })
            // пауза й виключена програма
            cur.paused = true
            dc("пауза: подвійний Ctrl слова не чіпає", expectFixed: false, taps: { ctrlTap(); ctrlTap() })
            cur.paused = false; fakeFront = exApp; cur.excluded = ExcludedApps([exApp])
            dc("виключена програма: подвійний Ctrl слова не чіпає", expectFixed: false, taps: { ctrlTap(); ctrlTap() })
            cur.excluded = ExcludedApps(); fakeFront = okApp; cur.onManualSelection = nil
            e2eDiag("секція 24 кінець; \(focusSnapshot())")
            if let t = diagTap { CGEvent.tapEnable(tap: t, enable: false) }
            if let src = diagSrc { CFRunLoopRemoveSource(CFRunLoopGetMain(), src, .commonModes) }
            for (c, o) in diagObservers { c.removeObserver(o) }
            cur.trace = nil; cur.onCorrected = nil; e2eDiagOn = false
            let rawFlags = CGEventSource.flagsState(.combinedSessionState).rawValue
            print("діагностика: прапорці модифікаторів після секції 24 = 0x\(String(rawFlags, radix: 16))")
            let held: CGEventFlags = [.maskControl, .maskShift, .maskAlternate, .maskCommand]
            expect("секція 24: після тесту модифікатори (Ctrl/Shift/Option/Command) не залишились затиснутими", String(CGEventFlags(rawValue: rawFlags).intersection(held).rawValue), "0")
            cur.earlySwitch = true; cur.autoMode = true
        }
        // 25. Гаряча клавіша ручного виправлення ⌃⌥L (M5.5): справжній Carbon-хоткей, той самий manualConvert (слово → повтор назад → виділене).
        // Ізольований домен налаштувань; справжні налаштування не чіпаємо. Перед запуском закрийте справжній UaSwitch (він займає ⌃⌥L).
        if !only26 {
            fakeFront = okApp; cur.paused = false; useFake(cur)
            cur.earlySwitch = false; cur.autoMode = false // слово без пробілу, лише ручне виправлення
            cur.doubleShift = false; cur.doubleCtrl = false // перевіряємо саме гарячу клавішу
            let tools25 = SelectionTools(monitor: cur, io: SystemSelectionIO())
            var selCalls25 = 0
            cur.onManualSelection = { selCalls25 += 1; tools25.run(.fixLayout, viaMenu: false) }
            HotkeyCenter.shared.handler = { tool in HotkeyCenter.perform(tool, monitor: cur, tools: tools25) }
            cur.toolKeys = TextToolKeys(translit: 55, amount: 56, cycleCase: 57) // ⌃⌥7/8/9; ⌃⌥L за замовчуванням
            cur.hotkeyTranslit = true; cur.hotkeyAmount = true; cur.hotkeyCase = true; cur.hotkeyConvert = true
            let failed25 = HotkeyCenter.shared.apply(to: cur)
            expect("25: ⌃⌥7/8/9 і ⌃⌥L зареєстровано", String(failed25.count) + "|" + String(cur.ownHotkeyCodes.count) + "|" + String(HotkeyCenter.shared.registeredKey(.fixLayout) ?? 0), "0|4|76")
            func hk(_ key: CGKeyCode) { // ⌃⌥+клавіша «як з клавіатури»
                func post(_ code: CGKeyCode, down: Bool, flags: CGEventFlags, flagsChanged: Bool = false) {
                    requireActive()
                    let e = CGEvent(keyboardEventSource: CGEventSource(stateID: .hidSystemState), virtualKey: code, keyDown: down)
                    if flagsChanged { e?.type = .flagsChanged }
                    e?.flags = flags; e?.post(tap: .cghidEventTap); pump(0.02)
                }
                post(0x3B, down: true, flags: .maskControl, flagsChanged: true)
                post(0x3A, down: true, flags: [.maskControl, .maskAlternate], flagsChanged: true)
                post(key, down: true, flags: [.maskControl, .maskAlternate]); post(key, down: false, flags: [.maskControl, .maskAlternate])
                post(0x3A, down: false, flags: .maskControl, flagsChanged: true)
                post(0x3B, down: false, flags: [], flagsChanged: true)
                pump(0.9)
            }
            @discardableResult
            func word(_ name: String, _ expectFixed: Bool, key: CGKeyCode = 37) -> Bool {
                freshOn(cur, us); type("ghbdsn"); pump(0.1)
                guard precondition(name, text: "ghbdsn", layout: us) else { return false }
                hk(key)
                if expectFixed { expect(name, tv.string, "привіт", layout: ua) } else { expect(name, tv.string.contains("привіт") ? "fixed" : "not-fixed", "not-fixed") }
                return true
            }
            let wordOK = word("25: ⌃⌥L виправляє набране слово", true)
            if wordOK && tv.string == "привіт" { hk(37); expect("25: повторний ⌃⌥L повертає слово назад", tv.string, "ghbdsn", layout: us) }
            else { skip("25: повторний ⌃⌥L повертає слово назад") }
            // виділене за відсутності слова
            freshOn(cur, us); tv.string = "ghbdsn"; win.makeFirstResponder(tv); tv.setSelectedRange(NSRange(location: 0, length: 6)); pump(0.2)
            if precondition("25: ⌃⌥L виправляє виділений текст за відсутності слова", text: "ghbdsn", layout: us, selected: true) {
                let s25 = selCalls25
                hk(37)
                awaitSelection(tools25, started: { selCalls25 > s25 })
                expect("25: ⌃⌥L виправляє виділений текст за відсутності слова", tv.string, "привіт", layout: ua)
            }
            // п'ять послідовних циклів: слово чергується
            freshOn(cur, us); type("ghbdsn"); pump(0.1)
            if precondition("25: п'ять послідовних ⌃⌥L чергують слово", text: "ghbdsn", layout: us) {
                var cycles: [String] = []
                for _ in 0..<5 { hk(37); cycles.append(tv.string) }
                expect("25: п'ять послідовних ⌃⌥L чергують слово", cycles.joined(separator: "|"), "привіт|ghbdsn|привіт|ghbdsn|привіт")
            }
            // набране слово не псується: після ⌃⌥L можна продовжити друк
            freshOn(cur, us); type("ghbd"); pump(0.1)
            if precondition("25: після ⌃⌥L друк продовжується без втрат", text: "ghbd", layout: us) {
                hk(37); type("sn"); pump(0.3) // після виправлення розкладка UA: ті самі клавіші `s`,`n` дають «ів» — слово «привіт»
                expect("25: після ⌃⌥L друк продовжується без втрат (у новій розкладці)", tv.string.replacingOccurrences(of: "\u{00AC}", with: ""), "привіт", layout: ua)
            }
            // вимкнений перемикач знімає реєстрацію: натискання доходить до вікна, слово не виправляється
            cur.hotkeyConvert = false; HotkeyCenter.shared.apply(to: cur)
            expect("25: вимкнена ⌃⌥L знята з реєстрації", String(HotkeyCenter.shared.registeredKey(.fixLayout) ?? 0) + "|" + String(cur.ownHotkeyCodes.count), "0|3")
            word("25: вимкнена ⌃⌥L слова не виправляє", false)
            cur.hotkeyConvert = true; HotkeyCenter.shared.apply(to: cur)
            word("25: повторно ввімкнена ⌃⌥L знову виправляє слово без перезапуску", true)
            // зміна літери: нова працює, стара — ні; невдала зміна (дубль ⌃⌥7) лишає робочу
            cur.toolKeys.set(.fixLayout, 75); HotkeyCenter.shared.apply(to: cur) // K
            expect("25: літеру змінено на K", String(HotkeyCenter.shared.registeredKey(.fixLayout) ?? 0), "75")
            word("25: ⌃⌥K після зміни літери виправляє слово", true, key: 40)
            word("25: стара ⌃⌥L після зміни літери не діє", false)
            cur.toolKeys.set(.fixLayout, 55) // уже зайнята ⌃⌥7 (транслітерація)
            let dup = HotkeyCenter.shared.apply(to: cur)
            expect("25: дубль літери відхилено, попередня ⌃⌥K лишилась робочою", String(dup.count) + "|" + String(HotkeyCenter.shared.registeredKey(.fixLayout) ?? 0), "1|75")
            expect("25: меню показує фактично зареєстровану літеру (K), а не налаштовану (7)", HotkeyCenter.shared.shownLabel(.fixLayout, in: cur) + "|" + cur.toolKeys.label(.fixLayout), "K|7")
            cur.toolKeys.set(.fixLayout, 76); HotkeyCenter.shared.apply(to: cur)
            expect("25: після повернення ⌃⌥L меню й реєстрація збігаються", HotkeyCenter.shared.shownLabel(.fixLayout, in: cur) + "|" + String(HotkeyCenter.shared.registeredKey(.fixLayout) ?? 0), "L|76")
            // пауза знімає реєстрацію; програма-виняток: хоткей перехоплено, але слово не чіпаємо
            cur.paused = true; HotkeyCenter.shared.apply(to: cur)
            expect("25: на паузі ⌃⌥L знято з реєстрації", String(HotkeyCenter.shared.registeredKey(.fixLayout) ?? 0) + "|" + String(cur.ownHotkeyCodes.count), "0|0")
            cur.paused = false; HotkeyCenter.shared.apply(to: cur)
            cur.excluded = ExcludedApps(); cur.excluded.set(exApp, excluded: true); fakeFront = exApp
            word("25: програма-виняток: ⌃⌥L слова не чіпає", false)
            cur.excluded = ExcludedApps(); fakeFront = okApp
            let rawFlags25 = CGEventSource.flagsState(.combinedSessionState).rawValue
            print("діагностика: прапорці модифікаторів після секції 25 = 0x\(String(rawFlags25, radix: 16))")
            let held25: CGEventFlags = [.maskControl, .maskShift, .maskAlternate, .maskCommand]
            expect("25: після тесту модифікатори (Ctrl/Shift/Option/Command) не залишились затиснутими", String(CGEventFlags(rawValue: rawFlags25).intersection(held25).rawValue), "0")
            HotkeyCenter.shared.unregisterAll(); cur.ownHotkeyCodes = []; HotkeyCenter.shared.handler = nil; cur.onManualSelection = nil
            cur.doubleShift = true; cur.doubleCtrl = true; cur.earlySwitch = true; cur.autoMode = true
        }
        // 26. Послідовне виправлення ліворуч (M5.6, ExtendBackward): справжні AX і буфер обміну, власне вікно тесту.
        // Окремий запуск: `UASWITCH_E2E_ONLY=section26` (секції 1–25 не виконуються; ізольований домен налаштувань, restart, підміна активної програми).
        // Тригер — `Monitor.manualConvert()` (той самий шлях, що в подвійних Shift/Ctrl і ⌃⌥L); глобальні гарячі клавіші не реєструємо.
        if !only24 || only26 {
            fakeFront = okApp; cur.paused = false; useFake(cur)
            cur.earlySwitch = false; cur.autoMode = false; cur.doubleShift = false; cur.doubleCtrl = false
            let userClipboard26 = PasteboardBackup(.general) // буфер людини відновимо наприкінці секції
            // Для ⌘C/⌘V (резервний шлях) потрібне головне меню з Edit; у секції 21 воно створюється, а в окремому запуску — ні
            let mainMenu26 = NSMenu(), appItem26 = NSMenuItem(), editItem26 = NSMenuItem()
            mainMenu26.addItem(appItem26); mainMenu26.addItem(editItem26)
            let edit26 = NSMenu(title: "Edit")
            edit26.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
            edit26.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
            edit26.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
            edit26.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
            editItem26.submenu = edit26; NSApp.mainMenu = mainMenu26
            let io26 = SystemSelectionIO(); io26.trace = { print("діагностика 26: \($0)") }
            let tools26 = SelectionTools(monitor: cur, io: io26)
            var last26: Outcome?, calls26 = 0
            cur.onManualSelection = { calls26 += 1; tools26.run(.fixLayout, viaMenu: false) { last26 = $0 } }
            func o26(_ o: Outcome?) -> String { o.map { "\($0)" } ?? "nil" }
            /// Ручний тригер і очікування завершення (запуск ≤ 1,5 с, виконання ≤ 6 с).
            func trigger26() -> Outcome? {
                last26 = nil; let n = calls26
                cur.manualConvert()
                let e = Date().addingTimeInterval(7); while (calls26 == n || last26 == nil), Date() < e { pump(0.01) }
                return last26
            }
            /// Тригер на паузі: чи дійшов виклик до `SelectionTools` (очікуємо, що ні)
            func trigger26Raw() -> Bool { let n = calls26; cur.manualConvert(); pump(0.3); return calls26 != n }
            func clip26(_ sv: String) -> String { (NSPasteboard.general.string(forType: .string) ?? "") == sv ? "clip-ok" : "clip-changed" }
            func sent26() -> String { let sv = "sentinel26-\(ProcessInfo.processInfo.processIdentifier)"; NSPasteboard.general.clearContents(); NSPasteboard.general.setString(sv, forType: .string); return sv }
            /// Початок: текст у полі, виділено `sub` (останнє входження), розкладка EN, фокус у полі. Інакше FAIL+SKIP, без каскаду.
            func setup26(_ name: String, _ text: String, select sub: String) -> Bool {
                freshOn(cur, us); tv.string = text; win.makeFirstResponder(tv)
                let r = (text as NSString).range(of: sub, options: .backwards); tv.setSelectedRange(r); pump(0.2)
                var bad: [String] = []
                if tv.string != text { bad.append("у полі «\(tv.string)»") }
                if layouts.current()?.id != us.id { bad.append("розкладка не EN") }
                let fr = win.firstResponder
                if !(NSApp.isActive && win.isKeyWindow && (fr === tv || (fr as? NSView).map { $0.isDescendant(of: tv) } == true)) { bad.append("фокус не в полі") }
                if tv.selectedRange() != r { bad.append("виділення не те") }
                if tools26.busy { bad.append("SelectionTools зайнято") }
                if bad.isEmpty { return true }
                fails += 1; print("FAIL передумова «\(name)» не виконана: \(bad.joined(separator: "; "))"); skip(name); settleField(); return false
            }
            let full26 = "ghbdsn vbh ntrcn"
            let t1 = "ghbdsn vbh " + layouts.convertText("ntrcn"), t2 = "ghbdsn " + layouts.convertText("vbh") + " " + layouts.convertText("ntrcn")
            let t3 = layouts.convertText("ghbdsn") + " " + layouts.convertText("vbh") + " " + layouts.convertText("ntrcn")
            // 26.1 AX: три слова послідовно; хвіст не конвертується вдруге; розкладка лишається UA; буфер не чіпали
            io26.useAX = true
            let s1 = sent26()
            if setup26("26.1 послідовне виправлення", full26, select: "ntrcn") {
                expect("26.1: перший тригер виправляє виділене слово", o26(trigger26()) + "|" + tv.string, "done|" + t1, layout: ua)
                expect("26.1: другий тригер розширює на слово ліворуч", o26(trigger26()) + "|" + tv.string, "extended|" + t2, layout: ua)
                expect("26.1: третій тригер продовжує; виправлений текст не конвертовано повторно", o26(trigger26()) + "|" + tv.string, "extended|" + t3, layout: ua)
                expect("26.1: ліворуч слів немає — зупинка, текст і виділення цілі", o26(trigger26()) + "|" + tv.string + "|" + String(tv.selectedRange().length), "blocked(\"виділення зсунулося не так, як очікували\")|" + t3 + "|0", layout: ua)
                expect("26.1: шлях — Accessibility, буфер обміну не чіпали", io26.lastReadPath + "|" + clip26(s1), "ax|clip-ok")
            }
            // 26.2 межа часу: через 1,6 с розширення немає (звичайний тригер: нічого не виділено)
            if setup26("26.2 перевищення 1500 мс", full26, select: "ntrcn") {
                _ = trigger26(); pump(1.6)
                expect("26.2: через 1,6 с тригер не розширює, текст не змінено", o26(trigger26()) + "|" + tv.string, "noSelection|" + t1, layout: ua)
            }
            // 26.3 нове натискання клавіші обриває послідовність
            if setup26("26.3 набір тексту обриває", full26, select: "ntrcn") {
                _ = trigger26(); type("x"); key(51); pump(0.15) // символ і Backspace: текст той самий, слова немає, але ввід був
                expect("26.3: після набору тригер не розширює і нічого не видаляє", o26(trigger26()) + "|" + tv.string, "noSelection|" + t1, layout: ua)
            }
            // 26.4 зміна фокуса на інше поле
            if setup26("26.4 зміна поля", full26, select: "ntrcn") {
                _ = trigger26(); win.makeFirstResponder(tv2); pump(0.15)
                expect("26.4: інше поле — розширення не виконується, обидва поля цілі", o26(trigger26()) + "|" + tv.string + "|" + tv2.string, "noSelection|" + t1 + "|", layout: ua)
            }
            // 26.5 текст у полі змінили (не клавішами): очікуваний хвіст зник
            if setup26("26.5 зміна тексту", full26, select: "ntrcn") {
                _ = trigger26(); tv.string = "ghbdsn vbh інше"; tv.setSelectedRange(NSRange(location: (tv.string as NSString).length, length: 0)); pump(0.2)
                expect("26.5: хвіст змінився — зупинка без змін тексту", o26(trigger26()) + "|" + tv.string, "blocked(\"виділення зсунулося не так, як очікували\")|ghbdsn vbh інше", layout: ua)
            }
            // 26.6 пауза між тригерами
            if setup26("26.6 пауза", full26, select: "ntrcn") {
                _ = trigger26(); cur.paused = true
                expect("26.6: на паузі ручний тригер нічого не запускає", String(trigger26Raw()) + "|" + tv.string, "false|" + t1, layout: ua)
                var po: Outcome?; tools26.run(.fixLayout, viaMenu: false) { po = $0 } // сам інструмент на паузі: блок і скидання стану
                expect("26.6: пауза — розширення блоковано, стан очищено, текст не змінено", o26(po) + "|" + String(tools26.extend == nil) + "|" + tv.string, "blocked(\"пауза\")|true|" + t1, layout: ua)
                cur.paused = false
            }
            // 26.7 шлях через буфер (Option+Shift+Left як резервний): перевірка виділення копіюванням, буфер відновлено
            io26.useAX = false
            let s7 = sent26()
            if setup26("26.7 резервний шлях", full26, select: "ntrcn") {
                expect("26.7: перший тригер (буфер) виправляє виділене", o26(trigger26()) + "|" + tv.string, "done|" + t1, layout: ua)
                expect("26.7: другий тригер — Option+Shift+Left, виділення перевірено, розширено", o26(trigger26()) + "|" + tv.string, "extended|" + t2, layout: ua)
                expect("26.7: шлях — буфер обміну; буфер людини відновлено", io26.lastReadPath + "/" + io26.lastWritePath + "|" + clip26(s7), "pasteboard/pasteboard|clip-ok")
            }
            io26.useAX = true
            // 26.8 регресія: слово, набране щойно, має пріоритет і не потрапляє в розширення; повторний тригер повертає назад
            freshOn(cur, us); type("ghbdsn"); pump(0.1)
            if precondition("26.8 слово має пріоритет", text: "ghbdsn", layout: us) {
                let c0 = calls26
                cur.manualConvert(); pump(0.6)
                expect("26.8: ручне виправлення слова (без виділеного), розширення не втручається", tv.string + "|" + String(calls26 == c0), "привіт|true", layout: ua)
                cur.manualConvert(); pump(0.6)
                expect("26.8: повторне ручне виправлення повертає слово назад", tv.string, "ghbdsn", layout: us)
            }
            // 26.9 усі три ручні тригери: подвійний Shift, подвійний Ctrl, ⌃⌥L (Carbon) — послідовне виправлення трьох слів
            HotkeyCenter.shared.handler = { tool in HotkeyCenter.perform(tool, monitor: cur, tools: tools26) }
            cur.toolKeys = TextToolKeys(translit: 55, amount: 56, cycleCase: 57); cur.hotkeyTranslit = false; cur.hotkeyAmount = false; cur.hotkeyCase = false
            cur.hotkeyConvert = true
            expect("26.9: ⌃⌥L зареєстровано", String(HotkeyCenter.shared.apply(to: cur).count) + "|" + String(HotkeyCenter.shared.registeredKey(.fixLayout) ?? 0), "0|76")
            func hk26(_ code: CGKeyCode) {
                func post(_ c: CGKeyCode, down: Bool, flags: CGEventFlags, flagsChanged: Bool = false) {
                    requireActive()
                    let e = CGEvent(keyboardEventSource: CGEventSource(stateID: .hidSystemState), virtualKey: c, keyDown: down)
                    if flagsChanged { e?.type = .flagsChanged }
                    e?.flags = flags; e?.post(tap: .cghidEventTap); pump(0.02)
                }
                post(0x3B, down: true, flags: .maskControl, flagsChanged: true)
                post(0x3A, down: true, flags: [.maskControl, .maskAlternate], flagsChanged: true)
                post(code, down: true, flags: [.maskControl, .maskAlternate]); post(code, down: false, flags: [.maskControl, .maskAlternate])
                post(0x3A, down: false, flags: .maskControl, flagsChanged: true)
                post(0x3B, down: false, flags: [], flagsChanged: true)
            }
            for (kind, name) in [(0, "подвійний Shift"), (1, "подвійний Ctrl"), (2, "⌃⌥L")] {
                cur.doubleShift = kind == 0; cur.doubleCtrl = kind == 1
                func fire() -> Outcome? {
                    pump(0.3) // пауза між парами: попередня дія завершена, пара тапів починається з чистого стану
                    last26 = nil; let n = calls26
                    switch kind { case 0: shiftTap(); shiftTap(); case 1: ctrlTap(); ctrlTap(); default: hk26(37) }
                    let e = Date().addingTimeInterval(7); while (calls26 == n || last26 == nil), Date() < e { pump(0.01) }
                    return last26
                }
                if setup26("26.9 \(name)", full26, select: "ntrcn") {
                    let a = o26(fire()), b = o26(fire()), c = o26(fire())
                    expect("26.9 \(name): три послідовні виправлення (слово, +слово, +слово)", a + "|" + b + "|" + c + "|" + tv.string, "done|extended|extended|" + t3, layout: ua)
                }
            }
            cur.doubleShift = false; cur.doubleCtrl = false
            HotkeyCenter.shared.unregisterAll(); cur.ownHotkeyCodes = []; HotkeyCenter.shared.handler = nil
            userClipboard26.restore(to: .general)
            pump(0.4) // запізнілі події модифікаторів
            let rawFlags26 = CGEventSource.flagsState(.combinedSessionState).rawValue
            let held26: CGEventFlags = [.maskControl, .maskShift, .maskAlternate, .maskCommand]
            expect("26: після тесту модифікатори не залишились затиснутими", String(CGEventFlags(rawValue: rawFlags26).intersection(held26).rawValue), "0")
            if !CGEventFlags(rawValue: rawFlags26).intersection(held26).isEmpty { // прибираємо власний залишок (загублене відпускання синтетичної клавіші), щоб не зіпсувати людині роботу
                for (code, flag) in [(CGKeyCode(59), CGEventFlags.maskControl), (56, .maskShift), (58, .maskAlternate), (55, .maskCommand)] where CGEventFlags(rawValue: rawFlags26).contains(flag) {
                    let e = CGEvent(keyboardEventSource: CGEventSource(stateID: .hidSystemState), virtualKey: code, keyDown: false); e?.type = .flagsChanged; e?.flags = []; e?.post(tap: .cghidEventTap); pump(0.1)
                }
                print("діагностика 26: прапорці після прибирання = 0x\(String(CGEventSource.flagsState(.combinedSessionState).rawValue, radix: 16))")
            }
            cur.onManualSelection = nil; cur.paused = false
            cur.doubleShift = true; cur.doubleCtrl = true; cur.earlySwitch = true; cur.autoMode = true
        }
        cur.paused = true; cur.resetAll()
        TestDefaults.remove(suite); TestDefaults.remove(suite + ".blank")
        cur.stop()
        print("tap бачив keyDown: \(m.seen)")
        print("статистика: авто=\(m.stats.auto) ручних=\(m.stats.manual) пропущено-secure=\(m.stats.skippedSecure)")
        if let o = orig { layouts.select(o) }
        if skipped > 0 { print("E2E: пропущено перевірок через невиконані передумови: \(skipped) (не зараховано як PASS)") }
        print(fails == 0 && skipped == 0 ? "E2E: усе пройшло" : "E2E: провалів \(fails), пропущено \(skipped)")
        try? FileManager.default.removeItem(at: e2eData) // тимчасові списки тесту
        exit(fails == 0 && skipped == 0 ? 0 : 1)
    }
}
