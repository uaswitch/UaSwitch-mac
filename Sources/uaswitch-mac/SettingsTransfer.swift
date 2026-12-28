import Cocoa

extension SettingsEnvironment {
    static func systemChooseImportFile(_ window: NSWindow, _ done: @escaping (URL?) -> Void) {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false; panel.canChooseDirectories = false
        panel.prompt = "Переглянути"
        panel.beginSheetModal(for: window) { done($0 == .OK ? panel.url : nil) }
    }
    static func systemChooseExportFile(_ window: NSWindow, _ name: String, _ done: @escaping (URL?) -> Void) {
        let panel = NSSavePanel()
        // Без `allowedContentTypes`: тип `.uaswitch` системі невідомий, і панель дописувала розширення вдруге
        panel.nameFieldStringValue = name
        panel.beginSheetModal(for: window) { done($0 == .OK ? panel.url : nil) }
    }
}

/// «Імпорт і експорт» (M7.7). Уся робота з файлами — у `Transfer`; тут вибір файлу, перегляд і підтвердження.
final class DataPaneViewController: PaneViewController {
    static let exportName = "UaSwitch-налаштування.\(Transfer.fileExtension)"

    let previewLabel = NSTextField(wrappingLabelWithString: "")
    let status = NoticeView()
    let warning = NoticeView()
#if UASWITCH_QA
    var statusLabel: NSTextField { status.label }
    var warningLabel: NSTextField { warning.label }
    var warningShown: Bool { previewShown && !warning.isHidden }
#endif
    private let previewArea = NSStackView()
    private let statusArea = NSStackView()
    private var pending: (url: URL, package: Transfer.Package)?
    private var revealed: URL?
    /// Групи «Експорт», «Імпорт», «Скидання»: під час перегляду сховані, щоб зміни й кнопки були на видноті.
    private var groups: [NSView] = []
    var previewShown: Bool { !previewArea.isHidden }
#if UASWITCH_QA
    var statusShown: Bool { !statusArea.isHidden }
    var statusIsError: Bool { status.kind == .error }
#endif

    private func button(_ id: String, _ title: String, _ run: @escaping () -> Void) -> ActionButton {
        let b = ActionButton.make(title, run)
        buttons[id] = b
        return b
    }

    override func build() {
        fill(secondary(section.summary ?? ""))
        group("Експорт", [row("Зберегти у файл", "Налаштування, програми, слова-винятки, примусове виправлення й автозаміна. Формат той самий, що у Windows. Файл містить ваші слова й тексти скорочень.",
                               [button("export", "Експортувати…") { [weak self] in self?.chooseExport() }])])
        group("Імпорт", [row("Відновити з файлу", "Спершу показується, що зміниться. Списки з файлу замінюють поточні; перед цим створюється резервна копія.",
                              [button("import", "Імпортувати…") { [weak self] in self?.chooseImport() }])])

        let reveal = button("reveal", "Показати файл") { [weak self] in if let u = self?.revealed { self?.env.revealFile(u) } }
        reveal.setContentCompressionResistancePriority(.required, for: .horizontal)
        statusArea.orientation = .horizontal; statusArea.alignment = .centerY; statusArea.spacing = 8; statusArea.distribution = .fill
        for v in [status, reveal] as [NSView] { statusArea.addArrangedSubview(v) }
        statusArea.isHidden = true
        fill(statusArea)

        previewLabel.isSelectable = false
        previewLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let apply = button("apply", "Імпортувати") { [weak self] in self?.apply() }
        let cancel = button("cancel", "Скасувати") { [weak self] in self?.discard() }
        let actions = NSStackView(views: [apply, cancel])
        let list = NSStackView()
        list.orientation = .vertical; list.alignment = .leading
        list.addArrangedSubview(previewLabel); previewLabel.widthAnchor.constraint(equalTo: list.widthAnchor).isActive = true
        let changes = framed(list)
        previewArea.orientation = .vertical; previewArea.alignment = .leading; previewArea.spacing = 6
        // Кнопки — над змінами: довгий список не виштовхує їх за край вікна
        for v in [heading("Попередній перегляд"), warning, actions, changes] { previewArea.addArrangedSubview(v) }
        warning.widthAnchor.constraint(equalTo: previewArea.widthAnchor).isActive = true
        changes.widthAnchor.constraint(equalTo: previewArea.widthAnchor).isActive = true
        previewArea.isHidden = true
        fill(previewArea)

        group("Скидання", [row("Скинути налаштування", "Стандартні значення налаштувань, гарячих клавіш і списків програм. Слова-винятки, примусове виправлення й автозаміна не видаляються.",
                                [button("reset", "Скинути…") { [weak self] in self?.confirmReset() }])])
        groups = (previewArea.superview as? NSStackView)?.arrangedSubviews.filter { $0 is SettingsGroup } ?? []
        // Списки могли змінитися, поки перегляд на екрані
        syncers.append { [weak self] in self?.showPreview() }
    }

    override func windowClosed() { discard(); statusArea.isHidden = true }

    private func report(_ text: String, _ kind: NoticeView.Kind = .success, file: URL? = nil) {
        revealed = file
        buttons["reveal"]?.isHidden = file == nil
        statusArea.isHidden = false
        status.show(text, kind)
    }

    private func chooseExport() {
        guard let window = view.window else { return }
        env.chooseExportFile(window, Self.exportName) { [weak self] url in if let url { self?.export(to: url) } }
    }

    private func export(to url: URL) {
        do {
            let text = try Transfer.export(monitor, windowsLines: controller.windowsLines)
            guard FileStamp.write(text, to: url) else { throw Transfer.Failure("Не вдалося зберегти файл \(url.lastPathComponent).") }
            report("Збережено: \(url.lastPathComponent).", file: url)
        } catch { report((error as? Transfer.Failure)?.text ?? error.localizedDescription, .error) }
    }

    private func chooseImport() {
        guard let window = view.window else { return }
        env.chooseImportFile(window) { [weak self] url in if let url { self?.load(url) } }
    }

    private func load(_ url: URL) {
        discard(); statusArea.isHidden = true
        do {
            pending = (url, try Transfer.read(url, currentKeys: monitor.toolKeys))
            showPreview()
        } catch { report((error as? Transfer.Failure)?.text ?? error.localizedDescription, .error) }
    }

    private func discard() {
        pending = nil; previewArea.isHidden = true
        groups.forEach { $0.isHidden = false }
    }

    private func showPreview() {
        guard let pending else { return }
        let p = Transfer.preview(pending.package, monitor)
        var lines = ["Файл: \(pending.url.lastPathComponent)"]
        func some(_ items: [String]) -> String { items.prefix(6).joined(separator: ", ") + (items.count > 6 ? " і ще \(items.count - 6)" : "") }
        if p.isEmpty { lines.append("Змін немає: налаштування та списки вже такі самі.") }
        if !p.settings.isEmpty { lines.append("\nНалаштування:\n" + p.settings.joined(separator: "\n")) }
        for c in p.lists {
            var part = ["\n\(c.title):"]
            if !c.added.isEmpty { part.append("Додати (\(c.added.count)): \(some(c.added))") }
            if !c.changed.isEmpty { part.append("Змінити (\(c.changed.count)): \(some(c.changed))") }
            if !c.removed.isEmpty { part.append("Видалити (\(c.removed.count)): \(some(c.removed))") }
            lines.append(part.joined(separator: "\n"))
        }
        if !pending.package.warnings.isEmpty { lines.append("\nЗверніть увагу:\n" + pending.package.warnings.joined(separator: "\n")) }
        let windows = pending.package.values.windowsLines.count
        if windows > 0 { lines.append("\nПараметрів лише для Windows: \(windows). На macOS вони не діють, але потраплять у наступний експорт.") }
        previewLabel.stringValue = lines.joined(separator: "\n")
        warning.show(p.listWarnings.joined(separator: "\n"), .warning)
        buttons["apply"]?.isEnabled = !p.isEmpty
        groups.forEach { $0.isHidden = true }
        previewArea.isHidden = false
        scroll.contentView.scroll(to: .zero); scroll.reflectScrolledClipView(scroll.contentView)
    }

    private func apply() {
        guard let package = pending?.package else { return }
        discard()
        do {
            let copy = try Transfer.apply(package, to: controller)
            var text = "Імпортовано. Попередній стан збережено в резервній копії \(copy.lastPathComponent)."
            let busy = controller.hotkeyFailures.map { "⌃⌥\(monitor.toolKeys.label($0))" }
            if !busy.isEmpty { text += " Недоступні сполучення: \(busy.joined(separator: ", ")) — див. «Гарячі клавіші»." }
            report(text, busy.isEmpty ? .success : .warning, file: copy)
        } catch { report((error as? Transfer.Failure)?.text ?? error.localizedDescription, .error) }
    }

    private func confirmReset() {
        guard let window = view.window else { return }
        let c = Confirmation(title: "Скинути налаштування?", text: "Налаштування, гарячі клавіші та списки програм стануть стандартними. Слова-винятки, примусове виправлення й автозаміна залишаться.", action: "Скинути")
        env.confirm(window, c) { [weak self] ok in
            guard ok, let self else { return }
            self.discard()
            do {
                let copy = try Transfer.backup(self.monitor, windowsLines: self.controller.windowsLines)
                self.controller.reset()
                self.report("Налаштування скинуто. Попередні — у резервній копії \(copy.lastPathComponent).", file: copy)
            } catch { self.report((error as? Transfer.Failure)?.text ?? error.localizedDescription, .error) }
        }
    }
}
