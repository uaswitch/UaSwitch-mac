import AppKit
import Carbon

/// Захист (TST-11) для блоку E: дані розкладки, реакція на зовнішнє редагування списків, дозвіл перед синтетичним введенням.
func hotPathChecks(_ layouts: Layouts, _ check: (String, Bool, String) -> Void) {
    // OPT-09: символ клавіші збігається з прямим викликом системи для кожної клавіші, регістру й розкладки
    func direct(_ key: UInt16, _ shift: Bool, _ caps: Bool, _ s: Layouts.Source) -> Character? {
        guard let p = TISGetInputSourceProperty(s.ref, kTISPropertyUnicodeKeyLayoutData) else { return nil }
        let data = Unmanaged<CFData>.fromOpaque(p).takeUnretainedValue()
        var dead: UInt32 = 0, buf = [UniChar](repeating: 0, count: 8), len = 0
        let mods = UInt32((shift ? shiftKey >> 8 : 0) | (caps ? alphaLock >> 8 : 0))
        let err = UCKeyTranslate(unsafeBitCast(CFDataGetBytePtr(data), to: UnsafePointer<UCKeyboardLayout>.self), key, UInt16(kUCKeyActionDown), mods,
                                 UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysBit), &dead, buf.count, &len, &buf)
        guard err == noErr, len == 1, let u = Unicode.Scalar(buf[0]), u.properties.generalCategory != .control else { return nil }
        return Character(u)
    }
    func mismatches() -> Int {
        let sources = [layouts.ua, layouts.en, Layouts.installed("com.apple.keylayout.RussianWin"), layouts.current()].compactMap { $0 }
        var bad = 0
        for s in sources { for k in Layouts.charKeys { for shift in [false, true] { for caps in [false, true] where layouts.char(key: k, shift: shift, caps: caps, in: s) != direct(k, shift, caps, s) { bad += 1 } } } }
        return bad
    }
    var bad = mismatches()
    check("розкладки: символи клавіш збігаються з системними", bad == 0, "\(bad)")
    layouts.refresh()
    bad = mismatches()
    check("розкладки: після оновлення списку символи ті самі", bad == 0 && layouts.ready, "\(bad)")
    let now = TISCopyCurrentKeyboardLayoutInputSource().takeRetainedValue()
    let first = layouts.current(), second = layouts.current()
    check("розкладки: поточна — та, що в системі, і вдруге", first.map { CFEqual($0.ref, now) } == true && second?.id == first?.id && second?.isUa == first?.isUa, first?.id ?? "nil")

    // OPT-10: зовнішнє редагування файлу підхоплюється (запис на місці, атомарна заміна, видалення, посилання)
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("uaswitch-stamp-test-\(getpid())", isDirectory: true)
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let file = dir.appendingPathComponent("w.txt")
    func put(_ s: String, atomically: Bool = true, to url: URL = file) { try? s.write(to: url, atomically: atomically, encoding: .utf8) }
    put("один\n")
    let list = WordList(dir: dir, file: "w.txt", header: "#")
    var seen = [list.contains("один")]
    var version = list.version
    seen.append(list.version == version)
    put("два!\n", atomically: false); seen.append(list.contains("два") && !list.contains("один") && list.version != version)
    put("три!\n"); seen.append(list.contains("три") && !list.contains("два")) // той самий розмір, інший файл
    put("чотири\n", atomically: false); seen.append(list.contains("чотири"))
    version = list.version
    try? FileManager.default.removeItem(at: file); seen.append(!list.contains("чотири") && list.version != version)
    let a = dir.appendingPathComponent("a.txt"), b = dir.appendingPathComponent("b.txt")
    put("альфа\n", to: a); put("бета!\n", to: b)
    try? FileManager.default.createSymbolicLink(at: file, withDestinationURL: a); seen.append(list.contains("альфа"))
    put("гамма\n", to: a); seen.append(list.contains("гамма"))
    try? FileManager.default.removeItem(at: file); try? FileManager.default.createSymbolicLink(at: file, withDestinationURL: b); seen.append(list.contains("бета"))
    check("списки: зовнішні зміни, заміна, видалення й посилання підхоплюються", !seen.contains(false), "\(seen)")
    let auto = AutoReplace(dir: dir, file: "r.txt")
    let rules = dir.appendingPathComponent("r.txt")
    put("ab\tперший\n", to: rules); var got = [auto.tryMatch("ab")?.repl == "перший"]
    put("ab\tдругий\n", to: rules); got.append(auto.tryMatch("ab")?.repl == "другий")
    try? FileManager.default.removeItem(at: rules); got.append(auto.tryMatch("ab") == nil && auto.count == 0)
    check("автозаміна: зовнішні зміни й видалення підхоплюються", !got.contains(false), "\(got)")

    // OPT-13: дозвіл «ніби є», але події не доходять — ні клавіш, ні змін буфера на жодному системному шляху
    let saved = (Permission.delivery, Permission.secureInput, Permission.clock)
    var later = 0.0
    Permission.secureInput = { false }; Permission.delivery = { _ in false }
    let pb = NSPasteboard(name: NSPasteboard.Name("ua.uaswitch.selftest.blocke.\(getpid())"))
    defer { pb.releaseGlobally() }
    pb.clearContents(); pb.setString("чужий вміст", forType: .string)
    let io = SystemSelectionIO(pasteboard: pb); io.useAX = false
    var posted = 0
    io.chord = { _, _ in posted += 1 }; io.keys = { _, _, _ in posted += 1 }
    let count = pb.changeCount
    var read: SelectionRead?, wrote: Bool?, extended: ExtendRead?
    io.read { read = $0 }
    io.write("нове", original: "старе") { wrote = $0 }
    io.extendLeft(tail: "а", caret: nil) { extended = $0 }
    io.collapseSelection(caret: nil)
    let end = Date().addingTimeInterval(1.5)
    while (read == nil || wrote == nil || extended == nil) && Date() < end { RunLoop.current.run(until: Date().addingTimeInterval(0.02)) }
    check("події не доходять: буфер і клавіші не чіпаються", read == .unavailable && wrote == false && extended == .failed && posted == 0 && pb.changeCount == count,
          "\(posted) \(String(describing: read)) \(String(describing: wrote))")
    Permission.delivery = { _ in true }; later = ProcessInfo.processInfo.systemUptime + Permission.retryAfter + 1
    Permission.clock = { later }
    _ = Permission.verifyWrite() // скинути позначку «не доходить»
    (Permission.delivery, Permission.secureInput, Permission.clock) = saved
}

/// OPT-08: один запит на початку слова; перед записом — два, і фокус читається останнім. Нічого не надсилається.
func focusGateChecks(_ detector: Detector, _ layouts: Layouts, _ check: (String, Bool, String) -> Void) {
    guard let en = layouts.en, !IsSecureEventInputEnabled() else { return check("фокус: потрібні англійська розкладка й вимкнений Secure Input", false, "") }
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("uaswitch-focus-test-\(getpid())", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let m = Monitor(detector: detector, layouts: layouts, dataDir: dir)
    let field = AXUIElementCreateApplication(1), other = AXUIElementCreateApplication(2)
    var element: AXUIElement? = field, secure: AXUIElement?, queries = 0
    var later: (() -> Void)? // зміна фокуса одразу після наступного запиту
    m.focusedElement = { queries += 1; defer { later?(); later = nil }; return element }
    m.isSecureElement = { el in secure.map { CFEqual($0, el) } ?? false }
    m.frontBundleID = { "com.example.editor" }; m.ownUIActive = { false }; m.currentSource = { en }
    func start() -> Bool {
        element = field; secure = nil; m.reset(); queries = 0
        m.handle(.keyDown, CGEvent(keyboardEventSource: nil, virtualKey: 5, keyDown: true)!) // одна літера: жодних виправлень
        return queries == 1
    }
    func gate(_ change: () -> Void) -> (ok: Bool, queries: Int) { change(); queries = 0; let ok = m.canWrite(); return (ok, queries) }
    let one = start()
    let same = gate {}
    check("фокус: один запит на початку слова, два перед записом", one && same.ok && same.queries == 2, "\(one) \(same)")
    _ = start(); let between = gate { later = { element = other } }
    check("фокус: зміна між перевіркою пароля й записом помічена", !between.ok, "\(between)")
    _ = start(); let moved = gate { element = other }
    _ = start(); let gone = gate { element = nil }
    check("фокус: інший чи зниклий елемент — запис заборонено", !moved.ok && !gone.ok, "\(moved) \(gone)")
    _ = start(); let skipped = m.stats.skippedSecure; let password = gate { secure = field }
    _ = start(); let otherPassword = gate { element = other; secure = other }
    check("фокус: поле пароля перед записом — запис заборонено й пораховано", !password.ok && !otherPassword.ok && m.stats.skippedSecure == skipped + 2, "\(m.stats.skippedSecure - skipped)")
}
