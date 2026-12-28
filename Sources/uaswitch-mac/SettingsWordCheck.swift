import Cocoa

/// Поле без «розумних» замін системи: перевіряється саме те, що ввела людина.
private final class PlainTextField: NSTextField {
    override func becomeFirstResponder() -> Bool {
        let ok = super.becomeFirstResponder()
        if ok, let editor = currentEditor() as? NSTextView {
            editor.isAutomaticSpellingCorrectionEnabled = false; editor.isAutomaticTextReplacementEnabled = false
            editor.isContinuousSpellCheckingEnabled = false
            editor.isAutomaticQuoteSubstitutionEnabled = false; editor.isAutomaticDashSubstitutionEnabled = false
        }
        return ok
    }
}

/// «Перевірка слова» (M7.6). Рішення — `Monitor.explain`; сторінка лише показує. Введене ніде не зберігається:
/// сторінка зникає разом з ним при переході в інший розділ, а при закритті вікна поле очищується.
final class WordCheckPaneViewController: PaneViewController, NSTextFieldDelegate {
    let field: NSTextField = PlainTextField()
    let layoutPopup = NSPopUpButton()
    let headline = NSTextField(wrappingLabelWithString: "")
    let changesLabel = NSTextField(wrappingLabelWithString: "")
    let reason = NSTextField(wrappingLabelWithString: "")
    let detailsLabel = NSTextField(wrappingLabelWithString: "")
    private(set) var checkButton: ActionButton!
    private(set) var explanation: Explanation?
    private let resultArea = NSStackView()
#if UASWITCH_QA
    var resultShown: Bool { !resultArea.isHidden }
#endif
    private var sources: [Layouts.Source] = []

    override func build() {
        fill(secondary(section.summary ?? ""))
        sources = env.wordCheckSources(monitor.layouts)
        // Пункти — напряму в меню: `addItem(withTitle:)` видаляє однойменний, а «Російських» може бути кілька
        for s in sources {
            let name = Monitor.layoutName(s), twins = sources.filter { Monitor.layoutName($0) == name }.count > 1
            let item = NSMenuItem(title: twins ? "\(name) — \(s.systemName)" : name, action: nil, keyEquivalent: "")
            item.representedObject = s.id
            layoutPopup.menu?.addItem(item)
        }
        field.delegate = self
        field.isAutomaticTextCompletionEnabled = false
        field.setAccessibilityLabel("Слово")
        layoutPopup.setAccessibilityLabel("Набрано в розкладці")
        layoutPopup.target = self; layoutPopup.action = #selector(layoutChosen)
        checkButton = ActionButton.make("Перевірити") { [weak self] in self?.check() }
        checkButton.keyEquivalent = "\r"
        buttons["check"] = checkButton

        let grid = NSGridView(views: [[NSTextField(labelWithString: "Слово:"), field],
                                      [NSTextField(labelWithString: "Набрано в розкладці:"), layoutPopup],
                                      [NSGridCell.emptyContentView, checkButton]])
        grid.rowSpacing = 8; grid.columnSpacing = 8; grid.rowAlignment = .firstBaseline
        grid.column(at: 0).xPlacement = .leading
        grid.column(at: 1).xPlacement = .leading
        field.widthAnchor.constraint(equalToConstant: 260).isActive = true
        // Форма — біля лівого краю, власної ширини: вільне місце забирає порожній заповнювач праворуч,
        // інакше сітка розтягує стовпець підписів (або, з вищим hugging, список і кнопку)
        let spacer = NSView()
        spacer.setContentHuggingPriority(NSLayoutConstraint.Priority(1), for: .horizontal)
        let form = NSStackView()
        form.distribution = .fill
        form.addArrangedSubview(grid); form.addArrangedSubview(spacer)
        fill(form)

        headline.font = .boldSystemFont(ofSize: NSFont.systemFontSize)
        detailsLabel.font = .systemFont(ofSize: NSFont.smallSystemFontSize); detailsLabel.textColor = .secondaryLabelColor
        for l in [headline, changesLabel, reason, detailsLabel] {
            l.isSelectable = false
            l.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        }
        let list = NSStackView()
        list.orientation = .vertical; list.alignment = .leading; list.spacing = 8
        for l in [headline, changesLabel, reason, detailsLabel] { list.addArrangedSubview(l); l.widthAnchor.constraint(equalTo: list.widthAnchor).isActive = true }
        let result = framed(list)
        resultArea.orientation = .vertical; resultArea.alignment = .leading; resultArea.spacing = 6
        for v in [heading("Результат"), result] { resultArea.addArrangedSubview(v) }
        result.widthAnchor.constraint(equalTo: resultArea.widthAnchor).isActive = true
        resultArea.isHidden = true
        fill(resultArea)

        let note = secondary("Перевіряється одне слово без контексту: мова попередніх слів, коми, велика літера на початку речення та ручна зміна розкладки не враховуються. Нічого не друкується й не зберігається.")
        note.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        fill(note)
        // Налаштування могли змінити з меню, поки результат на екрані
        syncers.append { [weak self] in if self?.explanation != nil { self?.check() } }
    }

    private func check() {
        let chosen = layoutPopup.selectedItem?.representedObject as? String
        guard let source = sources.first(where: { $0.id == chosen }) else {
            show(Explanation(input: field.stringValue, result: nil, headline: "Не вдалося перевірити", reason: "Потрібні ввімкнені українська та англійська розкладки."))
            return
        }
        show(monitor.explain(field.stringValue, source: source))
    }

    private func show(_ e: Explanation) {
        explanation = e
        headline.stringValue = e.headline
        changesLabel.stringValue = e.changes.isEmpty ? "" : "Виправлення: \(e.changes.joined(separator: ", "))."
        changesLabel.isHidden = e.changes.isEmpty
        reason.stringValue = e.reason
        detailsLabel.stringValue = e.details.joined(separator: "\n"); detailsLabel.isHidden = e.details.isEmpty
        resultArea.isHidden = false
        NSAccessibility.post(element: headline, notification: .valueChanged)
    }

    /// Результат стосується попереднього вводу — прибираємо.
    private func clearResult() { explanation = nil; resultArea.isHidden = true }
    func controlTextDidChange(_ n: Notification) { clearResult() }
    @objc private func layoutChosen() { clearResult() }

    override func windowClosed() { field.stringValue = ""; clearResult() }
}
