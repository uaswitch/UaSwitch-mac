import Cocoa
import Carbon

/// Системні панелі AppKit пишуть свої ключі («NSNavPanel…», «NSWindow Frame …») у `UserDefaults.standard`, а в `.app` це
/// справжній домен налаштувань. UI-тести запам'ятовують ключі з префіксом «NS» до прогону й повертають їх: наявні значення —
/// як були, нові — прибирають. Інших ключів не чіпають. `atexit` повертає їх і на дострокових виходах через `exit`.
/// Не повертає: сигнали (Ctrl+C, `SIGTERM`, `SIGHUP`, `SIGKILL`), аварії, `_exit` сторожа в `UITestPermissions.swift`, вимкнення.
/// Фінальна перевірка порівнює домен уже після відновлення, тож проміжних записів «NS» не бачить. Запускати тести лише тоді,
/// коли інша копія UaSwitch не працює: її зміни ключів «NS» відновлення відкотило б.
private enum SystemDefaultsKeys {
    private static let domain = Bundle.main.bundleIdentifier ?? ProcessInfo.processInfo.processName
    private static var saved: [String: Any]?

    static func save() {
        saved = current()
        atexit { SystemDefaultsKeys.restore() }
    }

    static func restore() {
        guard let saved else { return }
        let now = current()
        for key in Set(now.keys).union(saved.keys) where key.hasPrefix("NS") {
            if let value = saved[key] {
                if !(now[key] as AnyObject).isEqual(value) { UserDefaults.standard.set(value, forKey: key) }
            } else {
                UserDefaults.standard.removeObject(forKey: key)
            }
        }
        UserDefaults.standard.synchronize()
    }

    private static func current() -> [String: Any] { UserDefaults.standard.persistentDomain(forName: domain) ?? [:] }
}

/// Натискання для `NSApp.postEvent`. `NSEvent.keyEvent` лишає в `CGEvent` порожній Unicode-рядок, і на U.S. AppKit не знаходить
/// за такою подією з черги скорочення кнопок (Esc, Return), хоча `characters` правильні. Тому рядок дописується явно.
private func postedKeyDown(_ code: UInt16, _ chars: String, in w: NSWindow) -> NSEvent {
    let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber,
                             context: nil, characters: chars, charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code)!
    guard let cg = e.cgEvent?.copy() else { return e }
    var units = Array(chars.utf16)
    cg.keyboardSetUnicodeString(stringLength: units.count, unicodeString: &units)
    return NSEvent(cgEvent: cg) ?? e
}

/// `--uitest [тека]`: вікно налаштувань (M7.2) в ізольованому домені налаштувань і тимчасовій теці списків. Слухач клавіатури
/// не запускається, гарячі клавіші не реєструються, системні клавіатурні події не надсилаються, загальний буфер обміну не
/// читається й не змінюється. Дії виконуються всередині процесу. Якщо задано теку — знімки вікна у світлій і темній темах.
func runUITest(_ monitor: Monitor, dataDir: URL, shots: String?) {
    Permission.delivery = { _ in true } // цей тест нічого не надсилає в систему; справжню доставку перевіряє `--uitest-system`
    Timer.scheduledTimer(withTimeInterval: 0.3, repeats: false) { _ in uiTest(monitor, dataDir: dataDir, shots: shots) }
}

private func uiTest(_ monitor: Monitor, dataDir: URL, shots: String?) {
    setlinebuf(stdout) // після аварії видно останню перевірку, а не те, що встигло вийти з буфера
    var total = 0, fail = 0
    func check(_ name: String, _ ok: Bool, _ detail: String = "") { total += 1; if !ok { fail += 1 }; print("\(ok ? "OK  " : "FAIL") \(name) \(detail)") }
    func pump(_ s: Double = 0.3) {
        let end = Date().addingTimeInterval(s)
        while Date() < end { if let e = NSApp.nextEvent(matching: .any, until: Date().addingTimeInterval(0.01), inMode: .default, dequeue: true) { NSApp.sendEvent(e) } }
    }
    /// Для діагностики передумов: `pump` роздає й справжні події, тож ввід людини під час прогону змінює стан вікон.
    /// HID-стан враховує лише фізичні пристрої, а не події, створені самим тестом.
    func humanInput() -> String {
        let types: [CGEventType] = [.leftMouseDown, .rightMouseDown, .keyDown]
        let idle = types.map { CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: $0) }.min() ?? 0
        return String(format: "останній клік чи клавіша людини %.1f с тому, попереду «%@»", idle, NSWorkspace.shared.frontmostApplication?.localizedName ?? "?")
    }
    let clipboard = NSPasteboard.general.changeCount
    SystemDefaultsKeys.save()
    let real = NSDictionary(dictionary: UserDefaults.standard.persistentDomain(forName: SettingsStore.suiteName) ?? [:])
    let suite = TestDefaults.suite("uitest-\(ProcessInfo.processInfo.processIdentifier)")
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
    // автозапуск — лише підставний: справжні об'єкти входу й LaunchAgents не чіпаються
    let loginItem = FakeLoginItem()
    var loginSettings = 0
    var appLocation = URL(fileURLWithPath: "/Applications/UaSwitch.app")
    env.autostart = Autostart(app: { appLocation }, service: loginItem,
                              agent: LaunchAgent(folder: dataDir.appendingPathComponent("LaunchAgents", isDirectory: true)),
                              openSystemSettings: { loginSettings += 1 })
    // M9.6 C: перевірка оновлень — підставний транспорт і повідомлення: у мережу тест не ходить
    let net = FakeTransport()
    let updates = Updates(controller: controller, transport: net.send, today: { "2026-01-01" }, onMain: { $0() })
    let updateUI = UpdateUI(updates)
    var updateAlerts: [(title: String, text: String, buttons: [String])] = [], updateAnswer = 1
    updateUI.alert = { updateAlerts.append(($0, $1, $2)); return updateAnswer }
    updateUI.open = { opened.append($0) }
    env.updates = updates
    var logShown = 0, logProblem: String?
    env.showLog = { logShown += 1; return logProblem } // справжній журнал і програма перегляду не чіпаються
    var running = ["com.apple.TextEdit", "com.apple.calculator", "com.apple.finder", "com.apple.textedit"]
    var picked: [URL]? // nil — справжній NSOpenPanel
    var screens: [NSRect]? // nil — справжні екрани
    env.runningApps = { running }
    env.screens = { screens ?? NSScreen.screens.map { $0.visibleFrame } }
    var revealed: [URL] = []
    env.revealFile = { revealed.append($0) }
    var injectedSources: [Layouts.Source]? // nil — справжні ввімкнені розкладки
    let systemSources = env.wordCheckSources
    env.wordCheckSources = { injectedSources ?? systemSources($0) }
    env.chooseApps = { w, done in if let picked { done(picked) } else { SettingsEnvironment.systemChooseApps(w, done) } }
    let t = Target(controller)
    let menu = buildMenu(t)
    t.checkForUpdates = { updates.check(manual: true) }
    t.openAvailableUpdate = { updateUI.showAvailable() }
    updates.onChange = { t.showAvailable(updates.available?.version, in: menu) }
    // M7.7: вибір файлів і підтвердження скидання — підставні (nil — скасовано)
    var importSource: URL?, exportTarget: URL?, resetAnswer = false, asked: [String] = []
    env.chooseImportFile = { _, done in done(importSource) }
    env.chooseExportFile = { _, _, done in done(exportTarget) }
    env.confirm = { w, c, done in if c.title == "Скинути налаштування?" { asked.append(c.text); done(resetAnswer) } else { SettingsEnvironment.systemConfirm(w, c, done) } }
    let settings = attachSettingsWindow(t, env: env)
    func perform(_ item: NSMenuItem) { item.menu!.performActionForItem(at: item.menu!.index(of: item)) }
    func windows() -> [NSWindow] { NSApp.windows.filter { $0.delegate is SettingsWindowController } }

    // меню-бар і відкриття
    check("до відкриття: без значка в Dock", NSApp.activationPolicy() == .accessory && windows().isEmpty)
    // M9.6 C: «Що нового» ще до першого відкриття налаштувань — ⌘C і ⌘W уже працюють
    do {
        updateUI.releaseWindow.show(Release(version: AppVersion("9.0.0")!, notes: "перевірка abc", url: UpdateCheck.releasesPage)); pump(0.8)
        let w = updateUI.releaseWindow.window, notes = updateUI.releaseWindow.notes!
        let menuItems: [NSMenuItem] = (NSApp.mainMenu?.items ?? []).flatMap { (top: NSMenuItem) -> [NSMenuItem] in top.submenu?.items ?? [] }
        let copy: NSMenuItem? = menuItems.first { (mi: NSMenuItem) -> Bool in mi.keyEquivalent == "c" && mi.keyEquivalentModifierMask == NSEvent.ModifierFlags.command }
        // ⌘C і ⌘W ідуть у ключове вікно: активація на старті тестового процесу не гарантована, тож чекаємо на неї явно
        for _ in 0..<30 where !(NSApp.isActive && w?.isKeyWindow == true) { NSApp.activate(ignoringOtherApps: true); w?.makeKeyAndOrderFront(nil); pump(0.1) }
        check("M9.6 C: передумова — «Що нового» ключове, застосунок активний", NSApp.isActive && w?.isKeyWindow == true, humanInput())
        w?.makeFirstResponder(notes); notes.selectAll(nil); pump(0.1)
        let bound: Bool = copy?.action == #selector(NSText.copy(_:))
        let target = NSApp.target(forAction: #selector(NSText.copy(_:))) as? NSTextView
        check("M9.6 C: без налаштувань ⌘C прив'язане й дія доходить до опису релізу", settings.window == nil && bound && target === notes)
        // власний буфер замість загального
        let board = NSPasteboard(name: NSPasteboard.Name(suite + "-notes"))
        board.clearContents(); board.declareTypes([.string], owner: nil)
        _ = notes.writeSelection(to: board, types: notes.writablePasteboardTypes)
        check("M9.6 C: виділений опис копіюється (тестовий буфер)", board.string(forType: .string) == "перевірка abc", board.string(forType: .string) ?? "nil")
        board.releaseGlobally()
        let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w?.windowNumber ?? 0,
                                 context: nil, characters: "w", charactersIgnoringModifiers: "w", isARepeat: false, keyCode: 13)!
        let handled = NSApp.mainMenu?.performKeyEquivalent(with: e) ?? false; pump(0.5)
        check("M9.6 C: без налаштувань ⌘W закриває «Що нового»", handled && updateUI.releaseWindow.window == nil && w?.isVisible == false)
    }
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
    check("панель інструментів: делегат повний, у ній лише системний роздільник", settings.responds(to: #selector(NSToolbarDelegate.toolbar(_:itemForItemIdentifier:willBeInsertedIntoToolbar:)))
          && window.toolbar?.items.map { $0.itemIdentifier } == [.sidebarTrackingSeparator])
    if let item { perform(item) }
    pump()
    check("повторне відкриття — те саме єдине вікно", windows().count == 1 && settings.window === window)

    // розмір і теми
    let content = window.contentRect(forFrameRect: window.frame).size
    check("розмір 780×584, можна збільшувати", content == SettingsWindowController.size && window.styleMask.contains(.resizable) && window.contentMinSize == SettingsWindowController.size, "\(content)")
    // бічна панель за стандартного розміру: усе видно без прокручування, під останнім пунктом 16–20 pt
    do {
        window.layoutIfNeeded()
        let o = settings.sidebar.outline, clip = o.enclosingScrollView!.contentView
        let first = o.convert(o.rect(ofRow: 0), to: nil), last = o.convert(o.rect(ofRow: o.numberOfRows - 1), to: nil)
        let scrolls = o.frame.height + clip.contentInsets.top + clip.contentInsets.bottom > clip.bounds.height + 0.5
        check("бічна панель: усі пункти видимі без прокручування", !scrolls && first.maxY <= window.contentLayoutRect.maxY + 0.5 && last.minY >= 0, "вміст \(o.frame.height), видно \(clip.bounds.height), вставки \(clip.contentInsets)")
        // погоджена висота 584 дає 21 pt (бажані 16–20; рівно 20 — за 583)
        check("бічна панель: під «Про UaSwitch» 16–21 pt", last.minY >= 16 && last.minY <= 21, "\(last.minY)")
    }
    let frame = window.frame
    window.setFrame(NSRect(x: frame.minX, y: frame.minY, width: 940, height: 680), display: true); pump()
    check("після збільшення бічна панель і вміст на місці", window.frame.width == 940 && settings.sidebar.view.frame.width >= 220 && settings.sidebar.view.frame.width <= 280 && (settings.pane?.view.frame.width ?? 0) > 600, "\(settings.sidebar.view.frame.width) \(settings.pane?.view.frame.width ?? 0)")
    window.setFrame(frame, display: true); pump()
    check("тема автоматична: вікно й застосунок не задають свою", window.appearance == nil && NSApp.appearance == nil)

    // бічна панель
    let rows = settings.sidebar.sectionRows
    check("усі розділи в бічній панелі за порядком", rows.map { $0.section } == SettingsSection.allCases, "\(rows.map { $0.section.title })")
    let headers = (0..<settings.sidebar.outline.numberOfRows).filter { r in !rows.contains { $0.row == r } }
    check("п'ять заголовків груп, їх не можна вибрати; порожніх рядків немає", headers.count == 5 && settings.sidebar.outline.numberOfRows == SettingsSection.allCases.count + 5 && headers.allSatisfy { !settings.sidebar.outlineView(settings.sidebar.outline, shouldSelectItem: settings.sidebar.outline.item(atRow: $0)!) })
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
    for section in [SettingsSection.general, .correction, .hotkeys, .appearance] {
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
    let allKeys = SettingsStore.items.map { $0.key }.filter { $0 != "AutoReplace" }.sorted() // AutoReplace — на сторінці «Автозаміна», перевіряється нижче
    check("усі перемикачі на чотирьох сторінках, кожен один раз", seen.sorted() == allKeys, "\(seen.count) з \(allKeys.count)")

    // довгі назви не обрізаються й не перекривають елементи керування (найменший розмір вікна)
    func leaves(_ v: NSView) -> [NSView] {
        if v.isHidden { return [] }
        if v is NSControl || v is NSScrollView { return [v] } // таблиця прокручується: міряємо її видиму область
        return v.subviews.flatMap(leaves)
    }
    func layoutProblems() -> [String] {
        window.layoutIfNeeded()
        guard let pane = settings.pane, let document = pane is ListPaneViewController || pane is WordsPaneViewController ? pane.view : pane.scroll.documentView else { return ["немає сторінки"] }
        var bad: [String] = []
        let controls = leaves(document).filter { !($0 is NSScroller) && $0.identifier?.rawValue != "empty" }
        for c in controls {
            let text = (c as? NSTextField)?.stringValue ?? (c as? NSButton)?.title ?? ""
            if let f = c as? NSTextField, let cell = f.cell, cell.wraps {
                if cell.cellSize(forBounds: NSRect(x: 0, y: 0, width: f.bounds.width, height: 10_000)).height > f.bounds.height + 0.5 { bad.append("обрізано: \(text)") }
            } else if (c is NSTextField || c is NSButton), c.intrinsicContentSize.width > c.bounds.width + 0.5 { bad.append("обрізано: \(text)") }
            if !document.bounds.insetBy(dx: -0.5, dy: -0.5).contains(c.convert(c.bounds, to: document)) { bad.append("\(pane.section) за межами: \(type(of: c)) \(text) \(c.convert(c.bounds, to: document)) у \(document.bounds)") }
        }
        let rects = controls.map { $0.alignmentRect(forFrame: $0.frame) }
        for i in controls.indices { for j in controls.indices where j > i {
            let a = controls[i].superview!.convert(rects[i], to: document), b = controls[j].superview!.convert(rects[j], to: document)
            if a.insetBy(dx: 0.5, dy: 0.5).intersects(b.insetBy(dx: 0.5, dy: 0.5)) { bad.append("\(pane.section) перекриття: \(type(of: controls[i])) \(a) / \(type(of: controls[j])) \(b)") }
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

    // M7.8: клавіатура й доступність. Структуру кільця фокуса перевіряємо незалежно від системної «Навігації клавіатурою»:
    // її не вмикаємо, тож самі кнопки та перемикачі фокус отримують лише з нею.
    func interactive(_ v: NSView) -> [NSView] {
        if v.isHidden { return [] }
        if v is NSTableView || v is NSButton || v is NSSwitch { return [v] }
        if let f = v as? NSTextField { return f.isEditable ? [f] : [] }
        if v is NSScroller || v is NSTableHeaderView { return [] }
        return v.subviews.flatMap(interactive)
    }
    var unreachable: [String] = [], unnamed: [String] = []
    for section in SettingsSection.allCases {
        settings.sidebar.select(section); pump(0.3); window.layoutIfNeeded()
        guard let pane = settings.pane else { continue }
        var chain: Set<ObjectIdentifier> = [], v: NSView? = settings.sidebar.outline
        while let current = v, chain.insert(ObjectIdentifier(current)).inserted { v = current.nextKeyView }
        for c in interactive(pane.view) {
            let name = [c.accessibilityLabel(), (c as? NSButton)?.title].compactMap { $0 }.first { !$0.isEmpty } ?? ""
            if !chain.contains(ObjectIdentifier(c)) { unreachable.append("\(section): \(type(of: c)) \(name)") }
            if name.isEmpty { unnamed.append("\(section): \(type(of: c))") }
        }
    }
    check("усі елементи всіх сторінок — у кільці фокуса (Tab)", unreachable.isEmpty, "\(unreachable.count): \(unreachable.prefix(8))")
    check("усі елементи мають назву для VoiceOver", unnamed.isEmpty, "\(unnamed)")

    /// Справжній перехід Tab від бічної панелі: які елементи отримали фокус (поле з редактором — це саме поле).
    func tabbed(_ start: NSView, _ w: NSWindow) -> [NSView] {
        w.makeFirstResponder(start)
        var visited: [NSView] = []
        for _ in 0..<40 {
            // справжнє натискання Tab: `selectNextKeyView` з редактора поля нічого не робить
            w.sendEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber,
                                         context: nil, characters: "\t", charactersIgnoringModifiers: "\t", isARepeat: false, keyCode: 48)!)
            var r = w.firstResponder as? NSView
            if let editor = r as? NSTextView, editor.isFieldEditor { r = editor.delegate as? NSView }
            if let r { visited.append(r) }
        }
        return visited
    }
    var missed: [String] = []
    for section in [SettingsSection.exclusions, .appLayouts, .exceptions, .force, .autoReplace, .wordCheck] {
        settings.sidebar.select(section); pump(0.3); window.layoutIfNeeded()
        let visited = tabbed(settings.sidebar.outline, window)
        for c in interactive(settings.pane!.view) where c is NSTableView || c is NSTextField {
            if !visited.contains(where: { $0 === c }) { missed.append("\(section): \(type(of: c))") }
        }
        if !visited.contains(where: { $0 === settings.sidebar.outline }) { missed.append("\(section): не повертається в бічну панель") }
    }
    check("Tab із бічної панелі доходить до полів і таблиць сторінки й повертається", missed.isEmpty, "\(missed)")
    /// Відкрити розділ і переконатися, що відкрита саме його сторінка.
    func page<T: PaneViewController>(_ section: SettingsSection) -> T {
        settings.sidebar.select(section); pump(0.2)
        if let p = settings.pane as? T, p.section == section { return p }
        check("передумова — відкрита сторінка «\(section.title)»", false, "відкрита «\(settings.pane?.section.title ?? "жодна")»; \(humanInput())")
        exit(1)
    }
    let tabPage: WordsPaneViewController = page(.autoReplace)
    tabPage.addButton.performClick(nil); pump(0.8)
    if let sheet = window.attachedSheet, let e = (settings.pane as! WordsPaneViewController).editor {
        let visited = tabbed(e.keyField, sheet)
        check("аркуш редактора: Tab переходить від скорочення до тексту заміни", visited.contains { $0 === e.textView })
        e.cancelButton.performClick(nil); pump(0.6)
    } else { check("аркуш редактора відкрився", false) }
    window.makeFirstResponder(settings.sidebar.outline)

    /// Видимі повідомлення зі значком і чи немає де-небудь суцільного червоного тексту.
    func notices(_ v: NSView) -> [NoticeView] { v.isHidden ? [] : ((v as? NoticeView).map { [$0] } ?? v.subviews.flatMap(notices)) }
    func redTexts(_ v: NSView) -> [String] { ((v as? NSTextField).map { $0.textColor == .systemRed ? [$0.stringValue] : [] } ?? []) + v.subviews.flatMap(redTexts) }
    func errorStyle(_ v: NSView) -> Bool {
        let shown = notices(v)
        return !shown.isEmpty && redTexts(v).isEmpty && shown.allSatisfy { $0.icon.image != nil && $0.icon.contentTintColor == .systemRed && $0.label.textColor == .labelColor }
    }

    // M7.4: програми-винятки та розкладки програм
    func list(_ section: SettingsSection) -> ListPaneViewController { page(section) }
    func ids(_ p: ListPaneViewController) -> [String] { p.rows.map { $0.app.id } }
    func select(_ p: ListPaneViewController, _ id: String) { p.table.selectRowIndexes(IndexSet(p.rows.indices.filter { p.rows[$0].app.id == id }), byExtendingSelection: false) }
    func minus(_ p: ListPaneViewController) { p.removeButton.performClick(nil); pump(0.1) }
    func minus2(_ p: WordsPaneViewController) { p.removeButton.performClick(nil); pump(0.1) }
    func popups(_ v: NSView) -> [NSPopUpButton] { (v as? NSPopUpButton).map { [$0] } ?? v.subviews.flatMap(popups) }
    func choose(_ p: ListPaneViewController, _ id: String, _ title: String) {
        p.table.layoutSubtreeIfNeeded()
        guard let popup = popups(p.table).first(where: { $0.identifier?.rawValue == id }) else { return }
        popup.menu!.performActionForItem(at: popup.indexOfItem(withTitle: title)); pump(0.2)
    }
    func addItem(_ p: ListPaneViewController, _ menu: NSMenu, _ appID: String) -> NSMenuItem? { menu.items.first { $0.representedObject as? String == appID } }
    func reloaded() -> Monitor {
        let m = Monitor(detector: detector, layouts: layouts, dataDir: dataDir.appendingPathComponent("reload", isDirectory: true))
        SettingsController(monitor: m, store: SettingsStore(defaults: ud), applyHotkeys: { _ in [] }, unregisterHotkeys: {}).load()
        return m
    }
    let textEdit = "com.apple.TextEdit", calculator = "com.apple.calculator", missing = "com.example.not-installed"

    var p = list(.exclusions)
    check("винятки: увесь стандартний список, встановлені вгорі", Set(ids(p)) == Set(ExcludedApps.standardList) && !p.rows.drop(while: { $0.app.installed }).contains { $0.app.installed }, "\(p.rows.count)")
    let terminal = p.rows.first { $0.app.id == "com.apple.Terminal" }
    check("винятки: назва й значок із системи, не bundle ID", terminal?.app.installed == true && terminal?.app.name != "com.apple.Terminal" && terminal?.app.icon.isValid == true, terminal?.app.name ?? "")
    check("«−» без вибору недоступна", !p.removeButton.isEnabled)
    var addMenu = p.makeAddMenu()
    check("меню «+»: запущені програми без повторів і вибір файлу", addMenu.items.compactMap { $0.representedObject as? String }.count == 3 && addMenu.items.last?.title == "Вибрати програму…")
    let count = p.rows.count
    if let mi = addItem(p, addMenu, textEdit) { addMenu.performActionForItem(at: addMenu.index(of: mi)) }
    pump(0.1)
    check("додавання із запущених: у списку, вибране, збережене", monitor.excluded.contains(textEdit) && p.rows.count == count + 1 && p.table.selectedRowIndexes.count == 1 && (ud.string(forKey: "ExcludedApps") ?? "").contains(textEdit))
    addMenu = p.makeAddMenu()
    check("додана програма в меню «+» позначена й недоступна", addItem(p, addMenu, textEdit).map { $0.state == .on && !$0.isEnabled } == true)
    p.add([textEdit.uppercased()]); pump(0.1)
    check("дубліката з іншим регістром не створено", p.rows.count == count + 1 && monitor.excluded.list.count == count + 1)
    select(p, textEdit); check("«−» доступна, коли є вибір", p.removeButton.isEnabled)
    minus(p)
    check("видалення: зі списку й сховища", !monitor.excluded.contains(textEdit) && p.rows.count == count && !(ud.string(forKey: "ExcludedApps") ?? "").contains(textEdit))
    // пункт меню для останньої активної програми (Finder: лише bundle id)
    let finder = "com.apple.finder"
    // `menuWillOpen` бере активну зараз програму, тож дію перевіряємо без нього, а позначку — для тієї, яку меню показує
    t.noteActivated(NSRunningApplication.runningApplications(withBundleIdentifier: finder).first)
    perform(t.excludeItem); pump(0.2)
    check("виняток із меню з'являється у вікні", monitor.excluded.contains(finder) && ids(p).contains(finder))
    func markMatches() -> Bool { t.menuWillOpen(menu); return t.excludeItem.state == (t.lastApp?.bundleIdentifier.map(monitor.excluded.contains) == true ? .on : .off) }
    check("позначка в меню відповідає списку", markMatches())
    select(p, finder); minus(p)
    check("видалення у вікні: прибрано зі списку, позначка відповідає", !monitor.excluded.contains(finder) && markMatches())
    p.add([textEdit]); select(p, textEdit); window.makeFirstResponder(p.table); pump(0.1)
    NSApp.postEvent(postedKeyDown(51, "\u{7f}", in: window), atStart: false); pump(0.3)
    check("клавіша Delete прибирає вибране", !monitor.excluded.contains(textEdit))

    // вибір файлу: справжня панель і підставний результат
    addMenu = p.makeAddMenu(); addMenu.performActionForItem(at: addMenu.items.count - 1); pump(1.0)
    let panel = window.attachedSheet as? NSOpenPanel
    check("«Вибрати програму…» відкриває системну панель", panel != nil)
    panel?.cancel(nil); pump(1.0)
    check("скасування панелі нічого не додає", window.attachedSheet == nil && p.rows.count == count)
    let fake = dataDir.appendingPathComponent("NoID.app", isDirectory: true)
    try? FileManager.default.createDirectory(at: fake, withIntermediateDirectories: true)
    picked = [URL(fileURLWithPath: "/System/Applications/TextEdit.app"), fake]
    addMenu = p.makeAddMenu(); addMenu.performActionForItem(at: addMenu.items.count - 1); pump(0.3)
    check("вибраний .app додається за bundle ID; без ідентифікатора — повідомлення", monitor.excluded.contains(textEdit) && p.rows.count == count + 1 && p.message.stringValue.contains("NoID") && errorStyle(p.view), p.message.stringValue)
    picked = nil
    p.add([missing]); pump(0.1)
    let gone = p.rows.first { $0.app.id == missing }
    check("невстановлена програма: показано bundle ID із поясненням", gone?.app.name == missing && gone?.note == "Не встановлена")

    // відновлення зі справжнім підтвердженням
    func answerSheet(_ title: String) -> Bool {
        p.buttons["restoreExcluded"]!.performClick(nil); pump(1.0)
        guard let sheet = window.attachedSheet else { return false }
        func find(_ v: NSView) -> NSButton? { if let b = v as? NSButton, b.title == title { return b }; return v.subviews.lazy.compactMap(find).first }
        guard let b = sheet.contentView.flatMap(find) else { return false }
        b.performClick(nil); pump(1.0)
        return window.attachedSheet == nil
    }
    let edited = monitor.excluded
    check("відновлення: «Скасувати» нічого не змінює", answerSheet("Скасувати") && monitor.excluded == edited)
    check("відновлення: «Відновити» повертає стандартний список", answerSheet("Відновити") && monitor.excluded == ExcludedApps() && Set(ids(p)) == Set(ExcludedApps.standardList))
    for id in ids(p) { select(p, id); minus(p) }
    check("порожній список: підказка про «+» не обрізана", p.emptyLabel.stringValue.contains("«+»") && p.emptyLabel.cell!.cellSize(forBounds: NSRect(x: 0, y: 0, width: p.emptyLabel.bounds.width, height: 1000)).height <= p.emptyLabel.bounds.height + 0.5)
    check("порожній список: напис і збережений порожній рядок", p.rows.isEmpty && !p.emptyLabel.isHidden && ud.string(forKey: "ExcludedApps") == "" && reloaded().excluded.list.isEmpty)

    var q = list(.appLayouts)
    check("розкладки: спершу правил немає", q.rows.isEmpty && !q.emptyLabel.isHidden && q.table.tableColumns.map { $0.title } == ["Програма", "Розкладка"])
    addMenu = q.makeAddMenu()
    let sub = addItem(q, addMenu, textEdit)?.submenu
    check("«+»: одразу вибір української чи англійської", sub?.items.map { $0.title } == ["Українська", "Англійська"])
    // справжнє спливне меню: відкрили кнопкою й закрили без вибору
    var tracked: NSMenu?
    let token = NotificationCenter.default.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: nil) { n in
        guard let m = n.object as? NSMenu, m.items.first?.title == "Запущені програми" else { return }
        tracked = m
        RunLoop.main.add(Timer(timeInterval: 0.6, repeats: false) { _ in m.cancelTracking() }, forMode: .common)
    }
    q.addButton.performClick(nil); pump(0.3)
    NotificationCenter.default.removeObserver(token)
    check("кнопка «+» справді показує меню; закриття без вибору правила не створює", tracked != nil && monitor.appLanguages.isEmpty && q.rows.isEmpty)
    sub?.performActionForItem(at: 0); pump(0.2)
    check("додавання правила: «Українська», збережено", monitor.appLanguages.mode(for: textEdit) == .ua && q.rows.count == 1 && q.emptyLabel.isHidden && ud.string(forKey: "AppLanguages") == "\(textEdit)=UA")
    choose(q, textEdit, "Англійська")
    check("редагування: «Англійська»", monitor.appLanguages.mode(for: textEdit) == .en && ud.string(forKey: "AppLanguages") == "\(textEdit)=EN" && popups(q.table).first?.titleOfSelectedItem == "Англійська")
    q.add([textEdit.lowercased()], mode: .ua); pump(0.1)
    check("дубліката немає, наявна розкладка не скинута", q.rows.count == 1 && monitor.appLanguages.mode(for: textEdit) == .en)
    check("збереження: новий запуск читає те саме", reloaded().appLanguages == monitor.appLanguages)

    // взаємодія списків: виняток має перевагу над правилом розкладки
    let front = monitor.frontBundleID
    var switched: [Bool] = []
    monitor.frontBundleID = { textEdit }; monitor.secureNow = { false }; monitor.currentLayoutID = { "інша" }; monitor.appLangSwitch = { switched.append($0); return true }
    p = list(.exclusions); p.add([textEdit]); pump(0.1)
    let blockedByException = !monitor.applyAppLanguage(expecting: textEdit)
    q = list(.appLayouts)
    check("програма в обох списках: правило є, але не застосовується й це видно", blockedByException && switched.isEmpty && q.rows.first?.note == "Правило не діє: програма-виняток", q.rows.first?.note ?? "")
    func cutInRows(_ p: ListPaneViewController) -> [String] {
        window.layoutIfNeeded(); p.table.layoutSubtreeIfNeeded()
        func fields(_ v: NSView) -> [NSTextField] { (v as? NSTextField).map { [$0] } ?? v.subviews.flatMap(fields) }
        return p.rows.indices.flatMap { r -> [String] in
            guard let cell = p.table.view(atColumn: 0, row: r, makeIfNecessary: true) else { return [] }
            cell.layoutSubtreeIfNeeded()
            return fields(cell).filter { $0.intrinsicContentSize.width > $0.bounds.width + 0.5 }.map { $0.stringValue }
        }
    }
    check("довгий підпис у рядку не обрізаний", q.rows.first?.note != nil && cutInRows(q).isEmpty, "\(cutInRows(q))")
    p = list(.exclusions); select(p, textEdit); minus(p)
    q = list(.appLayouts)
    check("після видалення з винятків правило діє", monitor.applyAppLanguage(expecting: textEdit) && switched == [false] && q.rows.first?.note == nil)
    monitor.frontBundleID = front; monitor.currentLayoutID = nil; monitor.appLangSwitch = nil
    choose(q, textEdit, "Автоматично")
    check("«Автоматично» у вікні прибирає правило", q.rows.isEmpty && monitor.appLanguages.isEmpty && ud.string(forKey: "AppLanguages") == "")
    // вибір через панель: справжній запит розкладки зі справжніми кнопками
    func alertAnswer(_ title: String) -> Bool {
        picked = [URL(fileURLWithPath: "/System/Applications/TextEdit.app")]
        let m = q.makeAddMenu(); m.performActionForItem(at: m.items.count - 1); pump(1.0)
        picked = nil
        guard let sheet = window.attachedSheet else { return false }
        func find(_ v: NSView) -> NSButton? { if let b = v as? NSButton, b.title == title { return b }; return v.subviews.lazy.compactMap(find).first }
        guard let b = sheet.contentView.flatMap(find) else { return false }
        b.performClick(nil); pump(1.0)
        return window.attachedSheet == nil
    }
    check("після вибору програми «Скасувати» не створює правила", alertAnswer("Скасувати") && monitor.appLanguages.isEmpty && q.rows.isEmpty)
    check("після вибору програми «Англійська» створює правило", alertAnswer("Англійська") && monitor.appLanguages.mode(for: textEdit) == .en && q.rows.count == 1)
    q.add([calculator], mode: .ua); q.table.selectAll(nil); minus(q)
    check("видалення кількох правил одразу", q.rows.isEmpty && monitor.appLanguages.isEmpty)
    controller.resetExcluded(); running = SettingsEnvironment.systemRunningApps()

    // M7.5: слова-винятки, примусове виправлення, автозаміна — списки в тимчасовій теці
    func words(_ section: SettingsSection) -> WordsPaneViewController { page(section) }
    func keys(_ p: WordsPaneViewController) -> [String] { p.rows.map { $0.key } }
    func pick(_ p: WordsPaneViewController, _ names: [String]) { p.table.selectRowIndexes(IndexSet(p.rows.indices.filter { names.contains(p.rows[$0].key) }), byExtendingSelection: false) }
    func file(_ u: URL) -> String { (try? String(contentsOf: u, encoding: .utf8)) ?? "" }
    func find(_ p: WordsPaneViewController, _ text: String) {
        p.search.stringValue = text
        p.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: p.search)); pump(0.1)
    }
    /// Заповнити відкритий аркуш і натиснути кнопку.
    func fill(_ p: WordsPaneViewController, _ key: String, _ text: String? = nil, save: Bool = true) {
        guard let e = p.editor else { return }
        e.keyField.stringValue = key
        if let text { e.textView?.string = text }
        (save ? e.saveButton : e.cancelButton).performClick(nil); pump(0.4)
    }
    func open(_ p: WordsPaneViewController) { p.addButton.performClick(nil); pump(0.6) }
    func error(_ p: WordsPaneViewController) -> String { p.editor.map { $0.errorLabel.isHidden ? "" : $0.errorLabel.stringValue } ?? "закрито" }
    func keyPress(_ code: UInt16, _ chars: String, in w: NSWindow) {
        NSApp.postEvent(postedKeyDown(code, chars, in: w), atStart: false); pump(0.5)
    }
    /// Натиснути кнопку в аркуші підтвердження.
    func answer(_ title: String) -> Bool {
        pump(0.6)
        guard let sheet = window.attachedSheet else { return false }
        func button(_ v: NSView) -> NSButton? { if let b = v as? NSButton, b.title == title { return b }; return v.subviews.lazy.compactMap(button).first }
        guard let b = sheet.contentView.flatMap(button) else { return false }
        b.performClick(nil); pump(0.8)
        return window.attachedSheet == nil
    }
    /// Подвійний клік по рядку подіями всередині процесу.
    /// Подвійний клік і знімки мітки мають сенс лише в ключовому вікні активної програми: без цього перший клік може не дійти.
    func focus() {
        for _ in 0..<30 where !(NSApp.isActive && window.isKeyWindow) { NSApp.activate(ignoringOtherApps: true); (window.attachedSheet ?? window).makeKeyAndOrderFront(nil); pump(0.1) }
        if !(NSApp.isActive && window.isKeyWindow) { check("вікно тесту активне й ключове", false, "active=\(NSApp.isActive) key=\(window.isKeyWindow)") }
    }
    /// Забрати фокус (Finder): регресія для подвійного кліку й знімків мітки.
    func loseFocus() {
        NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first?.activate(options: [])
        for _ in 0..<30 where NSApp.isActive { pump(0.1) }
        check("регресія: фокус тимчасово забрано", !NSApp.isActive)
    }
    func doubleClick(_ p: WordsPaneViewController, _ row: Int) {
        focus()
        p.table.layoutSubtreeIfNeeded()
        let r = p.table.rect(ofRow: row), at = p.table.convert(NSPoint(x: r.minX + 30, y: r.midY), to: nil)
        for click in 1...2 {
            func event(_ type: NSEvent.EventType) -> NSEvent { NSEvent.mouseEvent(with: type, location: at, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: click, clickCount: click, pressure: 1)! }
            NSApp.postEvent(event(.leftMouseUp), atStart: false)
            window.sendEvent(event(.leftMouseDown)); pump(0.1)
        }
        pump(0.6)
    }
    let listFrame = window.frame
    var moved: [String] = []
    func still(_ step: String) { if window.frame != listFrame || settings.sidebar.view.frame.width != 220 { moved.append("\(step): \(window.frame)") } }
    for (section, list) in [(SettingsSection.exceptions, monitor.exceptions), (.force, monitor.force)] {
        let name = section.title
        list.setAll([])
        let p = words(section)
        check("«\(name)»: порожній список, підказка, «−» і «Змінити…» недоступні", p.rows.isEmpty && !p.emptyLabel.isHidden && p.emptyLabel.stringValue.contains("«+»") && !p.removeButton.isEnabled && !p.editButton.isEnabled)
        open(p)
        check("«\(name)»: «+» відкриває аркуш із фокусом у полі", window.attachedSheet != nil && window.attachedSheet === p.editor?.view.window && p.editor?.keyField.currentEditor() != nil)
        fill(p, "  ")
        check("«\(name)»: порожнє значення не зберігається, аркуш лишається", error(p) == "Введіть слово." && list.all.isEmpty, error(p))
        fill(p, "два слова"); check("«\(name)»: два слова відхилено", error(p).contains("без пробілів") && list.all.isEmpty, error(p))
        fill(p, "Гта,")
        check("«\(name)»: додано (нормалізовано), вибране, записане, аркуш закрито", p.editor == nil && window.attachedSheet == nil && keys(p) == ["гта"] && p.table.selectedRow == 0 && file(list.url) == (section == .force ? WordList.forceHeader : WordList.exceptionsHeader) + "\nгта\n", file(list.url))
        open(p); fill(p, "ГТА")
        check("«\(name)»: дублікат відхилено, введене не втрачено", error(p).contains("вже є") && p.editor?.keyField.stringValue == "ГТА" && list.all == ["гта"], error(p))
        fill(p, "ГТА", save: false)
        check("«\(name)»: «Скасувати» нічого не змінює", p.editor == nil && list.all == ["гта"])
        list.add("ябко"); list.add("абетка"); pump(1.4)
        check("«\(name)»: нові слова з'являються у відкритому вікні", keys(p) == ["абетка", "гта", "ябко"], "\(keys(p))")
        find(p, "БК"); check("«\(name)»: пошук без урахування регістру", keys(p) == ["ябко"], "\(keys(p))")
        find(p, "немає такого"); check("«\(name)»: «Нічого не знайдено»", p.rows.isEmpty && !p.emptyLabel.isHidden && p.emptyLabel.stringValue == "Нічого не знайдено")
        find(p, "")
        pick(p, ["гта"]); p.editButton.performClick(nil); pump(0.6)
        check("«\(name)»: «Змінити…» показує поточне слово", p.editor?.keyField.stringValue == "гта")
        fill(p, "gta")
        check("«\(name)»: редагування замінює запис", list.all == ["gta", "абетка", "ябко"] && p.table.selectedRowIndexes.map { p.rows[$0].key } == ["gta"], "\(list.all)")
        pick(p, ["gta"]); minus2(p); pump(0.6)
        check("«\(name)»: «−» видаляє одразу, без підтвердження", list.all == ["абетка", "ябко"] && window.attachedSheet == nil)
        if section == .force { loseFocus() }
        doubleClick(p, 1)
        check("«\(name)»: подвійний клік по рядку відкриває редактор", p.editor?.keyField.stringValue == "ябко", p.editor?.keyField.stringValue ?? "немає")
        still("редактор")
        // слово видалили поза вікном, поки редактор відкритий
        try? "# мій коментар\nабетка\n".write(to: list.url, atomically: true, encoding: .utf8); pump(1.4)
        fill(p, "яблуко")
        check("«\(name)»: запис змінили поза вікном — спершу попередження", error(p).contains("видалили поза вікном") && list.all == ["абетка"], error(p))
        fill(p, "яблуко")
        check("«\(name)»: повторне «Зберегти» додає; зовнішні зміни й коментар на місці", p.editor == nil && file(list.url) == "# мій коментар\nабетка\nяблуко\n", file(list.url).debugDescription)
        list.replace("яблуко", with: "ябко"); pump(1.4)
        pick(p, ["ябко"]); window.makeFirstResponder(p.table); keyPress(51, "\u{7f}", in: window)
        check("«\(name)»: клавіша Delete видаляє", list.all == ["абетка"], "\(list.all)")
        // зовнішні зміни
        try? "\u{FEFF}# з Windows\r\nодин\r\nдва\r\n".write(to: list.url, atomically: true, encoding: .utf8); pump(1.4)
        check("«\(name)»: зовнішня зміна файлу (BOM, CRLF) видна без дій", keys(p) == ["два", "один"], "\(keys(p))")
        p.buttons["reveal"]!.performClick(nil); pump(0.1)
        check("«\(name)»: «Показати файл» показує саме цей файл", revealed.last == list.url)
        // помилка запису
        try? FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: dataDir.path)
        open(p); fill(p, "три")
        check("«\(name)»: помилка запису — пояснення в аркуші, введене збережене", error(p) == WordsPaneViewController.saveFailed && p.editor?.keyField.stringValue == "три" && list.all == ["два", "один"], error(p))
        fill(p, "три", save: false)
        pick(p, ["два"]); minus2(p)
        check("«\(name)»: невдале видалення — запис на місці, є повідомлення", list.all == ["два", "один"] && keys(p) == ["два", "один"] && p.message.stringValue == WordsPaneViewController.saveFailed, p.message.stringValue)
        check("«\(name)»: повідомлення про помилку не обрізане", layoutProblems().isEmpty, "\(layoutProblems())")
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dataDir.path)
        try? Data([0xF1, 0xEB, 0x0A]).write(to: list.url); pump(1.4)
        check("«\(name)»: нечитабельний файл — зміни вимкнено з поясненням", !p.addButton.isEnabled && !p.removeButton.isEnabled && p.message.stringValue == WordsPaneViewController.readFailed, p.message.stringValue)
        try? FileManager.default.removeItem(at: list.url); pump(1.4)
        check("«\(name)»: видалений файл — порожній список, зміни знову доступні", p.rows.isEmpty && p.addButton.isEnabled && p.message.stringValue.isEmpty)
    }

    // слово, додане скасуванням виправлення (справжній шлях Backspace, друк — лише фіксується)
    if let en = monitor.layouts.en {
        monitor.exceptions.setAll([])
        let p = words(.exceptions)
        let gate = monitor.ownUIActive, front = monitor.frontBundleID, early = monitor.earlySwitch
        monitor.ownUIActive = { false }; monitor.frontBundleID = { "com.example.other" }
        monitor.dryRun = { _, _ in }; monitor.hidIdle = { 1 }; monitor.currentSource = { en }; monitor.selectSource = { _ in }; monitor.earlySwitch = false
        for code: CGKeyCode in [5, 4, 11, 2, 1, 45, 49, 51] { let e = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: true)!; e.flags = []; monitor.handle(.keyDown, e); pump(0.1) }
        pump(1.4)
        check("скасоване Backspace слово з'являється у «Слова-винятки»", keys(p) == ["ghbdsn"], "\(keys(p))")
        monitor.ownUIActive = gate; monitor.frontBundleID = front; monitor.dryRun = nil; monitor.earlySwitch = early; monitor.resetAll()
        monitor.exceptions.setAll([]) // далі це слово знову має виправлятися
    } else { check("скасування: немає англійської розкладки", false) }

    // автозаміна
    monitor.replacements.setAll([])
    var ar = words(.autoReplace)
    check("«Автозаміна»: порожній список і колонки", ar.rows.isEmpty && !ar.emptyLabel.isHidden && ar.table.tableColumns.map { $0.title } == ["Скорочення", "Текст заміни"])
    let auto = ar.switches["AutoReplace"]!
    auto.performClick(nil); pump(0.1)
    check("перемикач автозаміни: Monitor і сховище", !monitor.autoReplace && ud.object(forKey: "AutoReplace") as? Bool == false)
    auto.performClick(nil); pump(0.1)
    check("перемикач автозаміни: другий клік повертає", monitor.autoReplace && auto.state == .on)
    open(ar)
    fill(ar, "", "текст"); check("скорочення: порожнє відхилено", error(ar) == "Введіть скорочення.", error(ar))
    fill(ar, "а б", "текст"); check("скорочення: з пробілом відхилено", error(ar).contains("пробілів"), error(ar))
    fill(ar, "зп", "  "); check("порожній текст відхилено", error(ar) == "Введіть текст заміни.", error(ar))
    ar.editor?.textView?.string = ""
    let area = ar.editor!.textView!
    ar.editor?.view.window?.makeFirstResponder(area)
    area.insertText("З повагою,", replacementRange: area.selectedRange())
    keyPress(36, "\r", in: ar.editor!.view.window!)
    check("Return у тексті — новий рядок, а не «Зберегти»", ar.editor != nil && ar.editor?.textView?.string == "З повагою,\n", ar.editor?.textView?.string.debugDescription ?? "аркуш закрито")
    for (i, m) in EntryEditorController.macros.enumerated() {
        ar.editor?.macroButton.selectItem(at: i + 1)
        _ = ar.editor?.macroButton.target?.perform(ar.editor?.macroButton.action, with: ar.editor?.macroButton); pump(0.1)
        check("вставка змінної \(m.code) у позицію курсора", ar.editor?.textView?.string.hasSuffix(m.code) == true)
    }
    check("текст заміни: системні «розумні» заміни вимкнені", !area.isAutomaticQuoteSubstitutionEnabled && !area.isAutomaticDashSubstitutionEnabled && !area.isAutomaticTextReplacementEnabled && !area.isAutomaticSpellingCorrectionEnabled)
    fill(ar, ".зп")
    let multi = "З повагою,\n{дата}{час}{буфер}"
    check("запис додано й записано у форматі Windows", ar.editor == nil && keys(ar) == [".зп"] && ar.rows.first?.text == multi && file(monitor.replacements.url) == AutoReplace.header + "\n.зп\tЗ повагою,\\n{дата}{час}{буфер}\n", file(monitor.replacements.url).debugDescription)
    open(ar); fill(ar, ".ЗП", "інше")
    check("дублікат скорочення відхилено, текст не втрачено", error(ar).contains("вже є") && ar.editor?.textView?.string == "інше" && ar.rows.first?.text == multi, error(ar))
    keyPress(53, "\u{1b}", in: ar.editor!.view.window!)
    check("Esc закриває аркуш без змін", ar.editor == nil && window.attachedSheet == nil && ar.rows.count == 1)
    // меню «Вставити змінну» — через саме меню кнопки
    pick(ar, [".зп"]); doubleClick(ar, 0)
    check("подвійний клік відкриває редактор скорочення", ar.editor?.keyField.stringValue == ".зп")
    if let e = ar.editor, let view = e.textView {
        view.setSelectedRange(NSRange(location: 0, length: 0))
        e.macroButton.menu!.performActionForItem(at: 2); pump(0.1)
        check("вибір пункту меню вставляє {час} на початок", view.string.hasPrefix("{час}"))
    }
    fill(ar, ".зп", save: false)
    check("«Скасувати» відкидає вставлене", ar.rows.first?.text == multi)
    // зовнішня зміна того самого запису під час редагування
    pick(ar, [".зп"]); ar.editSelected(); pump(0.6)
    try? "# коментар користувача\n.зп\tзовнішній текст\n".write(to: monitor.replacements.url, atomically: true, encoding: .utf8); pump(1.4)
    check("поки редактор відкритий, введене в ньому не змінюється", ar.editor?.textView?.string == multi)
    fill(ar, ".зп", "мій текст")
    check("конфлікт: пояснення з поточним значенням, файл не затерто", error(ar).contains("змінили поза вікном") && error(ar).contains("зовнішній текст") && file(monitor.replacements.url).contains("зовнішній текст") && ar.editor?.textView?.string == "мій текст", error(ar))
    check("конфлікт: повідомлення не обрізане", ar.editor.map { e in e.view.layoutSubtreeIfNeeded(); return e.errorLabel.label.cell!.cellSize(forBounds: NSRect(x: 0, y: 0, width: e.errorLabel.label.bounds.width, height: 1000)).height <= e.errorLabel.label.bounds.height + 0.5 } == true)
    still("конфлікт")
    fill(ar, ".зп", save: false)
    check("конфлікт → «Скасувати»: лишається зовнішній текст", ar.rows.map { $0.text } == ["зовнішній текст"])
    pick(ar, [".зп"]); ar.editSelected(); pump(0.6)
    try? "# коментар користувача\n.зп\tще новіший\n".write(to: monitor.replacements.url, atomically: true, encoding: .utf8)
    fill(ar, ".зп", "мій текст"); fill(ar, ".зп", "мій текст")
    check("конфлікт → повторне «Зберегти»: замінено, коментар на місці", ar.editor == nil && file(monitor.replacements.url) == "# коментар користувача\n.зп\tмій текст\n", file(monitor.replacements.url).debugDescription)
    // підтвердження видалення
    pick(ar, [".зп"]); minus2(ar); pump(0.6)
    check("видалення автозаміни питає підтвердження", window.attachedSheet != nil && monitor.replacements.count == 1)
    still("підтвердження")
    check("«Скасувати» нічого не видаляє", answer("Скасувати") && monitor.replacements.count == 1)
    minus2(ar); pump(0.6); keyPress(53, "\u{1b}", in: window.attachedSheet ?? window)
    check("Esc у підтвердженні нічого не видаляє", window.attachedSheet == nil && monitor.replacements.count == 1)
    window.makeFirstResponder(ar.table); keyPress(51, "\u{7f}", in: window)
    check("клавіша Delete теж питає", window.attachedSheet != nil)
    check("«Видалити» видаляє, коментар лишається", answer("Видалити") && monitor.replacements.count == 0 && file(monitor.replacements.url) == "# коментар користувача\n", file(monitor.replacements.url).debugDescription)
    monitor.replacements.set("зм", "було"); pump(1.4); pick(ar, ["зм"]); minus2(ar); pump(0.6)
    try? "зм\tстало\n".write(to: monitor.replacements.url, atomically: true, encoding: .utf8)
    check("запис змінили під час підтвердження — не видаляється", answer("Видалити") && monitor.replacements.all().map { $0.text } == ["стало"] && ar.message.stringValue.contains("змінене поза вікном"), ar.message.stringValue)
    monitor.replacements.setAll([(".зп", multi)]); pump(1.4)
    monitor.replacements.set("дд", "добрий день"); pump(1.4)
    find(ar, "добрий"); check("пошук за текстом заміни", keys(ar) == ["дд"], "\(keys(ar))")
    find(ar, ".З"); check("пошук за скороченням", keys(ar) == [".зп"], "\(keys(ar))")
    find(ar, "")
    pick(ar, ["дд"]); ar.editSelected(); pump(0.6)
    check("редагування показує скорочення й текст", ar.editor?.keyField.stringValue == "дд" && ar.editor?.textView?.string == "добрий день")
    fill(ar, "дбд", "Добрий день!\tтаб \\ скіс")
    check("редагування: нове скорочення замість старого, табуляція й «\\» зберігаються", keys(ar) == [".зп", "дбд"] && AutoReplace(dir: dataDir).all().map { $0.text } == [multi, "Добрий день!\tтаб \\ скіс"], "\(keys(ar))")
    try? FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: dataDir.path)
    pick(ar, ["дбд"]); ar.editSelected(); pump(0.6); fill(ar, "дбд", "новий довгий текст")
    check("помилка запису автозаміни: аркуш із текстом лишається, запис старий", error(ar) == WordsPaneViewController.saveFailed && ar.editor?.textView?.string == "новий довгий текст" && ar.rows.last?.text.hasPrefix("Добрий") == true, error(ar))
    fill(ar, "дбд", save: false)
    try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dataDir.path)
    try? "# вручну\nзовні\tзмінено\n".write(to: monitor.replacements.url, atomically: true, encoding: .utf8); pump(1.4)
    check("зовнішня зміна autoreplace.txt видна без дій", keys(ar) == ["зовні"], "\(keys(ar))")
    ar.buttons["reveal"]!.performClick(nil); pump(0.1)
    check("«Показати файл» автозаміни", revealed.last == monitor.replacements.url)
    ar = words(.autoReplace); pick(ar, ["зовні"]); minus2(ar)
    check("видалення скорочення", answer("Видалити") && monitor.replacements.count == 0 && ar.rows.isEmpty && !ar.emptyLabel.isHidden)
    still("кінець")
    check("списки, редактор і підтвердження не змінюють геометрію вікна", moved.isEmpty, "\(moved)")
    do {
        let w = words(.autoReplace); open(w); fill(w, "а б", "текст")
        check("помилка в редакторі: червона іконка й текст labelColor", w.editor.map { errorStyle($0.view) } == true)
        if let e = w.editor, let text = e.textView {
            e.view.window?.makeFirstResponder(text); text.insertText("!", replacementRange: text.selectedRange()); pump(0.1)
            check("помилка в редакторі зникає, коли пишуть у тексті заміни", e.errorLabel.isHidden)
        } else { check("редактор із текстом заміни відкрився", false) }
        w.editor?.cancelButton.performClick(nil); pump(0.5)
        w.message.stringValue = WordsPaneViewController.saveFailed
        check("помилка під списком: червона іконка й текст labelColor", errorStyle(w.view))
        w.message.stringValue = ""
        check("порожнє повідомлення сховане", w.message.isHidden && notices(w.view).isEmpty)
    }
    check("таблиці списків без чергування фону, як у списках програм", [SettingsSection.exceptions, .force, .autoReplace].allSatisfy { !words($0).table.usesAlternatingRowBackgroundColors })
    revealed = []

    // M7.6: «Перевірка слова»
    monitor.exceptions.setAll([]); monitor.force.setAll([]); monitor.replacements.setAll([])
    func checker() -> WordCheckPaneViewController { page(.wordCheck) }
    var w = checker()
    let source = layouts.current()?.id, stats = "\(monitor.stats)"
    let files = { (try? FileManager.default.contentsOfDirectory(atPath: dataDir.path))?.sorted().map { $0 + ((try? String(contentsOf: dataDir.appendingPathComponent($0), encoding: .utf8)) ?? "") } ?? [] }
    let filesBefore = files()
    func enter(_ text: String, _ layout: String) {
        w.layoutPopup.selectItem(withTitle: layout)
        window.makeFirstResponder(w.field)
        if let editor = w.field.currentEditor() as? NSTextView { editor.selectAll(nil); editor.insertText(text, replacementRange: editor.selectedRange()) }
        pump(0.1)
    }
    check("«Перевірка слова»: поле, дві розкладки, кнопка; результату ще немає", w.layoutPopup.itemTitles.prefix(2) == ["Англійська", "Українська"] && !w.resultShown && w.checkButton.title == "Перевірити" && w.checkButton.keyEquivalent == "\r")
    enter("ghbdsn", "Англійська")
    check("поле без автозаміни й перевірки правопису системи", (w.field.currentEditor() as? NSTextView).map { !$0.isAutomaticSpellingCorrectionEnabled && !$0.isAutomaticTextReplacementEnabled && !$0.isContinuousSpellCheckingEnabled } == true)
    w.checkButton.performClick(nil); pump(0.2)
    check("кнопка: ghbdsn → привіт із поясненням", w.resultShown && w.headline.stringValue == "«ghbdsn» → «привіт»" && !w.reason.stringValue.isEmpty && w.detailsLabel.stringValue.contains("Слова-винятки: немає."), w.headline.stringValue)
    enter("ghjcnj", "Англійська")
    check("зміна слова прибирає старий результат", !w.resultShown)
    keyPress(36, "\r", in: window)
    check("Return запускає перевірку: ghjcnj → просто", w.headline.stringValue == "«ghjcnj» → «просто»", w.headline.stringValue)
    w.layoutPopup.selectItem(withTitle: "Українська"); _ = w.layoutPopup.target?.perform(w.layoutPopup.action, with: w.layoutPopup); pump(0.1)
    check("зміна розкладки прибирає старий результат", !w.resultShown)
    w.checkButton.performClick(nil); pump(0.2)
    check("не та розкладка: пояснення, а не результат", w.headline.stringValue == "Не вдалося перевірити" && w.reason.stringValue.contains("немає символу"), w.reason.stringValue)
    enter("гудзик", "Українська"); w.checkButton.performClick(nil); pump(0.2)
    check("гудзик → ґудзик", w.headline.stringValue == "«гудзик» → «ґудзик»" && w.changesLabel.stringValue == "Виправлення: «г» замінено на «ґ».", "\(w.headline.stringValue) \(w.changesLabel.stringValue)")
    window.layoutIfNeeded()
    func leftInPage(_ v: NSView) -> CGFloat { v.superview!.convert(v.alignmentRect(forFrame: v.frame), to: w.scroll.documentView!).minX }
    let formLabels = leaves(w.scroll.documentView!).compactMap { $0 as? NSTextField }.filter { ["Слово:", "Набрано в розкладці:", "Результат"].contains($0.stringValue) }
    check("список розкладок і кнопка не розтягнуті на ширину поля", w.layoutPopup.frame.width < w.field.frame.width - 20 && w.checkButton.frame.width < w.field.frame.width - 20, "\(w.field.frame.width) \(w.layoutPopup.frame.width) \(w.checkButton.frame.width)")
    let widest = formLabels.first { $0.stringValue == "Набрано в розкладці:" }
    let gap = widest.map { leftInPage(w.layoutPopup) - (leftInPage($0) + $0.frame.width) } ?? 999
    check("поля одразу після підписів, без проміжку", gap >= 0 && gap < 20, "\(gap)")
    check("форма вирівняна ліворуч разом із результатом", formLabels.count == 3 && formLabels.allSatisfy { abs(leftInPage($0) - leftInPage(formLabels[0])) < 1 } && leftInPage(formLabels[0]) < 40, "\(formLabels.map { "\($0.stringValue) \(leftInPage($0))" })")
    controller.set(\.fixG, false); pump(0.2)
    check("зміна налаштування оновлює показаний результат", w.headline.stringValue == "Без змін: «гудзик»", w.headline.stringValue)
    controller.set(\.fixG, true); pump(0.2)
    var cutResults: [String] = []
    for (text, layout) in [("компютер", "Українська"), ("uelpbr", "Англійська"), ("Qwe12rty", "Англійська"), ("", "Англійська"), ("rjvg.nth", "Англійська")] {
        enter(text, layout); w.checkButton.performClick(nil); pump(0.2)
        cutResults += layoutProblems()
        if w.explanation == nil || !w.resultShown { cutResults.append("немає результату: \(text)") }
    }
    check("довгі пояснення не обрізані, геометрія незмінна", cutResults.isEmpty && window.frame == listFrame, "\(cutResults) \(window.frame)")
    check("перевірка нічого не змінює: списки, статистика, розкладка", files() == filesBefore && "\(monitor.stats)" == stats && layouts.current()?.id == source)
    monitor.exceptions.setAll(["ghbd"])
    enter("ghbdsn", "Англійська"); w.checkButton.performClick(nil); pump(0.2)
    check("виняток видно в поясненні", w.headline.stringValue == "Без змін: «ghbdsn»" && w.detailsLabel.stringValue.contains("є запис «ghbd»"), w.detailsLabel.stringValue)
    monitor.exceptions.setAll([])
    window.performClose(nil); pump(0.6); settings.show(); pump(0.8)
    check("після закриття вікна введене не лишається", w.field.stringValue.isEmpty && !w.resultShown && w.explanation == nil)
    enter("ghbdsn", "Англійська"); settings.sidebar.select(.general); pump(0.2); w = checker()
    check("після переходу в інший розділ поле порожнє", w.field.stringValue.isEmpty && !w.resultShown)
    check("введені слова не збережені в налаштуваннях", !(ud.dictionaryRepresentation().description.contains("ghbdsn")))
    // дві російські мають однакову назву: вибір має лишитися за тією розкладкою, яку вибрали (вмикати їх у системі не треба)
    let cyrillic = ["com.apple.keylayout.Russian", "com.apple.keylayout.RussianWin", "com.apple.keylayout.Byelorussian"].compactMap(Layouts.installed)
    if cyrillic.count == 3, let en = layouts.en, let ua = layouts.ua {
        injectedSources = [en, ua] + cyrillic
        settings.sidebar.select(.general); pump(0.2); w = checker()
        check("«Перевірка слова»: дві російські й білоруська — п'ять пунктів із різними назвами", w.layoutPopup.numberOfItems == 5 && Set(w.layoutPopup.itemTitles).count == 5, "\(w.layoutPopup.itemTitles)")
        w.layoutPopup.select(w.layoutPopup.lastItem); w.field.stringValue = "ўсё"; w.checkButton.performClick(nil); pump(0.2)
        check("вибрана білоруська перевіряє слово саме за нею", w.explanation != nil && w.explanation?.reason.contains("немає символу") == false, w.explanation?.reason ?? "—")
        injectedSources = nil; settings.sidebar.select(.general); pump(0.2); w = checker()
    } else { check("«Перевірка слова»: немає системних RU/BE розкладок для перевірки", false) }

    // M7.7: імпорт і експорт (тимчасова тека даних, тестовий домен)
    let transferDir = dataDir.appendingPathComponent("transfer", isDirectory: true)
    try? FileManager.default.createDirectory(at: transferDir, withIntermediateDirectories: true)
    settings.sidebar.select(.data); pump(0.3)
    var d = settings.pane as! DataPaneViewController
    func click(_ id: String) { d.buttons[id]?.performClick(nil); pump(0.2) }
    var bad77: [String] = []
    check("«Імпорт і експорт»: експорт, імпорт, скидання; без перегляду й повідомлень", ["export", "import", "reset"].allSatisfy { d.buttons[$0] != nil } && !d.previewShown && !d.statusShown && window.frame == listFrame)
    bad77 += layoutProblems()
    monitor.exceptions.setAll(["ghbd"]); monitor.force.setAll(["gta"]); monitor.replacements.setAll([("спс", "дякую")])
    func lists() -> [String] { Transfer.listURLs(monitor).map { (try? String(contentsOf: $0, encoding: .utf8)) ?? "" } }
    exportTarget = nil; click("export")
    check("скасований експорт нічого не робить", !d.statusShown)
    exportTarget = transferDir.appendingPathComponent("export.uaswitch"); click("export")
    check("експорт: файл створено, є «Показати файл»", d.statusShown && !d.statusIsError && FileManager.default.fileExists(atPath: exportTarget!.path) && d.buttons["reveal"]?.isHidden == false, d.statusLabel.stringValue)
    bad77 += layoutProblems()
    revealed = []; click("reveal")
    check("«Показати файл» веде на експорт", revealed == [exportTarget!])
    let exported = lists()
    importSource = exportTarget; click("import")
    check("перегляд власного експорту: змін немає, «Імпортувати» недоступна", d.previewShown && d.previewLabel.stringValue.contains("Змін немає") && d.buttons["apply"]?.isEnabled == false, d.previewLabel.stringValue)
    monitor.exceptions.setAll(["зайве", "а1", "а2", "а3", "а4", "а5", "а6", "а7"]); monitor.force.setAll(["б1", "б2"]); monitor.replacements.setAll([("x", "y")]); pump(0.1); d.sync()
    window.layoutIfNeeded()
    check("перегляд: кнопки видно без прокручування навіть за довгого списку змін", ["apply", "cancel"].allSatisfy { let b = d.buttons[$0]!; return b.visibleRect.height >= b.bounds.height - 1 && !b.isHiddenOrHasHiddenAncestor })
    check("перегляд попереджає про заміну списків", d.warningShown && d.warningLabel.stringValue.contains("замінять поточні"), d.warningLabel.stringValue)
    monitor.exceptions.setAll(["зайве"]); monitor.force.setAll(["gta"]); monitor.replacements.setAll([("спс", "дякую")]); pump(0.1); d.sync()
    check("перегляд оновлюється, коли список змінили", d.previewLabel.stringValue.contains("Додати (1): ghbd") && d.previewLabel.stringValue.contains("Видалити (1): зайве") && d.buttons["apply"]?.isEnabled == true, d.previewLabel.stringValue)
    bad77 += layoutProblems()
    click("cancel")
    check("скасований імпорт нічого не змінює", !d.previewShown && monitor.exceptions.all == ["зайве"])
    importSource = nil; click("import")
    check("скасований вибір файлу нічого не показує", !d.previewShown)
    importSource = exportTarget; click("import"); click("apply")
    check("імпорт застосовано: списки з файлу, резервна копія створена", !d.previewShown && !d.statusIsError && monitor.exceptions.all == ["ghbd"] && lists() == exported && d.statusLabel.stringValue.contains("backup-"), d.statusLabel.stringValue)
    bad77 += layoutProblems()
    monitor.exceptions.setAll(["інакше"]); busy = monitor.toolKeys.translit
    importSource = exportTarget; click("import"); click("apply")
    check("імпорт із недоступною гарячою клавішею: про це сказано в повідомленні", d.status.kind == .warning && d.statusLabel.stringValue.contains("⌃⌥\(monitor.toolKeys.label(.translit))") && d.statusLabel.stringValue.contains("backup-"), d.statusLabel.stringValue)
    bad77 += layoutProblems()
    busy = nil; controller.resumeHotkeys()
    importSource = transferDir.appendingPathComponent("broken.uaswitch")
    try? "не експорт".write(to: importSource!, atomically: true, encoding: .utf8)
    click("import")
    check("пошкоджений файл: помилка з поясненням, перегляду немає", !d.previewShown && d.statusIsError && errorStyle(d.view) && d.statusLabel.stringValue.contains("не файл експорту"), d.statusLabel.stringValue)
    bad77 += layoutProblems()
    controller.set(\.fixG, false); asked = []; resetAnswer = false; click("reset")
    check("скасоване скидання нічого не змінює; у запитанні сказано про словники", !monitor.fixG && asked.count == 1 && asked[0].contains("залишаться"))
    resetAnswer = true; click("reset")
    check("скидання: стандартні налаштування, списки на місці, є копія", monitor.fixG && monitor.exceptions.all == ["ghbd"] && monitor.force.all == ["gta"] && lists() == exported && d.statusLabel.stringValue.contains("backup-"), d.statusLabel.stringValue)
    check("«Імпорт і експорт»: тексти не обрізані, геометрія незмінна", bad77.isEmpty && window.frame == listFrame, "\(bad77) \(window.frame)")
    importSource = exportTarget; click("import"); window.performClose(nil); pump(0.6); settings.show(); pump(0.8)
    d = settings.pane as! DataPaneViewController
    check("після закриття вікна перегляд і повідомлення прибрано", !d.previewShown && !d.statusShown)
    monitor.exceptions.setAll([]); monitor.force.setAll([])

    // заголовки блоків: над рамкою з відступом, один компонент
    func groups(_ v: NSView) -> [SettingsGroup] { (v as? SettingsGroup).map { [$0] } ?? v.subviews.flatMap(groups) }
    var titled = 0, misplaced: [String] = []
    for section in [SettingsSection.general, .correction, .hotkeys, .appearance, .data, .stats] {
        settings.sidebar.select(section); pump(0.2); window.layoutIfNeeded()
        for g in settings.pane.map({ groups($0.view) }) ?? [] {
            guard let label = g.titleLabel, !g.isHiddenOrHasHiddenAncestor else { continue }
            titled += 1
            let t = label.convert(label.bounds, to: g), b = g.box.convert(g.box.bounds, to: g)
            let gap = g.isFlipped ? b.minY - t.maxY : t.minY - b.maxY
            if gap < 6 || g.box.titlePosition != .noTitle { misplaced.append("\(label.stringValue): \(gap)") }
        }
    }
    check("заголовки всіх блоків — над рамками з відступом", titled >= 16 && misplaced.isEmpty, "\(titled) \(misplaced)")
    var tops: [String: CGFloat] = [:]
    for section in [SettingsSection.general, .correction, .hotkeys, .appearance] {
        settings.sidebar.select(section); pump(0.2); window.layoutIfNeeded()
        if let g = settings.pane.map({ groups($0.view) })?.first, g.titleLabel != nil { tops[section.title] = g.box.convert(g.box.bounds, to: nil).maxY }
    }
    check("перші рамки чотирьох основних сторінок — на одній висоті", tops.count == 4 && Set(tops.values).count == 1, "\(tops)")

    // «Про UaSwitch»: пункт меню, метадані з `Product`, значок, посилання
    if let mi = menu.items.first(where: { $0.title == "Про UaSwitch" }) { perform(mi) }
    pump(0.5)
    let about = settings.pane as? AboutPaneViewController
    check("«Про UaSwitch» з меню-бару відкриває свій розділ", about != nil && window.title == "Про UaSwitch")
    func texts(_ v: NSView) -> [String] { (v as? NSTextField).map { [$0.stringValue] } ?? v.subviews.flatMap(texts) }
    let shown = about.map { texts($0.view) } ?? []
    check("назва, версія, опис, авторство й ліцензія — з одного джерела", [Product.name, "Версія \(Product.version)", Product.summary, "Розробник macOS", "Автор оригіналу", Product.license, Product.dictionaries].allSatisfy(shown.contains), "\(shown)")
    check("значок застосунку завантажено", Product.icon?.isValid == true)
    var offCentre: [String] = []
    for n in 0..<6 {
        settings.sidebar.select(n % 2 == 0 ? .general : .stats); pump(0.05); settings.sidebar.select(.about); pump(0.1); window.layoutIfNeeded()
        func find(_ v: NSView) -> NSView? { v.identifier?.rawValue == "people" ? v : v.subviews.lazy.compactMap(find).first }
        guard let page = settings.pane?.view, let people = find(page) else { offCentre.append("немає блоку"); continue }
        let f = people.convert(people.bounds, to: page)
        let buttons = ["developer", "original"].compactMap { (settings.pane as? AboutPaneViewController)?.buttons[$0] }
        let names = buttons.map { $0.alignmentRect(forFrame: $0.convert($0.bounds, to: page)).minX }
        let cut = buttons.filter { $0.intrinsicContentSize.width > $0.bounds.width + 0.5 }
        if abs(f.midX - page.bounds.midX) > 1 || f.width > page.bounds.width / 2 || names.count != 2 || abs(names[0] - names[1]) > 1 || !cut.isEmpty { offCentre.append("\(n): \(f) \(names) обрізано \(cut.map(\.title))") }
    }
    check("«Про UaSwitch»: блок авторів щоразу по центру власною шириною", offCentre.isEmpty, "\(offCentre)")
    func viewTree(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(viewTree) }
    let ambiguous = settings.pane.map { viewTree($0.view).filter { $0.hasAmbiguousLayout } } ?? []
    check("«Про UaSwitch»: Auto Layout без неоднозначностей", ambiguous.isEmpty, "\(ambiguous.map { String(describing: type(of: $0)) })")
    check("«Про UaSwitch»: тексти не обрізані, геометрія незмінна", layoutProblems().isEmpty && window.frame == listFrame, "\(layoutProblems())")
    let openedBefore = opened.count
    for id in ["developer", "original", "github"] { about?.buttons[id]?.performClick(nil) }
    pump(0.1)
    let links = Array(opened.dropFirst(openedBefore))
    check("імена й «GitHub проєкту» відкривають свої сторінки", links == [Product.developer.url, Product.original.url, Product.repository] && ["developer", "original", "github"].map { about?.buttons[$0]?.title } == [Product.developer.name, Product.original.name, "GitHub проєкту"], "\(links)")
    opened.removeSubrange(openedBefore...) // далі перевіряються лише переходи в системні налаштування

    // M8.4: статистика — дані в тимчасовій теці, дати підставні
    settings.sidebar.select(.stats); pump(0.3)
    let st = settings.pane as! StatsPaneViewController
    func boxesHidden() -> Bool { st.chart.isHiddenOrHasHiddenAncestor }
    check("«Статистика» без даних: лише пояснення", !st.empty.isHidden && boxesHidden() && st.notice.isHidden && controller.stats.url.path.hasPrefix(dataDir.path) && !FileManager.default.fileExists(atPath: controller.stats.url.path), controller.stats.url.path)
    check("«Статистика» без даних: тексти не обрізані", layoutProblems().isEmpty, "\(layoutProblems())")
    // фіксований день за григоріанським календарем самої статистики: не залежить від дати, півночі й календаря машини
    let calendar = controller.stats.calendar, today = calendar.date(from: DateComponents(year: 2026, month: 3, day: 15, hour: 12))!
    for (back, count) in [(20, 40), (13, 3), (9, 12), (6, 7), (3, 25), (2, 1), (0, 4)] {
        controller.stats.clock = { calendar.date(byAdding: .day, value: -back, to: today)! }
        for _ in 0..<count { controller.stats.record() }
    }
    controller.stats.clock = { today }; controller.stats.flush(); st.sync(); pump(0.3)
    let first = StatsPaneViewController.date(controller.stats.recent(21).first!.day)
    check("відкрита сторінка оновлюється після виправлення", st.empty.isHidden && !boxesHidden() && st.total.stringValue == "92" && st.days.stringValue == "7" && st.since.stringValue == first, "\(st.total.stringValue) \(st.days.stringValue) \(st.since.stringValue)")
    let columns = st.chart.arrangedSubviews
    check("графік: дати фіксованого дня", first == "23.02.2026" && st.rows.first?.day == "2026-03-02" && st.rows.last?.day == "2026-03-15", "\(first) \(st.rows.first?.day ?? "") \(st.rows.last?.day ?? "")")
    check("графік: 14 днів хронологічно, старіші не показані", columns.count == 14 && columns.map { $0.identifier?.rawValue ?? "" } == columns.map { $0.identifier?.rawValue ?? "" }.sorted() && st.rows.first?.count == 3 && st.rows.last?.count == 4 && st.rows.map(\.count).reduce(0, +) == 52, "\(st.rows.map(\.count))")
    window.layoutIfNeeded()
    func boxes(_ v: NSView) -> [NSBox] { (v as? NSBox).map { [$0] } ?? v.subviews.flatMap(boxes) }
    let bars = columns.compactMap { boxes($0).first { $0.boxType == .custom } }
    let heights = st.rows.map { $0.count > 0 ? max(2, StatsPaneViewController.barHeight * CGFloat($0.count) / 25) : 2 }
    check("стовпчики: вертикальні, спільний масштаб, акцент; порожній день — сіра риска", bars.count == 14 && zip(bars, heights).allSatisfy { abs($0.frame.height - $1) <= 1 && $0.frame.width >= 12 } && zip(bars, st.rows).allSatisfy { $0.fillColor == ($1.count > 0 ? .controlAccentColor : .tertiaryLabelColor) }, "\(bars.map { "\($0.frame.width)×\($0.frame.height)" })")
    let axis = columns.compactMap { c in boxes(c).first { $0.boxType == .separator }.map { $0.convert($0.bounds, to: st.chart) } }
    check("горизонтальна вісь суцільна й на одному рівні", axis.count == 14 && Set(axis.map { $0.minY }).count == 1 && zip(axis, axis.dropFirst()).allSatisfy { $0.maxX >= $1.minX - 1 }, "\(axis.map { "\($0.minX)…\($0.maxX) y=\($0.minY)" })")
    check("«Статистика»: тексти не обрізані, геометрія незмінна", layoutProblems().isEmpty && window.frame == listFrame, "\(layoutProblems()) \(window.frame)")
    let write = controller.stats.write
    controller.stats.write = { _, _ in false }
    controller.stats.record(); pump(0.4)
    check("невдалий запис: попередження поруч із числами", !st.notice.isHidden && st.notice.kind == .warning && st.notice.stringValue.contains("Не вдалося зберегти") && !boxesHidden() && st.total.stringValue == "93" && layoutProblems().isEmpty, "\(st.total.stringValue) \(st.notice.stringValue)")
    controller.stats.write = write
    controller.stats.record(); pump(0.4)
    check("запис відновився: попередження прибрано", st.notice.isHidden && st.total.stringValue == "94", "\(st.total.stringValue)")
    let kept = controller.stats
    let badDir = dataDir.appendingPathComponent("stats-bad", isDirectory: true)
    try? FileManager.default.createDirectory(at: badDir, withIntermediateDirectories: true)
    try? Data([0xFF, 0xFE, 0x00, 0xD8]).write(to: badDir.appendingPathComponent(Stats.fileName))
    controller.stats = Stats(dir: badDir); st.sync(); pump(0.2)
    check("нечитаний файл: попередження замість чисел", !st.notice.isHidden && st.notice.kind == .warning && boxesHidden() && st.empty.isHidden && layoutProblems().isEmpty, st.notice.stringValue)
    controller.stats = kept; st.sync()

    // дозволи й переходи в системні налаштування
    settings.sidebar.select(.general); pump(0.2)
    check("дозволи видані — «Дозволено»", settings.pane?.labels["inputMonitoring"]?.stringValue == "Дозволено" && settings.pane?.labels["accessibility"]?.stringValue == "Дозволено")
    granted = false; settings.pane?.sync()
    check("дозволів немає — «Не дозволено»", settings.pane?.labels["inputMonitoring"]?.stringValue == "Не дозволено" && settings.pane?.labels["accessibility"]?.stringValue == "Не дозволено")
    check("без дозволів — видно пояснення про оновлення", settings.pane?.labels["updateHint"]?.isHidden == false && layoutProblems().isEmpty)
    granted = true; settings.pane?.sync()
    check("з дозволами пояснення сховане", settings.pane?.labels["updateHint"]?.isHidden == true)
    for id in ["inputMonitoring", "accessibility", "keyboard"] { settings.pane?.buttons[id]?.performClick(nil) }
    check("кнопки «Відкрити…» ведуть у свої системні налаштування", opened == [SettingsEnvironment.inputMonitoringURL, SettingsEnvironment.accessibilityURL, SettingsEnvironment.keyboardURL], "\(opened.map { $0.absoluteString })")

    // M9.6 D: автозапуск
    do {
        settings.sidebar.select(.general); pump(0.2)
        let p = settings.pane
        guard let toggle = p?.autostartSwitch, let notice = p?.autostartNotice, let openButton = p?.buttons["autostart"] else { check("M9.6 D: перемикач автозапуску в «Загальних»", false); exit(1) }
        check("M9.6 D: вимкнено за замовчуванням, без повідомлень", toggle.state == .off && toggle.isEnabled && notice.isHidden && openButton.isHidden && loginItem.registered == 0)
        toggle.performClick(nil); pump()
        check("M9.6 D: клік вмикає одну реєстрацію", toggle.state == .on && loginItem.registered == 1 && notice.isHidden)
        loginItem.state = .off; settings.windowDidBecomeKey(Notification(name: NSWindow.didBecomeKeyNotification))
        check("M9.6 D: вимкнене в системних параметрах видно після повернення", toggle.state == .off)
        loginItem.onRegister = (.requiresApproval, true)
        toggle.performClick(nil); pump()
        check("M9.6 D: потрібне погодження — попередження й кнопка", toggle.state == .on && !notice.isHidden && notice.kind == .warning && !openButton.isHidden && layoutProblems().isEmpty,
              "\(notice.stringValue) \(layoutProblems())")
        openButton.performClick(nil)
        check("M9.6 D: кнопка веде в налаштування об'єктів входу", loginSettings == 1)
        toggle.performClick(nil); pump()
        loginItem.onRegister = (.off, true)
        toggle.performClick(nil); pump()
        check("M9.6 D: відмова — перемикач вимкнений і помилка", toggle.state == .off && !notice.isHidden && notice.kind == .error && openButton.isHidden && layoutProblems().isEmpty, notice.stringValue)
        loginItem.onRegister = (.on, false)
        toggle.performClick(nil); pump()
        check("M9.6 D: наступна вдала спроба прибирає помилку", toggle.state == .on && notice.isHidden)
        toggle.performClick(nil); pump()
        check("M9.6 D: вимкнення", toggle.state == .off && loginItem.state == .off)
        // помилка не переживає зовнішнє виправлення стану
        loginItem.onRegister = (.off, true)
        toggle.performClick(nil); pump()
        p?.sync()
        check("M9.6 D: поки стан не змінився, помилка лишається", !notice.isHidden && notice.kind == .error)
        loginItem.state = .on; settings.windowDidBecomeKey(Notification(name: NSWindow.didBecomeKeyNotification))
        check("M9.6 D: увімкнули в системних параметрах — стара помилка зникає", toggle.state == .on && notice.isHidden, notice.stringValue)
        loginItem.state = .off; p?.sync()
        check("M9.6 D: і не повертається", toggle.state == .off && notice.isHidden, notice.stringValue)
        loginItem.onRegister = (.on, false)
        // звідси реєструвати не можна
        appLocation = URL(fileURLWithPath: "/Volumes/UaSwitch/UaSwitch.app"); p?.sync(); pump()
        let registered = loginItem.registered
        toggle.performClick(nil); pump()
        check("M9.6 D: недоступно — перемикач вимкнений і неактивний, клік нічого не реєструє", !toggle.isEnabled && toggle.state == .off && loginItem.registered == registered)
        check("M9.6 D: недоступно — попередження з поясненням, без кнопки, розкладка без накладень", !notice.isHidden && notice.kind == .warning && notice.stringValue.contains("«Програми»")
              && openButton.isHidden && layoutProblems().isEmpty, "\(notice.stringValue) \(layoutProblems())")
        appLocation = URL(fileURLWithPath: "/Applications/UaSwitch.app"); p?.sync()
        check("M9.6 D: знову доступно", toggle.isEnabled && notice.isHidden)
    }

    // M9.6 C: перевірка оновлень
    do {
        settings.sidebar.select(.general); pump(0.2)
        guard let p = settings.pane, let auto = p.switches["CheckUpdates"], let button = p.buttons["checkUpdates"], let menuItem = menu.items.first(where: { $0.title == "Перевірити оновлення…" })
        else { check("M9.6 C: перемикач, кнопка й пункт меню", false); exit(1) }
        check("M9.6 C: автоперевірка стандартно вимкнена, запитів немає", auto.state == .off && !monitor.checkUpdates && net.requests.isEmpty && button.title == "Перевірити оновлення" && button.isEnabled && layoutProblems().isEmpty, "\(layoutProblems())")
        auto.performClick(nil); pump(0.1)
        let on = monitor.checkUpdates && ud.object(forKey: "CheckUpdates") as? Bool == true
        auto.performClick(nil); pump(0.1)
        check("M9.6 C: перемикач зберігається й сам запиту не робить", on && !monitor.checkUpdates && net.requests.isEmpty)

        perform(menuItem); pump(0.2)
        check("M9.6 C: пункт меню — один запит; кнопка «Перевіряємо…», вікно відповідає", net.requests.count == 1 && !button.isEnabled && button.title == "Перевіряємо…" && updateAlerts.isEmpty)
        perform(menuItem); pump(0.1)
        check("M9.6 C: повторний запит під час поточного не стартує", net.requests.count == 1)
        net.reply(fakeRelease("v\(Product.version)")); pump(0.2)
        check("M9.6 C: та сама версія — повідомлення «остання», браузер не відкривається", updateAlerts.count == 1 && updateAlerts[0].title == "Оновлень немає" && button.isEnabled && button.title == "Перевірити оновлення")
        let openedBefore = opened.count
        updateAnswer = 0
        button.performClick(nil); net.reply(HTTPReply(error: NSError(domain: NSURLErrorDomain, code: NSURLErrorNotConnectedToInternet))); pump(0.2)
        check("M9.6 C: немає інтернету — причина й сторінка релізів за кнопкою", updateAlerts.last?.text == "Немає з'єднання з інтернетом." && opened.count == openedBefore + 1 && opened.last == UpdateCheck.releasesPage)
        updateAnswer = 1
        button.performClick(nil); net.reply(HTTPReply(status: 404)); pump(0.2)
        check("M9.6 C: релізів ще немає — без помилки", updateAlerts.last?.text.contains("ще немає") == true && opened.count == openedBefore + 1)

        let notes = "## Що нового\n" + (1...30).map { "- Зміна номер \($0): довгий рядок опису, щоб було що прокрутити й перенести" }.joined(separator: "\n")
        let dmgAsset = fakeAsset("UaSwitch-9.0.0.dmg", tag: "v9.0.0")
        button.performClick(nil); net.reply(fakeRelease("v9.0.0", body: notes, assets: [dmgAsset])); pump(0.6)
        let release = updateUI.releaseWindow
        guard let w = release.window, let content = w.contentView else { check("M9.6 C: вікно «Що нового»", false); exit(1) }
        content.layoutSubtreeIfNeeded()
        check("M9.6 C: вікно «Що нового»: версії, опис без Markdown, лише читання", w.isVisible && w.title == "UaSwitch 9.0.0 — що нового" && release.headline?.stringValue == "Вийшла нова версія 9.0.0. У вас — \(Product.version)."
              && release.notes?.string.hasPrefix("Що нового\n•  Зміна номер 1:") == true && release.notes?.isEditable == false)
        /// Компоненти в межах вікна й без накладень, написи кнопок і заголовок не обрізані.
        func newsLayout(_ content: NSView) -> Bool {
            content.layoutSubtreeIfNeeded()
            let views = content.subviews, inside = views.allSatisfy { content.bounds.contains($0.frame) }
            let apart = views.indices.allSatisfy { i in views.indices.allSatisfy { j in i == j || !views[i].alignmentRect(forFrame: views[i].frame).intersects(views[j].alignmentRect(forFrame: views[j].frame)) } }
            let buttons = release.buttons.values.allSatisfy { $0.intrinsicContentSize.width <= $0.frame.width + 0.5 }
            guard let head = release.headline, let cell = head.cell else { return false }
            let needed = cell.cellSize(forBounds: NSRect(x: 0, y: 0, width: head.frame.width, height: 1000)).height
            return inside && apart && buttons && needed <= head.frame.height + 0.5
        }
        let layout = newsLayout(content), oneLine = release.headline?.frame.height ?? 0
        check("M9.6 C: вікно «Що нового»: розкладка без накладень, чотири дії, Return — «Завантажити DMG», Esc — «Нагадати пізніше»", layout && release.buttons.count == 4 && release.buttons["download"]?.title == "Завантажити DMG" && release.buttons["download"]?.isEnabled == true
              && release.buttons["page"]?.title == "Відкрити сторінку релізу" && release.buttons["page"]?.keyEquivalent == "" && content.frame.width == 720
              && release.buttons["download"]?.keyEquivalent == "\r" && release.buttons["later"]?.keyEquivalent == "\u{1b}", "\(content.subviews.map(\.frame))")
        func available() -> NSMenuItem? { menu.items.first { $0.title == "Доступна версія 9.0.0…" } }
        release.buttons["later"]?.performClick(nil); pump(0.2)
        check("M9.6 C: «Нагадати пізніше» закриває вікно, пункт меню лишається", release.window == nil && !w.isVisible && available() != nil)
        if let mi = available() { perform(mi) }
        pump(0.3)
        if let mi = available() { perform(mi) }
        pump(0.3)
        check("M9.6 C: пункт меню знову відкриває одне вікно", release.window?.isVisible == true && NSApp.windows.filter { $0.isVisible && $0.delegate is ReleaseWindowController }.count == 1)
        release.buttons["download"]?.performClick(nil); pump(0.2)
        check("M9.6 C: «Завантажити DMG» передає браузеру пряме посилання", opened.last?.absoluteString == "https://github.com/uaswitch/UaSwitch-mac/releases/download/v9.0.0/UaSwitch-9.0.0.dmg"
              && release.window == nil && available() != nil)
        if let mi = available() { perform(mi) }
        pump(0.3)
        release.buttons["page"]?.performClick(nil); pump(0.2)
        check("M9.6 C: «Відкрити сторінку релізу» відкриває сторінку", opened.last?.absoluteString == "https://github.com/uaswitch/UaSwitch-mac/releases/tag/v9.0.0" && release.window == nil && available() != nil)
        // той самий реліз без DMG: кнопка неактивна, акцент переходить на сторінку релізу
        button.performClick(nil); net.reply(fakeRelease("v9.0.0", body: notes, assets: [])); pump(0.6)
        let openedWithout = opened.count
        release.buttons["download"]?.performClick(nil); pump(0.2)
        check("M9.6 C: без DMG кнопка неактивна й нічого не відкриває", release.window?.isVisible == true && release.buttons["download"]?.isEnabled == false
              && release.buttons["download"]?.keyEquivalent == "" && release.buttons["page"]?.keyEquivalent == "\r" && opened.count == openedWithout
              && release.headline?.stringValue.contains("DMG цієї версії в релізі не знайдено") == true)
        if let w = release.window, let content = w.contentView {
            let normal = newsLayout(content), twoLines = release.headline?.frame.height ?? 0
            check("M9.6 C: без DMG: дворівневий заголовок, компоненти в межах і без накладень", normal && oneLine > 0 && twoLines >= oneLine * 2 - 1
                  && content.frame.size == NSSize(width: 720, height: 400), "\(oneLine) → \(twoLines) \(content.subviews.map(\.frame))")
            w.setContentSize(w.contentMinSize); pump(0.3)
            let small = newsLayout(content), scrollHeight = release.notes?.enclosingScrollView?.frame.height ?? 0
            check("M9.6 C: без DMG: те саме в найменшому вікні, опис лишається видимим", small && content.frame.size == NSSize(width: 720, height: 300) && scrollHeight >= 100,
                  "\(content.frame.size) опис \(scrollHeight) \(content.subviews.map(\.frame))")
        } else { check("M9.6 C: без DMG: вікно для перевірки геометрії", false) }
        release.window?.close(); pump(0.2)
        if let mi = available() { perform(mi) }
        pump(0.3)
        release.buttons["skip"]?.performClick(nil); pump(0.2)
        check("M9.6 C: «Пропустити цю версію» прибирає нагадування", release.window == nil && available() == nil && controller.skippedVersion == "9.0.0")
        controller.skippedVersion = ""
    }

    // M9.6 G: сповіщення про нове слово-виняток. Клік — подіями всередині процесу.
    do {
        let notice = ExceptionNotice(exceptions: monitor.exceptions)
        let area = NSScreen.screens[0].visibleFrame
        notice.screen = { area }
        let panel = notice.panel
        func click() {
            guard let view = panel.contentView else { return }
            let point = NSPoint(x: view.bounds.midX, y: view.bounds.midY)
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                if let e = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                                              context: nil, eventNumber: 0, clickCount: 1, pressure: 1) { panel.sendEvent(e) }
            }
            pump(0.2)
        }
        func layoutFits() -> Bool {
            guard let view = panel.contentView else { return false }
            view.layoutSubtreeIfNeeded()
            let labels = [panel.title_, panel.body]
            let whole = labels.allSatisfy { l in view.bounds.contains(l.frame) && (l.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: l.frame.width, height: 1000)).height ?? 1000) <= l.frame.height + 0.5 }
            return whole && !panel.title_.frame.intersects(panel.body.frame) && panel.frame.width == NoticePanel.width && area.contains(panel.frame)
        }
        monitor.exceptions.setAll(["ghbdsn"])
        let frontBefore = NSWorkspace.shared.frontmostApplication?.processIdentifier, activeBefore = NSApp.isActive, keyBefore = NSApp.keyWindow
        notice.added("ghbdsn"); pump(0.5)
        check("M9.6 G: сповіщення видиме, не забирає фокус і не тримає застосунок", panel.isVisible && !panel.isKeyWindow && !panel.canBecomeKey && !panel.canHide
              && panel.styleMask.contains(.nonactivatingPanel) && NSApp.keyWindow === keyBefore && NSApp.isActive == activeBefore && NSWorkspace.shared.frontmostApplication?.processIdentifier == frontBefore)
        check("M9.6 G: текст сповіщення", panel.title_.stringValue == "«ghbdsn» більше не виправлятиметься" && panel.body.stringValue.contains("Натисніть тут"), panel.title_.stringValue)
        check("M9.6 G: розкладка сповіщення: праворуч угорі, без накладень і обрізання", layoutFits() && abs(area.maxX - panel.frame.maxX - 12) < 1 && abs(area.maxY - panel.frame.maxY - 12) < 1, "\(panel.frame) \(area)")
        check("M9.6 G: сповіщення доступне як кнопка", panel.contentView?.isAccessibilityElement() == true && panel.contentView?.accessibilityRole() == .button
              && panel.contentView?.accessibilityLabel()?.hasPrefix("«ghbdsn»") == true)
        notice.resultTime = 0.6
        click()
        check("M9.6 G: клік прибирає слово з винятків і підтверджує це", monitor.exceptions.all.isEmpty && panel.isVisible && panel.title_.stringValue == "«ghbdsn» знову виправлятиметься" && layoutFits(), panel.title_.stringValue)
        monitor.exceptions.add("ghbdsn"); click()
        check("M9.6 G: другий клік нічого не робить", monitor.exceptions.all == ["ghbdsn"] && panel.onClick == nil)
        pump(1.0)
        check("M9.6 G: підтвердження зникає саме", !panel.isVisible)
        notice.time = 0.6; notice.added("ghbdsn"); pump(1.2)
        check("M9.6 G: без кліку сповіщення зникає, слово лишається у винятках", !panel.isVisible && monitor.exceptions.all == ["ghbdsn"])
        notice.time = ExceptionNotice.time
        let long = String(repeating: "дуже", count: 16)
        monitor.exceptions.setAll([long]); notice.added(long); pump(0.3)
        check("M9.6 G: найдовше слово переноситься й не обрізається", panel.isVisible && layoutFits(), "\(panel.frame)")
        try? Data([0xF1, 0xEB, 0x0A]).write(to: monitor.exceptions.url)
        click()
        check("M9.6 G: файл винятків не записується — про це сказано", panel.title_.stringValue.hasPrefix("Не вдалося прибрати") && layoutFits()
              && (try? Data(contentsOf: monitor.exceptions.url)) == Data([0xF1, 0xEB, 0x0A]), panel.title_.stringValue)
        notice.hide()
        try? FileManager.default.removeItem(at: monitor.exceptions.url)
        // завершення: `hide` (ним користується й вихід із програми) прибирає панель і дію; звільнений об’єкт не лишає панелі
        var short: ExceptionNotice? = ExceptionNotice(exceptions: monitor.exceptions)
        short!.screen = { area }; short!.added("ghbdsn"); pump(0.3)
        let left = short!.panel
        short!.hide(); pump(0.2)
        check("M9.6 G: hide прибирає панель і дію кліку", !left.isVisible && left.onClick == nil)
        short!.added("ghbdsn"); pump(0.3)
        let shown = left.isVisible
        weak var released = short
        short = nil; pump(0.3)
        check("M9.6 G: звільнене сповіщення не лишає панелі на екрані", shown && released == nil && !left.isVisible && left.onClick == nil)
    }

    // M9.6 E2: довідка, повідомлення про проблему, журнал
    do {
        func entry(_ title: String) -> NSMenuItem? { menu.items.first { $0.title == title } }
        func helpWindows() -> [NSWindow] { NSApp.windows.filter { $0.isVisible && $0.delegate is HelpWindowController } }
        let before = opened.count
        if let mi = entry("Повідомити про проблему…") { perform(mi) }
        pump(0.2)
        check("M9.6 E2: «Повідомити про проблему…» лише відкриває новий Issue", opened.count == before + 1 && opened.last == Help.issueURL && helpWindows().isEmpty)
        if let mi = entry("Довідка") { perform(mi) }
        pump(0.6)
        guard let w = helpWindows().first, let help = w.delegate as? HelpWindowController, let content = w.contentView else { check("M9.6 E2: вікно довідки", false); exit(1) }
        content.layoutSubtreeIfNeeded()
        check("M9.6 E2: вікно довідки: текст лише для читання, нічого не відкрито", w.isKeyWindow && w.title == "Довідка UaSwitch" && help.notes?.string == Help.text && help.notes?.isEditable == false && opened.count == before + 1)
        let views = content.subviews, inside = views.allSatisfy { content.bounds.contains($0.frame) }
        let apart = views.indices.allSatisfy { i in views.indices.allSatisfy { j in i == j || !views[i].alignmentRect(forFrame: views[i].frame).intersects(views[j].alignmentRect(forFrame: views[j].frame)) } }
        let fitted = help.buttons.values.allSatisfy { $0.intrinsicContentSize.width <= $0.frame.width + 0.5 }
        check("M9.6 E2: вікно довідки: розкладка без накладень, Esc — «Закрити»", inside && apart && fitted && help.buttons["close"]?.keyEquivalent == "\u{1b}", "\(views.map(\.frame))")
        let size = content.frame.size
        w.setContentSize(w.contentMinSize); content.layoutSubtreeIfNeeded()
        func edge(_ id: String) -> NSRect { let b = help.buttons[id]!; return b.alignmentRect(forFrame: b.frame) }
        check("M9.6 E2: між «Конфіденційність» і «Закрити» не менше 12 pt і за найменшого вікна", edge("close").minX - edge("privacy").maxX >= 12, "\(edge("close").minX - edge("privacy").maxX)")
        w.setContentSize(size)
        if let mi = entry("Довідка") { perform(mi) }
        pump(0.3)
        check("M9.6 E2: повторний виклик — те саме єдине вікно", helpWindows() == [w])
        help.buttons["guide"]?.performClick(nil); help.buttons["privacy"]?.performClick(nil); pump(0.2)
        check("M9.6 E2: кнопки ведуть на інструкцію та конфіденційність", opened.suffix(2) == [Help.guide, Help.privacy])
        let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber,
                                 context: nil, characters: "w", charactersIgnoringModifiers: "w", isARepeat: false, keyCode: 13)!
        let handled = NSApp.mainMenu?.performKeyEquivalent(with: e) ?? false; pump(0.4)
        check("M9.6 E2: ⌘W закриває довідку, налаштування лишаються", handled && helpWindows().isEmpty && settings.window?.isVisible == true)
        // фокус і закриття: застосунок ховається лише після останнього вікна
        func shown() -> String { NSApp.windows.filter { $0.isVisible && $0.canHide && $0.styleMask.contains(.titled) }.map { "«\($0.title)»" }.joined(separator: " ") + " hidden=\(NSApp.isHidden) active=\(NSApp.isActive)" }
        func front(_ target: NSWindow?) {
            for _ in 0..<30 where !(NSApp.isActive && target?.isKeyWindow == true) { NSApp.activate(ignoringOtherApps: true); target?.makeKeyAndOrderFront(nil); pump(0.1) }
            check("M9.6 E2: передумова — вікно ключове, застосунок активний", NSApp.isActive && target?.isKeyWindow == true && !NSApp.isHidden, shown())
        }
        func focusReturned() -> Bool { NSApp.isHidden && !NSApp.isActive }
        func openSettings() { if let mi = entry("Налаштування…") { perform(mi) }; pump(0.6) }
        func openHelp() -> NSWindow? { if let mi = entry("Довідка") { perform(mi) }; pump(0.5); return helpWindows().first }
        func openNews() -> NSWindow? { updateUI.releaseWindow.show(Release(version: AppVersion("9.0.0")!, notes: "перевірка", url: UpdateCheck.releasesPage)); pump(0.6); return updateUI.releaseWindow.window }

        front(window); window.performClose(nil); pump(0.6)
        check("M9.6 E2: налаштування — останнє вікно: фокус повернуто", !window.isVisible && focusReturned(), shown())
        var helpWindow = openHelp()
        front(helpWindow); helpWindow?.performClose(nil); pump(0.6)
        check("M9.6 E2: довідка — останнє вікно: фокус повернуто", helpWindows().isEmpty && focusReturned(), shown())

        openSettings(); helpWindow = openHelp(); var news = openNews()
        front(window); window.performClose(nil); pump(0.6)
        check("M9.6 E2: закриття налаштувань не ховає довідку й «Що нового»", !window.isVisible && helpWindow?.isVisible == true && news?.isVisible == true && !NSApp.isHidden, shown())
        front(helpWindow); helpWindow?.performClose(nil); pump(0.6)
        check("M9.6 E2: закриття довідки не ховає «Що нового»", news?.isVisible == true && !NSApp.isHidden, shown())
        front(news); news?.performClose(nil); pump(0.6)
        check("M9.6 E2: «Що нового» — останнє вікно: фокус повернуто", updateUI.releaseWindow.window == nil && focusReturned(), shown())

        openSettings(); news = openNews()
        front(window); window.performClose(nil); pump(0.6)
        check("M9.6 E2: закриття налаштувань не ховає «Що нового»", !window.isVisible && news?.isVisible == true && !NSApp.isHidden, shown())
        news?.performClose(nil); pump(0.6)
        // будь-яке інше вікно з заголовком (повідомлення, панель) так само лишається
        openSettings()
        let extra = NSWindow(contentRect: NSRect(x: 100, y: 100, width: 240, height: 120), styleMask: [.titled], backing: .buffered, defer: false)
        extra.isReleasedWhenClosed = false; extra.orderFront(nil)
        front(window); window.performClose(nil); pump(0.6)
        check("M9.6 E2: закриття налаштувань не ховає інші вікна UaSwitch", !window.isVisible && extra.isVisible && !NSApp.isHidden, shown())
        extra.orderOut(nil)
        openSettings()
        settings.sidebar.select(.general); pump(0.3)
        let logButton = settings.pane?.buttons["openLog"]
        logButton?.performClick(nil); pump(0.2)
        check("M9.6 E2: «Загальні → Діагностика → Відкрити журнал»", window.isVisible && logButton?.title == "Відкрити журнал" && logShown == 1 && settings.pane?.logNotice?.isHidden == true && layoutProblems().isEmpty, "\(layoutProblems())")
        logProblem = "Журналу ще немає, як і теки даних ~/Library/Application Support/UaSwitch."
        logButton?.performClick(nil); pump(0.3)
        let notice = settings.pane?.logNotice
        check("M9.6 E2: журнал не відкрився — повідомлення під кнопкою, розкладка ціла", notice?.isHidden == false && notice?.stringValue == logProblem && layoutProblems().isEmpty, "\(layoutProblems())")
        logProblem = nil; logButton?.performClick(nil); pump(0.2)
        check("M9.6 E2: після успіху повідомлення зникає", notice?.isHidden == true)
    }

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
    check("зайнята іншою дією: попередня лишається, є пояснення", monitor.toolKeys.translit == 75 && message("HotkeyTranslit").contains("уже призначено") && errorStyle(settings.pane!.view), message("HotkeyTranslit"))
    // спожита клавіша не йде далі: «і» (клавіша S на українській) інакше набрала б у бічній панелі «Імпорт і експорт»
    window.makeFirstResponder(settings.sidebar.outline)
    button("HotkeyTranslit").performClick(nil)
    NSApp.postEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                     context: nil, characters: "і", charactersIgnoringModifiers: "і", isARepeat: false, keyCode: 1)!, atStart: false); pump(0.4)
    check("записана клавіша не потрапляє в бічну панель", settings.pane?.section == .hotkeys && settings.pane?.recording == nil, "\(String(describing: settings.pane?.section))")
    settings.sidebar.select(.hotkeys); pump(0.2)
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

    // M8.1: «Вигляд і звуки» та справжній значок у меню-барі (ті самі StatusIcon, що в main.swift)
    let status = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    func redraw() { StatusIcon.show(on: status.button!, style: monitor.iconStyle, base: "UA", paused: monitor.paused, excluded: false, autoPaused: false) }
    controller.addObserver { redraw() }
    redraw()
    settings.sidebar.select(.appearance); pump(0.3)
    let look = settings.pane!
    let mono = look.buttons["style-text"]!, colored = look.buttons["style-flags"]!
    check("«Вигляд і звуки»: два стилі, стандартний — однотонний", mono.title == "Однотонний UA / EN" && colored.title == "Кольорові прапори" && mono.state == .on && colored.state == .off)
    func everything(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(everything) } // сторінка сама є прокруткою
    check("попередній перегляд: текст UA / EN і два прапори без розтягування", { let v = everything(look.view).compactMap { $0 as? NSImageView }.filter { $0.image != nil }
        return v.count == 2 && v.allSatisfy { $0.frame.size == StatusIcon.flagSize } && ["UA", "EN"].allSatisfy { t in everything(look.view).contains { ($0 as? NSTextField)?.stringValue == t } } }(), "\(everything(look.view).compactMap { $0 as? NSImageView }.map { $0.frame.size })")
    colored.performClick(nil); pump()
    check("клік: прапори одразу в меню-барі й збережені", monitor.iconStyle == "flags" && ud.string(forKey: "IconStyle") == "flags" && colored.state == .on && mono.state == .off && status.button?.image != nil && status.button?.title == "")
    colored.performClick(nil); pump()
    check("повторний клік нічого не змінює", colored.state == .on && mono.state == .off && monitor.iconStyle == "flags")
    controller.set(\.paused, true); pump()
    check("пауза в стилі прапорів — «⏸»", status.button?.image == nil && status.button?.title == "⏸")
    controller.set(\.paused, false); pump()
    let relaunched = Monitor(detector: detector, layouts: layouts, dataDir: dataDir); SettingsStore(defaults: ud).load(into: relaunched)
    check("після перезапуску стиль той самий", relaunched.iconStyle == "flags")
    check("«Вигляд і звуки»: тексти не обрізані", layoutProblems().isEmpty, "\(layoutProblems())")
    mono.performClick(nil); pump()
    check("назад до однотонного: текст «UA»", monitor.iconStyle == "text" && status.button?.image == nil && status.button?.title == "UA")
    monitor.iconStyle = "mono"; look.sync(); mono.performClick(nil); pump()
    check("«mono» з Windows позначений як однотонний і не замінюється", mono.state == .on && monitor.iconStyle == "mono")
    controller.setIconStyle("text")
    let statusWindow = status.button?.window
    NSStatusBar.system.removeStatusItem(status); pump(0.5)
    check("M8.1: значок прибрано з меню-бару", statusWindow?.isVisible != true)

    // M8.3: мітка біля курсора — керування на тій самій сторінці
    let modes = look.popups[IndicatorMode.key]!
    check("мітка: чотири режими, стандартний — під час перемикання", modes.itemTitles == ["Вимкнено", "Під час перемикання", "У текстових полях", "Завжди"] && modes.indexOfSelectedItem == 1, "\(modes.itemTitles) \(modes.indexOfSelectedItem)")
    modes.selectItem(at: 3); modes.fire(); pump()
    check("мітка: вибір одразу діє й зберігається", monitor.indicatorMode == "always" && ud.string(forKey: "IndicatorMode") == "always")
    look.switches["IndicatorBig"]!.performClick(nil); look.switches["IndicatorHideFullScreen"]!.performClick(nil); pump()
    check("мітка: перемикачі розміру й повного екрана", monitor.indicatorBig && !monitor.indicatorHideFullScreen && ud.object(forKey: "IndicatorBig") as? Bool == true)
    look.switches["IndicatorBig"]!.performClick(nil); look.switches["IndicatorHideFullScreen"]!.performClick(nil)
    controller.setIndicatorMode("switch"); look.sync()
    check("мітка: сторінка стежить за зміною ззовні", modes.indexOfSelectedItem == 1)

    // власні поля захищені
    check("власне вікно активне — Monitor вважає це виключенням", monitor.ownUIActive() && monitor.isExcludedNow() && !monitor.isExcludedAppNow())
    if let en = monitor.layouts.en {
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

    // геометрія вікна
    func geometry() -> String { "\(window.frame) бічна=\(settings.sidebar.view.frame.width)" }
    func walk() -> [String] {
        var changed: [String] = []
        let start = geometry()
        for section in SettingsSection.allCases + [.general] {
            settings.sidebar.select(section); pump(0.25); window.layoutIfNeeded()
            if geometry() != start { changed.append("\(section): \(geometry())") }
        }
        return changed
    }
    window.setFrame(NSRect(origin: window.frame.origin, size: SettingsWindowController.size), display: true); pump()
    var changed = walk()
    check("\(SettingsSection.allCases.count) розділів: вікно й бічна панель незмінні (780×584)", changed.isEmpty && window.frame.size == SettingsWindowController.size && settings.sidebar.view.frame.width == 220 && window.contentMinSize == SettingsWindowController.size, "\(changed) \(geometry())")
    settings.sidebar.select(.correction); pump(0.2)
    check("довга сторінка прокручується, а не збільшує вікно", settings.pane!.scroll.documentView!.frame.height > settings.pane!.scroll.contentView.bounds.height && window.frame.size == SettingsWindowController.size)
    let visible = window.screen!.visibleFrame
    let manual = NSRect(x: visible.minX + 40, y: visible.minY + 30, width: 940, height: min(680, visible.height - 40))
    window.setFrame(manual, display: true); pump()
    changed = walk()
    check("після ручної зміни розміру всі розділи тримають нову геометрію", changed.isEmpty && window.frame == manual && settings.sidebar.view.frame.width == 220, "\(changed) \(geometry())")
    var bad: [String] = []
    for section in SettingsSection.allCases { settings.sidebar.select(section); pump(0.2); bad += layoutProblems() }
    check("у збільшеному вікні нічого не обрізано", bad.isEmpty, "\(bad)")
    check("геометрія зберігається в ізольованому домені", ud.string(forKey: "SettingsWindowFrame") == NSStringFromRect(manual), ud.string(forKey: "SettingsWindowFrame") ?? "nil")
    window.performClose(nil); pump(0.6)
    settings.show(); pump(0.8)
    check("після закриття й відкриття — той самий розмір і місце", window.frame == manual, geometry())
    window.performClose(nil); pump(0.6)
    let restarted = SettingsWindowController(controller: controller, env: env) // як після перезапуску: нове вікно з тим самим сховищем
    restarted.show(); pump(0.8)
    check("нове вікно відновлює збережену геометрію", restarted.window?.frame == manual, "\(restarted.window?.frame ?? .zero)")
    restarted.window?.performClose(nil); pump(0.6)
    ud.set(NSStringFromRect(NSRect(x: 9000, y: 9000, width: 2500, height: 1900)), forKey: "SettingsWindowFrame")
    let lost = SettingsWindowController(controller: controller, env: env)
    lost.show(); pump(0.8)
    let restored = lost.window?.frame ?? .zero
    check("збережене поза екраном повертається в доступну область", visible.contains(restored), "\(restored) у \(visible)")
    screens = [NSRect(x: visible.minX, y: visible.minY, width: 800, height: 600)]
    NotificationCenter.default.post(name: NSApplication.didChangeScreenParametersNotification, object: nil); pump(0.5)
    check("зміна монітора: відкрите вікно вміщується в нову область", screens![0].contains(lost.window?.frame ?? .zero), "\(lost.window?.frame ?? .zero)")
    screens = nil
    lost.window?.performClose(nil); pump(0.6)
    // інші вікна (щойно створені й закриті) не забирають у головного оновлення статистики
    if let item { perform(item) }
    pump(0.5); settings.sidebar.select(.stats); pump(0.3)
    let counted = controller.stats.total
    controller.stats.record(); pump(0.4)
    check("після інших вікон сторінка статистики головного вікна оновлюється", (settings.pane as? StatsPaneViewController)?.total.stringValue == "\(counted + 1)", "\((settings.pane as? StatsPaneViewController)?.total.stringValue ?? "—") \(counted)")
    let a = NSRect(x: 0, y: 0, width: 1440, height: 875), b = NSRect(x: 1440, y: 0, width: 1920, height: 1055), fit = SettingsWindowController.fit
    check("межі: вікно на другому моніторі лишається на ньому", fit(NSRect(x: 1600, y: 100, width: 900, height: 600), [a, b]) == NSRect(x: 1600, y: 100, width: 900, height: 600))
    check("межі: монітор від'єднано — по центру головного", fit(NSRect(x: 4000, y: 100, width: 900, height: 600), [a]) == NSRect(x: 270, y: 137.5, width: 900, height: 600))
    check("межі: частково за краєм — посувається всередину", fit(NSRect(x: 1200, y: -200, width: 780, height: 560), [a]) == NSRect(x: 660, y: 0, width: 780, height: 584))
    check("межі: екран менший за мінімум — 780×584, заголовок видно", fit(NSRect(x: 0, y: 0, width: 900, height: 700), [NSRect(x: 0, y: 0, width: 700, height: 500)]) == NSRect(x: 0, y: -84, width: 780, height: 584))
    ud.set(NSStringFromRect(NSRect(origin: visible.origin, size: SettingsWindowController.size).offsetBy(dx: 200, dy: 100)), forKey: "SettingsWindowFrame")
    window.setFrame(NSRect(origin: NSPoint(x: visible.minX + 200, y: visible.minY + 100), size: SettingsWindowController.size), display: true)
    if let item { perform(item) }
    pump(0.8)

    // `UASWITCH_UITEST_ONLY=permissions` — лише перевірки дозволів (M9.6 A)
    let onlyPermissions = ProcessInfo.processInfo.environment["UASWITCH_UITEST_ONLY"] == "permissions"
    if !onlyPermissions { recoveryChecks(dataDir: dataDir, shots: shots, check: check, pump: { pump($0) }) }
    // M9.6 A: вікна дозволів, попередження в меню, значок і «Загальні» без дозволів — в обох темах
    permissionUIChecks(controller: controller, settings: settings, shots: shots, deny: { granted = !$0; settings.pane?.sync() },
                       problems: { layoutProblems() }, check: check, pump: { pump($0) })
    if onlyPermissions {
        TestDefaults.remove(suite); try? FileManager.default.removeItem(at: dataDir)
        print("UI-тест (лише дозволи): \(total - fail)/\(total) пройдено"); exit(fail == 0 ? 0 : 1)
    }

    // знімки лише цього вікна (потрібен дозвіл «Запис екрана» для програми, що запустила тест)
    if let shots {
        let dir = URL(fileURLWithPath: shots, isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for (theme, name) in [(NSAppearance.Name.aqua, "light"), (.darkAqua, "dark")] {
            NSApp.appearance = NSAppearance(named: theme)
            for (section, file, bottom, data) in [(SettingsSection.general, "general", false, true), (.general, "general-bottom", true, true), (.correction, "correction", false, true), (.correction, "correction-bottom", true, true), (.hotkeys, "hotkeys", false, true), (.exclusions, "exclusions", false, true), (.appLayouts, "layouts", false, true), (.exclusions, "exclusions-empty", false, false), (.appLayouts, "layouts-empty", false, false)] {
                // тестові дані в ізольованому домені
                for id in monitor.excluded.list { controller.setExcluded(id, false) }
                for key in monitor.appLanguages.map.keys { controller.setAppLanguage(key, nil) }
                if data {
                    for id in ["com.apple.Terminal", "com.apple.calculator", "com.apple.Safari", "com.example.not-installed"] { controller.setExcluded(id, true) }
                    for (id, mode) in [("com.apple.TextEdit", AppLanguages.Mode.ua), ("com.apple.Safari", .en), ("com.apple.Terminal", .en), ("com.apple.Notes", .ua)] { controller.setAppLanguage(id, mode) }
                }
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
            settings.sidebar.select(.hotkeys); pump(0.3)
            NSApp.activate(ignoringOtherApps: true); window.makeKeyAndOrderFront(nil); pump(0.6) // інакше втрата фокуса припинила б запис
            settings.pane!.buttons["HotkeyTranslit"]!.performClick(nil); pump(0.2)
            NSApp.postEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                             context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: 1)!, atStart: false); pump(0.5) // S — зайнята
            window.makeFirstResponder(settings.sidebar.outline); pump(1.0)
            let hotkeyShot = dir.appendingPathComponent("error-hotkey-\(name).png").path
            let shoot = Process(); shoot.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture"); shoot.arguments = ["-x", "-o", "-l\(window.windowNumber)", hotkeyShot]
            try? shoot.run(); while shoot.isRunning { pump(0.05) }
            check("знімок error-hotkey-\(name)", errorStyle(settings.pane!.view) && FileManager.default.fileExists(atPath: hotkeyShot))
            // M8.1: сторінка й справжній меню-бар (знімок ділянки екрана — тло й колір тексту системні)
            for style in [StatusIcon.text, StatusIcon.flags] {
                controller.setIconStyle(style)
                settings.sidebar.select(.appearance); NSApp.activate(ignoringOtherApps: true); window.makeKeyAndOrderFront(nil); window.makeFirstResponder(settings.sidebar.outline); pump(1.0)
                let path = dir.appendingPathComponent("appearance-\(style)-\(name).png").path
                let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture"); p.arguments = ["-x", "-o", "-l\(window.windowNumber)", path]
                try? p.run(); while p.isRunning { pump(0.05) }
                check("знімок appearance-\(style)-\(name)", p.terminationStatus == 0 && FileManager.default.fileExists(atPath: path), path)
            }
            // M8.3: низ сторінки та сама мітка (та сама панель, що біля курсора; дані підставні)
            if let scroll = settings.pane?.scroll, let document = scroll.documentView {
                scroll.contentView.scroll(to: NSPoint(x: 0, y: max(0, document.frame.height - scroll.contentView.bounds.height))); scroll.reflectScrolledClipView(scroll.contentView); pump(1.2)
                let path = dir.appendingPathComponent("appearance-bottom-\(name).png").path
                let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture"); p.arguments = ["-x", "-o", "-l\(window.windowNumber)", path]
                try? p.run(); while p.isRunning { pump(0.05) }
                check("знімок appearance-bottom-\(name)", p.terminationStatus == 0 && FileManager.default.fileExists(atPath: path), path)
            }
            // M9.6 C: вікно «Що нового» та справжнє повідомлення про невдалу перевірку
            func capture(_ number: Int, _ file: String) -> Bool {
                let path = dir.appendingPathComponent("\(file)-\(name).png").path
                let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture"); p.arguments = ["-x", "-o", "-l\(number)", path]
                try? p.run(); p.waitUntilExit()
                return p.terminationStatus == 0 && FileManager.default.fileExists(atPath: path)
            }
            let noticeShot = ExceptionNotice(exceptions: monitor.exceptions)
            noticeShot.added("ghbdsn"); pump(0.8)
            check("знімок exception-notice-\(name)", capture(noticeShot.panel.windowNumber, "exception-notice"))
            noticeShot.hide()
            updates.check(manual: true)
            net.reply(fakeRelease("v9.0.0", body: "## Що нового\n- Перевірка оновлень у меню-барі\n- **Автозапуск** разом із macOS\n- Файловий журнал", assets: [fakeAsset("UaSwitch-9.0.0.dmg", tag: "v9.0.0")])); pump(1.0)
            check("знімок whatsnew-\(name)", updateUI.releaseWindow.window.map { capture($0.windowNumber, "whatsnew") } == true)
            updateUI.releaseWindow.window?.close(); updates.skip(updates.available!); controller.skippedVersion = ""
            var alertShot = false
            Startup.onAlertShown = { w in
                RunLoop.main.add(Timer(timeInterval: 0.8, repeats: false) { _ in alertShot = capture(w.windowNumber, "update-failed"); NSApp.abortModal() }, forMode: .modalPanel)
            }
            let failed = UpdateText.message(.failed(.offline), current: updates.current)
            _ = Startup.alert(failed.title, failed.text, failed.buttons)
            Startup.onAlertShown = { _ in }
            check("знімок update-failed-\(name)", alertShot)
            // M9.6 E2: вікно довідки
            t.showHelp(); pump(1.0)
            let helpWindow = NSApp.windows.first { $0.isVisible && $0.delegate is HelpWindowController }
            check("знімок help-\(name)", helpWindow.map { capture($0.windowNumber, "help") } == true)
            helpWindow?.close(); pump(0.3)
            settings.sidebar.select(.stats); NSApp.activate(ignoringOtherApps: true); window.makeKeyAndOrderFront(nil); window.makeFirstResponder(settings.sidebar.outline); pump(1.2)
            let statsShot = dir.appendingPathComponent("stats-\(name).png").path
            let statsProcess = Process(); statsProcess.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture"); statsProcess.arguments = ["-x", "-o", "-l\(window.windowNumber)", statsShot]
            try? statsProcess.run(); while statsProcess.isRunning { pump(0.05) }
            check("знімок stats-\(name)", statsProcess.terminationStatus == 0 && FileManager.default.fileExists(atPath: statsShot), statsShot)
            settings.sidebar.select(.about); NSApp.activate(ignoringOtherApps: true); window.makeKeyAndOrderFront(nil); pump(1.2)
            let aboutShot = dir.appendingPathComponent("about-\(name).png").path
            let aboutProcess = Process(); aboutProcess.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture"); aboutProcess.arguments = ["-x", "-o", "-l\(window.windowNumber)", aboutShot]
            try? aboutProcess.run(); while aboutProcess.isRunning { pump(0.05) }
            check("знімок about-\(name)", aboutProcess.terminationStatus == 0 && FileManager.default.fileExists(atPath: aboutShot), aboutShot)
            let big = monitor.indicatorBig
            controller.setIndicatorMode("always")
            for (file, base, caps, large) in [("ua", "UA", false, false), ("en-caps", "EN", true, false), ("ua-big", "UA", true, true)] {
                monitor.indicatorBig = large
                let mark = Indicator(monitor: monitor)
                mark.base = { base }; mark.capsOn = { caps }; mark.secureInput = { false }; mark.front = { (getpid(), "com.example.app") }
                mark.queue = nil; mark.read = { _, _ in Indicator.Probe() }; mark.mouse = { NSPoint(x: window.frame.midX, y: window.frame.midY) }
                if file == "ua" { loseFocus() }
                focus()
                mark.apply(); pump(0.8)
                let path = dir.appendingPathComponent("mark-\(file)-\(name).png").path
                let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture"); p.arguments = ["-x", "-l\(mark.panel.windowNumber)", path]
                try? p.run(); while p.isRunning { pump(0.05) }
                check("знімок мітки \(file)-\(name): панель не стала ключовою", p.terminationStatus == 0 && FileManager.default.fileExists(atPath: path) && mark.visible && !mark.panel.isKeyWindow && window.isKeyWindow, "\(mark.panel.frame)")
                monitor.indicatorMode = "off"; mark.apply(); monitor.indicatorMode = "always"
            }
            monitor.indicatorBig = big; controller.setIndicatorMode("switch")
            if name == "light" {
                let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
                let states: [(String, String, Bool, Bool, Bool)] = [("ua", "UA", false, false, false), ("en", "EN", false, false, false), ("excluded", "UA", false, true, false), ("fullscreen", "EN", false, false, true), ("paused", "UA", true, false, false)]
                for style in [StatusIcon.text, StatusIcon.flags] {
                    for (state, base, paused, excluded, auto) in states {
                        StatusIcon.show(on: item.button!, style: style, base: base, paused: paused, excluded: excluded, autoPaused: auto); pump(0.8)
                        let f = item.button!.window!.frame, top = NSScreen.screens[0].frame.height - f.maxY
                        let path = dir.appendingPathComponent("menubar-\(style)-\(state).png").path
                        let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture"); p.arguments = ["-x", "-R\(Int(f.minX)),\(Int(top)),\(Int(f.width)),\(Int(f.height))", path]
                        try? p.run(); while p.isRunning { pump(0.05) }
                        check("знімок меню-бару \(style) \(state)", p.terminationStatus == 0 && FileManager.default.fileExists(atPath: path), "\(f)")
                    }
                }
                NSStatusBar.system.removeStatusItem(item)
            }
            controller.setIconStyle("text")
            // M7.5: списки слів, автозаміна та її редактор
            monitor.exceptions.setAll(["ghbdsn", "гта", "тестслово", "фрілансер"])
            monitor.force.setAll(["gta", "iphone", "macos"])
            monitor.replacements.setAll([(".дата", "{дата}"), (".час", "{час}"), (".зп", "З повагою,\nОлена Приклад\n{дата}"), ("адр", "м. Київ, вул. Прикладна, 1"), ("дд", "Добрий день!")])
            func capture(_ target: NSWindow, _ file: String) {
                pump(1.2)
                let path = dir.appendingPathComponent("\(file)-\(name).png").path
                let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture"); p.arguments = ["-x", "-o", "-l\(target.windowNumber)", path]
                try? p.run(); while p.isRunning { pump(0.05) }
                check("знімок \(file)-\(name)", p.terminationStatus == 0 && FileManager.default.fileExists(atPath: path), path)
            }
            for (section, file) in [(SettingsSection.exceptions, "exceptions-words"), (.force, "force"), (.autoReplace, "autoreplace")] {
                let p = words(section)
                NSApp.activate(ignoringOtherApps: true); window.makeKeyAndOrderFront(nil); window.makeFirstResponder(settings.sidebar.outline); pump(0.3)
                capture(window, file)
                if section == .autoReplace {
                    pick(p, [".зп"]); p.editSelected(); pump(0.8)
                    if let sheet = window.attachedSheet { capture(sheet, "autoreplace-editor"); capture(window, "autoreplace-editor-window") }
                    p.editor?.cancelButton.performClick(nil); pump(0.5)
                    // повідомлення про помилки (systemRed): у редакторі та під списком
                    open(p); fill(p, "а б", "текст")
                    capture(window, "error-editor")
                    p.editor?.cancelButton.performClick(nil); pump(0.5)
                    try? Data([0xF1, 0xEB, 0x0A]).write(to: monitor.replacements.url); pump(1.4)
                    capture(window, "error-list")
                    try? FileManager.default.removeItem(at: monitor.replacements.url); pump(1.4)
                }
            }
            settings.sidebar.select(.exclusions); pump(0.3)
            (settings.pane as! ListPaneViewController).message.stringValue = "Без ідентифікатора, не додано: NoID"
            NSApp.activate(ignoringOtherApps: true); window.makeKeyAndOrderFront(nil); window.makeFirstResponder(settings.sidebar.outline)
            capture(window, "error-apps")
            // аудит M7: пункти однойменних розкладок і статус імпорту з недоступною клавішею
            let twins = ["com.apple.keylayout.Russian", "com.apple.keylayout.RussianWin"].compactMap(Layouts.installed)
            if twins.count == 2, let en = monitor.layouts.en, let ua = monitor.layouts.ua {
                injectedSources = [en, ua] + twins
                settings.sidebar.select(.general); pump(0.2); settings.sidebar.select(.wordCheck); pump(0.3)
                (settings.pane as? WordCheckPaneViewController)?.layoutPopup.selectItem(at: 3)
                NSApp.activate(ignoringOtherApps: true); window.makeKeyAndOrderFront(nil)
                capture(window, "wordcheck-twins")
                injectedSources = nil
            }
            settings.sidebar.select(.general); pump(0.2); settings.sidebar.select(.data); pump(0.3)
            busy = monitor.toolKeys.translit; importSource = exportTarget
            if let pane = settings.pane as? DataPaneViewController {
                pane.buttons["import"]?.performClick(nil); pump(0.2); pane.buttons["apply"]?.performClick(nil); pump(0.2)
            }
            NSApp.activate(ignoringOtherApps: true); window.makeKeyAndOrderFront(nil)
            capture(window, "data-imported-busy")
            busy = nil; controller.resumeHotkeys()
            monitor.exceptions.setAll(["ghbd"]); monitor.force.setAll(["gta"]); monitor.replacements.setAll([])
            settings.sidebar.select(.wordCheck); pump(0.2)
            let w = settings.pane as! WordCheckPaneViewController
            for (text, layout, file) in [("ghjcnj", 0, "check-fixed"), ("ghbdsn", 0, "check-exception"), ("пеф", 1, "check-force"), ("гудзик", 1, "check-spelling"), ("rjvg.nth", 0, "check-long")] {
                w.field.stringValue = text; w.layoutPopup.selectItem(at: layout); w.checkButton.performClick(nil)
                NSApp.activate(ignoringOtherApps: true); window.makeKeyAndOrderFront(nil); window.makeFirstResponder(settings.sidebar.outline)
                capture(window, file)
            }
            monitor.exceptions.setAll([]); monitor.force.setAll([])

            // M7.7
            monitor.exceptions.setAll(["ghbd"]); monitor.replacements.setAll([("спс", "дякую")])
            settings.sidebar.select(.general); settings.sidebar.select(.data); pump(0.2)
            let page = settings.pane as! DataPaneViewController
            func front() { NSApp.activate(ignoringOtherApps: true); window.makeKeyAndOrderFront(nil); window.makeFirstResponder(settings.sidebar.outline) }
            front(); capture(window, "data")
            let sample = dataDir.appendingPathComponent("sample.uaswitch")
            monitor.force.setAll(["пеф", "фз"])
            try? "@@@ settings.ini\nFixG=false\nEarlySwitch=false\nTheme=dark\n@@@ exceptions.txt\nшт\nкомп'ютер\n@@@ autoreplace.txt\nспс\tдуже дякую\nбдл\tбудь ласка\n@@@ force.txt\n".write(to: sample, atomically: true, encoding: .utf8)
            importSource = sample; page.buttons["import"]?.performClick(nil)
            front(); capture(window, "data-preview")
            page.buttons["cancel"]?.performClick(nil)
            importSource = dataDir.appendingPathComponent("nope.uaswitch"); page.buttons["import"]?.performClick(nil)
            front(); capture(window, "data-error")
            monitor.exceptions.setAll([]); monitor.replacements.setAll([]); monitor.force.setAll([])
        }
        NSApp.appearance = nil
    }

    window.performClose(nil); pump(0.5)
    check("загальний буфер обміну не змінювався", NSPasteboard.general.changeCount == clipboard)
    SystemDefaultsKeys.restore()
    check("справжні налаштування не чіпались", NSDictionary(dictionary: UserDefaults.standard.persistentDomain(forName: SettingsStore.suiteName) ?? [:]) == real)
    TestDefaults.remove(suite)
    try? FileManager.default.removeItem(at: dataDir)
    print("UI-тест: \(total - fail)/\(total) пройдено")
    exit(fail == 0 ? 0 : 1)
}

/// Аргументи `--uitest-recovery <тека> <домен> [знімок] [light|dark]`. Лише тимчасова тека й тестовий домен: інакше процес
/// завершується, щоб помилка в аргументах не привела до справжніх даних.
struct RecoveryTest {
    let dir: URL, suite: String, shot: String?, dark: Bool
    init?(_ args: [String]) {
        guard let i = args.firstIndex(of: "--uitest-recovery") else { return nil }
        let a = Array(args.dropFirst(i + 1))
        let temp = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().path + "/"
        guard a.count >= 2, URL(fileURLWithPath: a[0]).resolvingSymlinksInPath().path.hasPrefix(temp), TestDefaults.isTestSuite(a[1]) else {
            print("--uitest-recovery: потрібні тимчасова тека й тестовий домен"); exit(2)
        }
        dir = URL(fileURLWithPath: a[0], isDirectory: true); suite = a[1]
        shot = a.count > 2 && !a[2].isEmpty ? a[2] : nil
        dark = a.count > 3 && a[3] == "dark"
    }
}

/// Показує справжнє повідомлення запуску, друкує його тексти, знімає вікно й натискає кнопку.
func runRecoveryUITest(_ test: RecoveryTest, _ recovery: Transfer.Recovery?) {
    DispatchQueue.main.async {
        guard let recovery else { print("ALERT none"); exit(0) }
        NSApp.appearance = NSAppearance(named: test.dark ? .darkAqua : .aqua)
        let timer = Timer(timeInterval: 1.5, repeats: false) { _ in
            guard let window = NSApp.modalWindow, let content = window.contentView else { print("ALERT no-window"); exit(1) }
            func all(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(all) }
            let texts = all(content).compactMap { ($0 as? NSTextField)?.stringValue }.filter { !$0.isEmpty }
            let buttons = all(content).compactMap { $0 as? NSButton }.filter { !$0.isHidden && !$0.title.isEmpty }
            print("ALERT \(texts.joined(separator: " | ")) || \(buttons.map { $0.title }.joined(separator: ","))")
            if let shot = test.shot {
                let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture"); p.arguments = ["-x", "-o", "-l\(window.windowNumber)", shot]
                try? p.run(); p.waitUntilExit()
            }
            guard let ok = buttons.first else { print("ALERT no-button"); exit(1) }
            print("ACTIVE-IN-ALERT \(NSApp.isActive)")
            ok.performClick(nil)
        }
        RunLoop.main.add(timer, forMode: .common)
        showRecovery(recovery, dir: test.dir)
        _ = after(0.7) { print("ACTIVE-AFTER \(NSApp.isActive)"); print("CLOSED"); exit(0) }
    }
}

/// M7.8: імпорт перервано (`SIGKILL`) чи журнал пошкоджено → окремий запуск UaSwitch тим самим порядком, що й звичайний.
private func recoveryChecks(dataDir: URL, shots: String?, check: (String, Bool, String) -> Void, pump: (Double) -> Void) {
    let pid = ProcessInfo.processInfo.processIdentifier
    func run(_ args: [String], _ environment: [String: String] = [:]) -> (output: String, process: Process) {
        let p = Process(), pipe = Pipe()
        p.executableURL = Bundle.main.executableURL; p.arguments = args
        p.environment = ProcessInfo.processInfo.environment.merging(environment) { _, new in new }
        p.standardOutput = pipe; p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return ("не запустився: \(error)", p) }
        let watchdog = DispatchWorkItem { p.terminate() }
        DispatchQueue.global().asyncAfter(deadline: .now() + 40, execute: watchdog)
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit(); watchdog.cancel()
        return (String(decoding: data, as: UTF8.self), p)
    }
    if let shots { try? FileManager.default.createDirectory(atPath: shots, withIntermediateDirectories: true) }
    let themes = shots == nil ? ["light"] : ["light", "dark"]
    for (kind, theme) in ["restored", "broken"].flatMap({ k in themes.map { (k, $0) } }) {
        let suite = TestDefaults.suite("selftest-m78-\(pid)-\(kind)-\(theme)"), dir = dataDir.appendingPathComponent("recovery-\(kind)-\(theme)", isDirectory: true)
        let ud = UserDefaults(suiteName: suite)!; ud.removePersistentDomain(forName: suite)
        defer {
            TestDefaults.remove(suite)
        }
        let store = SettingsStore(defaults: ud), m = Monitor(detector: detector, layouts: layouts, dataDir: dir)
        let c = SettingsController(monitor: m, store: store, applyHotkeys: { _ in [] }, unregisterHotkeys: {})
        m.exceptions.setAll(["ghbd"]); m.force.setAll(["gta"]); m.replacements.setAll([("спс", "дякую")]); c.set(\.fixCaps, false); store.flush()
        func bytes() -> [Data?] { Transfer.listURLs(m).map { try? Data(contentsOf: $0) } }
        let before = (bytes(), store.snapshot() as NSDictionary)
        let journal = dir.appendingPathComponent(Transfer.journalName)
        if kind == "restored" {
            let file = dataDir.appendingPathComponent("recovery-\(theme).uaswitch")
            try? "@@@ settings.ini\nFixG=false\n@@@ exceptions.txt\nнове\n@@@ autoreplace.txt\nбдл\tбудь ласка\n@@@ force.txt\nінше\n".write(to: file, atomically: true, encoding: .utf8)
            let child = run(["--selftest"], ["UASWITCH_CRASH_IMPORT": ["2", suite, dir.path, file.path].joined(separator: "\n")])
            check("\(kind) \(theme): імпорт справді перервано посередині", child.process.terminationReason == .uncaughtSignal && bytes() != before.0 && FileManager.default.fileExists(atPath: journal.path), "")
        } else {
            try? Data("не plist".utf8).write(to: journal)
        }
        let shot = shots.map { URL(fileURLWithPath: $0).appendingPathComponent("recovery-\(kind)-\(theme).png").path } ?? ""
        let out = run(["--uitest-recovery", dir.path, suite, shot, theme]).output
        let alert = out.split(separator: "\n").first { $0.hasPrefix("ALERT") }.map(String.init) ?? out
        let copies = (try? FileManager.default.contentsOfDirectory(atPath: dir.appendingPathComponent("backups").path)) ?? []
        let title = kind == "restored" ? "Імпорт було перервано" : "Не вдалося відновити дані після перерваного імпорту"
        check("\(kind) \(theme): запуск показує повідомлення з назвою, текою копій і кнопкою, яка його закриває",
              alert.contains(title) && alert.contains(Transfer.backupsFolder(dir)) && out.contains("CLOSED"), alert)
        check("\(kind) \(theme): списки й налаштування такі, як перед імпортом; журналу в теці даних немає",
              bytes() == before.0 && (store.snapshot() as NSDictionary) == before.1 && !FileManager.default.fileExists(atPath: journal.path),
              "lists=\(bytes() == before.0) settings=\((store.snapshot() as NSDictionary) == before.1)")
        if kind == "restored" { check("\(kind) \(theme): названа копія існує, перерваний стан відкладено", copies.contains { alert.contains($0) && $0.hasPrefix("backup-") } && copies.contains { $0.hasPrefix("interrupted-") }, "\(copies)") }
        else { check("\(kind) \(theme): пошкоджений журнал збережено в backups", copies.contains { $0.hasPrefix("broken-") }, "\(copies)") }
        check("\(kind) \(theme): після повідомлення UaSwitch не лишається активним (інакше виправлення мовчали б)", out.contains("ACTIVE-AFTER false"), out.split(separator: "\n").filter { $0.hasPrefix("ACTIVE") }.joined(separator: " "))
        check("\(kind) \(theme): наступний запуск уже без повідомлення", run(["--uitest-recovery", dir.path, suite, "", theme]).output.contains("ALERT none"), "")
        if !shot.isEmpty { check("\(kind) \(theme): знімок повідомлення", FileManager.default.fileExists(atPath: shot), shot) }
        pump(0.1)
    }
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
    let probed = (0..<20).map { _ in PostProbe.shared.delivers() }
    check("перевірка доставки: позначена подія повертається", probed.allSatisfy { $0 }, "\(probed.filter { $0 }.count)/20")
    PostProbe.shared.disableTapForTest()
    check("перевірка доставки: вимкнений слухач вмикається знову", PostProbe.shared.delivers(recheck: true))
    let suite = TestDefaults.suite("uitest-\(ProcessInfo.processInfo.processIdentifier)")
    let ud = UserDefaults(suiteName: suite)!
    SystemDefaultsKeys.save()
    let real = NSDictionary(dictionary: UserDefaults.standard.persistentDomain(forName: SettingsStore.suiteName) ?? [:])
    let source = layouts.current()?.id, clipboard = NSPasteboard.general.changeCount

    let controller = SettingsController(monitor: monitor, store: SettingsStore(defaults: ud))
    var granted = true
    var env = SettingsEnvironment()
    env.inputMonitoring = { granted }; env.accessibility = { granted } // відкриття — справжнє
    env.autostart = Autostart(app: { URL(fileURLWithPath: "/Applications/UaSwitch.app") }, service: FakeLoginItem(),
                              agent: LaunchAgent(folder: dataDir.appendingPathComponent("LaunchAgents", isDirectory: true)))
    env.runningApps = { ["com.apple.TextEdit"] } // одна відома програма, щоб вибір у меню був передбачуваним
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

    // `UASWITCH_UITEST_ONLY=transfer` — лише справжні панелі імпорту й експорту (M7.7)
    let onlyTransfer = ProcessInfo.processInfo.environment["UASWITCH_UITEST_ONLY"] == "transfer"
    func finish() -> Never {
        window.performClose(nil); pump()
        center.unregisterAll()
        check("реєстрації знято", registered() == [nil, nil, nil, nil])
        SystemDefaultsKeys.restore()
        check("справжні налаштування, розкладка й буфер не змінились", NSDictionary(dictionary: UserDefaults.standard.persistentDomain(forName: SettingsStore.suiteName) ?? [:]) == real && layouts.current()?.id == source && NSPasteboard.general.changeCount == clipboard)
        TestDefaults.remove(suite)
        try? FileManager.default.removeItem(at: dataDir)
        print("Системний UI-тест: \(total - fail)/\(total) пройдено")
        exit(fail == 0 ? 0 : 1)
    }
    func transferPanels() {
        func post(_ code: CGKeyCode, _ flags: CGEventFlags = [], text: String? = nil) {
            guard NSApp.isActive else { check("вікно активне перед натисканням у панелі", false); exit(1) }
            for down in [true, false] {
                let e = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: down)!
                e.flags = flags
                if let text { let u = Array(text.utf16); e.keyboardSetUnicodeString(stringLength: u.count, unicodeString: u) }
                e.post(tap: .cghidEventTap)
            }
        }
        /// ⌘⇧G → шлях → Return.
        func go(_ path: String) { post(5, [.maskCommand, .maskShift]); pump(1.2); post(0, text: path); pump(1.2); post(36); pump(1.8) }
        func same(_ a: URL?, _ b: URL) -> Bool { a?.resolvingSymlinksInPath().path == b.resolvingSymlinksInPath().path }
        let dir = dataDir.appendingPathComponent("panels", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let target = dir.appendingPathComponent(DataPaneViewController.exportName)
        monitor.exceptions.setAll(["панель"])
        settings.sidebar.select(.data); pump()
        let d = settings.pane as! DataPaneViewController
        func sheet<T: NSSavePanel>(_ button: String, _ kind: T.Type) -> T? {
            d.buttons[button]!.performClick(nil)
            _ = wait(8) { window.attachedSheet is T }
            pump(1.5)
            return window.attachedSheet as? T
        }
        if let panel = sheet("export", NSSavePanel.self) {
            check("справжня NSSavePanel: назву запропоновано", panel.nameFieldStringValue.hasPrefix("UaSwitch-налаштування"), panel.nameFieldStringValue)
            post(53); _ = wait(5) { window.attachedSheet == nil }
            check("NSSavePanel: Esc — нічого не збережено й не повідомлено", window.attachedSheet == nil && !d.statusShown)
        } else { check("справжня NSSavePanel відкрилась", false) }
        if let panel = sheet("export", NSSavePanel.self) {
            go(dir.path)
            // Return зберігає лише тоді, коли панель справді в тимчасовій теці: інакше файл опинився б у теці людини
            if same(panel.directoryURL, dir) { post(36) } else { panel.cancel(nil) }
            _ = wait(8) { window.attachedSheet == nil }
            check("NSSavePanel: експорт записано в тимчасову теку під запропонованою назвою", (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) == [DataPaneViewController.exportName] && d.statusShown && !d.statusIsError, "\(panel.directoryURL?.path ?? "—") \(d.statusLabel.stringValue)")
        } else { check("справжня NSSavePanel відкрилась удруге", false) }
        monitor.exceptions.setAll(["змінено"]); pump()
        if sheet("import", NSOpenPanel.self) != nil {
            post(53); _ = wait(5) { window.attachedSheet == nil }
            check("NSOpenPanel: Esc — перегляду немає", window.attachedSheet == nil && !d.previewShown)
        } else { check("справжня NSOpenPanel відкрилась", false) }
        if let panel = sheet("import", NSOpenPanel.self), FileManager.default.fileExists(atPath: target.path) {
            go(target.path)
            if same(panel.url, target) { post(36) } else { panel.cancel(nil) }
            _ = wait(8) { window.attachedSheet == nil }; pump()
            check("NSOpenPanel: вибраний тимчасовий файл показано в перегляді", d.previewShown && d.previewLabel.stringValue.contains("Додати (1): панель") && d.warningShown, d.previewLabel.stringValue)
            d.buttons["apply"]?.performClick(nil); pump()
            check("імпорт із вибраного файлу застосовано, журналу не лишилось", monitor.exceptions.all == ["панель"] && !d.statusIsError
                  && !FileManager.default.fileExists(atPath: monitor.exceptions.url.deletingLastPathComponent().appendingPathComponent(Transfer.journalName).path), d.statusLabel.stringValue)
        } else { check("справжня NSOpenPanel відкрилась удруге", false) }
        monitor.exceptions.setAll([])
    }
    if onlyTransfer { transferPanels(); finish() }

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

    // справжнє меню «+» і справжня панель вибору програми, керовані клавіатурними подіями системи
    func key(_ code: CGKeyCode, _ flags: CGEventFlags = [], text: String? = nil) {
        for down in [true, false] {
            let e = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: down)!
            e.flags = flags
            if let text { let u = Array(text.utf16); e.keyboardSetUnicodeString(stringLength: u.count, unicodeString: u) }
            e.post(tap: .cghidEventTap)
        }
    }
    settings.sidebar.select(.appLayouts); pump()
    let q = settings.pane as! ListPaneViewController
    var tracking = false
    let begin = NotificationCenter.default.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: nil) { _ in tracking = true }
    let end = NotificationCenter.default.addObserver(forName: NSMenu.didEndTrackingNotification, object: nil, queue: nil) { _ in tracking = false }
    /// Клацнути «+» і, поки меню відкрите, по черзі натиснути клавіші; наприкінці меню в будь-якому разі закривається.
    func drive(_ codes: [CGKeyCode]) -> Bool {
        var seen = false
        guard NSApp.isActive, window.isKeyWindow else { return false }
        for (i, code) in codes.enumerated() {
            RunLoop.main.add(Timer(timeInterval: 0.8 + 0.4 * Double(i), repeats: false) { _ in if tracking { seen = true; key(code) } }, forMode: .common)
        }
        RunLoop.main.add(Timer(timeInterval: 2.0 + 0.4 * Double(codes.count), repeats: false) { _ in if tracking { q.addButton.menu?.cancelTracking(); key(53) } }, forMode: .common)
        q.addButton.performClick(nil)
        pump(3)
        return seen
    }
    let down: CGKeyCode = 125, right: CGKeyCode = 124, enter: CGKeyCode = 36, esc: CGKeyCode = 53, textEdit = "com.apple.TextEdit"
    check("справжнє меню: Esc нічого не додає", drive([down, esc]) && monitor.appLanguages.isEmpty)
    check("справжнє меню з клавіатури: програма → «Англійська»", drive([down, right, down, enter]) && monitor.appLanguages.mode(for: textEdit) == .en, "\(monitor.appLanguages.joined)")
    controller.setAppLanguage(textEdit, nil)
    // справжній NSOpenPanel: «Перейти до теки» (⌘⇧G) → шлях → вибір
    let menuForPanel = q.makeAddMenu()
    menuForPanel.performActionForItem(at: menuForPanel.items.count - 1)
    if wait(5, { window.attachedSheet is NSOpenPanel }) {
        pump(1.5)
        if NSApp.isActive { key(5, [.maskCommand, .maskShift]); pump(1.2); key(0, text: "/System/Applications/TextEdit.app"); pump(1.2); key(enter); pump(1.5); key(enter); pump(1.5) }
    }
    let asked = wait(5) { window.attachedSheet != nil && !(window.attachedSheet is NSOpenPanel) }
    check("справжня панель: вибраний TextEdit і запит розкладки", asked)
    func find(_ v: NSView, _ title: String) -> NSButton? { if let b = v as? NSButton, b.title == title { return b }; return v.subviews.lazy.compactMap { find($0, title) }.first }
    if asked, let b = window.attachedSheet?.contentView.flatMap({ find($0, "Українська") }) { b.performClick(nil); pump(1) }
    (window.attachedSheet as? NSOpenPanel)?.cancel(nil); pump(0.5)
    check("справжня панель: правило створено для вибраної програми", monitor.appLanguages.mode(for: textEdit) == .ua && q.rows.map { $0.app.id } == [textEdit], "\(monitor.appLanguages.joined)")
    NotificationCenter.default.removeObserver(begin); NotificationCenter.default.removeObserver(end)

    // M7.5: меню «Вставити змінну» клавіатурою та «Показати файл» у справжньому Finder (тимчасовий файл)
    settings.sidebar.select(.autoReplace); pump()
    let words = settings.pane as! WordsPaneViewController
    words.addButton.performClick(nil); pump(1)
    if let editor = words.editor, let view = editor.textView {
        var opened = false
        let token = NotificationCenter.default.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: nil) { _ in opened = true }
        for (i, code) in [down, enter].enumerated() {
            RunLoop.main.add(Timer(timeInterval: 0.8 + 0.4 * Double(i), repeats: false) { _ in if opened && NSApp.isActive { key(code) } }, forMode: .common)
        }
        RunLoop.main.add(Timer(timeInterval: 3, repeats: false) { _ in editor.macroButton.menu?.cancelTracking() }, forMode: .common)
        editor.macroButton.performClick(nil); pump(2)
        NotificationCenter.default.removeObserver(token)
        check("справжнє меню «Вставити змінну»: вибрана клавіатурою змінна вставлена", opened && EntryEditorController.macros.contains { view.string == $0.code }, view.string.debugDescription)
        editor.cancelButton.performClick(nil); pump(0.6)
    } else { check("редактор автозаміни відкрився", false) }

    let finderID = "com.apple.finder", folder = dataDir.lastPathComponent
    func finderWindows() -> [AXUIElement] {
        guard let a = NSRunningApplication.runningApplications(withBundleIdentifier: finderID).first else { return [] }
        var w: CFTypeRef?
        AXUIElementCopyAttributeValue(AXUIElementCreateApplication(a.processIdentifier), kAXWindowsAttribute as CFString, &w)
        return w as? [AXUIElement] ?? []
    }
    func name(_ w: AXUIElement) -> String { var s: CFTypeRef?; AXUIElementCopyAttributeValue(w, kAXTitleAttribute as CFString, &s); return s as? String ?? "" }
    let before = finderWindows().count
    words.buttons["reveal"]!.performClick(nil)
    let shown = wait(10) { NSWorkspace.shared.frontmostApplication?.bundleIdentifier == finderID && finderWindows().contains { name($0) == folder } }
    check("«Показати файл»: Finder відкрив тимчасову теку зі списком", shown, "\(finderWindows().map(name))")
    // закриваємо лише вікно, яке відкрили ми (не вкладку в чужому вікні)
    if shown, finderWindows().count == before + 1, let w = finderWindows().first(where: { name($0) == folder }) {
        var close: CFTypeRef?
        if AXUIElementCopyAttributeValue(w, kAXCloseButtonAttribute as CFString, &close) == .success { AXUIElementPerformAction(close as! AXUIElement, kAXPressAction as CFString) }
    }
    NSApp.activate(ignoringOtherApps: true); window.makeKeyAndOrderFront(nil); _ = wait(8) { window.isKeyWindow }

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
    for (id, names) in [("inputMonitoring", ["Input Monitoring", "Контроль вводу"]), ("accessibility", ["Accessibility", "Доступність"]), ("keyboard", ["Keyboard", "Клавіатура"])] {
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

    transferPanels()
    finish()
}
