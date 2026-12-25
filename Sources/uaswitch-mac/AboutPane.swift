import Cocoa

/// Посилання: кнопка без рамки системним кольором посилань, із вказівником-«рукою».
final class LinkButton: ActionButton {
    static func link(_ title: String, _ url: URL, _ alignment: NSTextAlignment, _ open: @escaping (URL) -> Void) -> LinkButton {
        let b = LinkButton(title: title, target: nil, action: nil)
        b.run = { open(url) }; b.target = b; b.action = #selector(fire)
        b.isBordered = false
        let paragraph = NSMutableParagraphStyle(); paragraph.alignment = alignment // заголовок кнопки інакше центрується в ширшій рамці
        b.attributedTitle = NSAttributedString(string: title, attributes: [.foregroundColor: NSColor.linkColor, .font: NSFont.systemFont(ofSize: NSFont.systemFontSize), .paragraphStyle: paragraph])
        b.toolTip = url.absoluteString
        return b
    }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
}

/// Сторінка «Про UaSwitch»: лише показує `Product`, нічого не змінює.
final class AboutPaneViewController: PaneViewController {
    override func build() {
        let icon = NSImageView(image: Product.icon ?? NSApp.applicationIconImage)
        icon.imageScaling = .scaleProportionallyUpOrDown
        icon.setAccessibilityLabel("Значок \(Product.name)")
        icon.widthAnchor.constraint(equalToConstant: 96).isActive = true
        icon.heightAnchor.constraint(equalToConstant: 96).isActive = true
        let name = NSTextField(labelWithString: Product.name)
        name.font = .systemFont(ofSize: 22, weight: .bold)
        let version = secondary("Версія \(Product.version)")
        let summary = NSTextField(labelWithString: Product.summary)

        func link(_ id: String, _ title: String, _ url: URL, _ alignment: NSTextAlignment = .left) -> LinkButton {
            let b = LinkButton.link(title, url, alignment) { [env] in env.open($0) }
            b.setContentCompressionResistancePriority(.required, for: .horizontal)
            buttons[id] = b
            return b
        }
        // Два стовпці: підписи притиснуті праворуч, імена — ліворуч. Не `NSGridView`: він розтягувався на ширину сторінки,
        // і рядки «перескакували» між відкриттями
        let captions = [secondary("Розробник macOS"), secondary("Автор оригіналу")]
        let names = [link("developer", Product.developer.name, Product.developer.url), link("original", Product.original.name, Product.original.url)]
        captions.forEach { $0.alignment = .right; $0.setContentCompressionResistancePriority(.required, for: .horizontal) }
        let left = NSStackView(views: captions), right = NSStackView(views: names)
        left.alignment = .trailing; right.alignment = .leading
        for side in [left, right] { side.orientation = .vertical; side.spacing = 6 }
        let people = NSStackView(views: [left, right])
        people.alignment = .top; people.spacing = 10
        people.identifier = NSUserInterfaceItemIdentifier("people")
        for stack in [people, left, right] { stack.setHuggingPriority(.required, for: .horizontal) }

        let github = link("github", "GitHub проєкту", Product.repository, .center)
        let legal = [Product.license, Product.dictionaries].map { text -> NSTextField in
            let l = secondary(text); l.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
            return l
        }

        let column = NSStackView(views: [icon, name, version, summary, people, github] + legal)
        column.orientation = .vertical; column.alignment = .centerX; column.spacing = 4
        column.edgeInsets = NSEdgeInsets(top: 12, left: 0, bottom: 0, right: 0)
        column.setCustomSpacing(12, after: icon)
        column.setCustomSpacing(16, after: version)
        column.setCustomSpacing(20, after: summary)
        column.setCustomSpacing(20, after: people)
        column.setCustomSpacing(24, after: github)
        fill(column)
        for (caption, name) in zip(captions, names) { name.firstBaselineAnchor.constraint(equalTo: caption.firstBaselineAnchor).isActive = true }
    }
}
