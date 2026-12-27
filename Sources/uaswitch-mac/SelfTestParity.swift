import Cocoa

/// «Екран» для перевірки виправлень: події клавіш як зі слухача, друк Monitor — через `dryRun`, розкладка підставна.
/// Перевіряється кінцевий текст, тож часткову заміну (стерто чи надруковано не те) видно одразу.
private final class FakeField {
    let monitor: Monitor
    private let layouts: Layouts, en: Layouts.Source
    private(set) var text = "", current: Layouts.Source
    var learned: [String] = []

    init(_ monitor: Monitor, _ layouts: Layouts, early: Bool, ua: Bool = false) {
        self.monitor = monitor; self.layouts = layouts; en = layouts.en!; current = ua ? layouts.ua! : layouts.en!
        monitor.earlySwitch = early; monitor.hidIdle = { 1.0 }; monitor.frontBundleID = { "com.example.allowed" }
        monitor.currentSource = { [unowned self] in current }; monitor.selectSource = { [unowned self] in current = $0 }
        monitor.dryRun = { [unowned self] erase, typed in text = String(text.dropLast(erase)) + typed }
        monitor.onExceptionAdded = { [unowned self] in learned.append($0) }
    }

    private func press(_ code: CGKeyCode, shift: Bool = false) {
        let e = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: true)!
        e.flags = shift ? .maskShift : []
        monitor.handle(.keyDown, e)
    }
    /// `keys` — фізичні клавіші, записані літерами англійської розкладки; на «екран» потрапляє те, що дає поточна.
    func type(_ keys: String) {
        for c in keys {
            if c == " " { text += " "; press(49); settle(0.08); continue }
            let found = Layouts.charKeys.flatMap { code in [false, true].map { (code, $0) } }.first { layouts.char(key: $0.0, shift: $0.1, caps: false, in: en) == c }
            guard let (code, shift) = found, let shown = layouts.char(key: code, shift: shift, caps: false, in: current) else { text += "<\(c)?>"; continue }
            text.append(shown); press(code, shift: shift); settle(0.08)
        }
    }
    /// Справжній Backspace застосунок виконує сам, а слухач лише бачить.
    func backspace() { if !text.isEmpty { text.removeLast() }; press(51); settle(0.1) }
    /// Інша клавіша-межа (Return, стрілка): текст тесту не змінює.
    func key(_ code: CGKeyCode) { press(code); settle(0.02) }
    func manual() { monitor.manualConvert(); settle(0.05) }
}

/// M9.6, блок G: паритет із Windows — попереднє однолітерне слово й нове слово-виняток.
func selfTestParity(detector: Detector, layouts: Layouts, tmp: URL, check: (String, Bool, String) -> Void) {
    func ok(_ name: String, _ value: Bool, _ detail: String = "") { check("M9.6 G: " + name, value, detail) }
    guard layouts.en != nil, layouts.ua != nil else { ok("передумова — є англійська й українська розкладки", false); return }
    var n = 0
    func field(early: Bool = false, ua: Bool = false, _ setup: (Monitor) -> Void = { _ in }) -> FakeField {
        n += 1
        let m = Monitor(detector: detector, layouts: layouts, dataDir: tmp.appendingPathComponent("m\(n)", isDirectory: true))
        setup(m)
        return FakeField(m, layouts, early: early, ua: ua)
    }
    func expect(_ name: String, _ f: FakeField, _ text: String, ua: Bool? = nil) {
        ok(name, f.text == text && (ua.map { f.current.isUa == $0 } ?? true), "«\(f.text)» \(f.current.isUa ? "UA" : "EN")")
    }

    let singles = "візуаяйоє".allSatisfy { Detector.singleLetterWord(String($0), isUa: true) && Detector.singleLetterWord(String($0).uppercased(), isUa: true) }
    ok("набір літер як у Windows", singles && ["a", "i", "A", "I"].allSatisfy { Detector.singleLetterWord($0, isUa: false) }
       && !["ч", "б", "ю", "е", "ї", "ви", "", ",", "a"].contains { Detector.singleLetterWord($0, isUa: true) }
       && !["z", "u", "o", "в", "", "ai"].contains { Detector.singleLetterWord($0, isUa: false) })

    for early in [false, true] {
        let mode = early ? "раннє виправлення" : "після пробілу"
        var f = field(early: early); f.type("z ghbdsn ")
        expect("«z ghbdsn » → «я привіт » (\(mode))", f, "я привіт ", ua: true)
        f = field(early: early); f.type("Z ghbdsn ")
        expect("регістр зберігається (\(mode))", f, "Я привіт ", ua: true)
        f = field(early: early); f.type("d jajhvktyys ")
        expect("«d jajhvktyys » → «в оформленні » (\(mode))", f, "в оформленні ", ua: true)
    }
    var f = field(); f.type("z ghbdsn z ghbdsn ")
    expect("наступне речення вже набирається українською", f, "я привіт я привіт ", ua: true)

    let pairs = [("d", "в"), ("s", "і"), ("p", "з"), ("e", "у"), ("f", "а"), ("z", "я"), ("q", "й"), ("j", "о"), ("'", "є")]
    let wrong = pairs.compactMap { key, letter -> String? in let f = field(); f.type("\(key) ghbdsn "); return f.text == "\(letter) привіт " ? nil : "\(key): «\(f.text)»" }
    ok("усі українські однолітерні слова", wrong.isEmpty, wrong.joined(separator: "; "))

    // напрямок UA → EN
    f = field(ua: true); f.type("a hello ")
    expect("«ф руддщ » → «a hello »", f, "a hello ", ua: false)
    f = field(ua: true); f.type("i hello ")
    expect("«ш руддщ » → «i hello »", f, "i hello ", ua: false)
    f = field(ua: true); f.type("f hello ")
    expect("справжнє українське «а» перед англійським словом не чіпається", f, "а hello ", ua: false)

    // межі
    for (keys, result, name) in [("x ghbdsn ", "x привіт ", "літера не зі списку"), ("zz ghbdsn ", "zz привіт ", "дві літери"),
                                 ("z, ghbdsn ", "z, привіт ", "літера з розділовим знаком"), ("z  ghbdsn ", "z  привіт ", "два пробіли"),
                                 ("z hello ", "z hello ", "поточне слово не змінюється — попереднє теж")] {
        let f = field(); f.type(keys)
        expect("межа: \(name)", f, result)
    }
    for (code, name) in [(CGKeyCode(36), "Enter"), (123, "стрілка"), (48, "Tab")] {
        let f = field(); f.type("z "); f.key(code); f.type("ghbdsn ")
        expect("межа: \(name) між словами", f, "z привіт ")
    }
    f = field(); f.type("z "); f.monitor.handle(.leftMouseDown, CGEvent(source: nil)!); f.type("ghbdsn ")
    expect("межа: клік мишею між словами", f, "z привіт ")
    f = field(); f.type("z "); f.monitor.frontAppChanged(); f.type("ghbdsn ")
    expect("межа: зміна програми між словами", f, "z привіт ")
    f = field(); f.type("zx"); f.backspace(); f.type(" ghbdsn ")
    expect("стерта друга літера: слово знову однолітерне", f, "я привіт ")

    // винятки й захисти
    f = field { $0.exceptions.add("z") }; f.type("z ghbdsn ")
    expect("попереднє слово у винятках лишається", f, "z привіт ")
    f = field { $0.exceptions.add("ghbdsn") }; f.type("z ghbdsn ")
    expect("поточне слово у винятках: не змінюється нічого", f, "z ghbdsn ")
    f = field { $0.excluded = ExcludedApps(["com.example.allowed"]) }; f.type("z ghbdsn ")
    expect("програма-виняток", f, "z ghbdsn ")
    f = field(); f.monitor.paused = true; f.type("z ghbdsn ")
    expect("пауза", f, "z ghbdsn ")
    f = field { $0.respectManual = false }; f.monitor.selectSource?(layouts.ua!); f.type("z "); f.monitor.selectSource?(layouts.en!); f.type("ghbdsn ")
    expect("літера, набрана в іншій розкладці, не чіпається", f, "я привіт ")
    f = field(); f.type("z vzcj ")
    expect("разом із попереднім словом апостроф не додається (як у Windows)", f, "я мясо ")
    f = field { $0.autoMode = false }; f.type("z ghbdsn "); f.manual()
    expect("ручне перемикання чіпає лише поточне слово", f, "z привіт ")

    // скасування
    for early in [false, true] {
        let mode = early ? "раннє" : "після пробілу"
        var f = field(early: early); f.type("z ghbdsn "); f.backspace()
        if early { // Backspace після пробілу вже не скасовує раннє виправлення: діє лише одразу після нього
            expect("Backspace після пробілу за раннім виправленням лише стирає пробіл", f, "я привіт", ua: true)
        } else {
            expect("Backspace повертає обидва слова й розкладку", f, "z ghbdsn ", ua: false)
            ok("виняток — лише поточне слово, сповіщення одне", f.monitor.exceptions.all == ["ghbdsn"] && f.learned == ["ghbdsn"], "\(f.monitor.exceptions.all) \(f.learned)")
            f.backspace(); f.type(" z ghbdsn ")
            ok("скасоване слово більше не виправляється й не сповіщає вдруге", f.text.hasSuffix("z ghbdsn ") && f.learned == ["ghbdsn"], "«\(f.text)» \(f.learned)")
        }
        f = field(early: early); f.type("z ghbdsn "); f.manual()
        expect("подвійний Shift повертає обидва слова (\(mode))", f, "z ghbdsn ", ua: false)
        ok("і додає один виняток (\(mode))", f.learned.count == 1, "\(f.learned)")
        f.manual()
        expect("повторне натискання перемикає вже лише поточне слово (\(mode))", f, "z привіт ", ua: true)
    }
    f = field(early: true); f.type("z ghbd")
    expect("раннє виправлення перекладає обидва слова на 4-й літері", f, "я прив", ua: true)
    f.backspace()
    expect("Backspace одразу після раннього повертає обидва", f, "z ghbd", ua: false)
    f.type("sn ")
    expect("після скасування слово не чіпається", f, "z ghbdsn ", ua: false)
    f = field { $0.backspaceUndo = false }; f.type("z ghbdsn "); f.backspace()
    expect("«Backspace скасовує» вимкнено: лише стирає", f, "я привіт")

    // раннє виправлення чекає, поки набране збігається з початком слова-винятку (свідомо не як у Windows)
    func excepting(_ word: String) -> FakeField { field(early: true) { $0.exceptions.add(word) } }
    var e = excepting("ghbdsn"); e.type("ghbd")
    expect("виняток: початок слова достроково не виправляється", e, "ghbd", ua: false)
    e.type("sn ")
    expect("виняток: повне слово лишається", e, "ghbdsn ", ua: false)
    e = excepting("GHBDSN"); e.type("Ghbdsn ")
    expect("виняток: регістр не має значення", e, "Ghbdsn ", ua: false)
    e = excepting("ghbdsn"); e.type("ghbds")
    expect("спільний початок із винятком ще чекає", e, "ghbds", ua: false)
    e.type("l ")
    expect("«ghbdsl» розійшлося з винятком — виправляється", e, "привід ", ua: true)
    e = excepting("ghbdsn"); e.type("ghbdf")
    expect("інше слово зі спільним початком виправляється на 5-й літері", e, "прива", ua: true)
    e.type("nybq ")
    expect("і набирається до кінця", e, "приватний ", ua: true)
    e = excepting("ghbdsn"); e.type("ghbd ")
    expect("коротке слово-початок винятку виправляється після пробілу", e, "прив ", ua: true)
    e = excepting("ghbdsn"); e.type("z ghbd")
    expect("виняток: попереднє слово достроково теж не чіпається", e, "z ghbd", ua: false)
    e = excepting("ghbdsn"); e.type("z ghbdf")
    expect("розбіжність із винятком: обидва слова перекладаються", e, "я прива", ua: true)
    // додавання й видалення винятку тим самим шляхом, що й сповіщення: скасування → клік (`remove`)
    e = field(early: true); e.type("ghbd"); e.backspace()
    ok("раннє скасування додає початок слова", e.text == "ghbd" && e.learned == ["ghbd"], "«\(e.text)» \(e.learned)")
    e = field(); e.type("ghbdsn "); e.backspace(); e.monitor.earlySwitch = true; e.key(36); e.type("ghbdsn ")
    ok("після скасування повного слова раннє виправлення його не чіпає", e.learned == ["ghbdsn"] && e.text.hasSuffix("ghbdsn "), "«\(e.text)» \(e.learned)")
    e.monitor.exceptions.remove("ghbdsn"); e.key(36); e.type("ghbd")
    ok("після прибирання винятку раннє виправлення повертається", e.text.hasSuffix("прив"), "«\(e.text)»")

    // нове слово-виняток
    f = field { $0.undoAddsException = false }; f.type("z ghbdsn "); f.backspace()
    ok("без запам'ятовування: ні винятку, ні сповіщення", f.monitor.exceptions.all.isEmpty && f.learned.isEmpty && f.text == "z ghbdsn ", "\(f.learned)")
    f = field(); f.type("ghbdsn "); f.monitor.exceptions.add("ghbdsn"); f.backspace()
    ok("слово вже у винятках: сповіщення немає", f.learned.isEmpty && f.text == "ghbdsn ", "«\(f.text)» \(f.learned)")
    f = field(); f.type("ghbdsn "); f.backspace()
    let learned = f.learned
    f.monitor.exceptions.remove("ghbdsn"); f.type("") ; f.key(36); f.type("ghbdsn ")
    ok("після скасування винятку слово знову виправляється", learned == ["ghbdsn"] && f.text.hasSuffix("привіт "), "«\(f.text)» \(learned)")
}
