import Cocoa

/// Стандартне головне меню macOS, ставиться під час запуску. Видиме, поки відкрите вікно налаштувань (тоді UaSwitch має значок
/// у Dock); без нього в полях і у вікні «Що нового» не працювали б ⌘A, ⌘C, ⌘V, ⌘W.
func buildMainMenu(settingsTarget: AnyObject, settingsAction: Selector, aboutAction: Selector) -> NSMenu {
    let main = NSMenu()
    func submenu(_ title: String) -> NSMenu {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: ""), menu = NSMenu(title: title)
        item.submenu = menu; main.addItem(item); return menu
    }
    @discardableResult
    func add(_ menu: NSMenu, _ title: String, _ action: Selector, _ key: String = "", _ mask: NSEvent.ModifierFlags = .command) -> NSMenuItem {
        let mi = NSMenuItem(title: title, action: action, keyEquivalent: key); mi.keyEquivalentModifierMask = mask; menu.addItem(mi); return mi
    }
    let app = submenu("UaSwitch")
    add(app, "Про UaSwitch", aboutAction).target = settingsTarget
    app.addItem(.separator())
    add(app, "Налаштування…", settingsAction, ",").target = settingsTarget
    app.addItem(.separator())
    add(app, "Сховати UaSwitch", #selector(NSApplication.hide(_:)), "h")
    add(app, "Сховати інші", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option])
    add(app, "Показати всі", #selector(NSApplication.unhideAllApplications(_:)))
    app.addItem(.separator())
    add(app, "Вийти з UaSwitch", #selector(NSApplication.terminate(_:)), "q")

    let file = submenu("Файл")
    add(file, "Закрити вікно", #selector(NSWindow.performClose(_:)), "w")

    let edit = submenu("Правка")
    add(edit, "Скасувати", Selector(("undo:")), "z")
    add(edit, "Повторити", Selector(("redo:")), "z", [.command, .shift])
    edit.addItem(.separator())
    add(edit, "Вирізати", #selector(NSText.cut(_:)), "x")
    add(edit, "Копіювати", #selector(NSText.copy(_:)), "c")
    add(edit, "Вставити", #selector(NSText.paste(_:)), "v")
    add(edit, "Видалити", #selector(NSText.delete(_:)))
    add(edit, "Виділити все", #selector(NSText.selectAll(_:)), "a")

    let window = submenu("Вікно")
    add(window, "Мінімізувати", #selector(NSWindow.performMiniaturize(_:)), "m")
    add(window, "Змінити масштаб", #selector(NSWindow.performZoom(_:)))
    NSApp.windowsMenu = window
    return main
}
