import Cocoa

/// Дії меню-бару. Усі зміни налаштувань — через `SettingsController`.
final class Target: NSObject, NSMenuDelegate {
    var onLayoutChanged: () -> Void = {}
    @objc func layoutChanged() { onLayoutChanged() }
    let controller: SettingsController
    var monitor: Monitor { controller.monitor }
    init(_ c: SettingsController) { controller = c }
    /// Пункти-перемикачі: позначка завжди читається з `Monitor`, тож зміна не з меню теж видна.
    var flagItems: [(NSMenuItem, SettingsController.Flag)] = []
    func syncStates() { for (mi, kp) in flagItems { mi.state = monitor[keyPath: kp] ? .on : .off } }
    func flagItem(_ title: String, _ kp: SettingsController.Flag) -> NSMenuItem {
        let mi = NSMenuItem(title: title, action: #selector(toggleFlag(_:)), keyEquivalent: ""); mi.target = self
        mi.representedObject = kp; flagItems.append((mi, kp)); syncStates(); return mi
    }
    // Виняток для останньої активної програми, відмінної від самої UaSwitch (як `_lastApp` у Windows)
    var lastApp: NSRunningApplication?
    let excludeItem = NSMenuItem(title: "Не виправляти в цій програмі", action: nil, keyEquivalent: "")
    private func isOwn(_ a: NSRunningApplication) -> Bool { a.processIdentifier == ProcessInfo.processInfo.processIdentifier }
    func noteActivated(_ a: NSRunningApplication?) { if let a, !isOwn(a), a.bundleIdentifier != nil { lastApp = a } }
    /// Відкрити вікно налаштувань (задає `attachSettingsWindow`).
    var openSettings: (() -> Void)?
    @objc func showSettings() { openSettings?() }
    var openAbout: (() -> Void)?
    @objc func showAbout() { openAbout?() }
    // M9.6 E2 (задає `attachSettingsWindow`)
    var openHelp: (() -> Void)?
    var openIssue: (() -> Void)?
    @objc func showHelp() { openHelp?() }
    @objc func reportProblem() { openIssue?() }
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
        if Permission.undeliverable { _ = Permission.verifyWrite() } // дозвіл могли повернути
        syncStates()
        for (t, mi) in toolItems { mi.title = "\(t.title)  (⌃⌥\(HotkeyCenter.shared.shownLabel(t, in: monitor)))" }
        // Меню статус-рядка не активує UaSwitch: активною лишається програма, в якій людина друкувала
        if let f = NSWorkspace.shared.frontmostApplication { noteActivated(f) }
        if let a = lastApp, let id = a.bundleIdentifier {
            excludeItem.title = "Не виправляти в «\(a.localizedName ?? id)»"; excludeItem.isEnabled = true
            excludeItem.state = monitor.excluded.contains(id) ? .on : .off
        } else { excludeItem.title = "Не виправляти в цій програмі"; excludeItem.isEnabled = false; excludeItem.state = .off }
    }
    @objc func toggleExcludeApp(_ s: NSMenuItem) {
        guard let id = lastApp?.bundleIdentifier else { return }
        controller.setExcluded(id, !monitor.excluded.contains(id))
    }
    /// Окремі перемикачі (як у Windows): кожен пункт тримає шлях до свого прапорця в Monitor.
    @objc func toggleFlag(_ s: NSMenuItem) {
        guard let kp = s.representedObject as? SettingsController.Flag else { return }
        controller.toggle(kp)
    }
    /// Пояснення для відсутнього дозволу (пункт-попередження в меню).
    var explainPermission: (Permission) -> Void = { _ in }
    @objc func showPermission(_ s: NSMenuItem) { if let p = s.representedObject as? Permission { explainPermission(p) } }
    private var warningItems: [NSMenuItem] = []
    /// Попередження вгорі меню — лише поки дозволу немає; інакше меню лишається коротким.
    func showWarnings(_ missing: [Permission], in menu: NSMenu) {
        warningItems.forEach(menu.removeItem)
        warningItems = missing.map { p in
            let mi = NSMenuItem(title: "⚠︎ \(p.missingTitle)…", action: #selector(showPermission(_:)), keyEquivalent: "")
            mi.target = self; mi.representedObject = p; return mi
        }
        if !warningItems.isEmpty { warningItems.append(.separator()) }
        for (i, mi) in warningItems.enumerated() { menu.insertItem(mi, at: i) }
    }
    // M9.6 C: ручна перевірка й нагадування про знайдену версію (задає `runMenuBar`)
    var checkForUpdates: () -> Void = {}
    var openAvailableUpdate: () -> Void = {}
    @objc func checkUpdates() { checkForUpdates() }
    @objc func showUpdate() { openAvailableUpdate() }
    private var updateItem: NSMenuItem?
    /// Пункт «Доступна версія…» з'являється над «Перевірити оновлення…», лише поки є що пропонувати; фокус не забирає.
    func showAvailable(_ version: AppVersion?, in menu: NSMenu) {
        if let mi = updateItem { menu.removeItem(mi); updateItem = nil }
        guard let version, let at = menu.items.firstIndex(where: { $0.action == #selector(checkUpdates) }) else { return }
        let mi = NSMenuItem(title: "Доступна версія \(version)…", action: #selector(showUpdate), keyEquivalent: ""); mi.target = self
        menu.insertItem(mi, at: at); updateItem = mi
    }
    @objc func quit() { NSApp.terminate(nil) }
}

/// Меню статус-рядка (без самого значка: selftest будує те саме меню). Лише щоденні дії; решта параметрів — у вікні налаштувань.
func buildMenu(_ t: Target) -> NSMenu {
    let menu = NSMenu()
    for (title, kp) in [("Автоматичне виправлення", \Monitor.autoMode), ("Пауза", \Monitor.paused)] { menu.addItem(t.flagItem(title, kp)) }
    menu.addItem(.separator())
    let fixSel = NSMenuItem(title: TextTool.fixLayout.title, action: #selector(Target.fixSelection), keyEquivalent: ""); fixSel.target = t; menu.addItem(fixSel); t.toolItems.append((.fixLayout, fixSel)) // у заголовку показується ⌃⌥L
    let toolsMenu = NSMenu(); toolsMenu.autoenablesItems = false
    for (i, tl) in TextTool.selectionTools.enumerated() {
        let mi = NSMenuItem(title: tl.title, action: #selector(Target.runTool(_:)), keyEquivalent: ""); mi.target = t; mi.representedObject = i
        toolsMenu.addItem(mi); t.toolItems.append((tl, mi))
    }
    let toolsItem = NSMenuItem(title: "Текстові інструменти", action: nil, keyEquivalent: ""); toolsItem.submenu = toolsMenu; menu.addItem(toolsItem)
    menu.addItem(.separator())
    t.excludeItem.action = #selector(Target.toggleExcludeApp(_:)); t.excludeItem.target = t
    menu.addItem(t.excludeItem)
    menu.addItem(.separator())
    let prefs = NSMenuItem(title: "Налаштування…", action: #selector(Target.showSettings), keyEquivalent: ","); prefs.target = t; menu.addItem(prefs)
    let about = NSMenuItem(title: "Про UaSwitch", action: #selector(Target.showAbout), keyEquivalent: ""); about.target = t; menu.addItem(about)
    let help = NSMenuItem(title: "Довідка", action: #selector(Target.showHelp), keyEquivalent: ""); help.target = t; menu.addItem(help)
    let updates = NSMenuItem(title: "Перевірити оновлення…", action: #selector(Target.checkUpdates), keyEquivalent: ""); updates.target = t; menu.addItem(updates)
    let report = NSMenuItem(title: "Повідомити про проблему…", action: #selector(Target.reportProblem), keyEquivalent: ""); report.target = t; menu.addItem(report)
    let q = NSMenuItem(title: "Вийти", action: #selector(Target.quit), keyEquivalent: "q"); q.target = t; menu.addItem(q)
    return menu
}
