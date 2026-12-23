import Cocoa

/// Програма для показу: зберігається лише `id` (bundle ID), назва й значок беруться із системи.
struct AppInfo {
    let id: String, name: String, icon: NSImage, installed: Bool

    static func system(_ id: String) -> AppInfo {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else {
            return AppInfo(id: id, name: id, icon: NSWorkspace.shared.icon(for: .applicationBundle), installed: false)
        }
        let name = FileManager.default.displayName(atPath: url.path)
        return AppInfo(id: id, name: name.hasSuffix(".app") ? String(name.dropLast(4)) : name, icon: NSWorkspace.shared.icon(forFile: url.path), installed: true)
    }
}

/// Запит на підтвердження дії.
struct Confirmation { let title: String, text: String, action: String }

extension SettingsEnvironment {
    /// bundle ID запущених програм зі значком у Dock, крім самої UaSwitch.
    static func systemRunningApps() -> [String] {
        NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }
            .compactMap { $0.bundleIdentifier }
    }
    static func systemChooseApps(_ window: NSWindow, _ done: @escaping ([URL]) -> Void) {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        panel.allowedContentTypes = [.applicationBundle]
        panel.allowsMultipleSelection = true; panel.canChooseDirectories = false
        panel.prompt = "Додати"
        panel.beginSheetModal(for: window) { done($0 == .OK ? panel.urls : []) }
    }
    static func systemConfirm(_ window: NSWindow, _ c: Confirmation, _ done: @escaping (Bool) -> Void) {
        let alert = NSAlert()
        alert.messageText = c.title; alert.informativeText = c.text
        alert.addButton(withTitle: c.action); alert.addButton(withTitle: "Скасувати")
        alert.buttons[1].keyEquivalent = "\u{1b}"
        alert.beginSheetModal(for: window) { done($0 == .alertFirstButtonReturn) }
    }
}

extension SettingsEnvironment {
    static func systemChooseLayout(_ window: NSWindow, _ names: [String], _ done: @escaping (AppLanguages.Mode?) -> Void) {
        let alert = NSAlert()
        alert.messageText = names.count == 1 ? "Яку розкладку вмикати для «\(names[0])»?" : "Яку розкладку вмикати для вибраних програм?"
        if names.count > 1 { alert.informativeText = names.joined(separator: ", ") }
        for title in ["Українська", "Англійська", "Скасувати"] { alert.addButton(withTitle: title) }
        alert.buttons[2].keyEquivalent = "\u{1b}"
        alert.beginSheetModal(for: window) { done($0 == .alertFirstButtonReturn ? .ua : ($0 == .alertSecondButtonReturn ? .en : nil)) }
    }
}

/// Таблиця, у якій Delete та «Правка → Видалити» прибирають вибрані рядки.
final class ListTableView: NSTableView {
    var onDelete: () -> Void = {}
    @objc func delete(_ sender: Any?) { onDelete() }
    override func keyDown(with e: NSEvent) {
        if e.keyCode == 51 || e.keyCode == 117 { onDelete() } else { super.keyDown(with: e) }
    }
}

/// «Програми-винятки» й «Розкладки програм»: системна таблиця з кнопками «+» і «−». Дані — з `Monitor`, зміни — через `SettingsController`.
final class ListPaneViewController: PaneViewController, NSTableViewDataSource, NSTableViewDelegate {
    struct Row { let app: AppInfo, note: String?, mode: AppLanguages.Mode? }

    let table = ListTableView()
    let addButton = NSButton(image: NSImage(named: NSImage.addTemplateName)!, target: nil, action: nil)
    let removeButton = NSButton(image: NSImage(named: NSImage.removeTemplateName)!, target: nil, action: nil)
    let emptyLabel = NSTextField(wrappingLabelWithString: "")
    let message = NSTextField(wrappingLabelWithString: "")
    private(set) var rows: [Row] = []
    private var isLayouts: Bool { section == .appLayouts }

    override func loadView() {
        view = NSView()
        let summary = secondary(section.summary ?? "")
        let scroll = NSScrollView()
        scroll.documentView = table; scroll.hasVerticalScroller = true; scroll.autohidesScrollers = true; scroll.borderType = .bezelBorder

        let app = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("app"))
        app.title = "Програма"; app.resizingMask = .autoresizingMask; app.minWidth = 200
        table.addTableColumn(app)
        if isLayouts {
            let mode = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("mode"))
            mode.title = "Розкладка"; mode.width = 160; mode.minWidth = 160; mode.maxWidth = 160
            table.addTableColumn(mode)
        } else { table.headerView = nil }
        table.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        table.rowHeight = 40
        table.allowsMultipleSelection = true
        table.dataSource = self; table.delegate = self
        table.setAccessibilityLabel(section.title)
        table.onDelete = { [weak self] in self?.removeSelected() }

        for (button, label, action) in [(addButton, "Додати програму", #selector(addClicked)), (removeButton, "Видалити вибране", #selector(removeClicked))] {
            button.bezelStyle = .smallSquare; button.target = self; button.action = action
            button.setAccessibilityLabel(label); button.toolTip = label
            button.widthAnchor.constraint(equalToConstant: 28).isActive = true; button.heightAnchor.constraint(equalToConstant: 24).isActive = true
        }
        let footer = NSStackView(views: [addButton, removeButton])
        footer.spacing = -1

        emptyLabel.stringValue = (isLayouts ? "Правил немає: усі програми в автоматичному режимі" : "Список порожній") + "\nНатисніть «+», щоб додати програму."
        emptyLabel.textColor = .secondaryLabelColor; emptyLabel.alignment = .center; emptyLabel.isSelectable = false
        emptyLabel.identifier = NSUserInterfaceItemIdentifier("empty")
        message.textColor = .secondaryLabelColor; message.isSelectable = false
        message.font = .systemFont(ofSize: NSFont.smallSystemFontSize)

        var views: [NSView] = [summary, scroll, footer, message, emptyLabel]
        var restore: ActionButton?
        if !isLayouts {
            let b = ActionButton.make("Відновити стандартний список…") { [weak self] in self?.confirmRestore() }
            buttons["restoreExcluded"] = b; restore = b; views.append(b)
        }
        for v in views { v.translatesAutoresizingMaskIntoConstraints = false; view.addSubview(v) }
        NSLayoutConstraint.activate([
            summary.topAnchor.constraint(equalTo: view.topAnchor, constant: 16),
            summary.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 20), summary.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20),
            scroll.topAnchor.constraint(equalTo: summary.bottomAnchor, constant: 12),
            scroll.leadingAnchor.constraint(equalTo: summary.leadingAnchor), scroll.trailingAnchor.constraint(equalTo: summary.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: footer.topAnchor, constant: -10),
            footer.leadingAnchor.constraint(equalTo: summary.leadingAnchor), footer.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -18),
            message.leadingAnchor.constraint(equalTo: footer.trailingAnchor, constant: 10), message.centerYAnchor.constraint(equalTo: footer.centerYAnchor),
            message.trailingAnchor.constraint(lessThanOrEqualTo: restore?.leadingAnchor ?? summary.trailingAnchor, constant: -10),
            emptyLabel.centerXAnchor.constraint(equalTo: scroll.centerXAnchor), emptyLabel.centerYAnchor.constraint(equalTo: scroll.centerYAnchor),
            emptyLabel.widthAnchor.constraint(equalTo: scroll.widthAnchor, constant: -40)])
        if let restore {
            NSLayoutConstraint.activate([restore.trailingAnchor.constraint(equalTo: summary.trailingAnchor), restore.centerYAnchor.constraint(equalTo: footer.centerYAnchor)])
        }
        syncers.append { [weak self] in self?.reload() }
        sync()
    }

    private func reload() {
        let selected = Set(table.selectedRowIndexes.map { rows[$0].app.id.lowercased() })
        if isLayouts {
            rows = monitor.appLanguages.map.map { key, mode in
                let id = monitor.appLanguages.names[key] ?? key, info = env.appInfo(id)
                var notes: [String] = []
                if !info.installed { notes.append("Не встановлена") }
                if monitor.excluded.contains(id) { notes.append("Правило не діє: програма-виняток") }
                return Row(app: info, note: notes.isEmpty ? nil : notes.joined(separator: " · "), mode: mode)
            }
        } else {
            rows = monitor.excluded.list.map { let info = env.appInfo($0); return Row(app: info, note: info.installed ? nil : "Не встановлена", mode: nil) }
        }
        rows.sort { a, b in
            if a.app.installed != b.app.installed { return a.app.installed }
            return a.app.name.localizedStandardCompare(b.app.name) == .orderedAscending
        }
        table.reloadData()
        table.selectRowIndexes(IndexSet(rows.indices.filter { selected.contains(rows[$0].app.id.lowercased()) }), byExtendingSelection: false)
        emptyLabel.isHidden = !rows.isEmpty
        updateFooter()
    }

    private func updateFooter() { removeButton.isEnabled = !table.selectedRowIndexes.isEmpty }
    func tableViewSelectionDidChange(_ n: Notification) { updateFooter() }
    func numberOfRows(in t: NSTableView) -> Int { rows.count }

    func tableView(_ t: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
        let r = rows[row]
        if column?.identifier.rawValue == "mode" { return modeCell(r) }
        let cell = NSTableCellView()
        let icon = NSImageView(image: r.app.icon)
        let name = NSTextField(labelWithString: r.app.name)
        name.lineBreakMode = .byTruncatingMiddle
        let texts = NSStackView(views: [name])
        texts.orientation = .vertical; texts.alignment = .leading; texts.spacing = 0
        if let note = r.note {
            let n = NSTextField(labelWithString: note)
            n.font = .systemFont(ofSize: NSFont.smallSystemFontSize); n.textColor = .secondaryLabelColor; n.lineBreakMode = .byTruncatingTail
            texts.addArrangedSubview(n)
        }
        for v in [name] + texts.arrangedSubviews { v.setContentCompressionResistancePriority(.defaultLow, for: .horizontal) }
        for v in [icon, texts] as [NSView] { v.translatesAutoresizingMaskIntoConstraints = false; cell.addSubview(v) }
        cell.imageView = icon; cell.textField = name
        cell.toolTip = r.app.id
        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 4), icon.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 24), icon.heightAnchor.constraint(equalToConstant: 24),
            texts.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 8), texts.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            texts.trailingAnchor.constraint(lessThanOrEqualTo: cell.trailingAnchor, constant: -4)])
        return cell
    }

    private func modeCell(_ r: Row) -> NSView {
        let popup = NSPopUpButton()
        for (title, code) in [("Українська", "UA"), ("Англійська", "EN")] { popup.addItem(withTitle: title); popup.lastItem?.representedObject = code }
        popup.menu?.addItem(.separator())
        popup.addItem(withTitle: "Автоматично"); popup.lastItem?.representedObject = ""
        popup.selectItem(at: r.mode == .en ? 1 : 0)
        popup.identifier = NSUserInterfaceItemIdentifier(r.app.id)
        popup.setAccessibilityLabel("Розкладка для \(r.app.name)")
        popup.target = self; popup.action = #selector(modeChosen(_:))
        let cell = NSView()
        popup.translatesAutoresizingMaskIntoConstraints = false; cell.addSubview(popup)
        NSLayoutConstraint.activate([popup.leadingAnchor.constraint(equalTo: cell.leadingAnchor), popup.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -4),
                                     popup.centerYAnchor.constraint(equalTo: cell.centerYAnchor)])
        return cell
    }

    /// «Автоматично» — це відсутність правила: рядок зникає.
    @objc private func modeChosen(_ p: NSPopUpButton) {
        guard let id = p.identifier?.rawValue, let code = p.selectedItem?.representedObject as? String else { return }
        controller.setAppLanguage(id, AppLanguages.Mode(rawValue: code))
    }

    // MARK: додавання й видалення

    @objc private func addClicked() { makeAddMenu().popUp(positioning: nil, at: NSPoint(x: 0, y: addButton.bounds.height + 4), in: addButton) }
    @objc private func removeClicked() { removeSelected() }

    private func isListed(_ id: String) -> Bool { isLayouts ? monitor.appLanguages.mode(for: id) != nil : monitor.excluded.contains(id) }

    /// Запущені програми (уже додані позначені й недоступні) та вибір будь-якої встановленої.
    func makeAddMenu() -> NSMenu {
        let menu = NSMenu(); menu.autoenablesItems = false
        let header = NSMenuItem(title: "Запущені програми", action: nil, keyEquivalent: ""); header.isEnabled = false; menu.addItem(header)
        var seen = Set<String>()
        let apps = env.runningApps().filter { seen.insert($0.lowercased()).inserted }.map(env.appInfo)
        for app in apps.sorted(by: { $0.name.localizedStandardCompare($1.name) == .orderedAscending }) {
            let mi = NSMenuItem(title: app.name, action: #selector(addFromMenu(_:)), keyEquivalent: "")
            mi.target = self; mi.representedObject = app.id
            let image = app.icon.copy() as! NSImage; image.size = NSSize(width: 16, height: 16); mi.image = image
            if isListed(app.id) { mi.state = .on; mi.isEnabled = false }
            else if isLayouts { // розкладку вибирають одразу; закрите меню правила не створює
                let sub = NSMenu(); sub.autoenablesItems = false
                for (title, code) in [("Українська", "UA"), ("Англійська", "EN")] {
                    let item = NSMenuItem(title: title, action: #selector(addFromMenu(_:)), keyEquivalent: ""); item.target = self; item.representedObject = [app.id, code]; sub.addItem(item)
                }
                mi.action = nil; mi.submenu = sub
            }
            menu.addItem(mi)
        }
        menu.addItem(.separator())
        let other = NSMenuItem(title: "Вибрати програму…", action: #selector(chooseApp), keyEquivalent: ""); other.target = self; menu.addItem(other)
        return menu
    }

    @objc private func addFromMenu(_ mi: NSMenuItem) {
        if let pair = mi.representedObject as? [String] { add([pair[0]], mode: AppLanguages.Mode(rawValue: pair[1])) }
        else if let id = mi.representedObject as? String { add([id]) }
    }

    @objc private func chooseApp() {
        guard let window = view.window else { return }
        env.chooseApps(window) { [weak self] urls in
            guard let self, !urls.isEmpty else { return }
            var ids: [String] = [], unknown: [String] = []
            for u in urls { if let id = Bundle(url: u)?.bundleIdentifier { ids.append(id) } else { unknown.append(u.deletingPathExtension().lastPathComponent) } }
            let finish = { (mode: AppLanguages.Mode?) in
                self.add(ids, mode: mode)
                if !unknown.isEmpty { self.message.stringValue = "Без ідентифікатора, не додано: \(unknown.joined(separator: ", "))" }
            }
            let new = ids.filter { !self.isListed($0) }
            if self.isLayouts && !new.isEmpty {
                self.env.chooseLayout(window, new.map { self.env.appInfo($0).name }) { if let mode = $0 { finish(mode) } } // «Скасувати» — нічого не змінюємо
            } else { finish(nil) }
        }
    }

    /// Дублікати не створюються: уже наявну програму лише виділяємо, її правило не змінюється. Без вибраної розкладки правило не створюється.
    func add(_ ids: [String], mode: AppLanguages.Mode? = nil) {
        message.stringValue = ""
        for id in ids where !isListed(id) {
            if !isLayouts { controller.setExcluded(id, true) } else if let mode { controller.setAppLanguage(id, mode) }
        }
        let wanted = Set(ids.map { $0.lowercased() })
        let found = IndexSet(rows.indices.filter { wanted.contains(rows[$0].app.id.lowercased()) })
        table.selectRowIndexes(found, byExtendingSelection: false)
        if let first = found.first { table.scrollRowToVisible(first) }
    }

    func removeSelected() {
        let ids = table.selectedRowIndexes.map { rows[$0].app.id }
        for id in ids {
            if isLayouts { controller.setAppLanguage(id, nil) } else { controller.setExcluded(id, false) }
        }
    }

    private func confirmRestore() {
        guard let window = view.window else { return }
        env.confirm(window, Confirmation(title: "Відновити стандартний список?", text: "Додані вами програми буде прибрано зі списку, а стандартні — повернуто.", action: "Відновити")) { [weak self] ok in
            if ok { self?.controller.resetExcluded() }
        }
    }
}
