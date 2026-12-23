import Cocoa
import Carbon

/// `--uitest [тека]`: вікно налаштувань (M7.2) в ізольованому домені налаштувань і тимчасовій теці списків. Слухач клавіатури
/// не запускається, гарячі клавіші не реєструються, системні клавіатурні події не надсилаються, загальний буфер обміну не
/// читається й не змінюється. Дії виконуються всередині процесу. Якщо задано теку — знімки вікна у світлій і темній темах.
func runUITest(_ monitor: Monitor, dataDir: URL, shots: String?) {
    Timer.scheduledTimer(withTimeInterval: 0.3, repeats: false) { _ in uiTest(monitor, dataDir: dataDir, shots: shots) }
}

private func uiTest(_ monitor: Monitor, dataDir: URL, shots: String?) {
    var total = 0, fail = 0
    func check(_ name: String, _ ok: Bool, _ detail: String = "") { total += 1; if !ok { fail += 1 }; print("\(ok ? "OK  " : "FAIL") \(name) \(detail)") }
    func pump(_ s: Double = 0.3) {
        let end = Date().addingTimeInterval(s)
        while Date() < end { if let e = NSApp.nextEvent(matching: .any, until: Date().addingTimeInterval(0.01), inMode: .default, dequeue: true) { NSApp.sendEvent(e) } }
    }
    let clipboard = NSPasteboard.general.changeCount
    let real = NSDictionary(dictionary: UserDefaults.standard.persistentDomain(forName: SettingsStore.suiteName) ?? [:])
    let suite = "ua.uaswitch.mac.uitest-\(ProcessInfo.processInfo.processIdentifier)"
    let ud = UserDefaults(suiteName: suite)!
    ud.removePersistentDomain(forName: suite)

    // гарячі клавіші — підставні: лише рахуємо зняття й реєстрацію; `busy` — клавіша «зайнята системою»
    var applied = 0, suspended = 0, busy: Int?
    let controller = SettingsController(monitor: monitor, store: SettingsStore(defaults: ud),
                                        applyHotkeys: { m in applied += 1; return TextTool.hotkeyTools.filter { m.toolKeys.key($0) == busy } },
                                        unregisterHotkeys: { suspended += 1 })
    var granted = true, opened: [URL] = []
    var env = SettingsEnvironment()
    env.inputMonitoring = { granted }; env.accessibility = { granted }; env.open = { opened.append($0) }
    let t = Target(controller)
    let menu = buildMenu(t)
    let settings = attachSettingsWindow(t, env: env)
    func perform(_ item: NSMenuItem) { item.menu!.performActionForItem(at: item.menu!.index(of: item)) }
    func windows() -> [NSWindow] { NSApp.windows.filter { $0.delegate is SettingsWindowController } }

    // меню-бар і відкриття
    check("до відкриття: без значка в Dock", NSApp.activationPolicy() == .accessory && windows().isEmpty)
    let item = menu.items.first { $0.title == "Налаштування…" }
    check("пункт «Налаштування…» (⌘,) у меню-барі", item?.keyEquivalent == ",")
    // остання стороння програма: лише читається
    let other = NSWorkspace.shared.runningApplications.first { $0.bundleIdentifier == "com.apple.finder" }
    t.noteActivated(other)
    if let item { perform(item) }
    pump(0.8)
    guard let window = settings.window else { check("вікно відкрилось", false); exit(1) }
    check("вікно відкрилось, видиме й активне", window.isVisible && NSApp.isActive && window.isKeyWindow, "visible=\(window.isVisible) active=\(NSApp.isActive) key=\(window.isKeyWindow)")
    check("поки вікно відкрите — значок у Dock і ⌘Tab", NSApp.activationPolicy() == .regular)
    if let item { perform(item) }
    pump()
    check("повторне відкриття — те саме єдине вікно", windows().count == 1 && settings.window === window)

    // розмір і теми
    let content = window.contentRect(forFrameRect: window.frame).size
    check("розмір 780×560, можна збільшувати", content == SettingsWindowController.size && window.styleMask.contains(.resizable) && window.contentMinSize == SettingsWindowController.size, "\(content)")
    let frame = window.frame
    window.setFrame(NSRect(x: frame.minX, y: frame.minY, width: 940, height: 680), display: true); pump()
    check("після збільшення бічна панель і вміст на місці", window.frame.width == 940 && settings.sidebar.view.frame.width >= 220 && settings.sidebar.view.frame.width <= 280 && (settings.pane?.view.frame.width ?? 0) > 600, "\(settings.sidebar.view.frame.width) \(settings.pane?.view.frame.width ?? 0)")
    window.setFrame(frame, display: true); pump()
    check("тема автоматична: вікно й застосунок не задають свою", window.appearance == nil && NSApp.appearance == nil)

    // бічна панель
    let rows = settings.sidebar.sectionRows
    check("усі розділи в бічній панелі за порядком", rows.map { $0.section } == SettingsSection.allCases, "\(rows.map { $0.section.title })")
    let headers = (0..<settings.sidebar.outline.numberOfRows).filter { r in !rows.contains { $0.row == r } }
    check("чотири заголовки груп, їх не можна вибрати; порожніх рядків немає", headers.count == 4 && settings.sidebar.outline.numberOfRows == SettingsSection.allCases.count + 4 && headers.allSatisfy { !settings.sidebar.outlineView(settings.sidebar.outline, shouldSelectItem: settings.sidebar.outline.item(atRow: $0)!) })
    check("усі значки SF Symbols існують", SettingsSection.allCases.allSatisfy { NSImage(systemSymbolName: $0.symbol, accessibilityDescription: nil) != nil })
    var wrong: [String] = []
    for r in rows {
        settings.sidebar.outline.selectRowIndexes([r.row], byExtendingSelection: false); pump(0.1)
        if settings.pane?.section != r.section || window.title != r.section.title || settings.pane?.view.window !== window { wrong.append(r.section.title) }
    }
    check("вибір рядка показує свій розділ і заголовок", wrong.isEmpty, "\(wrong)")

    // перемикач ↔ контролер ↔ меню
    settings.sidebar.select(.general); pump()
    guard let toggle = settings.pane?.switches["Enabled"] else { check("перемикач у «Загальних»", false); exit(1) }
    let pauseItem = t.flagItems.first { $0.1 == \Monitor.paused }!.0
    controller.addObserver { t.syncStates() }
    check("перемикач показує стан Monitor", toggle.state == .on && !monitor.paused)
    toggle.performClick(nil); pump()
    check("клік: пауза в Monitor, сховищі й меню", monitor.paused && ud.object(forKey: "Enabled") as? Bool == false && pauseItem.state == .on && toggle.state == .off)
    toggle.performClick(nil); pump()
    check("другий клік повертає", !monitor.paused && ud.object(forKey: "Enabled") as? Bool == true && pauseItem.state == .off)
    perform(pauseItem); pump()
    check("зміна з меню видна у вікні", monitor.paused && toggle.state == .off)
    perform(pauseItem); pump()

    // M7.3: кожен перемикач ↔ Monitor, сховище, меню
    var seen: [String] = []
    for section in [SettingsSection.general, .correction, .hotkeys] {
        settings.sidebar.select(section); pump(0.2)
        guard let pane = settings.pane else { continue }
        var broken: [String] = []
        for (key, s) in pane.switches.sorted(by: { $0.key < $1.key }) {
            seen.append(key)
            let item = SettingsStore.items.first { $0.key == key }!
            let menuItem = t.flagItems.first { $0.1 == item.path }?.0
            func consistent(_ on: Bool) -> Bool {
                let v = monitor[keyPath: item.path], shown = item.inverted ? !v : v
                return shown == on && s.state == (on ? .on : .off) && menuItem.map { ($0.state == .on) == v } != false
            }
            let was = s.state == .on
            var ok = consistent(was)
            s.performClick(nil); pump(0.05); ok = ok && consistent(!was) && ud.object(forKey: key) as? Bool == !was
            s.performClick(nil); pump(0.05); ok = ok && consistent(was) && ud.object(forKey: key) as? Bool == was
            if let menuItem { perform(menuItem); pump(0.05); ok = ok && consistent(!was); perform(menuItem); pump(0.05); ok = ok && consistent(was) }
            if !ok { broken.append(key) }
        }
        check("«\(section.title)»: перемикачі (\(pane.switches.count)) узгоджені з Monitor, сховищем і меню в обидва боки", broken.isEmpty && !pane.switches.isEmpty, "\(broken)")
        let document = pane.scroll.documentView!
        check("«\(section.title)»: вміст уміщається по ширині й прокручується", document.frame.width <= pane.scroll.contentView.bounds.width + 0.5 && document.frame.height > 100, "\(document.frame.size) / \(pane.scroll.contentView.bounds.size)")
    }
    let allKeys = SettingsStore.items.map { $0.key }.filter { $0 != "AutoReplace" }.sorted() // AutoReplace — сторінка «Автозаміна», M7.5
    check("усі перемикачі на трьох сторінках, кожен один раз", seen.sorted() == allKeys, "\(seen.count) з \(allKeys.count)")

    // довгі назви не обрізаються й не перекривають елементи керування (найменший розмір вікна)
    func leaves(_ v: NSView) -> [NSView] {
        if v.isHidden { return [] }
        if v is NSControl { return [v] }
        return v.subviews.flatMap(leaves)
    }
    func layoutProblems() -> [String] {
        window.layoutIfNeeded()
        guard let pane = settings.pane, let document = pane.scroll.documentView else { return ["немає сторінки"] }
        var bad: [String] = []
        let controls = leaves(document).filter { !($0 is NSScroller) }
        for c in controls {
            let text = (c as? NSTextField)?.stringValue ?? (c as? NSButton)?.title ?? ""
            if let f = c as? NSTextField, let cell = f.cell, cell.wraps {
                if cell.cellSize(forBounds: NSRect(x: 0, y: 0, width: f.bounds.width, height: 10_000)).height > f.bounds.height + 0.5 { bad.append("обрізано: \(text)") }
            } else if (c is NSTextField || c is NSButton), c.intrinsicContentSize.width > c.bounds.width + 0.5 { bad.append("обрізано: \(text)") }
            if !document.bounds.insetBy(dx: -0.5, dy: -0.5).contains(c.convert(c.bounds, to: document)) { bad.append("за межами: \(text)") }
        }
        let rects = controls.map { $0.alignmentRect(forFrame: $0.frame) }
        for i in controls.indices { for j in controls.indices where j > i {
            let a = controls[i].superview!.convert(rects[i], to: document), b = controls[j].superview!.convert(rects[j], to: document)
            if a.insetBy(dx: 0.5, dy: 0.5).intersects(b.insetBy(dx: 0.5, dy: 0.5)) { bad.append("перекриття: \((controls[i] as? NSTextField)?.stringValue ?? "?") / \((controls[j] as? NSTextField)?.stringValue ?? "?")") }
        } }
        return bad
    }
    var layoutBad: [String] = []
    for section in SettingsSection.allCases { settings.sidebar.select(section); pump(0.2); layoutBad += layoutProblems() }
    settings.sidebar.select(.hotkeys); pump(0.2)
    settings.pane!.buttons["HotkeyTranslit"]!.performClick(nil); pump(); layoutBad += layoutProblems() // «Натисніть клавішу…»
    settings.pane!.stopRecording()
    busy = 74; _ = controller.setToolKey(.translit, 74); controller.resumeHotkeys(); settings.pane!.sync(); pump(); layoutBad += layoutProblems(); busy = nil; controller.resumeHotkeys()
    check("сторінки: тексти не обрізані й не перекривають елементи", layoutBad.isEmpty, "\(layoutBad)")
    var cut: [String] = []
    for r in 0..<settings.sidebar.outline.numberOfRows {
        if let cell = settings.sidebar.outline.view(atColumn: 0, row: r, makeIfNecessary: true) as? NSTableCellView {
            for case let f as NSTextField in cell.subviews { cell.layoutSubtreeIfNeeded(); if f.intrinsicContentSize.width > f.bounds.width + 0.5 { cut.append(f.stringValue) } }
        }
    }
    check("бічна панель: назви не обрізані", cut.isEmpty, "\(cut)")

    // дозволи й переходи в системні налаштування
    settings.sidebar.select(.general); pump(0.2)
    check("дозволи видані — «Дозволено»", settings.pane?.labels["inputMonitoring"]?.stringValue == "Дозволено" && settings.pane?.labels["accessibility"]?.stringValue == "Дозволено")
    granted = false; settings.pane?.sync()
    check("дозволів немає — «Не дозволено»", settings.pane?.labels["inputMonitoring"]?.stringValue == "Не дозволено" && settings.pane?.labels["accessibility"]?.stringValue == "Не дозволено")
    granted = true; settings.pane?.sync()
    for id in ["inputMonitoring", "accessibility", "keyboard"] { settings.pane?.buttons[id]?.performClick(nil) }
    check("кнопки «Відкрити…» ведуть у свої системні налаштування", opened == [SettingsEnvironment.inputMonitoringURL, SettingsEnvironment.accessibilityURL, SettingsEnvironment.keyboardURL], "\(opened.map { $0.absoluteString })")

    // запис гарячих клавіш (події лише всередині процесу)
    settings.sidebar.select(.hotkeys); pump(0.2)
    func press(_ code: UInt16, _ flags: NSEvent.ModifierFlags = []) {
        let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                 context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: code)!
        NSApp.postEvent(e, atStart: false); pump(0.2)
    }
    func button(_ id: String) -> ActionButton { settings.pane!.buttons[id]! }
    func message(_ id: String) -> String { settings.pane!.labels[id]!.stringValue }
    check("стандартні сполучення на кнопках", ["HotkeyConvert", "HotkeyTranslit", "HotkeyAmount", "HotkeyCase"].map { button($0).title } == ["⌃⌥L", "⌃⌥T", "⌃⌥S", "⌃⌥R"])
    let off = suspended, on = applied
    button("HotkeyTranslit").performClick(nil); pump()
    check("запис: сполучення тимчасово знято", settings.pane?.recording == .translit && suspended == off + 1 && applied == on && button("HotkeyTranslit").title == "Натисніть клавішу…")
    press(40) // K
    check("нова клавіша збережена й зареєстрована", monitor.toolKeys.translit == 75 && ud.object(forKey: "TranslitKey") as? Int == 75 && button("HotkeyTranslit").title == "⌃⌥K" && settings.pane?.recording == nil && applied > on)
    button("HotkeyTranslit").performClick(nil); press(1, [.control, .option]) // ⌃⌥S — зайнята «Сумою прописом»
    check("зайнята іншою дією: попередня лишається, є пояснення", monitor.toolKeys.translit == 75 && message("HotkeyTranslit").contains("уже призначено"), message("HotkeyTranslit"))
    busy = 74 // J
    button("HotkeyTranslit").performClick(nil); press(38)
    check("зайнята системою: попередня лишається, є пояснення", monitor.toolKeys.translit == 75 && message("HotkeyTranslit").contains("займає система"), message("HotkeyTranslit"))
    busy = nil
    button("HotkeyAmount").performClick(nil); press(122) // F1
    check("не літера й не цифра: відхилено", monitor.toolKeys.amount == 83 && message("HotkeyAmount").contains("літера"))
    var before = applied
    button("HotkeyAmount").performClick(nil); press(53)
    check("Esc скасовує запис і повертає реєстрацію", monitor.toolKeys.amount == 83 && settings.pane?.recording == nil && applied == before + 1)
    before = applied
    button("HotkeyCase").performClick(nil); button("HotkeyCase").performClick(nil); pump()
    check("повторний клік по кнопці скасовує запис", settings.pane?.recording == nil && applied == before + 1)
    before = applied
    button("HotkeyCase").performClick(nil); settings.sidebar.select(.general); pump()
    check("перехід в інший розділ скасовує запис", applied == before + 1)
    settings.sidebar.select(.hotkeys); pump(0.2)
    settings.pane!.switches["DoubleShift"]!.performClick(nil); settings.pane!.switches["HotkeyCase"]!.performClick(nil); pump()
    button("restoreHotkeys").performClick(nil); pump()
    check("«Відновити стандартні»: сполучення й перемикачі цієї сторінки", monitor.toolKeys == TextToolKeys() && monitor.doubleShift && monitor.hotkeyCase && ud.object(forKey: "TranslitKey") as? Int == 84
          && settings.pane?.switches["DoubleShift"]?.state == .on && button("HotkeyTranslit").title == "⌃⌥T" && message("HotkeyTranslit").isEmpty)
    before = applied
    button("HotkeyCase").performClick(nil); window.performClose(nil); pump(0.6)
    check("закриття вікна скасовує запис", applied == before + 1 && !window.isVisible)
    if let item { perform(item) }
    pump(0.8)
    settings.sidebar.select(.general); pump()

    // власні поля захищені
    check("власне вікно активне — Monitor вважає це виключенням", monitor.ownUIActive() && monitor.isExcludedNow() && !monitor.isExcludedAppNow())
    if let en = monitor.layoutsForUITest.en {
        var typed = 0, manual = 0
        monitor.dryRun = { _, _ in typed += 1 }; monitor.hidIdle = { 1 }; monitor.currentSource = { en }; monitor.selectSource = { _ in }; monitor.earlySwitch = false
        monitor.onManualSelection = { manual += 1 }
        func word() { // «ghbdsn» і пробіл напряму в Monitor, без системних подій
            for code: CGKeyCode in [5, 4, 11, 2, 1, 45, 49] { let e = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: true)!; e.flags = []; monitor.handle(.keyDown, e) }
            pump(0.1)
        }
        func doubleShift() {
            for flags: CGEventFlags in [.maskShift, [], .maskShift, []] { let e = CGEvent(keyboardEventSource: nil, virtualKey: 56, keyDown: !flags.isEmpty)!; e.type = .flagsChanged; e.flags = flags; monitor.handle(.flagsChanged, e) }
            pump(0.1)
        }
        word(); doubleShift(); monitor.manualConvert()
        check("у власному вікні: ні автовиправлення, ні ручного, ні подвійного Shift", typed == 0 && manual == 0, "typed=\(typed) manual=\(manual)")
        let tools = SelectionTools(monitor: monitor)
        var blocked = 0
        for tool in TextTool.hotkeyTools { tools.run(tool, viaMenu: false) { if case .blocked = $0 { blocked += 1 } } }
        check("у власному вікні: дії гарячих клавіш заблоковано до читання тексту", blocked == TextTool.hotkeyTools.count, "\(blocked)")
        let gate = monitor.ownUIActive
        monitor.ownUIActive = { false }; monitor.frontBundleID = { "com.example.other" }
        word()
        check("контроль: поза власним вікном те саме слово виправляється", typed == 1, "typed=\(typed)")
        monitor.ownUIActive = gate; monitor.dryRun = nil; monitor.earlySwitch = true; monitor.resetAll()
    } else { check("захист власних полів: немає англійської розкладки", false) }

    // остання стороння програма
    t.noteActivated(NSRunningApplication.current); t.menuWillOpen(menu)
    check("остання активна стороння програма не замінюється на UaSwitch", t.lastApp != nil && t.lastApp?.processIdentifier != ProcessInfo.processInfo.processIdentifier && (other == nil || t.lastApp?.bundleIdentifier != nil))

    // головне меню й клавіші редагування (у тимчасовому полі цього вікна)
    let main = NSApp.mainMenu
    let shortcuts = (main?.items ?? []).flatMap { $0.submenu?.items ?? [] }.filter { !$0.keyEquivalent.isEmpty }
    func shortcut(_ key: String, _ action: String) -> Bool { shortcuts.contains { $0.keyEquivalent == key && $0.action.map(NSStringFromSelector) == action && $0.keyEquivalentModifierMask == .command } }
    check("головне меню: UaSwitch, Файл, Правка, Вікно", main?.items.compactMap { $0.submenu?.title } == ["UaSwitch", "Файл", "Правка", "Вікно"])
    check("⌘A, ⌘C, ⌘V, ⌘X, ⌘W, ⌘, ⌘Q прив'язані", shortcut("a", "selectAll:") && shortcut("c", "copy:") && shortcut("v", "paste:") && shortcut("x", "cut:") && shortcut("w", "performClose:") && shortcut(",", "show") && shortcut("q", "terminate:"))
    func command(_ key: String, _ code: UInt16) -> Bool {
        let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                 context: nil, characters: key, charactersIgnoringModifiers: key, isARepeat: false, keyCode: code)!
        return NSApp.mainMenu?.performKeyEquivalent(with: e) ?? false
    }
    let field = NSTextField(string: "перевірка abc")
    field.frame = NSRect(x: 20, y: 20, width: 240, height: 22)
    settings.pane?.view.addSubview(field); window.makeFirstResponder(field); pump(0.1)
    if let editor = field.currentEditor() as? NSTextView {
        editor.setSelectedRange(NSRange(location: 0, length: 0))
        let handled = command("a", 0); pump(0.1)
        check("⌘A виділяє весь текст поля", handled && editor.selectedRange() == NSRange(location: 0, length: (editor.string as NSString).length), "\(editor.selectedRange())")
        check("копіювання й вставка доходять до поля", NSApp.target(forAction: #selector(NSText.copy(_:))) as? NSTextView === editor && NSApp.target(forAction: #selector(NSText.paste(_:))) as? NSTextView === editor)
        // власний буфер замість загального: буфер користувача не чіпаємо
        let board = NSPasteboard(name: NSPasteboard.Name(suite))
        board.clearContents(); board.declareTypes([.string], owner: nil)
        _ = editor.writeSelection(to: board, types: editor.writablePasteboardTypes)
        editor.setSelectedRange(NSRange(location: (editor.string as NSString).length, length: 0))
        _ = editor.readSelection(from: board)
        check("поле копіює й вставляє через (тестовий) буфер", editor.string == "перевірка abcперевірка abc", editor.string)
        board.releaseGlobally()
    } else { check("тимчасове поле отримало редактор", false) }
    field.removeFromSuperview()

    // ⌘W і повторне відкриття
    let closed = command("w", 13); pump(0.8)
    check("⌘W закриває вікно; UaSwitch працює далі", closed && !window.isVisible)
    check("після закриття: без Dock і ⌘Tab, застосунок не активний", NSApp.activationPolicy() == .accessory && !NSApp.isActive, "policy=\(NSApp.activationPolicy().rawValue) active=\(NSApp.isActive)")
    check("після закриття виправлення знову діє", !monitor.ownUIActive())
    check("закриття останнього вікна не завершує застосунок", NSApp.delegate?.applicationShouldTerminateAfterLastWindowClosed?(NSApp) != true)
    if let item { perform(item) }
    pump(0.8)
    check("повторне відкриття після закриття — те саме вікно, знову активне", settings.window === window && window.isVisible && NSApp.isActive && NSApp.activationPolicy() == .regular && windows().count == 1)

    // знімки лише цього вікна (потрібен дозвіл «Запис екрана» для програми, що запустила тест)
    if let shots {
        let dir = URL(fileURLWithPath: shots, isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for (theme, name) in [(NSAppearance.Name.aqua, "light"), (.darkAqua, "dark")] {
            NSApp.appearance = NSAppearance(named: theme)
            for (section, file, bottom) in [(SettingsSection.general, "general", false), (.correction, "correction", false), (.correction, "correction-bottom", true), (.hotkeys, "hotkeys", false), (.hotkeys, "hotkeys-bottom", true)] {
                settings.sidebar.select(section)
                NSApp.activate(ignoringOtherApps: true); window.makeKeyAndOrderFront(nil); window.makeFirstResponder(settings.sidebar.outline); pump(0.5)
                if bottom, let scroll = settings.pane?.scroll, let document = scroll.documentView {
                    let y = max(0, document.frame.height - scroll.contentView.bounds.height)
                    if y == 0 { continue }
                    scroll.contentView.scroll(to: NSPoint(x: 0, y: y)); scroll.reflectScrolledClipView(scroll.contentView)
                }
                pump(1.2) // смуга прокручування встигає сховатись
                let path = dir.appendingPathComponent("\(file)-\(name).png").path
                let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture"); p.arguments = ["-x", "-o", "-l\(window.windowNumber)", path]
                try? p.run(); while p.isRunning { pump(0.05) }
                check("знімок \(file)-\(name)", p.terminationStatus == 0 && FileManager.default.fileExists(atPath: path), path)
            }
        }
        NSApp.appearance = nil
    }

    window.performClose(nil); pump(0.5)
    check("загальний буфер обміну не змінювався", NSPasteboard.general.changeCount == clipboard)
    check("справжні налаштування не чіпались", NSDictionary(dictionary: UserDefaults.standard.persistentDomain(forName: SettingsStore.suiteName) ?? [:]) == real)
    ud.removePersistentDomain(forName: suite)
    try? FileManager.default.removeItem(at: FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Preferences/\(suite).plist"))
    try? FileManager.default.removeItem(at: dataDir)
    print("UI-тест: \(total - fail)/\(total) пройдено")
    exit(fail == 0 ? 0 : 1)
}

/// `--uitest-system`: те, що `--uitest` підміняє. Справжня реєстрація глобальних гарячих клавіш (натискання ⌃⌥+літера надсилаються
/// в систему, поки наше вікно активне), справжнє відкриття «Системних параметрів» і оновлення стану після повернення.
/// Дозволів не змінює й нічого в «Системних параметрах» не натискає; налаштування — в ізольованому домені.
func runSystemUITest(_ monitor: Monitor, dataDir: URL) {
    Timer.scheduledTimer(withTimeInterval: 0.3, repeats: false) { _ in systemUITest(monitor, dataDir: dataDir) }
}

private func systemUITest(_ monitor: Monitor, dataDir: URL) {
    var total = 0, fail = 0
    func check(_ name: String, _ ok: Bool, _ detail: String = "") { total += 1; if !ok { fail += 1 }; print("\(ok ? "OK  " : "FAIL") \(name) \(detail)") }
    func pump(_ s: Double = 0.4) {
        let end = Date().addingTimeInterval(s)
        while Date() < end { if let e = NSApp.nextEvent(matching: .any, until: Date().addingTimeInterval(0.01), inMode: .default, dequeue: true) { NSApp.sendEvent(e) } }
    }
    func wait(_ s: Double, _ condition: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(s)
        while Date() < end { if condition() { return true }; pump(0.1) }
        return condition()
    }
    guard CGPreflightPostEventAccess(), !IsSecureEventInputEnabled() else { print("SKIP немає дозволу надсилати події або ввімкнено Secure Input"); exit(2) }
    let suite = "ua.uaswitch.mac.uitest-\(ProcessInfo.processInfo.processIdentifier)"
    let ud = UserDefaults(suiteName: suite)!
    let real = NSDictionary(dictionary: UserDefaults.standard.persistentDomain(forName: SettingsStore.suiteName) ?? [:])
    let source = layouts.current()?.id, clipboard = NSPasteboard.general.changeCount

    let controller = SettingsController(monitor: monitor, store: SettingsStore(defaults: ud))
    var granted = true
    var env = SettingsEnvironment()
    env.inputMonitoring = { granted }; env.accessibility = { granted } // відкриття — справжнє
    let t = Target(controller)
    let settings = attachSettingsWindow(t, env: env)
    var fired: [TextTool] = []
    HotkeyCenter.shared.handler = { fired.append($0) }
    controller.resumeHotkeys()
    settings.show(); pump(1)
    let window = settings.window!
    let center = HotkeyCenter.shared
    func registered() -> [Int?] { TextTool.hotkeyTools.map { center.registeredKey($0) } }
    /// Натискання в систему — лише коли наше вікно активне, щоб незареєстроване не пішло в чужу програму.
    func press(_ code: CGKeyCode, chord: Bool = true) -> [TextTool] {
        guard NSApp.isActive, window.isKeyWindow else { check("вікно активне перед натисканням", false); exit(1) }
        fired = []
        for down in [true, false] {
            let e = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: down)!
            e.flags = chord ? [.maskControl, .maskAlternate] : []
            e.post(tap: .cghidEventTap)
        }
        pump(0.6)
        return fired
    }
    let T: CGKeyCode = 17, K: CGKeyCode = 40

    check("стандартні сполучення справді зареєстровані", registered() == [84, 83, 82, 76] && controller.hotkeyFailures.isEmpty, "\(registered()) \(controller.hotkeyFailures)")
    check("⌃⌥T спрацьовує", press(T) == [.translit], "\(fired)")
    settings.sidebar.select(.hotkeys); pump()
    func button(_ id: String) -> ActionButton { settings.pane!.buttons[id]! }
    button("HotkeyTranslit").performClick(nil); pump()
    check("запис: реєстрацію справді знято", registered() == [nil, nil, nil, nil])
    check("натискання ⌃⌥K під час запису потрапляє у вікно й зберігається", press(K).isEmpty && monitor.toolKeys.translit == 75 && settings.pane?.recording == nil, "\(monitor.toolKeys.translit)")
    check("після запису зареєстровано K і решту", registered() == [75, 83, 82, 76], "\(registered())")
    check("⌃⌥K спрацьовує", press(K) == [.translit], "\(fired)")
    check("стара ⌃⌥T більше не спрацьовує", press(T).isEmpty, "\(fired)")
    button("HotkeyTranslit").performClick(nil); pump(); _ = press(53, chord: false)
    check("Esc: реєстрацію відновлено", settings.pane?.recording == nil && press(K) == [.translit], "\(registered())")
    button("restoreHotkeys").performClick(nil); pump()
    check("«Відновити стандартні»: знову ⌃⌥T, а не ⌃⌥K", registered() == [84, 83, 82, 76] && press(T) == [.translit] && press(K).isEmpty, "\(registered())")
    settings.pane!.switches["HotkeyTranslit"]!.performClick(nil); pump()
    check("вимкнене сполучення знято", center.registeredKey(.translit) == nil && press(T).isEmpty)
    settings.pane!.switches["HotkeyTranslit"]!.performClick(nil); pump()
    check("увімкнене знову спрацьовує", press(T) == [.translit], "\(fired)")
    controller.set(\.paused, true); pump()
    check("UaSwitch вимкнено: жодне не зареєстроване", registered() == [nil, nil, nil, nil] && press(T).isEmpty)
    controller.set(\.paused, false); pump()
    check("увімкнено: усі повернулись", registered() == [84, 83, 82, 76], "\(registered())")

    // «Системні параметри»: справжнє відкриття, назва вікна через Accessibility, оновлення стану після повернення
    let settingsID = "com.apple.systempreferences"
    let wasRunning = !NSRunningApplication.runningApplications(withBundleIdentifier: settingsID).isEmpty
    func title() -> String {
        guard let a = NSRunningApplication.runningApplications(withBundleIdentifier: settingsID).first else { return "" }
        var w: CFTypeRef?, s: CFTypeRef?
        AXUIElementCopyAttributeValue(AXUIElementCreateApplication(a.processIdentifier), kAXWindowsAttribute as CFString, &w)
        guard let first = (w as? [AXUIElement])?.first else { return "" }
        AXUIElementCopyAttributeValue(first, kAXTitleAttribute as CFString, &s)
        return s as? String ?? ""
    }
    for (id, names) in [("inputMonitoring", ["Input Monitoring", "Моніторинг введення"]), ("accessibility", ["Accessibility", "Доступність"]), ("keyboard", ["Keyboard", "Клавіатура"])] {
        settings.sidebar.select(.general); pump()
        granted = true; settings.pane!.sync()
        settings.pane!.buttons[id]!.performClick(nil)
        let opened = wait(15) { NSWorkspace.shared.frontmostApplication?.bundleIdentifier == settingsID && names.contains(title()) }
        check("«Відкрити…» \(id): відкрито потрібний розділ", opened, "«\(title())»")
        granted = false // ніби дозвіл змінили, поки вікно було позаду; системні дозволи не чіпаємо
        let before = settings.pane!.labels["inputMonitoring"]!.stringValue
        NSApp.activate(ignoringOtherApps: true); window.makeKeyAndOrderFront(nil)
        let back = wait(8) { window.isKeyWindow }
        pump()
        check("повернення у вікно оновлює стан дозволів (\(id))", back && before == "Дозволено" && settings.pane!.labels["inputMonitoring"]!.stringValue == "Не дозволено", "key=\(back) \(before) → \(settings.pane!.labels["inputMonitoring"]!.stringValue)")
    }
    if !wasRunning { NSRunningApplication.runningApplications(withBundleIdentifier: settingsID).forEach { $0.terminate() } } // відкрили ми — ми й закриваємо
    print("Справжній стан дозволів цього процесу: Input Monitoring=\(CGPreflightListenEventAccess()) Accessibility=\(AXIsProcessTrusted())")

    window.performClose(nil); pump()
    center.unregisterAll()
    check("реєстрації знято", registered() == [nil, nil, nil, nil])
    check("справжні налаштування, розкладка й буфер не змінились", NSDictionary(dictionary: UserDefaults.standard.persistentDomain(forName: SettingsStore.suiteName) ?? [:]) == real && layouts.current()?.id == source && NSPasteboard.general.changeCount == clipboard)
    ud.removePersistentDomain(forName: suite)
    try? FileManager.default.removeItem(at: dataDir)
    print("Системний UI-тест: \(total - fail)/\(total) пройдено")
    exit(fail == 0 ? 0 : 1)
}
