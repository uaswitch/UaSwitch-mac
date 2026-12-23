import Cocoa

/// Перевірка введеного в редакторі; `nil` — можна зберігати. `editing` — запис, який змінюють (із собою не порівнюється).
enum EntryRules {
    static func wordProblem(_ input: String, existing: [String], editing: String?) -> String? {
        let w = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let n = WordList.norm(w)
        if n.isEmpty { return "Введіть слово." }
        if w.contains(where: \.isWhitespace) { return "Лише одне слово без пробілів." }
        if w.hasPrefix("#") { return "Слово не може починатися з «#»: такий рядок у файлі є коментарем." }
        if existing.contains(n), n != editing { return "Таке слово вже є у списку." }
        return nil
    }

    static func abbreviationProblem(_ input: String, text: String, existing: [String], editing: String?) -> String? {
        let k = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let same = editing.map { $0 == k } ?? false // незмінене скорочення (зокрема з Windows) не перевіряється повторно
        if k.isEmpty { return "Введіть скорочення." }
        if !same {
            if k.contains(where: \.isWhitespace) { return "Скорочення не може містити пробілів." }
            if k.hasPrefix("#") { return "Скорочення не може починатися з «#»: такий рядок у файлі є коментарем." }
            if let last = k.last, AutoReplace.trailPunct.contains(last) { return "Скорочення не може закінчуватися розділовим знаком." }
            if k.lowercased() != editing?.lowercased(), existing.contains(where: { $0.lowercased() == k.lowercased() }) { return "Таке скорочення вже є у списку." }
        }
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "Введіть текст заміни." }
        return nil
    }
}

/// Аркуш додавання й редагування: слово або «скорочення + багаторядковий текст». Не закривається, доки не вдалося зберегти,
/// тож введене не губиться.
final class EntryEditorController: NSViewController, NSTextFieldDelegate {
    static let macros: [(title: String, code: String)] = [("Дата — {дата}", "{дата}"), ("Час — {час}", "{час}"), ("Буфер обміну — {буфер}", "{буфер}")]

    let keyField = NSTextField()
    let textView: NSTextView?
    let macroButton = NSPopUpButton(frame: .zero, pullsDown: true)
    let errorLabel = NSTextField(wrappingLabelWithString: "")
    private(set) var saveButton = NSButton()
    private(set) var cancelButton = NSButton()
    private let heading: String
    private let textScroll: NSScrollView?
    /// Повертає пояснення, чому не збережено; `nil` — збережено.
    private let save: (String, String) -> String?
    var onClose: () -> Void = {}

    init(heading: String, multiline: Bool, key: String, text: String, save: @escaping (String, String) -> String?) {
        self.heading = heading; self.save = save
        if multiline {
            let scroll = NSTextView.scrollableTextView()
            textScroll = scroll; textView = scroll.documentView as? NSTextView
        } else { textScroll = nil; textView = nil }
        super.init(nibName: nil, bundle: nil)
        keyField.stringValue = key
        textView?.string = text
    }
    required init?(coder: NSCoder) { fatalError("вікно створюється лише кодом") }

    override func loadView() {
        view = NSView()
        let title = NSTextField(labelWithString: heading)
        title.font = .boldSystemFont(ofSize: NSFont.systemFontSize)
        keyField.setAccessibilityLabel(textView == nil ? "Слово" : "Скорочення")
        keyField.delegate = self
        keyField.isAutomaticTextCompletionEnabled = false
        errorLabel.textColor = .systemRed; errorLabel.isSelectable = false
        errorLabel.font = .systemFont(ofSize: NSFont.smallSystemFontSize)

        var rows: [NSView] = [title, NSTextField(labelWithString: textView == nil ? "Слово:" : "Скорочення:"), keyField]
        if let textView, let textScroll {
            textScroll.borderType = .bezelBorder
            textView.isRichText = false; textView.allowsUndo = true
            textView.font = .systemFont(ofSize: NSFont.systemFontSize)
            textView.textContainerInset = NSSize(width: 2, height: 4)
            // Текст має зберегтися саме таким, яким його ввели: без «розумних» лапок, тире й автозаміни системи.
            textView.isAutomaticQuoteSubstitutionEnabled = false; textView.isAutomaticDashSubstitutionEnabled = false
            textView.isAutomaticTextReplacementEnabled = false; textView.isAutomaticSpellingCorrectionEnabled = false
            textView.setAccessibilityLabel("Текст заміни")
            textScroll.heightAnchor.constraint(equalToConstant: 150).isActive = true

            macroButton.addItem(withTitle: "Вставити змінну")
            for m in Self.macros { macroButton.addItem(withTitle: m.title); macroButton.lastItem?.representedObject = m.code }
            macroButton.target = self; macroButton.action = #selector(insertMacro)
            let hint = NSTextField(wrappingLabelWithString: "Змінні підставляються в момент заміни. Скорочення краще починати з крапки, наприклад «.зп».")
            hint.textColor = .secondaryLabelColor; hint.isSelectable = false; hint.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
            rows += [NSTextField(labelWithString: "Текст заміни:"), textScroll, macroButton, hint]
        }
        rows.append(errorLabel)

        saveButton = NSButton(title: "Зберегти", target: self, action: #selector(saveClicked))
        saveButton.keyEquivalent = "\r"
        cancelButton = NSButton(title: "Скасувати", target: self, action: #selector(cancelClicked))
        cancelButton.keyEquivalent = "\u{1b}"
        let buttons = NSStackView(views: [cancelButton, saveButton])

        let stack = NSStackView(views: rows)
        stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 6
        stack.setCustomSpacing(14, after: title)
        for v in [stack, buttons] { v.translatesAutoresizingMaskIntoConstraints = false; view.addSubview(v) }
        var constraints = [
            view.widthAnchor.constraint(equalToConstant: 440),
            stack.topAnchor.constraint(equalTo: view.topAnchor, constant: 20),
            stack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 20), stack.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20),
            buttons.topAnchor.constraint(equalTo: stack.bottomAnchor, constant: 12),
            buttons.trailingAnchor.constraint(equalTo: stack.trailingAnchor), buttons.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -20)]
        for v in rows where v !== title && v !== macroButton { constraints.append(v.widthAnchor.constraint(equalTo: stack.widthAnchor)) }
        NSLayoutConstraint.activate(constraints)
        errorLabel.isHidden = true
    }

    override func viewDidAppear() { super.viewDidAppear(); view.window?.makeFirstResponder(keyField) }

    func controlTextDidChange(_ n: Notification) { errorLabel.isHidden = true }

    @objc private func insertMacro() {
        guard let textView, let code = macroButton.selectedItem?.representedObject as? String else { return }
        view.window?.makeFirstResponder(textView)
        textView.insertText(code, replacementRange: textView.selectedRange())
    }

    @objc private func saveClicked() {
        if let problem = save(keyField.stringValue, textView?.string ?? "") {
            errorLabel.stringValue = problem; errorLabel.isHidden = false
            NSAccessibility.post(element: errorLabel, notification: .valueChanged)
        } else { close() }
    }
    @objc private func cancelClicked() { close() }

    private func close() {
        guard let sheet = view.window else { return }
        sheet.sheetParent?.endSheet(sheet)
        onClose()
    }
}

/// «Слова-винятки», «Примусове виправлення розкладки», «Автозаміна»: таблиця з пошуком і редактором. Дані й запис — лише
/// `WordList` / `AutoReplace`; тут власної копії, крім показаних рядків, немає.
final class WordsPaneViewController: PaneViewController, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate {
    struct Row: Equatable { let key: String, text: String }

    static let saveFailed = "Не вдалося зберегти файл. Зміни не застосовано."
    static let readFailed = "Файл не читається (потрібне кодування UTF-8). Зміни вимкнено, щоб не втратити дані."

    let table = ListTableView()
    let search = NSSearchField()
    let addButton = NSButton(image: NSImage(named: NSImage.addTemplateName)!, target: nil, action: nil)
    let removeButton = NSButton(image: NSImage(named: NSImage.removeTemplateName)!, target: nil, action: nil)
    let emptyLabel = NSTextField(wrappingLabelWithString: "")
    let message = NSTextField(wrappingLabelWithString: "")
    private(set) var editButton: ActionButton!
    private(set) var editor: EntryEditorController?
    private(set) var rows: [Row] = []
    private var shownVersion = -1
    private var timer: Timer?

    private var isAuto: Bool { section == .autoReplace }
    private var list: WordList { section == .force ? monitor.force : monitor.exceptions }
    private var version: Int { isAuto ? monitor.replacements.version : list.version }
    private var unreadable: Bool { isAuto ? monitor.replacements.unreadable : list.unreadable }
    private var allRows: [Row] {
        isAuto ? monitor.replacements.all().map { Row(key: $0.key, text: $0.text) } : list.all.map { Row(key: $0, text: "") }
    }
    var fileURL: URL { isAuto ? monitor.replacements.url : list.url }

    deinit { timer?.invalidate() }

    override func loadView() {
        view = NSView()
        let summary = secondary(section.summary ?? "")
        let scroll = NSScrollView()
        scroll.documentView = table; scroll.hasVerticalScroller = true; scroll.autohidesScrollers = true; scroll.borderType = .bezelBorder

        search.placeholderString = "Пошук"; search.delegate = self
        search.setAccessibilityLabel("Пошук у списку «\(section.title)»")

        for (id, title, width) in isAuto ? [("key", "Скорочення", CGFloat(140)), ("text", "Текст заміни", 340)] : [("key", "Слово", 480)] {
            let c = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(id))
            c.title = title; c.width = width; c.minWidth = 120
            c.resizingMask = id == "key" && isAuto ? .userResizingMask : .autoresizingMask
            table.addTableColumn(c)
        }
        if !isAuto { table.headerView = nil }
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        table.allowsMultipleSelection = true
        table.dataSource = self; table.delegate = self
        table.target = self; table.doubleAction = #selector(rowDoubleClicked)
        table.setAccessibilityLabel(section.title)
        table.onDelete = { [weak self] in self?.removeSelected() }

        for (button, label, action) in [(addButton, isAuto ? "Додати скорочення" : "Додати слово", #selector(addClicked)), (removeButton, "Видалити вибране", #selector(removeClicked))] {
            button.bezelStyle = .smallSquare; button.target = self; button.action = action
            button.setAccessibilityLabel(label); button.toolTip = label
            button.widthAnchor.constraint(equalToConstant: 28).isActive = true; button.heightAnchor.constraint(equalToConstant: 24).isActive = true
        }
        let plusMinus = NSStackView(views: [addButton, removeButton])
        plusMinus.spacing = -1
        editButton = ActionButton.make("Змінити…") { [weak self] in self?.editSelected() }
        buttons["edit"] = editButton
        let reveal = ActionButton.make("Показати файл") { [weak self] in self?.revealFile() }
        buttons["reveal"] = reveal

        emptyLabel.textColor = .secondaryLabelColor; emptyLabel.alignment = .center; emptyLabel.isSelectable = false
        emptyLabel.identifier = NSUserInterfaceItemIdentifier("empty")
        message.textColor = .systemRed; message.isSelectable = false
        message.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        message.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        var views: [NSView] = [summary, search, scroll, plusMinus, editButton, reveal, message, emptyLabel]
        var toggleRow: (label: NSTextField, control: NSSwitch)?
        if isAuto {
            let label = NSTextField(labelWithString: "Замінювати скорочення")
            let control = makeSwitch("AutoReplace", "Замінювати скорочення")
            toggleRow = (label, control); views += [label, control]
        }
        for v in views { v.translatesAutoresizingMaskIntoConstraints = false; view.addSubview(v) }
        var constraints = [
            summary.topAnchor.constraint(equalTo: view.topAnchor, constant: 16),
            summary.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 20), summary.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20),
            search.leadingAnchor.constraint(equalTo: summary.leadingAnchor), search.trailingAnchor.constraint(equalTo: summary.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: search.bottomAnchor, constant: 8),
            scroll.leadingAnchor.constraint(equalTo: summary.leadingAnchor), scroll.trailingAnchor.constraint(equalTo: summary.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: message.topAnchor, constant: -6),
            message.leadingAnchor.constraint(equalTo: summary.leadingAnchor), message.trailingAnchor.constraint(equalTo: summary.trailingAnchor),
            message.bottomAnchor.constraint(equalTo: plusMinus.topAnchor, constant: -4),
            plusMinus.leadingAnchor.constraint(equalTo: summary.leadingAnchor), plusMinus.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -18),
            editButton.leadingAnchor.constraint(equalTo: plusMinus.trailingAnchor, constant: 10), editButton.centerYAnchor.constraint(equalTo: plusMinus.centerYAnchor),
            reveal.trailingAnchor.constraint(equalTo: summary.trailingAnchor), reveal.centerYAnchor.constraint(equalTo: plusMinus.centerYAnchor),
            emptyLabel.centerXAnchor.constraint(equalTo: scroll.centerXAnchor), emptyLabel.centerYAnchor.constraint(equalTo: scroll.centerYAnchor),
            emptyLabel.widthAnchor.constraint(equalTo: scroll.widthAnchor, constant: -40)]
        if let t = toggleRow {
            constraints += [
                t.control.topAnchor.constraint(equalTo: summary.bottomAnchor, constant: 10), t.control.trailingAnchor.constraint(equalTo: summary.trailingAnchor),
                t.label.leadingAnchor.constraint(equalTo: summary.leadingAnchor), t.label.centerYAnchor.constraint(equalTo: t.control.centerYAnchor),
                search.topAnchor.constraint(equalTo: t.control.bottomAnchor, constant: 10)]
        } else { constraints.append(search.topAnchor.constraint(equalTo: summary.bottomAnchor, constant: 12)) }
        NSLayoutConstraint.activate(constraints)

        syncers.append { [weak self] in self?.reload() }
        sync()
        // Зовнішні зміни файлу й слова, додані скасуванням, з'являються самі.
        let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.reloadIfChanged() }
        RunLoop.main.add(t, forMode: .common); timer = t
    }

    private func reloadIfChanged() {
        guard view.window?.isVisible == true, version != shownVersion else { return }
        reload()
    }

    private func reload() {
        let selected = Set(table.selectedRowIndexes.filter { $0 < rows.count }.map { rows[$0].key.lowercased() })
        let current = version
        if current != shownVersion { message.stringValue = "" }
        shownVersion = current
        let all = allRows, query = search.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        rows = query.isEmpty ? all : all.filter { $0.key.localizedCaseInsensitiveContains(query) || $0.text.localizedCaseInsensitiveContains(query) }
        table.reloadData()
        table.selectRowIndexes(IndexSet(rows.indices.filter { selected.contains(rows[$0].key.lowercased()) }), byExtendingSelection: false)
        if unreadable { message.stringValue = Self.readFailed }
        emptyLabel.stringValue = all.isEmpty ? "Список порожній\nНатисніть «+», щоб додати \(isAuto ? "скорочення" : "слово")." : "Нічого не знайдено"
        emptyLabel.isHidden = !rows.isEmpty
        updateFooter()
    }

    private func updateFooter() {
        addButton.isEnabled = !unreadable
        removeButton.isEnabled = !unreadable && !table.selectedRowIndexes.isEmpty
        editButton.isEnabled = !unreadable && table.selectedRowIndexes.count == 1
    }
    func tableViewSelectionDidChange(_ n: Notification) { updateFooter() }
    func controlTextDidChange(_ n: Notification) { if n.object as? NSSearchField === search { reload() } }
    func numberOfRows(in t: NSTableView) -> Int { rows.count }

    func tableView(_ t: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
        let r = rows[row]
        let isKey = column?.identifier.rawValue != "text"
        let cell = NSTableCellView()
        let text = NSTextField(labelWithString: isKey ? r.key : r.text.replacingOccurrences(of: "\n", with: " ⏎ "))
        text.lineBreakMode = .byTruncatingTail
        text.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        text.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(text); cell.textField = text
        cell.toolTip = isKey ? nil : r.text
        NSLayoutConstraint.activate([text.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2), text.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -2),
                                     text.centerYAnchor.constraint(equalTo: cell.centerYAnchor)])
        return cell
    }

    // MARK: дії

    @objc private func addClicked() { openEditor(nil) }
    @objc private func removeClicked() { removeSelected() }
    @objc private func rowDoubleClicked() { if table.clickedRow >= 0 { editSelected() } }

    func editSelected() {
        guard table.selectedRowIndexes.count == 1, let i = table.selectedRowIndexes.first else { return }
        openEditor(rows[i])
    }

    private func openEditor(_ row: Row?) {
        guard !unreadable, editor == nil, let window = view.window, window.attachedSheet == nil else { return }
        let noun = isAuto ? "скорочення" : "слово"
        var expected = row // яким запис був, коли його востаннє бачила людина
        let e = EntryEditorController(heading: row == nil ? "Нове \(noun)" : "Змінити \(noun)", multiline: isAuto, key: row?.key ?? "", text: row?.text ?? "") { [weak self] key, text in
            guard let self else { return nil }
            // Запис могли змінити чи видалити поза вікном, поки редактор був відкритий: без повторного «Зберегти» не затираємо.
            if let row, !self.unreadable {
                let now = self.allRows.first { $0.key.lowercased() == row.key.lowercased() }
                if now != expected { expected = now; return self.conflict(now) }
            }
            return self.save(key, text, editing: row?.key)
        }
        e.onClose = { [weak self] in self?.editor = nil }
        editor = e
        let sheet = NSWindow(contentViewController: e)
        sheet.styleMask = [.titled]
        window.beginSheet(sheet)
    }

    private func conflict(_ now: Row?) -> String {
        guard let now else { return "Поки редактор був відкритий, цей запис видалили поза вікном. Натисніть «Зберегти» ще раз, щоб додати його знову." }
        let value = now.text.replacingOccurrences(of: "\n", with: " ⏎ ")
        return "Поки редактор був відкритий, цей запис змінили поза вікном. Зараз там: «\(value.count > 80 ? value.prefix(80) + "…" : value[...])». Натисніть «Зберегти» ще раз, щоб замінити."
    }

    /// Перевірка на свіжих даних і запис; пояснення повертається в редактор.
    private func save(_ key: String, _ text: String, editing: String?) -> String? {
        let existing = allRows.map { $0.key }
        let k = key.trimmingCharacters(in: .whitespacesAndNewlines)
        let saved: Bool, stored: String
        if isAuto {
            if let p = EntryRules.abbreviationProblem(key, text: text, existing: existing, editing: editing) { return p }
            saved = monitor.replacements.set(k, text, replacing: editing); stored = k
        } else {
            if let p = EntryRules.wordProblem(key, existing: existing, editing: editing) { return p }
            saved = editing.map { list.replace($0, with: k) } ?? list.add(k); stored = WordList.norm(k)
        }
        guard saved else { return unreadable ? Self.readFailed : Self.saveFailed }
        search.stringValue = "" // щоб збережене було видно
        reload()
        if let i = rows.firstIndex(where: { $0.key.lowercased() == stored.lowercased() }) {
            table.selectRowIndexes([i], byExtendingSelection: false); table.scrollRowToVisible(i)
        }
        return nil
    }

    /// Слова видаляються одразу; автозаміна — після підтвердження, бо разом із записом зникає набраний текст.
    func removeSelected() {
        let chosen = table.selectedRowIndexes.map { rows[$0] }
        guard !chosen.isEmpty, !unreadable else { return }
        guard isAuto else { return remove(chosen) }
        guard let window = view.window, window.attachedSheet == nil else { return }
        let title = chosen.count == 1 ? "Видалити скорочення «\(chosen[0].key)»?" : "Видалити вибрані скорочення (\(chosen.count))?"
        env.confirm(window, Confirmation(title: title, text: "Разом зі скороченням буде видалено текст заміни.", action: "Видалити")) { [weak self] ok in
            if ok { self?.remove(chosen) }
        }
    }

    /// Записи, які встигли змінити поза вікном, лишаються: людина підтверджувала видалення того, що бачила.
    private func remove(_ chosen: [Row]) {
        let now = Dictionary(allRows.map { ($0.key.lowercased(), $0) }, uniquingKeysWith: { a, _ in a })
        let changed = chosen.filter { row in now[row.key.lowercased()].map { $0 != row } ?? false }
        let keys = chosen.filter { !changed.contains($0) }.map { $0.key }
        let ok = isAuto ? monitor.replacements.remove(keys) : list.remove(keys)
        reload()
        message.stringValue = !ok ? Self.saveFailed : (changed.isEmpty ? "" : "Не видалено змінене поза вікном: \(changed.map { $0.key }.joined(separator: ", ")).")
    }

    private func revealFile() {
        let ready = isAuto ? monitor.replacements.ensureFile() : list.ensureFile()
        if ready { env.revealFile(fileURL) } else { message.stringValue = Self.saveFailed }
    }
}
