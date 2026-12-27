import Cocoa

/// Довідка, «Повідомити про проблему…» і «Відкрити журнал». Саме нічого не надсилається: посилання відкриваються в браузері,
/// журнал — у програмі перегляду на цьому Mac.
enum Help {
    static let guide = Product.repository.appendingPathComponent("blob/main/docs/install.md")
    static let privacy = Product.repository.appendingPathComponent("blob/main/PRIVACY.md")

    /// Тіло нового Issue: порожні запитання для людини та лише версії й архітектура.
    static var issueBody: String {
        """
        Що сталося:


        Що мало статися:


        У якій програмі:


        ---
        UaSwitch \(Product.version)
        macOS \(Product.macOSVersion)
        Архітектура: \(Product.architecture)

        Issue бачать усі: не вставляйте паролі та приватний текст.
        """
    }

    static var issueURL: URL {
        // кодується все, крім незарезервованих символів ASCII: «+» і «&» інакше змінили б текст
        let safe = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        var c = URLComponents(url: Product.repository.appendingPathComponent("issues/new"), resolvingAgainstBaseURL: false)!
        c.percentEncodedQuery = "body=" + issueBody.addingPercentEncoding(withAllowedCharacters: safe)!
        return c.url!
    }

    static let text = """
    Автоматичне виправлення
    Слово, набране не в тій розкладці, виправляється після пробілу (ghbdsn → привіт), часто вже з 4-ї літери. Однолітерне слово перед ним виправляється разом із ним (z ghbdsn → я привіт). Не так? Одразу натисніть Backspace: виправлення скасується, а слово потрапить у винятки. Про це скаже сповіщення; клацніть по ньому, щоб прибрати слово з винятків.

    Також UaSwitch ставить коми перед «що», «щоб», «але», «який», виправляє регістр (пРИВІТ → Привіт, ПРивіт → Привіт, велика літера після крапки) та апостроф (мясо → м'ясо). Кожну функцію можна вимкнути на сторінці «Виправлення».

    Вручну
    •  Двічі Shift або двічі Control — виправити щойно набране слово, а якщо виділено текст, то його. Ще раз — повернути назад.
    •  ⌃⌥L — те саме гарячою клавішею.
    •  ⌃⌥T — транслітерація виділеного, ⌃⌥S — сума прописом, ⌃⌥R — регістр.
    Літери й подвійні натискання налаштовуються на сторінці «Гарячі клавіші».

    Автозаміна
    Скорочення й пробіл замінюються вашим текстом. Список — на сторінці «Автозаміна»; готові скорочення .дата і .час.

    Меню угорі екрана
    «Не виправляти в цій програмі» вимикає виправлення в програмі, з якою ви щойно працювали. Розкладку для кожної програми задають на сторінці «Розкладки програм».

    Якщо нічого не виправляється
    •  Перевірте дозволи «Контроль вводу» та «Доступність» на сторінці «Загальні». Після оновлення їх треба видати заново.
    •  У macOS мають бути ввімкнені українська та англійська розкладки.
    •  У полях паролів і поки ввімкнено Secure Input (його вмикають і деякі термінали) виправлення не працює — так задумано.
    •  Про помилку напишіть через пункт меню «Повідомити про проблему…».

    Конфіденційність
    Набраний текст не передається в мережу й не записується в журнал. На диск із набраного потрапляє лише слово, виправлення якого ви скасували: у локальний список винятків (це можна вимкнути).
    """

    /// Показати журнал програмою за замовчуванням. `nil` — файл відкрито; інакше — що сказати людині (замість нього
    /// відкривається тека даних, якщо вона є).
    static func openLog(in dir: URL, open: (URL) -> Bool = { NSWorkspace.shared.open($0) }) -> String? {
        appLog?.flush()
        let file = dir.appendingPathComponent(FileLog.fileName)
        func short(_ u: URL) -> String { (u.path as NSString).abbreviatingWithTildeInPath }
        let exists = FileManager.default.fileExists(atPath: file.path)
        if exists, open(file) { return nil }
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: dir.path, isDirectory: &isDir), isDir.boolValue else {
            return "Журналу ще немає, як і теки даних \(short(dir))."
        }
        let folder = open(dir)
        if exists { return "Не вдалося відкрити журнал\(folder ? " — відкрито його теку" : ""). Файл: \(short(file))" }
        return "Журналу ще немає\(folder ? " — відкрито теку даних" : ""). Він з'явиться тут: \(short(file))"
    }
}

/// Прокручуваний системний текст лише для читання («Довідка», «Що нового»).
func readOnlyText(_ string: String, label: String) -> NSScrollView {
    let scroll = NSTextView.scrollableTextView()
    scroll.borderType = .bezelBorder
    let text = scroll.documentView as! NSTextView
    text.isEditable = false; text.isRichText = false
    text.font = .systemFont(ofSize: NSFont.systemFontSize); text.textColor = .labelColor
    text.textContainerInset = NSSize(width: 6, height: 6)
    text.string = string
    text.setAccessibilityLabel(label)
    return scroll
}

/// Чи є на екрані вікно, яке `NSApp.hide` забрав би (налаштування, довідка, «Що нового», повідомлення чи панель): тоді застосунок
/// не ховаємо. Мітка біля курсора має `canHide = false`, вікна значка й меню — без заголовка.
func ownWindowVisible() -> Bool {
    NSApp.windows.contains { $0.isVisible && $0.canHide && $0.styleMask.contains(.titled) }
}

/// Єдине немодальне вікно довідки.
final class HelpWindowController: NSObject, NSWindowDelegate {
    private(set) var window: NSWindow?
    private(set) var notes: NSTextView?
    private(set) var buttons: [String: ActionButton] = [:]
    private let open: (URL) -> Void

    init(open: @escaping (URL) -> Void) { self.open = open }

    func show() {
        if window == nil { build() }
        NSApp.activate(ignoringOtherApps: true)
        window!.makeKeyAndOrderFront(nil)
    }

    private func build() {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 480), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        w.title = "Довідка UaSwitch"
        w.isReleasedWhenClosed = false
        w.contentMinSize = NSSize(width: 640, height: 320)
        w.delegate = self
        let scroll = readOnlyText(Help.text, label: "Текст довідки")
        notes = scroll.documentView as? NSTextView

        let guide = ActionButton.make("Інструкція на GitHub") { [open] in open(Help.guide) }
        let privacy = ActionButton.make("Конфіденційність") { [open] in open(Help.privacy) }
        let close = ActionButton.make("Закрити") { [weak self] in self?.window?.close() }
        close.keyEquivalent = "\u{1b}"
        buttons = ["guide": guide, "privacy": privacy, "close": close]

        let content = NSView()
        for v in [scroll, guide, privacy, close] as [NSView] { v.translatesAutoresizingMaskIntoConstraints = false; content.addSubview(v) }
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: content.topAnchor, constant: 20), scroll.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20), scroll.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
            scroll.bottomAnchor.constraint(equalTo: close.topAnchor, constant: -16),
            guide.leadingAnchor.constraint(equalTo: scroll.leadingAnchor), guide.firstBaselineAnchor.constraint(equalTo: close.firstBaselineAnchor),
            privacy.leadingAnchor.constraint(equalTo: guide.trailingAnchor, constant: 12), privacy.firstBaselineAnchor.constraint(equalTo: close.firstBaselineAnchor),
            close.leadingAnchor.constraint(greaterThanOrEqualTo: privacy.trailingAnchor, constant: 12),
            close.trailingAnchor.constraint(equalTo: scroll.trailingAnchor), close.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -20)])
        w.contentView = content
        w.setContentSize(NSSize(width: 640, height: 480))
        w.center()
        window = w
    }

    func windowWillClose(_ notification: Notification) {
        window = nil
        // Без власних вікон UaSwitch не має лишатися активною, інакше не виправляла б набране.
        later { if !ownWindowVisible() { NSApp.hide(nil) } }
    }
}
