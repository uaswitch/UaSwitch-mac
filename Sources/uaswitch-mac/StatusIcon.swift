import Cocoa

/// Значок у меню-барі (M8.1). Значення — ключ `IconStyle`, як у Windows; на macOS два вигляди: однотонний текст і прапори.
/// «mono» та «dot» із Windows показуються текстом і зберігаються такими, як прийшли.
enum StatusIcon {
    static let key = "IconStyle"
    static let text = "text", flags = "flags"
    static let windowsStyles = [text, flags, "mono", "dot"]
    static func isFlags(_ style: String) -> Bool { style == flags }
    static func title(_ style: String) -> String { isFlags(style) ? "Кольорові прапори" : "Однотонний UA / EN" }

    /// Спільний розмір обох прапорів, без порожніх полів: ширина значка не змінюється під час перемикання мови.
    static let flagSize = NSSize(width: 18, height: 12)

    /// Прапор мови без рамок і тіней, обидва 2:3 (британський офіційно 1:2, але такий виглядає витягнутим). Для інших мов — `nil`.
    static func flag(_ base: String) -> NSImage? { base == "UA" ? ukraineFlag : (base == "EN" ? unitedKingdomFlag : nil) }
    // Один екземпляр на мову: кнопка меню-бару не перемальовує прапор на кожне оновлення
    private static let ukraineFlag = makeFlag("UA"), unitedKingdomFlag = makeFlag("EN")

    private static func makeFlag(_ base: String) -> NSImage {
        let image = NSImage(size: flagSize, flipped: true) { rect in
            if base == "UA" { ukraine(rect) } else { unitedKingdom(rect) }
            return true
        }
        image.accessibilityDescription = base
        return image
    }

    // Кольори прапорів — як у значках Windows-версії (виняток зі стандарту «лише системні кольори»)
    private static func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> NSColor { NSColor(srgbRed: r / 255, green: g / 255, blue: b / 255, alpha: 1) }

    private static func ukraine(_ r: NSRect) {
        rgb(0, 87, 183).setFill(); NSRect(x: r.minX, y: r.minY, width: r.width, height: r.height / 2).fill()
        rgb(255, 215, 0).setFill(); NSRect(x: r.minX, y: r.midY, width: r.width, height: r.height / 2).fill()
    }

    /// Сітка 45×30: товщини як в офіційній 60×30, масштаб однаковий по обох осях (червоні діагоналі зміщені проти годинникової стрілки).
    private static func unitedKingdom(_ r: NSRect) {
        let white = NSColor.white, red = rgb(200, 16, 46)
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        let t = NSAffineTransform(); t.translateX(by: r.minX, yBy: r.minY); t.scale(by: r.height / 30); t.concat()
        let field = NSRect(x: 0, y: 0, width: 45, height: 30)
        NSBezierPath(rect: field).addClip()
        rgb(1, 33, 105).setFill(); field.fill()
        func lines(_ ends: [(CGFloat, CGFloat, CGFloat, CGFloat)], _ width: CGFloat, _ color: NSColor) {
            let p = NSBezierPath()
            for (x1, y1, x2, y2) in ends { p.move(to: NSPoint(x: x1, y: y1)); p.line(to: NSPoint(x: x2, y: y2)) }
            p.lineWidth = width; color.setStroke(); p.stroke()
        }
        let diagonals: [(CGFloat, CGFloat, CGFloat, CGFloat)] = [(0, 0, 45, 30), (45, 0, 0, 30)]
        lines(diagonals, 6, white)
        NSGraphicsContext.saveGraphicsState()
        let halves = NSBezierPath()
        for (a, b) in [((45.0, 15.0), (45.0, 30.0)), ((22.5, 30.0), (0.0, 30.0)), ((0.0, 15.0), (0.0, 0.0)), ((22.5, 0.0), (45.0, 0.0))] {
            halves.move(to: NSPoint(x: 22.5, y: 15)); halves.line(to: NSPoint(x: a.0, y: a.1)); halves.line(to: NSPoint(x: b.0, y: b.1)); halves.close()
        }
        halves.addClip()
        lines(diagonals, 4, red)
        NSGraphicsContext.restoreGraphicsState()
        let cross: [(CGFloat, CGFloat, CGFloat, CGFloat)] = [(22.5, 0, 22.5, 30), (0, 15, 45, 15)]
        lines(cross, 10, white)
        lines(cross, 6, red)
    }

    /// Показати стан на кнопці меню-бару: пауза — «⏸» без мови, «×» — програма-виняток, «⏸» поряд — автопауза.
    static func show(on button: NSButton, style: String, base: String, paused: Bool, excluded: Bool, autoPaused: Bool, flash: Bool = false, warning: Bool = false) {
        let mark = excluded ? "×" : (autoPaused ? "⏸" : "")
        showSignal(flash && !paused && !warning, on: button)
        if warning { // бракує дозволу: замість прапора чи паузи — попередження
            button.image = nil
            button.imagePosition = .noImage
            button.title = "⚠︎ " + base
        } else if !paused, isFlags(style), let image = flag(base) {
            button.image = image
            button.title = mark
            button.imagePosition = mark.isEmpty ? .imageOnly : .imageLeading
        } else {
            button.image = nil
            button.imagePosition = .noImage
            button.title = paused ? "⏸" : base + mark
        }
    }

    static let signalID = NSUserInterfaceItemIdentifier("correction-signal")

    /// Зелена позначка виправлення в нижньому правому куті: окреме зображення поверх кнопки, тож прапор, текст і ширина не змінюються.
    private static func showSignal(_ on: Bool, on button: NSButton) {
        var dot = button.subviews.first { $0.identifier == signalID }
        if dot == nil, on, let symbol = NSImage(systemSymbolName: "circle.fill", accessibilityDescription: "Виправлено")?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 6, weight: .regular)) {
            let view = NSImageView(image: symbol)
            view.identifier = signalID
            view.contentTintColor = .systemGreen
            view.translatesAutoresizingMaskIntoConstraints = false
            button.addSubview(view)
            NSLayoutConstraint.activate([view.trailingAnchor.constraint(equalTo: button.trailingAnchor, constant: -1),
                                         view.bottomAnchor.constraint(equalTo: button.bottomAnchor, constant: -3)])
            dot = view
        }
        dot?.isHidden = !on
    }
}
