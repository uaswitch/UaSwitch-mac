import Cocoa

/// Розділи вікна налаштувань (M7). Майбутні «Вигляд і звуки» та «Оновлення» (M8–M10) додаються сюди ж, коли будуть готові.
enum SettingsSection: CaseIterable {
    case general, correction, hotkeys, exclusions, appLayouts, exceptions, force, autoReplace, wordCheck, data

    var title: String {
        switch self {
        case .general: return "Загальні"
        case .correction: return "Виправлення"
        case .hotkeys: return "Гарячі клавіші"
        case .exclusions: return "Програми-винятки"
        case .appLayouts: return "Розкладки програм"
        case .exceptions: return "Слова-винятки"
        case .force: return "Примусовий переклад"
        case .autoReplace: return "Автозаміна"
        case .wordCheck: return "Перевірка слова"
        case .data: return "Імпорт і експорт"
        }
    }
    /// SF Symbols, наявні вже в macOS 12.
    var symbol: String {
        switch self {
        case .general: return "gearshape"
        case .correction: return "wand.and.stars"
        case .hotkeys: return "keyboard"
        case .exclusions: return "nosign"
        case .appLayouts: return "globe"
        case .exceptions: return "star"
        case .force: return "arrow.left.arrow.right"
        case .autoReplace: return "text.badge.plus"
        case .wordCheck: return "text.magnifyingglass"
        case .data: return "externaldrive"
        }
    }
    /// Пояснення під заголовком; `nil` — не потрібне.
    var summary: String? {
        switch self {
        case .general: return nil
        case .correction: return "Що UaSwitch виправляє під час набору."
        case .hotkeys: return "Подвійні натискання й сполучення клавіш."
        case .exclusions: return "Програми, у яких UaSwitch нічого не виправляє."
        case .appLayouts: return "Розкладка, яка вмикається при переході в програму."
        case .exceptions: return "Слова, які не виправляються автоматично."
        case .force: return "Слова, які перекладаються завжди."
        case .autoReplace: return "Скорочення, що замінюються текстом."
        case .wordCheck: return "Що UaSwitch зробить зі словом і чому."
        case .data: return "Експорт, імпорт і скидання налаштувань."
        }
    }
    /// Групи бічної панелі.
    static let groups: [(String, [SettingsSection])] = [
        ("Основні", [.general, .correction, .hotkeys]),
        ("Програми", [.exclusions, .appLayouts]),
        ("Слова", [.exceptions, .force, .autoReplace, .wordCheck]),
        ("Дані", [.data]),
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
        SidebarNode(title, children: sections.map { SidebarNode($0.title, section: $0) })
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

/// Вміст розділу. У M7.2 — опис і, в «Загальних», один справжній перемикач; решта з'явиться в M7.3–M7.7.
final class PaneViewController: NSViewController {
    let section: SettingsSection
    private let controller: SettingsController
    private(set) var enabledSwitch: NSSwitch?

    init(_ section: SettingsSection, controller: SettingsController) {
        self.section = section; self.controller = controller
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError("вікно створюється лише кодом") }

    override func loadView() {
        view = NSView()
        let stack = NSStackView()
        stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([stack.topAnchor.constraint(equalTo: view.topAnchor, constant: 16),
                                     stack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 20),
                                     stack.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20),
                                     stack.bottomAnchor.constraint(lessThanOrEqualTo: view.bottomAnchor, constant: -20)])
        func fill(_ v: NSView) { stack.addArrangedSubview(v); v.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true }
        if let summary = section.summary { fill(secondary(summary)) }
        if section == .general { fill(enabledBox()) }
        else { fill(secondary("Параметри цього розділу з'являться в наступних версіях. Поки що користуйтеся меню UaSwitch у рядку меню.")) }
    }

    private func secondary(_ text: String) -> NSTextField {
        let l = NSTextField(wrappingLabelWithString: text)
        l.textColor = .secondaryLabelColor; l.isSelectable = false
        l.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return l
    }

    private func enabledBox() -> NSBox {
        let title = NSTextField(labelWithString: "UaSwitch увімкнено")
        let note = secondary("Вимкнений UaSwitch нічого не виправляє, а гарячі клавіші не діють.")
        note.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        let toggle = NSSwitch()
        toggle.target = self; toggle.action = #selector(toggleEnabled(_:))
        toggle.identifier = NSUserInterfaceItemIdentifier("enabled")
        toggle.setAccessibilityLabel("UaSwitch увімкнено")
        enabledSwitch = toggle
        let box = NSBox(), content = NSView()
        box.titlePosition = .noTitle; box.contentViewMargins = NSSize(width: 12, height: 10)
        for v in [title, note, toggle] as [NSView] { v.translatesAutoresizingMaskIntoConstraints = false; content.addSubview(v) }
        NSLayoutConstraint.activate([
            title.topAnchor.constraint(equalTo: content.topAnchor), title.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            note.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 3), note.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            note.bottomAnchor.constraint(equalTo: content.bottomAnchor), note.trailingAnchor.constraint(equalTo: toggle.leadingAnchor, constant: -16),
            toggle.trailingAnchor.constraint(equalTo: content.trailingAnchor), toggle.centerYAnchor.constraint(equalTo: content.centerYAnchor),
            title.trailingAnchor.constraint(lessThanOrEqualTo: toggle.leadingAnchor, constant: -16)])
        box.contentView = content
        sync()
        return box
    }

    @objc private func toggleEnabled(_ s: NSSwitch) { controller.set(\.paused, s.state == .off) }
    /// Стан елементів завжди читається з `Monitor`.
    func sync() { enabledSwitch?.state = controller.monitor.paused ? .off : .on }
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
    static let size = NSSize(width: 780, height: 560)

    private let controller: SettingsController
    let sidebar = SidebarViewController()
    private let detail = DetailViewController()
    private(set) var pane: PaneViewController?
    private(set) var window: NSWindow?

    init(controller: SettingsController) {
        self.controller = controller
        super.init()
        controller.addObserver { [weak self] in self?.pane?.sync() }
    }

    @objc func show() {
        if window == nil { build() }
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        if window!.isMiniaturized { window!.deminiaturize(nil) }
        window!.makeKeyAndOrderFront(nil)
        pane?.sync()
    }

    private func build() {
        NSApp.mainMenu = buildMainMenu(settingsTarget: self, settingsAction: #selector(show))
        let split = NSSplitViewController()
        let side = NSSplitViewItem(sidebarWithViewController: sidebar)
        side.minimumThickness = 220; side.maximumThickness = 280; side.canCollapse = false
        let main = NSSplitViewItem(viewController: detail)
        main.minimumThickness = 460
        main.titlebarSeparatorStyle = .none
        split.addSplitViewItem(side); split.addSplitViewItem(main)

        let w = NSWindow(contentRect: NSRect(origin: .zero, size: Self.size), styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.delegate = self
        w.contentViewController = split
        let toolbar = NSToolbar(identifier: "settings")
        toolbar.delegate = self; toolbar.displayMode = .iconOnly
        w.toolbar = toolbar
        w.toolbarStyle = .unified
        w.contentMinSize = Self.size
        w.setContentSize(Self.size)
        w.center()
        window = w
        sidebar.onSelect = { [weak self] in self?.showPane($0) }
        _ = sidebar.view
        sidebar.select(.general)
        if pane == nil { showPane(.general) }
    }

    private func showPane(_ section: SettingsSection) {
        let p = PaneViewController(section, controller: controller)
        pane = p
        detail.show(p)
        window?.title = section.title
    }

    func windowWillClose(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        // Повертаємо фокус попередній програмі: інакше UaSwitch лишився б «активним» без вікна й не виправляв би набране (`ownUIActive`).
        NSApp.hide(nil)
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { [.sidebarTrackingSeparator] }
    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { [.sidebarTrackingSeparator] }
}

/// Підключення вікна до меню-бару (те саме в застосунку й у `--uitest`).
@discardableResult
func attachSettingsWindow(_ t: Target) -> SettingsWindowController {
    let w = SettingsWindowController(controller: t.controller)
    t.openSettings = { w.show() }
    t.monitor.ownUIActive = { NSApp.isActive }
    return w
}
