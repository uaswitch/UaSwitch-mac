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
    // Програми-виключення (меню): остання активна програма, відмінна від самої UaSwitch (як `_lastApp` у Windows)
    var lastApp: NSRunningApplication?
    let excludeItem = NSMenuItem(title: "Не виправляти в цій програмі", action: nil, keyEquivalent: "")
    let excludedListItem = NSMenuItem(title: "Програми-винятки", action: nil, keyEquivalent: "")
    // M6.3: «Розкладка для [програма]» — Автоматично / Українська / Англійська для останньої активної програми (за bundle id)
    let appLangItem = NSMenuItem(title: "Розкладка для програми", action: nil, keyEquivalent: "")
    lazy var appLangMenu: NSMenu = {
        let m = NSMenu(); m.autoenablesItems = false
        for (title, code) in [("Автоматично", ""), ("Українська", "UA"), ("Англійська", "EN")] {
            let mi = NSMenuItem(title: title, action: #selector(setAppLang(_:)), keyEquivalent: ""); mi.target = self; mi.representedObject = code; m.addItem(mi)
        }
        return m
    }()
    @objc func setAppLang(_ s: NSMenuItem) {
        guard let id = lastApp?.bundleIdentifier, let code = s.representedObject as? String else { return }
        controller.setAppLanguage(id, AppLanguages.Mode(rawValue: code)) // "" → «Автоматично»
    }
    private func isOwn(_ a: NSRunningApplication) -> Bool { a.processIdentifier == ProcessInfo.processInfo.processIdentifier }
    func noteActivated(_ a: NSRunningApplication?) { if let a, !isOwn(a), a.bundleIdentifier != nil { lastApp = a } }
    private func appName(_ id: String) -> String? {
        let app = AppInfo.system(id)
        return app.installed ? app.name : nil
    }
    /// Відкрити вікно налаштувань (задає `attachSettingsWindow`).
    var openSettings: (() -> Void)?
    @objc func showSettings() { openSettings?() }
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
        syncStates()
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
            appLangItem.title = "Розкладка для «\(a.localizedName ?? id)»"; appLangItem.isEnabled = true
            let cur = monitor.appLanguages.mode(for: id)?.rawValue ?? ""
            for mi in appLangMenu.items { mi.state = (mi.representedObject as? String) == cur ? .on : .off }
        } else { appLangItem.title = "Розкладка для програми"; appLangItem.isEnabled = false }
        appLangItem.submenu = appLangMenu
    }
    @objc func toggleExcludeApp(_ s: NSMenuItem) {
        guard let id = lastApp?.bundleIdentifier else { return }
        controller.setExcluded(id, !monitor.excluded.contains(id))
    }
    @objc func removeExcluded(_ s: NSMenuItem) {
        guard let id = s.representedObject as? String else { return }
        controller.setExcluded(id, false)
    }
    @objc func resetExcluded() { controller.resetExcluded() }
    /// Окремі перемикачі (як у Windows): кожен пункт тримає шлях до свого прапорця в Monitor.
    @objc func toggleFlag(_ s: NSMenuItem) {
        guard let kp = s.representedObject as? SettingsController.Flag else { return }
        controller.toggle(kp)
    }
    @objc func openExceptions() { monitor.exceptions.openInEditor() }
    @objc func openForce() { monitor.force.openInEditor() }
    @objc func openReplacements() { monitor.replacements.openInEditor() }
    @objc func quit() { NSApp.terminate(nil) }
}

/// Меню статус-рядка (без самого значка: selftest будує те саме меню).
func buildMenu(_ t: Target) -> NSMenu {
    let menu = NSMenu()
    for (title, kp) in [("Автоматичне виправлення", \Monitor.autoMode), ("Виправлення під час введення", \Monitor.earlySwitch), ("Пауза", \Monitor.paused)] {
        menu.addItem(t.flagItem(title, kp))
    }
    menu.addItem(.separator())
    let flags: [(String, ReferenceWritableKeyPath<Monitor, Bool>)] = [
        ("Не виправляти слова, схожі на паролі", \.skipPasswords), ("Пауза у повноекранних програмах", \.pauseInGames), ("Тихий звук при виправленні", \.sound), ("Підсвічувати значок при виправленні", \.flash), ("Більша мітка біля курсора", \.indicatorBig), ("Ховати мітку в повноекранному режимі", \.indicatorHideFullScreen), ("Коми перед сполучниками", \.autoComma), ("Пробіл після розділових знаків", \.spaceAfterPunct), ("Апостроф (мясо → м'ясо)", \.fixApostrophe), ("Літера «ґ» (гудзик → ґудзик)", \.fixG),
        ("Backspace скасовує автовиправлення", \.backspaceUndo), ("Не виправляти перше слово після ручної зміни розкладки", \.respectManual), ("Запам'ятовувати скасовані слова (виняток)", \.undoAddsException), ("Випадковий Caps Lock (пРИВІТ)", \.fixCaps), ("Дві великі літери (ПРивіт)", \.fixTwoCaps),
        ("Велика літера на початку речення", \.sentenceCaps), ("Автозаміна скорочень текстом", \.autoReplace), ("Англійське слово з російської чи білоруської розкладки (руддщ → hello)", \.fixOtherCyrillic), ("Українське слово з російської чи білоруської розкладки (привыт → привіт), бета", \.fixUaInRu), ("Подвійний Shift (⇧) виправляє слово чи виділений текст", \.doubleShift), ("Подвійний Control (⌃) виправляє слово чи виділений текст", \.doubleCtrl)]
    for (title, kp) in flags { menu.addItem(t.flagItem(title, kp)) }
    let fixSel = NSMenuItem(title: TextTool.fixLayout.title, action: #selector(Target.fixSelection), keyEquivalent: ""); fixSel.target = t; menu.addItem(fixSel); t.toolItems.append((.fixLayout, fixSel)) // у заголовку показується ⌃⌥L
    menu.addItem(.separator())
    t.excludeItem.action = #selector(Target.toggleExcludeApp(_:)); t.excludeItem.target = t
    menu.addItem(t.excludeItem); menu.addItem(t.excludedListItem); menu.addItem(t.appLangItem)
    menu.addItem(.separator())
    for (title, sel) in [("Слова-винятки…", #selector(Target.openExceptions)), ("Примусове виправлення розкладки…", #selector(Target.openForce)), ("Автозаміна…", #selector(Target.openReplacements))] {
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
        toolsMenu.addItem(t.flagItem(tl.toggleTitle, kp))
    }
    let toolsItem = NSMenuItem(title: "Текстові інструменти", action: nil, keyEquivalent: ""); toolsItem.submenu = toolsMenu; menu.addItem(toolsItem)
    menu.addItem(.separator())
    let prefs = NSMenuItem(title: "Налаштування…", action: #selector(Target.showSettings), keyEquivalent: ","); prefs.target = t; menu.addItem(prefs)
    let q = NSMenuItem(title: "Вийти", action: #selector(Target.quit), keyEquivalent: "q"); q.target = t; menu.addItem(q)
    return menu
}
