import Cocoa

/// Значок у меню-барі (M8.1). Значення — ключ `IconStyle`, як у Windows; на macOS два вигляди: однотонний текст і прапори.
/// «mono» та «dot» із Windows показуються текстом і зберігаються такими, як прийшли.
enum StatusIcon {
    static let key = "IconStyle"
    static let text = "text", flags = "flags"
    static let windowsStyles = [text, flags, "mono", "dot"]
    static func isFlags(_ style: String) -> Bool { style == flags }
    static func title(_ style: String) -> String { isFlags(style) ? "Кольорові прапори" : "Однотонний UA / EN" }

    /// Спільне полотно: ширина значка не змінюється під час перемикання мови.
    static let flagSize = NSSize(width: 24, height: 12)

    /// Прапор мови без рамок і тіней, у своїх пропорціях: український 2:3, британський 1:2. Для інших мов — `nil`.
    static func flag(_ base: String) -> NSImage? {
        guard base == "UA" || base == "EN" else { return nil }
        let image = NSImage(size: flagSize, flipped: true) { rect in
            if base == "UA" { ukraine(NSRect(x: rect.midX - 9, y: rect.minY, width: 18, height: 12)) } else { unitedKingdom(rect) }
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

    /// Побудова за офіційною сіткою 60×30 (червоні діагоналі зміщені проти годинникової стрілки).
    private static func unitedKingdom(_ r: NSRect) {
        let white = NSColor.white, red = rgb(200, 16, 46)
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        let t = NSAffineTransform(); t.translateX(by: r.minX, yBy: r.minY); t.scaleX(by: r.width / 60, yBy: r.height / 30); t.concat()
        let field = NSRect(x: 0, y: 0, width: 60, height: 30)
        NSBezierPath(rect: field).addClip()
        rgb(1, 33, 105).setFill(); field.fill()
        func lines(_ ends: [(CGFloat, CGFloat, CGFloat, CGFloat)], _ width: CGFloat, _ color: NSColor) {
            let p = NSBezierPath()
            for (x1, y1, x2, y2) in ends { p.move(to: NSPoint(x: x1, y: y1)); p.line(to: NSPoint(x: x2, y: y2)) }
            p.lineWidth = width; color.setStroke(); p.stroke()
        }
        let diagonals: [(CGFloat, CGFloat, CGFloat, CGFloat)] = [(0, 0, 60, 30), (60, 0, 0, 30)]
        lines(diagonals, 6, white)
        NSGraphicsContext.saveGraphicsState()
        let halves = NSBezierPath()
        for (a, b) in [((60.0, 15.0), (60.0, 30.0)), ((30.0, 30.0), (0.0, 30.0)), ((0.0, 15.0), (0.0, 0.0)), ((30.0, 0.0), (60.0, 0.0))] {
            halves.move(to: NSPoint(x: 30, y: 15)); halves.line(to: NSPoint(x: a.0, y: a.1)); halves.line(to: NSPoint(x: b.0, y: b.1)); halves.close()
        }
        halves.addClip()
        lines(diagonals, 4, red)
        NSGraphicsContext.restoreGraphicsState()
        let cross: [(CGFloat, CGFloat, CGFloat, CGFloat)] = [(30, 0, 30, 30), (0, 15, 60, 15)]
        lines(cross, 10, white)
        lines(cross, 6, red)
    }

    /// Показати стан на кнопці меню-бару: пауза — «⏸» без мови, «×» — програма-виняток, «⏸» поряд — автопауза.
    static func show(on button: NSButton, style: String, base: String, paused: Bool, excluded: Bool, autoPaused: Bool) {
        let mark = excluded ? "×" : (autoPaused ? "⏸" : "")
        if !paused, isFlags(style), let image = flag(base) {
            button.image = image
            button.title = mark
            button.imagePosition = mark.isEmpty ? .imageOnly : .imageLeading
        } else {
            button.image = nil
            button.imagePosition = .noImage
            button.title = paused ? "⏸" : base + mark
        }
    }
}
