import Cocoa
import Carbon

/// Наскрізний тест на цій машині: власне вікно з текстовим полем і полем пароля; «користувач» — синтетичні натискання
/// клавіш через CGEventPost (ті самі HID-події, що й від клавіатури). Усе проходить через справжній event tap, TIS і AX.
/// Тестові рядки — вигадані; реального введення користувача програма не читає.
func runE2E(_ m: Monitor) {
    guard m.start() else { log("немає Input Monitoring: \(permissions())"); exit(3) }
    let win = NSWindow(contentRect: NSRect(x: 200, y: 300, width: 520, height: 220), styleMask: [.titled], backing: .buffered, defer: false)
    win.title = "UaSwitch e2e"
    let tv = NSTextView(frame: NSRect(x: 10, y: 80, width: 500, height: 120))
    let secure = NSSecureTextField(frame: NSRect(x: 10, y: 20, width: 500, height: 24))
    win.contentView!.addSubview(tv); win.contentView!.addSubview(secure)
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
    func key(_ code: CGKeyCode, shift: Bool = false) {
        for down in [true, false] {
            let e = CGEvent(keyboardEventSource: CGEventSource(stateID: .hidSystemState), virtualKey: code, keyDown: down)
            e?.flags = shift ? .maskShift : [] // явно: інакше Shift із попередньої події «залипає» в системному стані
            e?.post(tap: .cghidEventTap); pump(0.012)
        }
    }
    /// Набір «фізичними клавішами»: символи задано в термінах US-розкладки, а що з'явиться — визначає активна розкладка.
    func type(_ s: String) { for ch in s { if let (k, sh) = usKey[ch] { key(CGKeyCode(k), shift: sh) } } }
    /// Швидкий набір: між подіями лише `gap` секунд (0 — серія без пауз), pump робимо після всієї серії.
    func typeFast(_ s: String, gap: Double = 0) {
        for ch in s { if let (k, sh) = usKey[ch] {
            for down in [true, false] {
                let e = CGEvent(keyboardEventSource: CGEventSource(stateID: .hidSystemState), virtualKey: CGKeyCode(k), keyDown: down)
                e?.flags = sh ? .maskShift : []
                e?.post(tap: .cghidEventTap)
                if gap > 0 { pump(gap) }
            }
        } }
    }
    func shiftTap() {
        for down in [true, false] {
            let e = CGEvent(keyboardEventSource: CGEventSource(stateID: .hidSystemState), virtualKey: 56, keyDown: down)
            e?.type = .flagsChanged; e?.flags = down ? .maskShift : []
            e?.post(tap: .cghidEventTap); pump(0.04)
        }
    }
    func setLayout(_ s: Layouts.Source) { layouts.select(s); pump(0.15) }
    func fresh(_ s: Layouts.Source) { m.resetAll(); tv.string = ""; win.makeFirstResponder(tv); setLayout(s); pump(0.1) }

    var fails = 0
    func expect(_ name: String, _ got: String, _ want: String, layout wantLayout: Layouts.Source? = nil) {
        let cur = layouts.current()
        let ok = got == want && (wantLayout == nil || cur?.id == wantLayout!.id)
        if !ok { fails += 1 }
        print("\(ok ? "OK  " : "FAIL") \(name): «\(got)» (чекали «\(want)»), розкладка після: \(cur?.id.split(separator: ".").last ?? "?")")
    }

    DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
        // Запобіжник: синтетичні клавіші йдуть у фронтальну програму — друкуємо лише коли наше вікно справді активне.
        for _ in 0..<20 where !(NSApp.isActive && win.isKeyWindow) { NSApp.activate(ignoringOtherApps: true); win.makeKeyAndOrderFront(nil); pump(0.1) }
        guard NSApp.isActive, win.isKeyWindow else { log("e2e: вікно не стало активним — нічого не друкую"); exit(4) }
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
        // 15. Поле пароля: раннє виправлення не діє
        m.resetAll(); win.makeFirstResponder(secure); secure.stringValue = ""; setLayout(us); pump(0.3)
        type("ghbdsn"); pump(0.5)
        expect("поле пароля: рання не чіпає", secure.stringValue, "ghbdsn", layout: us)
        m.resetAll(); win.makeFirstResponder(secure); secure.stringValue = ""; setLayout(us); pump(0.3)
        typeFast("ghbdsn", gap: 0); pump(0.6)
        expect("поле пароля: швидкий набір не чіпає", secure.stringValue, "ghbdsn", layout: us)
        print("tap бачив keyDown: \(m.seen)")
        print("статистика: авто=\(m.stats.auto) ручних=\(m.stats.manual) пропущено-secure=\(m.stats.skippedSecure)")
        if let o = orig { layouts.select(o) }
        print(fails == 0 ? "E2E: усе пройшло" : "E2E: провалів \(fails)")
        exit(fails == 0 ? 0 : 1)
    }
}
