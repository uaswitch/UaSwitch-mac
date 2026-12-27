import Cocoa

/// Панель сповіщення: не забирає фокус, увесь вміст — одна кнопка. Вигляд — системний: фон вікна, системні тінь і кути.
final class NoticePanel: NSPanel {
    static let width: CGFloat = 340
    let title_ = NSTextField(wrappingLabelWithString: ""), body = NSTextField(wrappingLabelWithString: "")
    private let click = NoticeClickView()
    var onClick: (() -> Void)? { get { click.action } set { click.action = newValue; click.setAccessibilityElement(newValue != nil) } }

    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: Self.width, height: 80), styleMask: [.titled, .fullSizeContentView, .nonactivatingPanel], backing: .buffered, defer: true)
        titleVisibility = .hidden; titlebarAppearsTransparent = true
        for b in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] { standardWindowButton(b)?.isHidden = true }
        canHide = false // `NSApp.hide` не забирає сповіщення, і воно не тримає застосунок (`ownWindowVisible`)
        hidesOnDeactivate = false; isReleasedWhenClosed = false; isExcludedFromWindowsMenu = true
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .transient]
        title_.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .semibold)
        body.font = .systemFont(ofSize: NSFont.smallSystemFontSize); body.textColor = .secondaryLabelColor
        click.setAccessibilityRole(.button)
        contentView = click
        for v in [title_, body] { v.isSelectable = false; v.preferredMaxLayoutWidth = Self.width - 32; v.translatesAutoresizingMaskIntoConstraints = false; click.addSubview(v) }
        NSLayoutConstraint.activate([
            click.widthAnchor.constraint(equalToConstant: Self.width),
            title_.topAnchor.constraint(equalTo: click.topAnchor, constant: 12), title_.leadingAnchor.constraint(equalTo: click.leadingAnchor, constant: 16),
            title_.trailingAnchor.constraint(equalTo: click.trailingAnchor, constant: -16),
            body.topAnchor.constraint(equalTo: title_.bottomAnchor, constant: 4), body.leadingAnchor.constraint(equalTo: title_.leadingAnchor),
            body.trailingAnchor.constraint(equalTo: title_.trailingAnchor), body.bottomAnchor.constraint(equalTo: click.bottomAnchor, constant: -12)])
    }
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }

    /// Правий верхній кут видимої частини екрана — там, де macOS показує свої сповіщення.
    func show(_ title: String, _ text: String, on screen: NSRect) {
        title_.stringValue = title; body.stringValue = text
        click.setAccessibilityLabel(title + ". " + text)
        contentView?.layoutSubtreeIfNeeded()
        let size = NSSize(width: Self.width, height: ceil(contentView?.fittingSize.height ?? 80))
        setFrame(NSRect(x: screen.maxX - size.width - 12, y: screen.maxY - size.height - 12, width: size.width, height: size.height), display: true)
        orderFrontRegardless()
    }
}

/// Клік будь-де в панелі — навіть коли активна інша програма (вона лишається активною).
final class NoticeClickView: NSView {
    var action: (() -> Void)?
    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) == nil ? nil : self }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) { if bounds.contains(convert(event.locationInWindow, from: nil)) { action?() } }
    override func accessibilityPerformPress() -> Bool { action?(); return action != nil }
}

/// Сповіщення про нове слово-виняток зі скасуванням одним кліком (`ExceptionAdded` і `BalloonTipClicked` у TrayApp.cs).
final class ExceptionNotice {
    static let time = 6.0, resultTime = 3.0
    private(set) lazy var panel = NoticePanel()
    private var timer: Timer?
    private var shown = false // панель створюється лише з першим сповіщенням
    private let exceptions: WordList
    /// Екран із вказівником; у тестах підміняється.
    var screen: () -> NSRect = { (NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.screens.first)?.visibleFrame ?? .zero }
    var time = ExceptionNotice.time, resultTime = ExceptionNotice.resultTime

    init(exceptions: WordList) { self.exceptions = exceptions }

    func added(_ word: String) {
        panel.onClick = { [weak self] in self?.undo(word) }
        show("«\(word)» більше не виправлятиметься", "Автовиправлення скасовано, тож слово додано у винятки.\nПередумали? Натисніть тут — і воно знову виправлятиметься.", for: time)
    }

    private func undo(_ word: String) {
        panel.onClick = nil // другий клік нічого не робить
        if exceptions.remove(word) { show("«\(word)» знову виправлятиметься", "Слово прибрано з винятків.", for: resultTime) }
        else { show("Не вдалося прибрати «\(word)»", "Файл слів-винятків не записується. Перевірте «Слова-винятки» в налаштуваннях.", for: time) }
    }

    private func show(_ title: String, _ text: String, for seconds: Double) {
        shown = true
        panel.show(title, text, on: screen())
        timer?.invalidate(); timer = after(seconds) { [weak self] in self?.hide() }
    }

    /// Зупиняє таймер і прибирає панель: після власного часу, перед виходом із програми й разом з об'єктом.
    func hide() {
        timer?.invalidate(); timer = nil
        guard shown else { return }
        panel.onClick = nil; panel.orderOut(nil)
    }
    deinit { hide() }
}
