import Cocoa

/// M7.1: `SettingsController`, синхронізація меню, апостроф і «ґ». Окремий домен налаштувань і тимчасова тека списків;
/// гарячі клавіші підмінені (нічого не реєструється в системі), меню будується без значка в меню-барі.
func selfTestSettingsController(detector: Detector, layouts: Layouts, tmp: URL, check: (String, Bool, String) -> Void) {
    func ok(_ name: String, _ v: Bool, _ detail: String = "") { check("M7.1: " + name, v, detail) }
    let suite = TestDefaults.suite("selftest-m71-\(ProcessInfo.processInfo.processIdentifier)")
    let ud = UserDefaults(suiteName: suite)!
    ud.removePersistentDomain(forName: suite)
    defer { TestDefaults.remove(suite) }
    let dir = tmp.appendingPathComponent("monitor-m71", isDirectory: true)
    func fresh() -> Monitor { let m = Monitor(detector: detector, layouts: layouts, dataDir: dir); m.frontBundleID = { "com.example.app" }; return m }
    func stored(_ key: String) -> Bool? { ud.object(forKey: key) as? Bool }
    let store = SettingsStore(defaults: ud)

    // стандартні значення з `Settings.cs` (Windows), крім `Sound`; `macOnly` — лише macOS
    let windows: [String: Bool] = ["Enabled": true, "AutoMode": true, "EarlySwitch": true, "AutoComma": true, "SpaceAfterPunct": true, "FixApostrophe": true, "FixG": true,
        "FixCaps": true, "FixTwoCaps": true, "SentenceCaps": true, "SkipPasswords": true, "PauseInGames": true, "AutoReplace": true, "RespectManual": true,
        "FixOtherCyrillic": true, "FixUaInRu": false, "HotkeyTranslit": true, "HotkeyAmount": true, "HotkeyCase": true, "DoubleShift": true, "DoubleCtrl": true, "Sound": false /* рішення для macOS; у Windows — true */, "Flash": true,
        "IndicatorBig": false, "IndicatorHideFullScreen": true]
    let macOnly: Set<String> = ["HotkeyConvert", "BackspaceUndo", "UndoAddsException"]
    let diff = SettingsStore.items.filter { macOnly.contains($0.key) ? !$0.standard : windows[$0.key] != $0.standard }.map { $0.key }
    ok("стандартні значення збігаються з Windows", diff.isEmpty && Set(SettingsStore.items.map { $0.key }) == Set(windows.keys).union(macOnly), "\(diff)")
    let std = fresh()
    ok("стандартні літери: T, S, R (як у Windows) і L", std.toolKeys == TextToolKeys() && std.toolKeys.translit == 84 && std.toolKeys.amount == 83 && std.toolKeys.cycleCase == 82 && std.toolKeys.convert == 76)

    // контролер: кожен перемикач → Monitor і сховище, сповіщення, гарячі клавіші
    var applied = 0, notified = 0
    var refused: Set<Int> = []
    let m = fresh()
    let c = SettingsController(monitor: m, store: store, applyHotkeys: { m in applied += 1; return TextTool.hotkeyTools.filter { refused.contains(m.toolKeys.key($0)) } })
    c.addObserver { notified += 1 }
    ok("load без записів нічого не пише й не сповіщає", c.load() == 0 && notified == 0 && applied == 0 && SettingsStore.items.allSatisfy { stored($0.key) == nil })
    var bad: [String] = []
    for i in SettingsStore.items {
        let before = m[keyPath: i.path], n = notified, a = applied
        c.toggle(i.path)
        let hot = i.key == "Enabled" || (i.key.hasPrefix("Hotkey") && !m.paused) // під паузою реєструвати нічого
        if m[keyPath: i.path] == before || stored(i.key) != (i.inverted ? before : !before) || notified != n + 1 || applied != a + (hot ? 1 : 0) { bad.append("\(i.key):\(applied - a)") }
    }
    ok("кожен перемикач: Monitor, сховище, одне сповіщення; гарячі клавіші — лише пауза й їхні перемикачі", bad.isEmpty, "\(bad)")
    let n0 = notified; c.set(\.autoMode, m.autoMode)
    ok("те саме значення — без запису й сповіщення", notified == n0)
    let again = fresh(); store.load(into: again)
    ok("після «перезапуску» стан той самий", SettingsStore.items.allSatisfy { again[keyPath: $0.path] == m[keyPath: $0.path] })

    // побічні дії
    c.reset()
    let a0 = applied
    c.setExcluded("com.example.q", true); c.resetExcluded(); c.setAppLanguage("com.example.q", .ua); c.setAppLanguage("com.example.q", nil); c.reset()
    ok("виключення, мови програм і reset стандартного стану гарячі клавіші не чіпають", applied == a0, "\(applied - a0)")
    let gen = { (action: () -> Void) -> Bool in // чи скинуто слово й відкладені дії
        var ran = false; m.hidIdle = { 0 }; m.afterQuiet(0.01) { ran = true }; action(); m.hidIdle = { 1 }
        let end = Date().addingTimeInterval(0.1); while Date() < end { RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.005)) }
        return !ran
    }
    ok("контроль: без змін відкладена дія виконується", !gen({}))
    ok("пауза скасовує відкладені дії", gen({ c.set(\.paused, true) }) && stored("Enabled") == false)
    ok("зняття паузи теж скидає стан", gen({ c.set(\.paused, false) }) && stored("Enabled") == true)
    ok("виключення програми скасовує відкладені дії й зберігається", gen({ c.setExcluded("com.example.x", true) }) && (ud.string(forKey: SettingsStore.excludedKey) ?? "").contains("com.example.x"))
    c.setExcluded("com.example.x", false)
    ok("прибирання з виключень зберігається", !m.excluded.contains("com.example.x") && !(ud.string(forKey: SettingsStore.excludedKey) ?? "").contains("com.example.x"))
    c.setExcluded("com.example.y", true); c.resetExcluded()
    ok("«стандартний список» виключень", m.excluded == ExcludedApps() && ud.string(forKey: SettingsStore.excludedKey) == ExcludedApps().joined)
    c.setAppLanguage("com.example.ua", .ua)
    ok("мова програми зберігається", ud.string(forKey: SettingsStore.appLanguagesKey) == "com.example.ua=UA")
    c.setAppLanguage("com.example.ua", nil)
    ok("«Автоматично» прибирає запис програми", m.appLanguages.isEmpty && ud.string(forKey: SettingsStore.appLanguagesKey) == "")

    // перемикачі самих клавіш (без паузи)
    c.reset()
    var missed: [String] = []
    for kp in [\Monitor.hotkeyTranslit, \Monitor.hotkeyAmount, \Monitor.hotkeyCase, \Monitor.hotkeyConvert] {
        for _ in 0..<2 { let a = applied; c.toggle(kp); if applied != a + 1 { missed.append("\(applied - a)") } }
    }
    ok("кожен перемикач гарячої клавіші перереєстровує один раз", missed.isEmpty, "\(missed)")

    // літери гарячих клавіш
    var a2 = applied
    ok("літера гарячої клавіші зберігається й реєструється один раз", c.setToolKey(.translit, 75) && m.toolKeys.translit == 75 && ud.object(forKey: "TranslitKey") as? Int == 75 && applied == a2 + 1)
    a2 = applied
    ok("та сама літера — без перереєстрації", c.setToolKey(.translit, 75) && applied == a2)
    c.set(\.hotkeyAmount, false); a2 = applied
    ok("літера вимкненого інструмента зберігається без реєстрації", c.setToolKey(.amount, 77) && m.toolKeys.amount == 77 && applied == a2)
    c.setToolKey(.amount, 83); c.set(\.hotkeyAmount, true)
    ok("зайнята іншим інструментом літера відхиляється", !c.setToolKey(.amount, 75) && m.toolKeys.amount == 83)
    ok("не літера й не цифра відхиляється", !c.setToolKey(.amount, 32) && m.toolKeys.amount == 83)
    refused = [88]
    ok("система не віддала клавішу — лишається попередня, нічого не записано", !c.setToolKey(.translit, 88) && m.toolKeys.translit == 75 && ud.object(forKey: "TranslitKey") as? Int == 75)
    refused = []
    // аудит M7: перелік незайнятих клавіш оновлюється й після `setToolKey`
    refused = [75]; c.resumeHotkeys()
    let before75 = c.hotkeyFailures
    ok("нова вільна клавіша знімає стару помилку реєстрації", before75 == [.translit] && c.setToolKey(.translit, 78) && c.hotkeyFailures.isEmpty, "\(before75) → \(c.hotkeyFailures)")
    refused = [78, 90]; c.resumeHotkeys()
    ok("відхилена нова клавіша лишає помилку попередньої", !c.setToolKey(.translit, 90) && m.toolKeys.translit == 78 && c.hotkeyFailures == [.translit], "\(c.hotkeyFailures)")
    refused = []; c.resumeHotkeys()

    // reset
    for i in SettingsStore.items { c.toggle(i.path) }
    c.setExcluded("com.example.z", true); c.setAppLanguage("com.example.ua", .en)
    m.exceptions.add("тестовеслово")
    let n1 = notified, a1 = applied
    c.reset()
    let clean = fresh()
    ok("reset: стандартні значення в Monitor", SettingsStore.items.allSatisfy { m[keyPath: $0.path] == clean[keyPath: $0.path] } && m.excluded == ExcludedApps() && m.appLanguages.isEmpty && m.toolKeys == TextToolKeys())
    ok("reset: записи прибрано", SettingsStore.items.allSatisfy { stored($0.key) == nil } && ud.object(forKey: SettingsStore.excludedKey) == nil && ud.object(forKey: SettingsStore.appLanguagesKey) == nil && SettingsStore.toolKeyNames.allSatisfy { ud.object(forKey: $0.1) == nil })
    ok("reset: сповіщення й гарячі клавіші; списки слів не чіпаються", notified == n1 + 1 && applied == a1 + 1 && m.exceptions.contains("тестовеслово"))

    // меню
    let t = Target(c)
    c.addObserver { t.syncStates() }
    let menu = buildMenu(t)
    func synced() -> Bool { t.flagItems.allSatisfy { $0.0.state == (m[keyPath: $0.1] ? .on : .off) } }
    let keys = SettingsStore.items.filter { i in !t.flagItems.contains { $0.1 == i.path } }.map { $0.key }
    ok("у меню є кожен перемикач сховища", keys.isEmpty && t.flagItems.count == SettingsStore.items.count, "\(keys)")
    ok("початкові позначки меню відповідають Monitor", synced())
    for i in SettingsStore.items { c.toggle(i.path) }
    ok("зміна не з меню одразу видна в меню", synced())
    m.autoMode.toggle(); t.menuWillOpen(menu)
    ok("відкриття меню перечитує стан", synced())
    c.reset()
    ok("reset видно в меню", synced())
    _ = NSApplication.shared
    func perform(_ mi: NSMenuItem) { mi.menu!.performActionForItem(at: mi.menu!.index(of: mi)) } // дія пункту, без клавіатури й миші
    var wrong: [String] = []
    for (mi, kp) in t.flagItems {
        let i = SettingsStore.items.first { $0.path == kp }!
        for _ in 0..<2 {
            let before = m[keyPath: kp]; perform(mi)
            if m[keyPath: kp] == before || stored(i.key) != (i.inverted ? before : !before) || !synced() { wrong.append(i.key) }
        }
    }
    ok("дія кожного пункту-перемикача (головне меню й підменю) змінює Monitor, сховище й позначку", wrong.isEmpty, "\(wrong)")
    c.setExcluded("com.example.menu", true); t.menuWillOpen(menu)
    let listed = t.excludedListItem.submenu?.items.first { $0.representedObject as? String == "com.example.menu" }
    ok("підменю «Програми-винятки» показує додане ззовні", listed?.state == .on && t.excludedListItem.title == "Програми-винятки (\(m.excluded.list.count))")
    if let listed { perform(listed) }
    ok("дія пункту в підменю прибирає виключення", !m.excluded.contains("com.example.menu"))
    if let id = t.lastApp?.bundleIdentifier { // остання активна програма машини: лише читається її bundle id
        let was = m.excluded.contains(id)
        perform(t.excludeItem); t.menuWillOpen(menu)
        ok("«Не виправляти в цій програмі»: дія й позначка", m.excluded.contains(id) != was && t.excludeItem.state == (was ? .off : .on))
        c.setAppLanguage(id, .en); t.menuWillOpen(menu)
        ok("«Мова для програми»: позначка відповідає налаштуванню", t.appLangMenu.items.filter { $0.state == .on }.map { $0.representedObject as? String } == ["EN"])
        perform(t.appLangMenu.items[0]); t.menuWillOpen(menu)
        ok("«Мова для програми»: дія «Автоматично»", m.appLanguages.mode(for: id) == nil && t.appLangMenu.items[0].state == .on)
    }

    // апостроф і ґ: реальний шлях wordEnded
    guard let ua = layouts.ua else { ok("апостроф і ґ: пропущено, немає української розкладки", false); return }
    func typed(_ word: String, apostrophe: Bool, g: Bool) -> [String] {
        let codes = word.compactMap { ch in Layouts.charKeys.first { layouts.char(key: $0, shift: false, caps: false, in: ua) == ch } }
        guard codes.count == word.count else { return ["немає клавіш"] }
        let mm = fresh(); mm.fixApostrophe = apostrophe; mm.fixG = g; mm.earlySwitch = false; mm.hidIdle = { 1 }
        var got: [String] = []; mm.dryRun = { got.append($1) }
        mm.currentSource = { ua }; mm.selectSource = { _ in }
        mm.primeWord(codes: codes, layout: ua)
        mm.handle(.keyDown, CGEvent(keyboardEventSource: nil, virtualKey: 49, keyDown: true)!)
        let end = Date().addingTimeInterval(0.05); while Date() < end { RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.005)) }
        return got
    }
    ok("апостроф увімкнено: мясо → м'ясо", typed("мясо", apostrophe: true, g: true) == ["м'ясо "], "\(typed("мясо", apostrophe: true, g: true))")
    ok("апостроф вимкнено: мясо без змін", typed("мясо", apostrophe: false, g: true).isEmpty)
    ok("ґ увімкнено: гудзик → ґудзик", typed("гудзик", apostrophe: true, g: true) == ["ґудзик "], "\(typed("гудзик", apostrophe: true, g: true))")
    ok("ґ вимкнено: гудзик без змін", typed("гудзик", apostrophe: true, g: false).isEmpty)
    ok("вимкнення одного не вимикає інше", typed("мясо", apostrophe: true, g: false) == ["м'ясо "] && typed("гудзик", apostrophe: false, g: true) == ["ґудзик "])

    // переклад EN → UA: апостроф і ґ одразу (порядок Windows: регістр → переклад → написання)
    guard let en = layouts.en else { ok("переклад EN → UA: пропущено, немає англійської розкладки", false); return }
    final class Out { var got: [(Int, String)] = []; var selected: [String] = []; var cur: Layouts.Source; init(_ c: Layouts.Source) { cur = c } }
    var caseNo = 0
    func spin() { let end = Date().addingTimeInterval(0.05); while Date() < end { RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.005)) } }
    /// `word` — як слово читається українською; набирається тими самими клавішами в EN.
    func convert(_ word: String, shiftFirst: Bool = false, _ setup: (Monitor) -> Void = { _ in }) -> (Monitor, Out) {
        caseNo += 1
        let mm = Monitor(detector: detector, layouts: layouts, dataDir: tmp.appendingPathComponent("m71-\(caseNo)", isDirectory: true))
        let out = Out(en)
        mm.frontBundleID = { "com.example.app" }; mm.earlySwitch = false; mm.sentenceCaps = false; mm.hidIdle = { 1 }
        mm.dryRun = { out.got.append(($0, $1)) }
        mm.currentSource = { out.cur }; mm.selectSource = { out.cur = $0; out.selected.append($0.id) }
        setup(mm)
        for (i, ch) in word.enumerated() {
            let shift = (i == 0 && shiftFirst) || ch == "!"
            guard let code = Layouts.charKeys.first(where: { layouts.char(key: $0, shift: shift, caps: false, in: ua) == (i == 0 && shiftFirst ? ch.uppercased().first! : ch) }) else { return (mm, out) }
            let ev = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: true)!; ev.flags = shift ? .maskShift : []
            mm.handle(.keyDown, ev)
        }
        key(mm, 49); spin()
        return (mm, out)
    }
    func key(_ mm: Monitor, _ code: CGKeyCode) { let ev = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: true)!; ev.flags = []; mm.handle(.keyDown, ev) }
    func texts(_ o: Out) -> [String] { o.got.map { $0.1 } }
    func enText(_ w: String) -> String { String(w.map { ch in Layouts.charKeys.first { layouts.char(key: $0, shift: false, caps: false, in: ua) == ch }.flatMap { layouts.char(key: $0, shift: false, caps: false, in: en) } ?? "?" }) }
    for (word, spelled) in [("мясо", "м'ясо"), ("обєкт", "об'єкт"), ("память", "пам'ять"), ("гудзик", "ґудзик")] {
        // «гудзик» з EN сам не розпізнається, тому — через список примусового перекладу (у Windows він теж проходить `SpellUa`)
        let (_, o) = convert(word) { if spelled.hasPrefix("ґ") { $0.force.setAll([word]) } }
        ok("EN → UA: \(enText(word)) → \(spelled)", texts(o) == [spelled + " "] && o.got.first?.0 == word.count + 1 && o.selected == [ua.id], "\(o.got)")
    }
    do { let (_, o) = convert("мясо") { $0.fixApostrophe = false }; ok("EN → UA, апостроф вимкнено: мясо", texts(o) == ["мясо "], "\(o.got)") }
    do { let (_, o) = convert("гудзик") { $0.force.setAll(["гудзик"]); $0.fixG = false }; ok("EN → UA, ґ вимкнено: гудзик", texts(o) == ["гудзик "], "\(o.got)") }
    do { let (_, o) = convert("мясо") { $0.fixG = false }; let (_, p) = convert("гудзик") { $0.force.setAll(["гудзик"]); $0.fixApostrophe = false }
        ok("EN → UA: вимкнення одного не вимикає інше", texts(o) == ["м'ясо "] && texts(p) == ["ґудзик "], "\(o.got) \(p.got)") }
    do { let (_, o) = convert("мясо", shiftFirst: true); ok("EN → UA: велика літера зберігається (М'ясо)", texts(o) == ["М'ясо "], "\(o.got)") }
    do { let (_, o) = convert("мясо!"); ok("EN → UA: розділовий знак у кінці зберігається", texts(o) == ["м'ясо! "], "\(o.got)") }
    do { let (_, o) = convert("привіт"); ok("регресія: ghbdsn → привіт без змін написання", texts(o) == ["привіт "], "\(o.got)") }
    do { let (mm, o) = convert("мясо") { $0.autoMode = false }; ok("регресія: автовиправлення вимкнено — нічого", o.got.isEmpty && !mm.autoMode) }
    do { let (_, o) = convert("мясо") { $0.exceptions.add(enText("мясо")) }; ok("регресія: слово-виняток не чіпається", o.got.isEmpty, "\(o.got)") }
    do { let (mm, o) = convert("мясо"); key(mm, 51); spin()
        ok("скасування Backspace: стерто виправлений текст, повернуто набране й розкладку, слово у винятках",
           o.got.count == 2 && o.got[1] == (5, "\(enText("мясо")) ") && o.selected == [ua.id, en.id] && mm.exceptions.contains(enText("мясо")), "\(o.got) \(o.selected)") }
    do { let (mm, o) = convert("мясо"); mm.manualConvert(); spin()
        ok("скасування подвійним Shift: стерто 5+1 символів, повернуто набране", o.got.count == 2 && o.got[1] == (6, "\(enText("мясо")) ") && mm.exceptions.contains(enText("мясо")), "\(o.got)")
        mm.manualConvert(); spin()
        ok("повторний подвійний Shift: ручний переклад без апострофа (як Toggle у Windows)", o.got.count == 3 && o.got[2] == (5, "мясо "), "\(o.got)") }
    do { let (mm, o) = convert("мясо") { $0.backspaceUndo = false }; key(mm, 51); spin(); ok("регресія: скасування Backspace вимкнено — нічого не повертає", o.got.count == 1 && !mm.exceptions.contains(enText("мясо")), "\(o.got)") }

    // M7.2: власне вікно (`ownUIActive`) і пункт меню; саме вікно перевіряє `--uitest`
    ok("M7.2: у меню є «Налаштування…» (⌘,)", menu.items.first { $0.title == "Налаштування…" }?.keyEquivalent == ",")
    do {
        let (mm, o) = convert("привіт") { $0.ownUIActive = { true } }
        ok("M7.2: власне вікно активне — нічого не виправляється", o.got.isEmpty && mm.isExcludedNow() && !mm.isExcludedAppNow(), "\(o.got)")
        var manual = 0; mm.onManualSelection = { manual += 1 }; mm.manualConvert()
        ok("M7.2: власне вікно активне — ручне виправлення не діє", manual == 0 && o.got.isEmpty)
    }
    do { let (mm, o) = convert("привіт"); ok("M7.2: за замовчуванням власне вікно не впливає", !mm.ownUIActive() && texts(o) == ["привіт "]) }

    // M7.3: відновлення стандартних гарячих клавіш чіпає лише їхню сторінку
    do {
        let suite73 = TestDefaults.suite("selftest-m73-\(ProcessInfo.processInfo.processIdentifier)")
        let ud = UserDefaults(suiteName: suite73)!
        defer { TestDefaults.remove(suite73) }
        var calls: [String] = []
        let m = Monitor(detector: detector, layouts: layouts, dataDir: tmp.appendingPathComponent("m73", isDirectory: true))
        let c = SettingsController(monitor: m, store: SettingsStore(defaults: ud), applyHotkeys: { _ in calls.append("apply"); return [] }, unregisterHotkeys: { calls.append("off") })
        c.set(\.doubleShift, false); c.set(\.hotkeyAmount, false); c.set(\.fixCaps, false); _ = c.setToolKey(.translit, 75)
        calls = []; c.resetHotkeys()
        ok("M7.3: відновлення гарячих клавіш: стандартні літери й перемикачі", m.toolKeys == TextToolKeys() && m.doubleShift && m.hotkeyAmount && ud.object(forKey: "DoubleShift") as? Bool == true)
        ok("M7.3: інші налаштування не чіпаються", !m.fixCaps && ud.object(forKey: "FixCaps") as? Bool == false)
        ok("M7.3: спершу зняти, потім зареєструвати", calls == ["off", "apply"], "\(calls)")
    }
}
