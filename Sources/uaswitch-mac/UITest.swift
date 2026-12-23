import Cocoa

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

    let controller = SettingsController(monitor: monitor, store: SettingsStore(defaults: ud), applyHotkeys: { _ in [] })
    let t = Target(controller)
    let menu = buildMenu(t)
    let settings = attachSettingsWindow(t)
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
    guard let toggle = settings.pane?.enabledSwitch else { check("перемикач у «Загальних»", false); exit(1) }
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
        monitor.ownUIActive = gate; monitor.dryRun = nil; monitor.resetAll()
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
            for (section, file) in [(SettingsSection.general, "general"), (.exclusions, "exclusions")] {
                settings.sidebar.select(section)
                NSApp.activate(ignoringOtherApps: true); window.makeKeyAndOrderFront(nil); window.makeFirstResponder(settings.sidebar.outline); pump(0.8)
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
