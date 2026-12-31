import Cocoa

/// Тексти повідомлень ручної перевірки.
enum UpdateText {
    static func message(_ outcome: UpdateOutcome, current: AppVersion) -> (title: String, text: String, buttons: [String]) {
        switch outcome {
        case .current, .newer: return ("Оновлень немає", "У вас остання версія — \(current).", ["Гаразд"])
        case .noReleases: return ("Оновлень немає", "Опублікованих версій ще немає. У вас — \(current).", ["Гаразд"])
        case .failed(let why):
            let reason: String
            switch why {
            case .offline: reason = "Немає з'єднання з інтернетом."
            case .timeout: reason = "GitHub не відповів за \(Int(UpdateCheck.timeout)) секунд."
            case .rateLimited: reason = "GitHub тимчасово обмежив кількість запитів. Спробуйте пізніше."
            case .badResponse: reason = "Відповідь GitHub не вдалося розібрати."
            case .network: reason = "Не вдалося з'єднатися з GitHub."
            case .http(let status): reason = "GitHub відповів помилкою (код \(status))."
            }
            return ("Не вдалося перевірити оновлення", reason, ["Відкрити сторінку релізів", "Закрити"])
        }
    }
}

/// Вікно «Що нового»: немодальне, саме нічого не завантажує — «Завантажити DMG» і «Відкрити сторінку релізу» передають
/// адресу браузеру.
final class ReleaseWindowController: NSObject, NSWindowDelegate {
    private(set) var window: NSWindow?
    private(set) var release: Release?
    private(set) var notes: NSTextView?
    private(set) var buttons: [String: ActionButton] = [:]
    private(set) var headline: NSTextField?
    private let current: AppVersion
    var open: (URL) -> Void = { _ = NSWorkspace.shared.open($0) }
    var skip: (Release) -> Void = { _ in }
    /// Вікно закрилось (меню-бар повертає фокус попередній програмі).
    var onClose: () -> Void = {}

    init(current: AppVersion) { self.current = current }

    /// `activate: false` — автоматичний показ: вікно з'являється, але не забирає клавіатуру, тож набраний у чужій програмі
    /// Enter не натисне «Завантажити DMG». Уже відкрите вікно тієї самої версії не перестворюється.
    func show(_ r: Release, activate: Bool = true) {
        if !activate, window != nil, release?.version == r.version { return }
        window?.delegate = nil; window?.close()
        release = r
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 720, height: 400), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        w.title = "UaSwitch \(r.version) — що нового"
        w.isReleasedWhenClosed = false
        w.contentMinSize = NSSize(width: 720, height: 300)
        w.delegate = self

        let head = NSTextField(wrappingLabelWithString: "Вийшла нова версія \(r.version). У вас — \(current)."
            + (r.dmg == nil ? "\nDMG цієї версії в релізі не знайдено — перегляньте сторінку релізу." : ""))
        head.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .semibold); head.isSelectable = false
        headline = head
        let scroll = readOnlyText(r.notes.isEmpty ? "Опис змін — на сторінці релізу." : r.notes, label: "Опис змін")
        notes = scroll.documentView as? NSTextView

        let skipButton = ActionButton.make("Пропустити цю версію") { [weak self] in self?.skip(r); self?.window?.close() }
        let later = ActionButton.make("Нагадати пізніше") { [weak self] in self?.window?.close() }
        later.keyEquivalent = "\u{1b}"
        let page = ActionButton.make("Відкрити сторінку релізу") { [weak self] in self?.open(r.url); self?.window?.close() }
        let download = ActionButton.make("Завантажити DMG") { [weak self] in
            guard let dmg = r.dmg else { return }
            self?.open(dmg); self?.window?.close()
        }
        download.isEnabled = r.dmg != nil
        // одна акцентна дія: без DMG нею стає сторінка релізу
        (r.dmg != nil ? download : page).keyEquivalent = "\r"
        buttons = ["skip": skipButton, "later": later, "page": page, "download": download]

        let content = NSView()
        for v in [head, scroll, skipButton, later, page, download] as [NSView] { v.translatesAutoresizingMaskIntoConstraints = false; content.addSubview(v) }
        NSLayoutConstraint.activate([
            head.topAnchor.constraint(equalTo: content.topAnchor, constant: 20), head.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20), head.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
            scroll.topAnchor.constraint(equalTo: head.bottomAnchor, constant: 12), scroll.leadingAnchor.constraint(equalTo: head.leadingAnchor), scroll.trailingAnchor.constraint(equalTo: head.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: download.topAnchor, constant: -16),
            download.trailingAnchor.constraint(equalTo: head.trailingAnchor), download.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -20),
            page.trailingAnchor.constraint(equalTo: download.leadingAnchor, constant: -12), page.firstBaselineAnchor.constraint(equalTo: download.firstBaselineAnchor),
            later.trailingAnchor.constraint(equalTo: page.leadingAnchor, constant: -12), later.firstBaselineAnchor.constraint(equalTo: download.firstBaselineAnchor),
            skipButton.leadingAnchor.constraint(equalTo: head.leadingAnchor), skipButton.firstBaselineAnchor.constraint(equalTo: download.firstBaselineAnchor),
            later.leadingAnchor.constraint(greaterThanOrEqualTo: skipButton.trailingAnchor, constant: 12)])
        w.contentView = content
        w.setContentSize(NSSize(width: 720, height: 400))
        w.center()
        window = w
        if activate { NSApp.activate(ignoringOtherApps: true); w.makeKeyAndOrderFront(nil) }
        else { NSApp.unhideWithoutActivation(); w.orderFrontRegardless() } // програма могла бути схована після інших вікон
    }

    func windowWillClose(_ notification: Notification) {
        window = nil; release = nil
        onClose()
    }
}

/// Усе видиме разом: вікно «Що нового» та повідомлення про ручну перевірку. Те саме в меню-барі й `--uitest`.
final class UpdateUI {
    let updates: Updates
    let releaseWindow: ReleaseWindowController
    /// Системне вікно повідомлення; повертає номер кнопки. У тестах підміняється.
    var alert: (String, String, [String]) -> Int = { Startup.alert($0, $1, $2) }
    var open: (URL) -> Void = { _ = NSWorkspace.shared.open($0) } { didSet { releaseWindow.open = open } }

    init(_ updates: Updates) {
        self.updates = updates
        releaseWindow = ReleaseWindowController(current: updates.current)
        releaseWindow.skip = { [weak updates] in updates?.skip($0) }
        releaseWindow.onClose = { UpdateUI.giveFocusBack() }
        updates.showRelease = { [weak self] in self?.releaseWindow.show($0) }
        // поверх вікна повідомлення друге не відкривається: лишається пункт меню, а вікно — з наступною денною перевіркою
        updates.announceRelease = { [weak self] r in if NSApp.modalWindow == nil { self?.releaseWindow.show(r, activate: false) } }
        updates.showResult = { [weak self] in self?.report($0) }
    }

    /// Пункт меню «Доступна версія…».
    func showAvailable() { if let r = updates.available { releaseWindow.show(r) } }

    private func report(_ outcome: UpdateOutcome) {
        // інше вікно повідомлення вже відкрите (меню доступне й поверх нього) — друге не створюється
        if let open = NSApp.modalWindow { NSApp.activate(ignoringOtherApps: true); open.makeKeyAndOrderFront(nil); return }
        let m = UpdateText.message(outcome, current: updates.current)
        if alert(m.title, m.text, m.buttons) == 0, case .failed = outcome { open(UpdateCheck.releasesPage) }
        Self.giveFocusBack()
    }

    /// Без власних вікон UaSwitch не має лишатися активною, інакше не виправляла б набране.
    private static func giveFocusBack() {
        later { if !ownWindowVisible() { NSApp.hide(nil) } }
    }
}
