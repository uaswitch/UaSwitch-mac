import Cocoa

/// Розділи вікна налаштувань (M7). Майбутні розділи («Оновлення») додаються сюди ж, коли будуть готові.
enum SettingsSection: CaseIterable {
    case general, correction, hotkeys, appearance, exclusions, appLayouts, exceptions, force, autoReplace, wordCheck, stats, data, about

    var title: String {
        switch self {
        case .general: return "Загальні"
        case .correction: return "Виправлення"
        case .hotkeys: return "Гарячі клавіші"
        case .appearance: return "Вигляд і звуки"
        case .exclusions: return "Програми-винятки"
        case .appLayouts: return "Розкладки програм"
        case .exceptions: return "Слова-винятки"
        case .force: return "Примусове виправлення розкладки"
        case .autoReplace: return "Автозаміна"
        case .wordCheck: return "Перевірка слова"
        case .stats: return "Статистика"
        case .data: return "Імпорт і експорт"
        case .about: return "Про UaSwitch"
        }
    }
    /// Назва в бічній панелі: коротша там, де повна не вміщується.
    var sidebarTitle: String { self == .force ? "Примусове виправлення" : title }
    /// SF Symbols, наявні вже в macOS 12.
    var symbol: String {
        switch self {
        case .general: return "gearshape"
        case .correction: return "wand.and.stars"
        case .hotkeys: return "keyboard"
        case .appearance: return "paintbrush"
        case .exclusions: return "nosign"
        case .appLayouts: return "globe"
        case .exceptions: return "star"
        case .force: return "arrow.left.arrow.right"
        case .autoReplace: return "text.badge.plus"
        case .wordCheck: return "text.magnifyingglass"
        case .stats: return "chart.bar"
        case .data: return "externaldrive"
        case .about: return "info.circle"
        }
    }
    /// Пояснення під заголовком; `nil` — не потрібне.
    var summary: String? {
        switch self {
        case .general, .correction, .hotkeys, .appearance, .about: return nil
        case .exclusions: return "Програми, у яких UaSwitch нічого не виправляє."
        case .appLayouts: return "Розкладка, яка вмикається при переході в програму."
        case .exceptions: return "Слова, розкладку яких UaSwitch не виправляє автоматично. Скасовані виправлення потрапляють сюди, лише якщо увімкнено «Запам'ятовувати скасовані слова» у «Виправленні». Запис із 4 і більше літер діє й на слова, що з нього починаються."
        case .force: return "Слова, розкладка яких виправляється після пробілу, навіть якщо UaSwitch їх не знає. Вписуйте слово таким, яким воно має стати, наприклад gta. Не діє, коли UaSwitch вимкнено чи на паузі, виправлення після пробілу вимкнене, у полях паролів, програмах-винятках і для слів-винятків."
        case .autoReplace: return "Набране скорочення замінюється текстом після пробілу. Backspace одразу після заміни скасовує її."
        case .wordCheck: return "Що UaSwitch зробить зі словом і чому."
        case .stats: return "Скільки разів UaSwitch виправив набране. Зберігається лише на цьому Mac: дати й числа, без тексту."
        case .data: return "Експорт, імпорт і скидання налаштувань."
        }
    }
    /// Групи бічної панелі.
    static let groups: [(String, [SettingsSection])] = [
        ("Основні", [.general, .correction, .hotkeys, .appearance]),
        ("Програми", [.exclusions, .appLayouts]),
        ("Слова", [.exceptions, .force, .autoReplace, .wordCheck]),
        ("Дані", [.stats, .data]),
        ("Довідка", [.about]),
    ]
}

private final class SidebarNode {
    let title: String, section: SettingsSection?, children: [SidebarNode]
    init(_ title: String, section: SettingsSection? = nil, children: [SidebarNode] = []) { self.title = title; self.section = section; self.children = children }
}

/// Бічна панель: системний `NSOutlineView` у стилі source list.
final class SidebarViewController: NSViewController, NSOutlineViewDataSource, NSOutlineViewDelegate {
    let outline = NSOutlineView()
    var onSelect: ((SettingsSection) -> Void)?
    private let nodes: [SidebarNode] = SettingsSection.groups.map { title, sections in
        SidebarNode(title, children: sections.map { SidebarNode($0.sidebarTitle, section: $0) })
    }

    override func loadView() {
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("section"))
        outline.addTableColumn(column); outline.outlineTableColumn = column
        outline.headerView = nil
        outline.style = .sourceList
        outline.rowSizeStyle = .default   // розмір рядків і значків — із системного налаштування бічних панелей
        outline.floatsGroupRows = false
        outline.indentationPerLevel = 0
        outline.allowsEmptySelection = false
        outline.dataSource = self; outline.delegate = self
        outline.setAccessibilityLabel("Розділи налаштувань")
        let scroll = NSScrollView()
        scroll.documentView = outline; scroll.hasVerticalScroller = true; scroll.drawsBackground = false
        view = scroll
        outline.reloadData()
        outline.expandItem(nil, expandChildren: true)
    }

    /// Рядки, які можна вибрати, за порядком.
    var sectionRows: [(row: Int, section: SettingsSection)] {
        (0..<outline.numberOfRows).compactMap { r in (outline.item(atRow: r) as? SidebarNode)?.section.map { (r, $0) } }
    }
    func select(_ section: SettingsSection) {
        if let r = sectionRows.first(where: { $0.section == section })?.row { outline.selectRowIndexes([r], byExtendingSelection: false) }
    }

    func outlineView(_ o: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int { (item as? SidebarNode)?.children.count ?? nodes.count }
    func outlineView(_ o: NSOutlineView, child index: Int, ofItem item: Any?) -> Any { (item as? SidebarNode)?.children[index] ?? nodes[index] }
    func outlineView(_ o: NSOutlineView, isItemExpandable item: Any) -> Bool { !((item as? SidebarNode)?.children.isEmpty ?? true) }
    func outlineView(_ o: NSOutlineView, isGroupItem item: Any) -> Bool { (item as? SidebarNode)?.section == nil }
    func outlineView(_ o: NSOutlineView, shouldSelectItem item: Any) -> Bool { (item as? SidebarNode)?.section != nil }
    func outlineView(_ o: NSOutlineView, shouldCollapseItem item: Any) -> Bool { false }
    func outlineView(_ o: NSOutlineView, shouldShowOutlineCellForItem item: Any) -> Bool { false }
    func outlineView(_ o: NSOutlineView, viewFor column: NSTableColumn?, item: Any) -> NSView? {
        guard let node = item as? SidebarNode else { return nil }
        let cell = NSTableCellView(), text = NSTextField(labelWithString: node.title)
        text.lineBreakMode = .byTruncatingTail
        text.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(text)
        if node.section != nil { cell.textField = text }
        else { text.font = .systemFont(ofSize: NSFont.smallSystemFontSize, weight: .semibold); text.textColor = .secondaryLabelColor }
        var leading = cell.leadingAnchor, gap: CGFloat = 2
        if let s = node.section {
            let image = NSImageView(image: NSImage(systemSymbolName: s.symbol, accessibilityDescription: nil) ?? NSImage())
            image.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(image); cell.imageView = image
            NSLayoutConstraint.activate([image.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2), image.widthAnchor.constraint(equalToConstant: 20),
                                         image.centerYAnchor.constraint(equalTo: cell.centerYAnchor)])
            leading = image.trailingAnchor; gap = 6
        }
        NSLayoutConstraint.activate([text.leadingAnchor.constraint(equalTo: leading, constant: gap), text.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                                     text.trailingAnchor.constraint(lessThanOrEqualTo: cell.trailingAnchor, constant: -2)])
        return cell
    }
    func outlineViewSelectionDidChange(_ n: Notification) {
        if let s = (outline.item(atRow: outline.selectedRow) as? SidebarNode)?.section { onSelect?(s) }
    }
}

private final class DetailViewController: NSViewController {
    private let content = NSView()
    override func loadView() {
        view = NSView()
        let line = NSBox(); line.boxType = .separator
        for v in [line, content] as [NSView] { v.translatesAutoresizingMaskIntoConstraints = false; view.addSubview(v) }
        NSLayoutConstraint.activate([
            line.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            line.leadingAnchor.constraint(equalTo: view.leadingAnchor), line.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            content.topAnchor.constraint(equalTo: line.bottomAnchor), content.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            content.leadingAnchor.constraint(equalTo: view.leadingAnchor), content.trailingAnchor.constraint(equalTo: view.trailingAnchor)])
    }
    func show(_ pane: NSViewController) {
        for c in children { c.view.removeFromSuperview(); c.removeFromParent() }
        addChild(pane)
        pane.view.frame = content.bounds; pane.view.autoresizingMask = [.width, .height]
        content.addSubview(pane.view)
    }
}

/// Єдине вікно налаштувань. Поки воно відкрите, UaSwitch має значок у Dock і є в ⌘Tab.
final class SettingsWindowController: NSObject, NSWindowDelegate, NSToolbarDelegate {
    static let size = NSSize(width: 780, height: 584)
    static let sidebarWidth: CGFloat = 220

    /// Вмістити збережене положення в доступну область екрана (без рядка меню й Dock). Береться екран, з яким вікно
    /// перетинається найбільше; якщо жоден (монітор від'єднано) — вікно центрується на головному. Менше за мінімальний
    /// розмір не стає; якщо екран менший, видимими лишаються лівий верхній кут і заголовок.
    static func fit(_ frame: NSRect, into screens: [NSRect]) -> NSRect {
        func area(_ s: NSRect) -> CGFloat { let i = s.intersection(frame); return i.isNull ? 0 : i.width * i.height }
        guard let main = screens.first else { return frame }
        let best = screens.max { area($0) < area($1) }!
        let screen = area(best) > 0 ? best : main
        let w = max(size.width, min(frame.width, screen.width)), h = max(size.height, min(frame.height, screen.height))
        var x = area(best) > 0 ? frame.minX : screen.midX - w / 2
        var y = area(best) > 0 ? frame.minY : screen.midY - h / 2
        x = w > screen.width ? screen.minX : min(max(x, screen.minX), screen.maxX - w)
        y = h > screen.height ? screen.maxY - h : min(max(y, screen.minY), screen.maxY - h)
        return NSRect(x: x, y: y, width: w, height: h)
    }

    private let controller: SettingsController
    private let env: SettingsEnvironment
    let sidebar = SidebarViewController()
    private let detail = DetailViewController()
    private(set) var pane: PaneViewController?
    private(set) var window: NSWindow?

    init(controller: SettingsController, env: SettingsEnvironment) {
        self.controller = controller; self.env = env
        super.init()
        controller.addObserver { [weak self] in self?.pane?.sync() }
        NotificationCenter.default.addObserver(self, selector: #selector(screensChanged), name: NSApplication.didChangeScreenParametersNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(dayChanged), name: .NSCalendarDayChanged, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(statsChanged), name: Stats.changed, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(updatesChanged), name: Updates.changed, object: nil)
    }
    deinit { NotificationCenter.default.removeObserver(self) }

    @objc private func screensChanged() { keepOnScreen() }
    /// Відкрита статистика оновлюється після виправлення й о півночі. Сповіщення про день приходить не з головного потоку.
    @objc private func dayChanged() { DispatchQueue.main.async { [weak self] in self?.syncStats() } }
    @objc private func statsChanged() { syncStats() }
    @objc private func updatesChanged() { if window?.isVisible == true, pane?.section == .general { pane?.sync() } }
    private func syncStats() { if window?.isVisible == true, pane?.section == .stats { pane?.sync() } }
    private func keepOnScreen() {
        guard let w = window else { return }
        let fitted = Self.fit(w.frame, into: env.screens())
        if fitted != w.frame { w.setFrame(fitted, display: true) }
    }
    private func saveFrame() {
        guard let w = window, w.isVisible, !w.isMiniaturized else { return }
        controller.windowFrame = w.frame
    }
    func windowDidMove(_ notification: Notification) { saveFrame() }
    func windowDidResize(_ notification: Notification) { saveFrame() }

    @objc func show() {
        if window == nil { build() } else if !window!.isVisible { keepOnScreen() } // монітор могли змінити, поки вікно було закрите
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        if window!.isMiniaturized { window!.deminiaturize(nil) }
        window!.makeKeyAndOrderFront(nil)
        pane?.sync()
    }

    /// «Про UaSwitch» з меню-бару й меню застосунку — те саме вікно, розділ «Про UaSwitch».
    @objc func showAbout() { show(); sidebar.select(.about) }

    /// Головне меню потрібне з самого запуску, а не лише після відкриття налаштувань: без нього у вікні «Що нового» не працюють ⌘C і ⌘W.
    func installMainMenu() {
        NSApp.mainMenu = buildMainMenu(settingsTarget: self, settingsAction: #selector(show), aboutAction: #selector(showAbout))
    }

    private func build() {
        let split = NSSplitViewController()
        let side = NSSplitViewItem(sidebarWithViewController: sidebar)
        side.minimumThickness = Self.sidebarWidth; side.maximumThickness = Self.sidebarWidth; side.canCollapse = false
        let main = NSSplitViewItem(viewController: detail)
        main.minimumThickness = 460
        main.titlebarSeparatorStyle = .none
        split.addSplitViewItem(side); split.addSplitViewItem(main)

        let w = NSWindow(contentRect: NSRect(origin: .zero, size: Self.size), styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.delegate = self
        w.contentViewController = split
        w.autorecalculatesKeyViewLoop = true
        let toolbar = NSToolbar(identifier: "settings")
        toolbar.delegate = self; toolbar.displayMode = .iconOnly
        w.toolbar = toolbar
        w.toolbarStyle = .unified
        w.contentMinSize = Self.size
        w.setContentSize(Self.size)
        if let saved = controller.windowFrame { w.setFrame(Self.fit(saved, into: env.screens()), display: false) } else { w.center() }
        window = w
        sidebar.onSelect = { [weak self] in self?.showPane($0) }
        _ = sidebar.view
        sidebar.select(.general)
        if pane == nil { showPane(.general) }
    }

    private func showPane(_ section: SettingsSection) {
        pane?.stopRecording()
        let kind: PaneViewController.Type
        switch section {
        case .exclusions, .appLayouts: kind = ListPaneViewController.self
        case .exceptions, .force, .autoReplace: kind = WordsPaneViewController.self
        case .wordCheck: kind = WordCheckPaneViewController.self
        case .stats: kind = StatsPaneViewController.self
        case .data: kind = DataPaneViewController.self
        case .about: kind = AboutPaneViewController.self
        default: kind = PaneViewController.self
        }
        let p = kind.init(section, controller: controller, env: env)
        pane = p
        detail.show(p)
        window?.title = section.title
        window?.recalculateKeyViewLoop() // нова сторінка інакше не потрапила б у кільце Tab
    }

    /// Дозволи могли змінити в системних налаштуваннях, поки вікно було позаду.
    func windowDidBecomeKey(_ notification: Notification) { pane?.sync() }
    func windowDidResignKey(_ notification: Notification) { pane?.stopRecording() }

    func windowWillClose(_ notification: Notification) {
        pane?.stopRecording()
        pane?.windowClosed()
        saveFrame()
        NSApp.setActivationPolicy(.accessory)
        // Повертаємо фокус попередній програмі: інакше UaSwitch лишився б «активним» без вікна й не виправляв би набране (`ownUIActive`).
        later { if !ownWindowVisible() { NSApp.hide(nil) } } // `later`: тут це вікно ще видиме; інші відкриті не ховаємо
    }

    /// Власних пунктів немає (лише системний роздільник, його AppKit створює сам), але без цього методу AppKit вважає делегата непридатним.
    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier itemIdentifier: NSToolbarItem.Identifier, willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? { nil }
    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { [.sidebarTrackingSeparator] }
    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { [.sidebarTrackingSeparator] }
}

/// Підключення вікна до меню-бару (те саме в застосунку й у `--uitest`).
@discardableResult
func attachSettingsWindow(_ t: Target, env: SettingsEnvironment = SettingsEnvironment()) -> SettingsWindowController {
    let w = SettingsWindowController(controller: t.controller, env: env)
    t.openSettings = { w.show() }
    t.openAbout = { w.showAbout() }
    let help = HelpWindowController(open: env.open)
    t.openHelp = { help.show() }
    t.openIssue = { env.open(Help.issueURL) }
    t.monitor.ownUIActive = { NSApp.isActive }
    w.installMainMenu()
    return w
}
