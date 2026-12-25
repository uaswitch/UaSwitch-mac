import Cocoa

/// Сторінка «Статистика» (M8.4): підсумки й останні 14 днів. Лише показує `Stats`, нічого не змінює.
final class StatsPaneViewController: PaneViewController {
    let total = NSTextField(labelWithString: ""), since = NSTextField(labelWithString: ""), days = NSTextField(labelWithString: "")
    let chart = NSStackView()
    private(set) var empty = NSTextField(labelWithString: "")
    let notice = NoticeView()
    private var boxes: [NSView] = []
    /// 14 днів у хронологічному порядку, як на графіку Windows.
    private(set) var rows: [(day: String, count: Int)] = []

    /// «2026-12-05» → «05.12.2026», як у Windows.
    static func date(_ day: String) -> String { day.split(separator: "-").reversed().joined(separator: ".") }

    override func build() {
        fill(secondary(section.summary ?? "")) // що зберігається й де
        empty = secondary("Ще немає даних — зберігається лише локально, на цьому Mac.")
        fill(empty)
        fill(notice)
        for v in [total, since, days] { v.textColor = .secondaryLabelColor }
        boxes.append(group(nil, [row("Усього виправлено", nil, [total]), row("Користуєтесь з", nil, [since]), row("Днів із виправленнями", nil, [days])]))

        chart.orientation = .horizontal; chart.distribution = .fillEqually; chart.alignment = .bottom; chart.spacing = 6
        chart.setAccessibilityLabel("Виправлення за останні 14 днів")
        boxes.append(group("Останні 14 днів", [chart]))
    }

    override func sync() {
        let stats = controller.stats
        let warning: String
        if stats.unreadable { warning = "Файл stats.txt не читається, тому статистика не ведеться, а файл не перезаписується. Виправте чи приберіть його й перезапустіть UaSwitch." }
        else {
            switch stats.problem {
            case .unreadable: warning = "Файл stats.txt перестав читатися, тому не перезаписується. Нові виправлення поки лише в пам'яті. Виправте чи приберіть файл: вони запишуться з наступним виправленням."
            case .writeFailed: warning = "Не вдалося зберегти stats.txt. Нові виправлення поки лише в пам'яті; UaSwitch спробує ще раз із наступним виправленням і під час виходу."
            case nil: warning = ""
            }
        }
        notice.show(warning, .warning)
        let none = !stats.unreadable && stats.total == 0
        empty.isHidden = !none
        boxes.forEach { $0.isHidden = none || stats.unreadable }
        total.stringValue = "\(stats.total)"
        since.stringValue = stats.firstDay.map(Self.date) ?? "—"
        days.stringValue = "\(stats.daysUsed)"
        rows = stats.recent()
        chart.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let top = max(1, rows.map(\.count).max() ?? 1)
        for item in rows { chart.addArrangedSubview(column(item.day, item.count, of: top)) }
    }

    static let barHeight: CGFloat = 120

    /// Стовпчик дня: висота — частка від найбільшого дня, під ним відрізок горизонтальної осі й дата «дд.мм».
    private func column(_ day: String, _ count: Int, of top: Int) -> NSView {
        let date = Self.date(day)
        let bar = NSBox()
        bar.boxType = .custom; bar.titlePosition = .noTitle; bar.borderWidth = 0; bar.contentViewMargins = .zero
        bar.fillColor = count > 0 ? .controlAccentColor : .tertiaryLabelColor // порожній день — тонка сіра риска
        let area = NSView()
        bar.translatesAutoresizingMaskIntoConstraints = false
        area.addSubview(bar)
        let height = count > 0 ? max(2, Self.barHeight * CGFloat(count) / CGFloat(top)) : 2
        NSLayoutConstraint.activate([area.heightAnchor.constraint(equalToConstant: Self.barHeight), bar.heightAnchor.constraint(equalToConstant: height),
                                     bar.bottomAnchor.constraint(equalTo: area.bottomAnchor), bar.leadingAnchor.constraint(equalTo: area.leadingAnchor),
                                     bar.trailingAnchor.constraint(equalTo: area.trailingAnchor)])
        let axis = NSBox(); axis.boxType = .separator
        let label = NSTextField(labelWithString: String(date.prefix(5)))
        label.font = .monospacedDigitSystemFont(ofSize: NSFont.labelFontSize, weight: .regular)
        label.textColor = .secondaryLabelColor
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let column = NSStackView(views: [area, axis, label])
        column.orientation = .vertical; column.alignment = .centerX; column.spacing = 3
        area.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
        // відрізки осі перекривають проміжки між стовпчиками: вісь суцільна
        axis.widthAnchor.constraint(equalTo: column.widthAnchor, constant: chart.spacing).isActive = true
        column.toolTip = "\(date): \(count)"
        column.setAccessibilityElement(true); column.setAccessibilityRole(.image)
        column.setAccessibilityLabel("\(date): \(count)")
        column.identifier = NSUserInterfaceItemIdentifier(day)
        return column
    }
}
