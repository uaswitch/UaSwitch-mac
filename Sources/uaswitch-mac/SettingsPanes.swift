import Cocoa

/// Усе системне, до чого звертаються сторінки; у `--uitest` підміняється.
struct SettingsEnvironment {
    var inputMonitoring: () -> Bool = { Permission.inputMonitoring.granted }
    var accessibility: () -> Bool = { Permission.accessibility.granted }
    var open: (URL) -> Void = { _ = NSWorkspace.shared.open($0) }
    var autostart = Autostart.system()
    /// M9.6 C: перевірка оновлень; задається меню-баром і `--uitest`.
    var updates: Updates?
    var appInfo: (String) -> AppInfo = AppInfo.system
    var runningApps: () -> [String] = SettingsEnvironment.systemRunningApps
    var chooseApps: (NSWindow, @escaping ([URL]) -> Void) -> Void = SettingsEnvironment.systemChooseApps
    var confirm: (NSWindow, Confirmation, @escaping (Bool) -> Void) -> Void = SettingsEnvironment.systemConfirm
    /// Вибір розкладки для програм, доданих через панель; `nil` — скасовано.
    var chooseLayout: (NSWindow, [String], @escaping (AppLanguages.Mode?) -> Void) -> Void = SettingsEnvironment.systemChooseLayout
    /// Видимі області екранів; перший — головний.
    var screens: () -> [NSRect] = { NSScreen.screens.map { $0.visibleFrame } }
    /// Файл для імпорту чи експорту; `nil` — скасовано.
    var chooseImportFile: (NSWindow, @escaping (URL?) -> Void) -> Void = SettingsEnvironment.systemChooseImportFile
    var chooseExportFile: (NSWindow, String, @escaping (URL?) -> Void) -> Void = SettingsEnvironment.systemChooseExportFile
    /// «Показати файл» у Finder.
    var revealFile: (URL) -> Void = { NSWorkspace.shared.activateFileViewerSelecting([$0]) }
    /// `nil` — журнал відкрито; інакше повідомлення під кнопкою.
    var showLog: () -> String? = { Help.openLog(in: WordList.defaultDir) }
    /// Розкладки для «Перевірки слова»: англійська, українська, увімкнені RU/BE.
    var wordCheckSources: (Layouts) -> [Layouts.Source] = { [$0.en, $0.ua].compactMap { $0 } + $0.otherCyrillic }

    static let inputMonitoringURL = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent")!
    static let accessibilityURL = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!
    static var keyboardURL: URL {
        if #available(macOS 13, *) { return URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension")! }
        return URL(string: "x-apple.systempreferences:com.apple.preference.keyboard")!
    }
}

/// Початок координат угорі, щоб прокручуваний вміст починався з верху.
private final class TopView: NSView { override var isFlipped: Bool { true } }

/// Кнопка з дією-замиканням.
class ActionButton: NSButton {
    var run: () -> Void = {}
    @objc func fire() { run() }
    static func make(_ title: String, _ run: @escaping () -> Void) -> ActionButton {
        let b = ActionButton(title: title, target: nil, action: nil)
        b.target = b; b.action = #selector(fire); b.run = run
        return b
    }
}

final class ActionPopUp: NSPopUpButton {
    var run: (Int) -> Void = { _ in }
    @objc func fire() { run(indexOfSelectedItem) }
}

private final class ActionSwitch: NSSwitch {
    var run: (Bool) -> Void = { _ in }
    @objc func fire() { run(state == .on) }
}

/// Повідомлення зі значком. Помилка чи увага — системна червона іконка й звичайний текст (`labelColor`): суцільний червоний
/// дрібний текст має замалий контраст. Порожнє повідомлення сховане.
final class NoticeView: NSStackView {
    enum Kind { case error, warning, success }
    let icon = NSImageView()
    let label = NSTextField(wrappingLabelWithString: "")
    private(set) var kind = Kind.error

    init(small: Bool = false) {
        super.init(frame: .zero)
        orientation = .horizontal; alignment = .top; spacing = 6; distribution = .fill
        let size = small ? NSFont.smallSystemFontSize : NSFont.systemFontSize
        label.font = .systemFont(ofSize: size); label.textColor = .labelColor; label.isSelectable = false
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        icon.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: size, weight: .regular)
        icon.setContentHuggingPriority(.required, for: .horizontal)
        icon.setContentCompressionResistancePriority(.required, for: .horizontal)
        addArrangedSubview(icon); addArrangedSubview(label)
        isHidden = true
    }
    required init?(coder: NSCoder) { fatalError("вікно створюється лише кодом") }

    /// Показати помилку; порожній рядок ховає повідомлення.
    var stringValue: String {
        get { label.stringValue }
        set { show(newValue) }
    }
    func show(_ text: String, _ kind: Kind = .error) {
        self.kind = kind
        label.stringValue = text
        let success = kind == .success
        icon.image = NSImage(systemSymbolName: success ? "checkmark.circle" : "exclamationmark.triangle.fill",
                             accessibilityDescription: success ? "Готово" : (kind == .warning ? "Увага" : "Помилка"))
        icon.contentTintColor = success ? .secondaryLabelColor : .systemRed
        isHidden = text.isEmpty
        if !text.isEmpty { NSAccessibility.post(element: label, notification: .valueChanged) }
    }
}

/// Системна рамка `NSBox` лише як тло за вмістом: висоту задає сам вміст (`NSBox` переноси рядків не враховує).
func framed(_ content: NSView) -> NSView {
    let box = NSBox(), view = NSView()
    box.titlePosition = .noTitle
    for v in [box, content] { v.translatesAutoresizingMaskIntoConstraints = false; view.addSubview(v) }
    NSLayoutConstraint.activate([
        box.leadingAnchor.constraint(equalTo: view.leadingAnchor), box.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        box.topAnchor.constraint(equalTo: view.topAnchor), box.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        content.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 12), content.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -12),
        content.topAnchor.constraint(equalTo: view.topAnchor, constant: 12), content.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -12)])
    return view
}

/// Заголовок блоку: один вигляд для всіх сторінок.
func heading(_ title: String) -> NSTextField {
    let label = NSTextField(labelWithString: title)
    label.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .semibold)
    return label
}

/// Блок налаштувань: заголовок (якщо є) над системною рамкою `NSBox`.
final class SettingsGroup: NSStackView {
    let box = NSBox()
    private(set) var titleLabel: NSTextField?
    convenience init(_ title: String?, _ content: NSView) {
        self.init(frame: .zero)
        orientation = .vertical; alignment = .leading; spacing = 8
        if let title {
            let label = heading(title); titleLabel = label
            addArrangedSubview(label)
            box.setAccessibilityLabel(title)
        }
        box.titlePosition = .noTitle
        box.contentViewMargins = NSSize(width: 12, height: 8)
        box.contentView = content
        addArrangedSubview(box)
        box.widthAnchor.constraint(equalTo: widthAnchor).isActive = true
    }
}

/// Сторінка налаштувань. Власних значень не зберігає: елементи читають `Monitor` у `sync()` і пишуть через `SettingsController`.
/// «Загальні», «Виправлення», «Гарячі клавіші» — тут; списки програм — `ListPaneViewController`,
/// списки слів і автозаміна — `WordsPaneViewController`; «Перевірка слова» — `WordCheckPaneViewController`, «Статистика» — `StatsPaneViewController`, «Імпорт і експорт» — `DataPaneViewController`.
class PaneViewController: NSViewController {
    let section: SettingsSection
    let controller: SettingsController
    let env: SettingsEnvironment
    var monitor: Monitor { controller.monitor }
    var syncers: [() -> Void] = []
    private let stack = NSStackView()
    private(set) var scroll = NSScrollView()

    /// Перемикачі за ключем `SettingsStore`.
    private(set) var switches: [String: NSSwitch] = [:]
    var buttons: [String: ActionButton] = [:]
    private(set) var popups: [String: ActionPopUp] = [:]
    private(set) var labels: [String: NSTextField] = [:]
    private(set) var recording: TextTool?
    private var keyMonitor: Any?
    private var keyError: (tool: TextTool, text: String)?
    private(set) var autostartSwitch: NSSwitch?
    private(set) var autostartNotice: NoticeView?
    private(set) var logNotice: NoticeView?
    /// Останнє перемикання не вдалося; тримається, доки не вдасться чи вікно не закриють.
    private var autostartError: (text: String, state: AutostartState)?

    required init(_ section: SettingsSection, controller: SettingsController, env: SettingsEnvironment) {
        self.section = section; self.controller = controller; self.env = env
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError("вікно створюється лише кодом") }
    deinit { if let m = keyMonitor { NSEvent.removeMonitor(m) } }

    override func loadView() {
        stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 16
        stack.translatesAutoresizingMaskIntoConstraints = false
        let document = TopView()
        document.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(stack)
        scroll.documentView = document
        scroll.hasVerticalScroller = true; scroll.autohidesScrollers = true; scroll.drawsBackground = false
        view = scroll
        let clip = scroll.contentView
        NSLayoutConstraint.activate([
            document.topAnchor.constraint(equalTo: clip.topAnchor), document.leadingAnchor.constraint(equalTo: clip.leadingAnchor), document.widthAnchor.constraint(equalTo: clip.widthAnchor),
            stack.topAnchor.constraint(equalTo: document.topAnchor, constant: 16), stack.bottomAnchor.constraint(equalTo: document.bottomAnchor, constant: -20),
            stack.leadingAnchor.constraint(equalTo: document.leadingAnchor, constant: 20), stack.trailingAnchor.constraint(equalTo: document.trailingAnchor, constant: -20)])
        build()
        sync()
    }

    func sync() { syncers.forEach { $0() } }
    /// Вікно закривається: тимчасово введене прибрати.
    func windowClosed() { autostartError = nil; logNotice?.show("") }

    func build() {
        switch section {
        case .general: buildGeneral()
        case .correction: buildCorrection()
        case .hotkeys: buildHotkeys()
        case .appearance: buildAppearance()
        default: break // решта розділів — у підкласах
        }
    }

    // MARK: сторінки

    private func buildGeneral() {
        group("Робота програми", [
            toggle("Enabled", "UaSwitch увімкнено", "Вимкнений UaSwitch нічого не виправляє, а гарячі клавіші не діють."),
            toggle("PauseInGames", "Пауза у повноекранних програмах"),
            autostartRow(),
        ])
        group("Оновлення", [
            toggle("CheckUpdates", "Перевіряти оновлення автоматично", "Раз на добу запитує GitHub про нову версію. Нічого не завантажує й не встановлює."),
            updatesRow(),
        ])
        group("Системні дозволи", [
            permission("inputMonitoring", "Контроль вводу", env.inputMonitoring, SettingsEnvironment.inputMonitoringURL),
            permission("accessibility", "Доступність", env.accessibility, SettingsEnvironment.accessibilityURL),
        ])
        let hint = secondary(Permission.updateHint)
        hint.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        labels["updateHint"] = hint
        fill(hint)
        syncers.append { [weak hint, env] in hint?.isHidden = env.inputMonitoring() && env.accessibility() }
        let keyboard = ActionButton.make("Відкрити…") { [env] in env.open(SettingsEnvironment.keyboardURL) }
        keyboard.setAccessibilityLabel("Відкрити налаштування клавіатури")
        buttons["keyboard"] = keyboard
        group("Клавіатура", [row("Перемикання розкладки через Caps Lock", "Вмикається в macOS: Клавіатура → Джерела введення → Редагувати…", [keyboard])])
        let problem = NoticeView(small: true)
        let log = ActionButton.make("Відкрити журнал") { [env, weak problem] in problem?.show(env.showLog() ?? "", .warning) }
        buttons["openLog"] = log; logNotice = problem
        group("Діагностика", [row("Журнал роботи", "Лише технічні події, без набраного тексту. Нікуди не надсилається.", [log], extra: problem)])
    }

    private func buildCorrection() {
        group("Автоматичне виправлення", [
            toggle("AutoMode", "Виправляти слова після пробілу"),
            toggle("EarlySwitch", "Виправлення під час введення", "Не чекаючи пробілу: з 4-ї літери, якщо такий початок слова не трапляється в поточній мові. Діє разом із виправленням після пробілу."),
        ])
        group("Правопис і пунктуація", [
            toggle("FixApostrophe", "Апостроф", "мясо → м'ясо"),
            toggle("FixG", "Літера «ґ»", "гудзик → ґудзик"),
            toggle("AutoComma", "Коми перед сполучниками", "що, щоб, але, який…"),
            toggle("SpaceAfterPunct", "Пробіл після розділових знаків", "Привіт,як → Привіт, як"),
        ])
        group("Регістр літер", [
            toggle("FixCaps", "Випадковий Caps Lock", "пРИВІТ → Привіт"),
            toggle("FixTwoCaps", "Дві великі літери на початку", "ПРивіт → Привіт"),
            toggle("SentenceCaps", "Велика літера на початку речення", "так. добре → так. Добре"),
        ])
        group("Захист від небажаних виправлень", [
            toggle("SkipPasswords", "Не виправляти слова, схожі на паролі"),
            toggle("RespectManual", "Не виправляти перше слово після ручної зміни розкладки"),
        ])
        group("Скасування виправлень", [
            toggle("BackspaceUndo", "Backspace скасовує автовиправлення"),
            toggle("UndoAddsException", "Запам'ятовувати скасовані слова", "Додає їх у слова-винятки."),
        ])
        group("Російська та білоруська розкладки", [
            toggle("FixOtherCyrillic", "Виправляти англійські слова", "руддщ → hello"),
            toggle("FixUaInRu", "Виправляти українські слова (бета)", "привыт → привіт"),
        ])
    }

    private func buildAppearance() {
        let menuFont = NSFont.menuBarFont(ofSize: 0)
        group("Значок у меню-барі", [StatusIcon.text, StatusIcon.flags].map { style in
            let wantsFlags = StatusIcon.isFlags(style)
            let radio = ActionButton.make(StatusIcon.title(style)) { [weak self] in
                guard let self else { return }
                // повторний вибір того самого вигляду не замінює «mono» чи «dot» із Windows
                if StatusIcon.isFlags(self.monitor.iconStyle) != wantsFlags { self.controller.setIconStyle(style) }
                self.sync()
            }
            radio.setButtonType(.radio)
            buttons["style-" + style] = radio
            syncers.append { [weak self, weak radio] in
                guard let self else { return }
                radio?.state = StatusIcon.isFlags(self.monitor.iconStyle) == wantsFlags ? .on : .off
            }
            let samples: [NSView] = ["UA", "EN"].map { base in
                if wantsFlags, let flag = StatusIcon.flag(base) { return NSImageView(image: flag) }
                let label = NSTextField(labelWithString: base); label.font = menuFont
                return label
            }
            let preview = NSStackView(views: samples)
            preview.spacing = 12
            preview.identifier = NSUserInterfaceItemIdentifier("preview-" + style)
            let spacer = NSView(); spacer.setContentHuggingPriority(NSLayoutConstraint.Priority(1), for: .horizontal)
            let line = NSStackView(views: [radio, spacer, preview])
            line.distribution = .fill
            return line
        })
        fill(secondary("Пауза позначається «⏸», програма-виняток — «×» поряд зі значком."))
        let modes = ActionPopUp()
        modes.addItems(withTitles: IndicatorMode.all.map(IndicatorMode.title))
        modes.setAccessibilityLabel("Показувати мітку")
        modes.target = modes; modes.action = #selector(ActionPopUp.fire)
        modes.run = { [weak self] i in self?.controller.setIndicatorMode(IndicatorMode.all[i]); self?.sync() }
        popups[IndicatorMode.key] = modes
        syncers.append { [weak self, weak modes] in
            guard let self else { return }
            modes?.selectItem(at: IndicatorMode.all.firstIndex(of: self.monitor.indicatorMode) ?? 1)
        }
        group("Мітка біля курсора", [
            row("Показувати мітку", "Мова біля текстового курсора чи вказівника; «⇪» — увімкнено Caps Lock.", [modes]),
            toggle("IndicatorBig", "Більша мітка"),
            toggle("IndicatorHideFullScreen", "Ховати в повноекранному режимі"),
        ])
        group("Сигнал виправлення", [
            toggle("Sound", "Тихий звук при виправленні"),
            toggle("Flash", "Підсвічувати значок при виправленні"),
        ])
    }

    private func buildHotkeys() {
        group("Подвійне натискання", [
            toggle("DoubleShift", "Подвійний Shift (⇧)", "Виправляє слово чи виділений текст."),
            toggle("DoubleCtrl", "Подвійний Control (⌃)", "Виправляє слово чи виділений текст."),
        ])
        group("Сполучення клавіш", [
            hotkey(.fixLayout, "HotkeyConvert", "Виправити слово чи виділений текст", nil),
            hotkey(.translit, "HotkeyTranslit", "Транслітерація", "Шевченко → Shevchenko"),
            hotkey(.amount, "HotkeyAmount", "Сума прописом", "1250,50 → Одна тисяча двісті п'ятдесят…"),
            hotkey(.cycleCase, "HotkeyCase", "Зміна регістру", "привіт → ПРИВІТ → Привіт"),
        ])
        let restore = ActionButton.make("Відновити стандартні") { [weak self] in
            self?.stopRecording(); self?.keyError = nil; self?.controller.resetHotkeys()
        }
        buttons["restoreHotkeys"] = restore
        stack.addArrangedSubview(restore)
    }

    // MARK: елементи

    /// Кнопки «+» і «−» під таблицею списку.
    func plusMinus(_ add: NSButton, _ addLabel: String, _ remove: NSButton) -> NSStackView {
        for (button, label) in [(add, addLabel), (remove, "Видалити вибране")] {
            button.bezelStyle = .smallSquare
            button.setAccessibilityLabel(label); button.toolTip = label
            button.widthAnchor.constraint(equalToConstant: 28).isActive = true; button.heightAnchor.constraint(equalToConstant: 24).isActive = true
        }
        let stack = NSStackView(views: [add, remove])
        stack.spacing = -1
        return stack
    }

    func fill(_ v: NSView) { stack.addArrangedSubview(v); v.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true }

    func secondary(_ text: String) -> NSTextField {
        let l = NSTextField(wrappingLabelWithString: text)
        l.textColor = .secondaryLabelColor; l.isSelectable = false
        l.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return l
    }

    /// Блок із рядками, розділеними системними розділювачами.
    @discardableResult
    func group(_ title: String?, _ rows: [NSView]) -> SettingsGroup {
        let list = NSStackView()
        list.orientation = .vertical; list.alignment = .leading; list.spacing = 8
        for (i, r) in rows.enumerated() {
            if i > 0 { let line = NSBox(); line.boxType = .separator; list.addArrangedSubview(line); line.widthAnchor.constraint(equalTo: list.widthAnchor).isActive = true }
            list.addArrangedSubview(r); r.widthAnchor.constraint(equalTo: list.widthAnchor).isActive = true
        }
        let group = SettingsGroup(title, list)
        fill(group)
        return group
    }

    func row(_ title: String, _ note: String?, _ controls: [NSView], extra: NSView? = nil) -> NSView {
        let name = NSTextField(wrappingLabelWithString: title); name.isSelectable = false
        let texts = NSStackView(views: [name])
        texts.orientation = .vertical; texts.alignment = .leading; texts.spacing = 2
        if let note {
            let n = secondary(note); n.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
            texts.addArrangedSubview(n)
        }
        if let extra { texts.addArrangedSubview(extra) }
        let right = NSStackView(views: controls)
        right.orientation = .horizontal; right.spacing = 10
        right.setHuggingPriority(.required, for: .horizontal)
        right.setContentCompressionResistancePriority(.required, for: .horizontal)
        let v = NSView()
        for s in [texts, right] { s.translatesAutoresizingMaskIntoConstraints = false; v.addSubview(s) }
        NSLayoutConstraint.activate([
            texts.leadingAnchor.constraint(equalTo: v.leadingAnchor), texts.topAnchor.constraint(equalTo: v.topAnchor, constant: 2), texts.bottomAnchor.constraint(equalTo: v.bottomAnchor, constant: -2),
            texts.trailingAnchor.constraint(equalTo: right.leadingAnchor, constant: -16),
            right.trailingAnchor.constraint(equalTo: v.trailingAnchor), right.centerYAnchor.constraint(equalTo: v.centerYAnchor),
            v.heightAnchor.constraint(greaterThanOrEqualTo: right.heightAnchor, constant: 4)])
        return v
    }

    /// Перемикач налаштування з `SettingsStore.items`: шлях і інверсія — звідти ж.
    func makeSwitch(_ key: String, _ title: String) -> NSSwitch {
        guard let item = SettingsStore.items.first(where: { $0.key == key }) else { fatalError("невідомий ключ \(key)") }
        let s = ActionSwitch()
        s.target = s; s.action = #selector(ActionSwitch.fire)
        s.identifier = NSUserInterfaceItemIdentifier(key)
        s.setAccessibilityLabel(title)
        s.run = { [controller] on in controller.set(item.path, item.inverted ? !on : on) }
        syncers.append { [weak s, weak self] in
            guard let self else { return }
            let v = self.monitor[keyPath: item.path]
            s?.state = (item.inverted ? !v : v) ? .on : .off
        }
        switches[key] = s
        return s
    }

    private func toggle(_ key: String, _ title: String, _ note: String? = nil) -> NSView { row(title, note, [makeSwitch(key, title)]) }

    private func autostartRow() -> NSView {
        let title = "Запускати разом із macOS"
        let toggle = ActionSwitch()
        toggle.target = toggle; toggle.action = #selector(ActionSwitch.fire)
        toggle.setAccessibilityLabel(title)
        toggle.run = { [weak self] on in
            guard let self else { return }
            self.autostartError = self.env.autostart.set(on) ? nil
                : ("Не вдалося \(on ? "увімкнути" : "вимкнути") автозапуск. Подробиці — в журналі.", self.env.autostart.state)
            self.sync()
        }
        let open = ActionButton.make("Відкрити…") { [env] in env.autostart.openSystemSettings() }
        open.setAccessibilityLabel("Відкрити налаштування об'єктів входу")
        let notice = NoticeView(small: true)
        autostartSwitch = toggle; autostartNotice = notice; buttons["autostart"] = open
        syncers.append { [weak self, weak toggle, weak notice, weak open] in
            guard let self else { return }
            let state = self.env.autostart.state
            toggle?.state = state == .on || state == .requiresApproval ? .on : .off
            toggle?.isEnabled = true
            if let e = self.autostartError, e.state != state { self.autostartError = nil } // стан змінили деінде: помилка застаріла
            open?.isHidden = state != .requiresApproval
            switch state {
            case .unavailable(let why): toggle?.isEnabled = false; notice?.show(why, .warning)
            case .requiresApproval: notice?.show("macOS не запустить UaSwitch, доки ви не дозволите це в «Загальні → Елементи входу».", .warning)
            case .on, .off: notice?.show(self.autostartError?.text ?? "")
            }
        }
        return row(title, nil, [open, toggle], extra: notice)
    }

    private func updatesRow() -> NSView {
        let button = ActionButton.make("Перевірити оновлення") { [env] in env.updates?.check(manual: true) }
        buttons["checkUpdates"] = button
        syncers.append { [weak button, env] in
            let busy = env.updates?.checking == true
            button?.title = busy ? "Перевіряємо…" : "Перевірити оновлення"
            button?.isEnabled = !busy && env.updates != nil
        }
        return row("Версія \(Product.version)", nil, [button])
    }

    private func permission(_ id: String, _ title: String, _ granted: @escaping () -> Bool, _ url: URL) -> NSView {
        let icon = NSImageView(), status = NSTextField(labelWithString: "")
        status.textColor = .secondaryLabelColor
        let button = ActionButton.make("Відкрити…") { [env] in env.open(url) }
        button.setAccessibilityLabel("Відкрити системні налаштування: \(title)")
        buttons[id] = button; labels[id] = status
        syncers.append {
            let ok = granted()
            status.stringValue = ok ? "Дозволено" : "Не дозволено"
            icon.image = NSImage(systemSymbolName: ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill", accessibilityDescription: status.stringValue)
            icon.contentTintColor = ok ? .systemGreen : .systemOrange
        }
        return row(title, nil, [icon, status, button])
    }

    // MARK: гарячі клавіші

    private func hotkey(_ tool: TextTool, _ key: String, _ title: String, _ note: String?) -> NSView {
        let record = ActionButton.make("") { [weak self] in self?.toggleRecording(tool) }
        record.widthAnchor.constraint(greaterThanOrEqualToConstant: 96).isActive = true
        buttons[key] = record
        let message = NoticeView(small: true)
        labels[key] = message.label
        syncers.append { [weak self, weak record] in
            guard let self, let record else { return }
            let combo = "⌃⌥" + self.monitor.toolKeys.label(tool)
            record.title = self.recording == tool ? "Натисніть клавішу…" : combo
            record.setAccessibilityLabel("\(title): \(combo). Змінити клавішу")
            var error = self.keyError?.tool == tool ? self.keyError!.text : ""
            if error.isEmpty && self.controller.hotkeyFailures.contains(tool) { error = "Сполучення \(combo) недоступне: його займає система чи інша програма." }
            if self.recording == tool { error = "" }
            message.stringValue = error
        }
        return row(title, note, [record, makeSwitch(key, "\(title): гаряча клавіша")], extra: message)
    }

    private func toggleRecording(_ tool: TextTool) {
        let again = recording == tool
        stopRecording()
        keyError = nil
        if !again {
            recording = tool
            controller.suspendHotkeys() // інакше вже призначені сполучення перехопила б система
            // Не `self?.record(e) ?? e`: `nil` від `record` означає «клавішу спожито», а `??` пустив би її далі у вікно
            keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
                guard let self else { return e }
                return self.record(e)
            }
        }
        sync()
    }

    /// Припинити запис і повернути реєстрацію гарячих клавіш. Викликається також при зміні розділу, втраті фокуса й закритті вікна.
    func stopRecording() {
        guard recording != nil else { return }
        recording = nil
        if let m = keyMonitor { NSEvent.removeMonitor(m); keyMonitor = nil }
        controller.resumeHotkeys()
        sync()
    }

    private func record(_ e: NSEvent) -> NSEvent? {
        guard let tool = recording, e.window === view.window else { return e }
        if e.modifierFlags.contains(.command) { stopRecording(); return e } // ⌘W, ⌘Q тощо діють як завжди
        if e.keyCode == 53 { stopRecording(); return nil } // Esc
        let key = (Array(65...90) + Array(48...57)).first { TextToolKeys.keyCode($0) == e.keyCode }
        stopRecording()
        if let key {
            if !controller.setToolKey(tool, key) {
                let taken = TextTool.hotkeyTools.contains { $0 != tool && monitor.toolKeys.key($0) == key }
                let combo = "⌃⌥" + String(UnicodeScalar(UInt8(key)))
                keyError = (tool, taken ? "\(combo) уже призначено іншій дії. Залишено попереднє." : "\(combo) займає система чи інша програма. Залишено попереднє.")
            }
        } else { keyError = (tool, "Підійде лише літера A–Z або цифра. Залишено попереднє.") }
        sync()
        return nil
    }
}
