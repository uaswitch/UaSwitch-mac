import Cocoa
import Carbon

// uaswitch-mac — прототип. Режими: (без аргументів) меню-бар | --selftest | --e2e | --status
let args = CommandLine.arguments.dropFirst()
let detector = Detector(), layouts = Layouts()

func loadModel() -> Bool {
    let t0 = Date()
    guard detector.load() else { log("Немає словників (UASWITCH_DICT або Sources/uaswitch-mac/Dictionaries)"); return false }
    layouts.refresh()
    log("Словники: UA \(detector.ua.rank.count), EN \(detector.en.rank.count), \(Int(Date().timeIntervalSince(t0) * 1000)) мс; розкладки: UA=\(layouts.ua?.id ?? "—") EN=\(layouts.en?.id ?? "—")")
    return layouts.ready
}

func permissions() -> String {
    "Accessibility=\(AXIsProcessTrusted()) InputMonitoring=\(CGPreflightListenEventAccess()) PostEvent=\(CGPreflightPostEventAccess()) SecureInput=\(IsSecureEventInputEnabled())"
}

if args.contains("--status") { _ = loadModel(); print(permissions()); exit(0) }
if args.contains("--selftest") { exit(runSelfTest() ? 0 : 1) }

guard loadModel() else { exit(2) }

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
// E2E працює з тимчасовою текою списків: справжні exceptions.txt / force.txt користувача не чіпаємо
let e2eData = FileManager.default.temporaryDirectory.appendingPathComponent("uaswitch-e2e-\(ProcessInfo.processInfo.processIdentifier)", isDirectory: true)
let monitor = Monitor(detector: detector, layouts: layouts, dataDir: args.contains("--e2e") ? e2eData : WordList.defaultDir)
monitor.verbose = true
// Налаштування меню зберігаються між запусками (UserDefaults); E2E працює зі стандартними значеннями й справжніх налаштувань не чіпає
let settings = SettingsStore()
if !args.contains("--e2e") { settings.load(into: monitor) }

if args.contains("--e2e") {
    runE2E(monitor)
} else {
    runMenuBar(monitor)
}
app.run()

/// Оновити значок меню-бару після зміни паузи з меню.
var onPauseChanged: (() -> Void)?

final class Target: NSObject, NSMenuDelegate {
    let monitor: Monitor
    init(_ m: Monitor) { monitor = m }
    // Програми-виключення (меню): остання активна програма, відмінна від самої UaSwitch (як `_lastApp` у Windows)
    var lastApp: NSRunningApplication?
    let excludeItem = NSMenuItem(title: "Не виправляти в цій програмі", action: nil, keyEquivalent: "")
    let excludedListItem = NSMenuItem(title: "Програми-винятки", action: nil, keyEquivalent: "")
    // M6.3: «Мова для [програма]» — Автоматично / Українська / Англійська для останньої активної програми (за bundle id)
    let appLangItem = NSMenuItem(title: "Мова для програми", action: nil, keyEquivalent: "")
    lazy var appLangMenu: NSMenu = {
        let m = NSMenu(); m.autoenablesItems = false
        for (title, code) in [("Автоматично", ""), ("Українська", "UA"), ("Англійська", "EN")] {
            let mi = NSMenuItem(title: title, action: #selector(setAppLang(_:)), keyEquivalent: ""); mi.target = self; mi.representedObject = code; m.addItem(mi)
        }
        return m
    }()
    @objc func setAppLang(_ s: NSMenuItem) {
        guard let id = lastApp?.bundleIdentifier, let code = s.representedObject as? String else { return }
        monitor.appLanguages.set(id, AppLanguages.Mode(rawValue: code)) // "" → «Автоматично»; застосується при наступній активації програми
        settings.save(from: monitor); onPauseChanged?()
    }
    private func isOwn(_ a: NSRunningApplication) -> Bool { a.processIdentifier == ProcessInfo.processInfo.processIdentifier }
    func noteActivated(_ a: NSRunningApplication?) { if let a, !isOwn(a), a.bundleIdentifier != nil { lastApp = a } }
    private func appName(_ id: String) -> String? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: id).map { FileManager.default.displayName(atPath: $0.path).replacingOccurrences(of: ".app", with: "") }
    }
    // Текстові інструменти (виділений текст): пункти меню й перемикачі гарячих клавіш
    var tools: SelectionTools?
    var toolItems: [(TextTool, NSMenuItem)] = []
    @objc func runTool(_ s: NSMenuItem) {
        guard let i = s.representedObject as? Int else { return }
        // Меню закривається, а фокус лишається в програмі, де виділено текст; даємо меню зникнути (як 150 мс у Windows)
        _ = after(0.15) { [self] in tools?.run(TextTool.selectionTools[i], viaMenu: true) }
    }
    /// «Виправити виділене»: те саме, що подвійний Shift без свіжого слова; меню даємо закритись, як і для інших інструментів.
    @objc func fixSelection() { _ = after(0.15) { [self] in tools?.run(.fixLayout, viaMenu: true) } }
    func menuWillOpen(_ menu: NSMenu) {
        for (t, mi) in toolItems { mi.title = "\(t.title)  (⌃⌥\(HotkeyCenter.shared.shownLabel(t, in: monitor)))" }
        // Меню статус-рядка не активує UaSwitch: активною лишається програма, в якій людина друкувала
        if let f = NSWorkspace.shared.frontmostApplication { noteActivated(f) }
        if let a = lastApp, let id = a.bundleIdentifier {
            excludeItem.title = "Не виправляти в «\(a.localizedName ?? id)»"; excludeItem.isEnabled = true
            excludeItem.state = monitor.excluded.contains(id) ? .on : .off
        } else { excludeItem.title = "Не виправляти в цій програмі"; excludeItem.isEnabled = false; excludeItem.state = .off }
        let sub = NSMenu(); sub.autoenablesItems = false
        for id in monitor.excluded.list {
            let mi = NSMenuItem(title: appName(id).map { "\($0) (\(id))" } ?? id, action: #selector(removeExcluded(_:)), keyEquivalent: "")
            mi.target = self; mi.representedObject = id; mi.state = .on; sub.addItem(mi)
        }
        if monitor.excluded.list.isEmpty { let e = NSMenuItem(title: "(список порожній)", action: nil, keyEquivalent: ""); e.isEnabled = false; sub.addItem(e) }
        sub.addItem(.separator())
        let r = NSMenuItem(title: "Скинути до стандартного списку", action: #selector(resetExcluded), keyEquivalent: ""); r.target = self; sub.addItem(r)
        excludedListItem.submenu = sub
        excludedListItem.title = "Програми-винятки (\(monitor.excluded.list.count))"
        if let a = lastApp, let id = a.bundleIdentifier {
            appLangItem.title = "Мова для «\(a.localizedName ?? id)»"; appLangItem.isEnabled = true
            let cur = monitor.appLanguages.mode(for: id)?.rawValue ?? ""
            for mi in appLangMenu.items { mi.state = (mi.representedObject as? String) == cur ? .on : .off }
        } else { appLangItem.title = "Мова для програми"; appLangItem.isEnabled = false }
        appLangItem.submenu = appLangMenu
    }
    private func excludedChanged() { monitor.resetAll(); settings.save(from: monitor); onPauseChanged?() }
    @objc func toggleExcludeApp(_ s: NSMenuItem) {
        guard let id = lastApp?.bundleIdentifier else { return }
        monitor.excluded.set(id, excluded: !monitor.excluded.contains(id)); excludedChanged()
    }
    @objc func removeExcluded(_ s: NSMenuItem) {
        guard let id = s.representedObject as? String else { return }
        monitor.excluded.set(id, excluded: false); excludedChanged()
    }
    @objc func resetExcluded() { monitor.excluded = ExcludedApps(); excludedChanged() }
    @objc func toggleAuto(_ s: NSMenuItem) { monitor.autoMode.toggle(); s.state = monitor.autoMode ? .on : .off; settings.save(from: monitor) }
    @objc func toggleEarly(_ s: NSMenuItem) { monitor.earlySwitch.toggle(); s.state = monitor.earlySwitch ? .on : .off; settings.save(from: monitor) }
    @objc func togglePause(_ s: NSMenuItem) { monitor.paused.toggle(); monitor.resetAll(); s.state = monitor.paused ? .on : .off; settings.save(from: monitor); HotkeyCenter.shared.apply(to: monitor); onPauseChanged?() }
    /// Окремі перемикачі правил (як у Windows): кожен пункт тримає шлях до свого прапорця в Monitor.
    @objc func toggleFlag(_ s: NSMenuItem) {
        guard let kp = s.representedObject as? ReferenceWritableKeyPath<Monitor, Bool> else { return }
        monitor[keyPath: kp].toggle(); s.state = monitor[keyPath: kp] ? .on : .off; settings.save(from: monitor); HotkeyCenter.shared.apply(to: monitor)
    }
    @objc func openExceptions() { monitor.exceptions.openInEditor() }
    @objc func openForce() { monitor.force.openInEditor() }
    @objc func openReplacements() { monitor.replacements.openInEditor() }
    @objc func quit() { NSApp.terminate(nil) }
}

// MARK: меню-бар (мінімум: індикатор UA/EN, пауза, авто, вихід)

func runMenuBar(_ monitor: Monitor) {
    if !monitor.start() {
        _ = CGRequestListenEventAccess() // штатний системний запит «Моніторинг введення»
        log("Немає дозволу Input Monitoring: Системні налаштування → Конфіденційність → Моніторинг введення. \(permissions())")
        exit(3)
    }
    if !AXIsProcessTrusted() { _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue(): true] as CFDictionary) }
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    let refresh = {
        let c = layouts.current()
        let base = c?.isUa == true ? "UA" : (c?.id == layouts.en?.id ? "EN" : "··")
        item.button?.title = monitor.paused ? "⏸" : (monitor.isExcludedAppNow() ? base + "×" : (monitor.autoPaused ? base + "⏸" : base)) // × — активна програма з виключень
    }
    let menu = NSMenu()
    let t = Target(monitor)
    // Текстові інструменти: виділений текст, меню й глобальні гарячі клавіші ⌃⌥+літера
    let sel = SelectionTools(monitor: monitor); t.tools = sel
    sel.onNotify = { title, text in item.button?.title = "⚠︎ " + title; item.button?.toolTip = text; _ = after(2.5) { refresh(); item.button?.toolTip = nil } }
    HotkeyCenter.shared.handler = { tool in HotkeyCenter.perform(tool, monitor: monitor, tools: sel) }
    monitor.onManualSelection = { sel.run(.fixLayout, viaMenu: false) } // подвійний Shift без свіжого слова
    let hotkeyFailed = HotkeyCenter.shared.apply(to: monitor)
    if !hotkeyFailed.isEmpty { sel.onNotify?("Гаряча клавіша недоступна", hotkeyFailed.map { "⌃⌥\(monitor.toolKeys.label($0)) — \($0.title)" }.joined(separator: "; ")) }
    for (title, sel, on) in [("Автоматичне виправлення", #selector(Target.toggleAuto(_:)), monitor.autoMode), ("Раннє автовиправлення", #selector(Target.toggleEarly(_:)), monitor.earlySwitch), ("Пауза", #selector(Target.togglePause(_:)), monitor.paused)] {
        let mi = NSMenuItem(title: title, action: sel, keyEquivalent: ""); mi.target = t; mi.state = on ? .on : .off; menu.addItem(mi)
    }
    menu.addItem(.separator())
    let flags: [(String, ReferenceWritableKeyPath<Monitor, Bool>)] = [
        ("Не виправляти слова, схожі на паролі", \.skipPasswords), ("Пауза у повноекранних програмах", \.pauseInGames), ("Коми перед сполучниками", \.autoComma), ("Пробіл після розділових знаків", \.spaceAfterPunct),
        ("Backspace скасовує автовиправлення", \.backspaceUndo), ("Не перекладати перше слово після ручної зміни мови", \.respectManual), ("Запам'ятовувати скасовані слова (виняток)", \.undoAddsException), ("Випадковий Caps Lock (пРИВІТ)", \.fixCaps), ("Дві великі літери (ПРивіт)", \.fixTwoCaps),
        ("Велика літера на початку речення", \.sentenceCaps), ("Автозаміна скорочень текстом", \.autoReplace), ("Англійське слово з російської чи білоруської розкладки (руддщ → hello)", \.fixOtherCyrillic), ("Українське слово з російської чи білоруської розкладки (привыт → привіт), бета", \.fixUaInRu), ("Подвійний Shift виправляє слово чи виділене", \.doubleShift), ("Подвійний Ctrl виправляє слово чи виділене", \.doubleCtrl)]
    for (title, kp) in flags {
        let mi = NSMenuItem(title: title, action: #selector(Target.toggleFlag(_:)), keyEquivalent: ""); mi.target = t
        mi.representedObject = kp; mi.state = monitor[keyPath: kp] ? .on : .off; menu.addItem(mi)
    }
    let fixSel = NSMenuItem(title: TextTool.fixLayout.title, action: #selector(Target.fixSelection), keyEquivalent: ""); fixSel.target = t; menu.addItem(fixSel); t.toolItems.append((.fixLayout, fixSel)) // у заголовку показується ⌃⌥L
    menu.addItem(.separator())
    t.excludeItem.action = #selector(Target.toggleExcludeApp(_:)); t.excludeItem.target = t
    menu.addItem(t.excludeItem); menu.addItem(t.excludedListItem); menu.addItem(t.appLangItem)
    menu.addItem(.separator())
    for (title, sel) in [("Слова-винятки…", #selector(Target.openExceptions)), ("Примусовий переклад…", #selector(Target.openForce)), ("Автозаміна…", #selector(Target.openReplacements))] {
        let mi = NSMenuItem(title: title, action: sel, keyEquivalent: ""); mi.target = t; menu.addItem(mi)
    }
    // Текстові інструменти для виділеного тексту
    let toolsMenu = NSMenu(); toolsMenu.autoenablesItems = false
    for (i, tl) in TextTool.selectionTools.enumerated() {
        let mi = NSMenuItem(title: tl.title, action: #selector(Target.runTool(_:)), keyEquivalent: ""); mi.target = t; mi.representedObject = i
        toolsMenu.addItem(mi); t.toolItems.append((tl, mi))
    }
    toolsMenu.addItem(.separator())
    for (tl, kp) in [(TextTool.translit, \Monitor.hotkeyTranslit), (.amount, \Monitor.hotkeyAmount), (.cycleCase, \Monitor.hotkeyCase), (.fixLayout, \Monitor.hotkeyConvert)] {
        let mi = NSMenuItem(title: tl.toggleTitle, action: #selector(Target.toggleFlag(_:)), keyEquivalent: ""); mi.target = t
        mi.representedObject = kp; mi.state = monitor[keyPath: kp] ? .on : .off; toolsMenu.addItem(mi)
    }
    let toolsItem = NSMenuItem(title: "Текстові інструменти", action: nil, keyEquivalent: ""); toolsItem.submenu = toolsMenu; menu.addItem(toolsItem)
    menu.addItem(.separator())
    let q = NSMenuItem(title: "Вийти", action: #selector(Target.quit), keyEquivalent: "q"); q.target = t; menu.addItem(q)
    menu.delegate = t
    item.menu = menu
    t.noteActivated(NSWorkspace.shared.frontmostApplication)
    refresh()
    onPauseChanged = refresh
    monitor.onAutoPauseChanged = refresh
    monitor.startFullScreenWatch()
    DistributedNotificationCenter.default().addObserver(forName: NSNotification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String), object: nil, queue: .main) { _ in
        layouts.refresh(); refresh()
    }
    // Змінилась активна програма: слово й відкладені дії скидаються, щоб заміна не потрапила в чужу (зокрема виключену) програму
    NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { n in
        let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
        monitor.appActivated(bundleID: app?.bundleIdentifier)
        t.noteActivated(app)
        refresh()
    }
    log("UaSwitch-mac запущено. \(permissions())")
    withExtendedLifetime(t) {}
    objc_setAssociatedObject(app, "t", t, .OBJC_ASSOCIATION_RETAIN)
}
