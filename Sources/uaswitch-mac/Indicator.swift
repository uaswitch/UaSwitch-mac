import Carbon
import Cocoa

/// Мітка поточної мови біля курсора (M8.3, `LangIndicator.cs` у Windows): «UA», «EN», з «⇪» при Caps Lock.
/// Значення — ключ `IndicatorMode`, як у Windows. Позначки Num Lock на Mac немає.
enum IndicatorMode {
    static let key = "IndicatorMode"
    static let off = "off", change = "switch", text = "text", always = "always"
    static let all = [off, change, text, always]
    static func title(_ mode: String) -> String {
        switch mode {
        case off: return "Вимкнено"
        case text: return "У текстових полях"
        case always: return "Завжди"
        default: return "Під час перемикання"
        }
    }
}

/// Нативна панель, що не забирає фокус і пропускає кліки. Вигляд — системний: фон вікна, `labelColor`, системні тінь і кути.
final class IndicatorPanel: NSPanel {
    let label = NSTextField(labelWithString: "")

    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 36, height: 22), styleMask: [.titled, .fullSizeContentView, .nonactivatingPanel], backing: .buffered, defer: true)
        titleVisibility = .hidden; titlebarAppearsTransparent = true
        for b in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] { standardWindowButton(b)?.isHidden = true }
        ignoresMouseEvents = true
        canHide = false // інакше `NSApp.hide` після закриття налаштувань прибирає мітку, а `visible` лишається true
        hidesOnDeactivate = false; isReleasedWhenClosed = false; isExcludedFromWindowsMenu = true; animationBehavior = .none
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .transient]
        label.translatesAutoresizingMaskIntoConstraints = false
        label.alignment = .center
        contentView!.addSubview(label)
        NSLayoutConstraint.activate([label.centerXAnchor.constraint(equalTo: contentView!.centerXAnchor), label.centerYAnchor.constraint(equalTo: contentView!.centerYAnchor)])
    }
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    // позицію обчислює `Indicator`; система не повинна зсувати «заголовок» під рядок меню
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }

    /// Текст і розмір мітки; повертає розмір панелі.
    @discardableResult
    func show(_ text: String, big: Bool) -> NSSize {
        label.stringValue = text
        label.font = .boldSystemFont(ofSize: big ? 17 : NSFont.systemFontSize)
        let fit = label.intrinsicContentSize
        let size = NSSize(width: ceil(fit.width) + (big ? 16 : 12), height: ceil(fit.height) + 6)
        if frame.size != size { setFrame(NSRect(origin: frame.origin, size: size), display: true) }
        return size
    }
}

final class Indicator {
    /// Що відомо про фокус: читається поза головним потоком, бо чужа програма може відповідати повільно.
    struct Probe: Equatable {
        var inText = false
        var secure = false
        /// Текстовий курсор у координатах Cocoa; `nil` — програма його не показує.
        var caret: NSRect?
        var fullScreen = false
    }

    static let flashTime = 1.5, typingTime = 4.0, tick = 1.0

    static func label(_ base: String, caps: Bool) -> String { caps ? base + " ⇪" : base }

    /// «UA», інакше перші дві літери мови; джерело без коду мови (Unicode Hex Input) — «··».
    static func base(isUa: Bool, language: String?) -> String {
        if isUa { return "UA" }
        let code = String((language ?? "").prefix(2)).uppercased()
        return code.isEmpty ? "··" : code
    }

    /// Місце мітки: праворуч від текстового курсора, інакше праворуч-нижче вказівника; біля краю екрана — по інший бік.
    static func origin(caret: NSRect?, mouse: NSPoint, size: NSSize, screen: NSRect) -> NSPoint {
        var p = caret.map { NSPoint(x: $0.maxX + 6, y: $0.midY - size.height / 2) } ?? NSPoint(x: mouse.x + 14, y: mouse.y - 20 - size.height)
        if p.x + size.width > screen.maxX { p.x -= size.width + 24 }
        if p.y < screen.minY { p.y += size.height + 28 }
        p.x = min(max(p.x, screen.minX), screen.maxX - size.width)
        p.y = min(max(p.y, screen.minY), screen.maxY - size.height)
        return NSPoint(x: p.x.rounded(), y: p.y.rounded())
    }

    private let monitor: Monitor
    private(set) lazy var panel = IndicatorPanel()

    // Усе системне — через ці замикання; selftest їх підміняє.
    var base: () -> String = { "··" }
    var front: () -> (pid: pid_t, id: String?) = { let a = NSWorkspace.shared.frontmostApplication; return (a?.processIdentifier ?? 0, a?.bundleIdentifier) }
    var capsOn: () -> Bool = { CGEventSource.flagsState(.combinedSessionState).contains(.maskAlphaShift) }
    var secureInput: () -> Bool = { IsSecureEventInputEnabled() }
    var mouse: () -> NSPoint = { NSEvent.mouseLocation }
    /// Монітор обирається за `frame` (без перекриттів), мітка тримається в його `visibleFrame`.
    var screens: () -> [(frame: NSRect, visible: NSRect)] = { NSScreen.screens.map { ($0.frame, $0.visibleFrame) } }
    var clock: () -> Double = { ProcessInfo.processInfo.systemUptime }
    var read: (pid_t, Bool) -> Probe = Indicator.systemProbe
    /// `nil` — читати одразу на головному потоці (тести).
    var queue: DispatchQueue? = DispatchQueue(label: "ua.uaswitch.indicator", qos: .userInteractive)

    private(set) var visible = false
    private var probe = Probe()
    private var mode = IndicatorMode.off
    private var flashUntil = 0.0, lastKey = -Double.infinity, keyMouse = NSPoint.zero
    private var lastLabel = "", lastCaps = false
    private var reading = false, again = false
    private var scheduled: Timer?, hideTimer: Timer?, ticker: Timer?, retry: Timer?
    /// Зростає, коли фокус міг змінитись: результат читання, почате раніше, відкидається.
    private var generation = 0
    /// Програма, для якої вже є прочитаний фокус: лише тоді можна підписуватись (відомо, що це не поле пароля).
    private var known: pid_t = 0
    /// Повний екран перевіряється не на кожне натискання: після зміни програми, простору чи вікна й не частіше за раз на секунду.
    private var fullScreen = false, fullScreenDue = true, fullScreenAt = -Double.infinity
    private var mouseMonitor: Any?
    private var observer: AXObserver?
    private(set) var observed: pid_t = 0
    private var attempts = 0

    init(monitor: Monitor) { self.monitor = monitor }
    deinit { stop() }

    /// Зняти все: підписку Accessibility, таймери, стеження за мишею й саму панель.
    func stop() {
        mode = IndicatorMode.off; generation &+= 1
        unwatch()
        cancelTimers()
        ticker?.invalidate(); ticker = nil
        if let m = mouseMonitor { NSEvent.removeMonitor(m); mouseMonitor = nil }
        if visible { visible = false; panel.orderOut(nil) }
    }

    private func cancelTimers() {
        scheduled?.invalidate(); scheduled = nil
        hideTimer?.invalidate(); hideTimer = nil
        flashUntil = 0
    }

    /// У винятках і під час Secure Input фокус не читається й підписки немає.
    private var excluded: Bool { monitor.excluded.contains(front().id) }
    private var blocked: Bool { secureInput() || excluded }

#if UASWITCH_QA
    /// Чи працює щось періодичне чи підписане на чужі події (для перевірки «спокою»).
    var activeSources: [String] { [ticker != nil ? "таймер" : nil, mouseMonitor != nil ? "миша" : nil, observer != nil ? "AX" : nil, hideTimer != nil ? "гасіння" : nil, scheduled != nil ? "читання" : nil, retry != nil ? "повтор" : nil].compactMap { $0 } }
    var timers: [Timer] { [ticker, scheduled, hideTimer, retry].compactMap { $0 } }
#endif

    // MARK: події

    /// Застосувати налаштування (запуск і кожна зміна).
    func apply() {
        let new = monitor.indicatorMode
        if new != mode {
            mode = new
            cancelTimers()
            lastLabel = base()
        }
        if monitor.paused { cancelTimers() }
        lastCaps = capsOn()
        generation &+= 1; fullScreenDue = true
        refresh()
    }

    /// Подія слухача клавіатури. Викликається з його колбека: лише запам'ятати й запланувати.
    /// Caps Lock — з прапорів самої події: на вході слухача загальний стан може відставати.
    func input(_ type: CGEventType, _ flags: CGEventFlags = []) {
        guard mode != IndicatorMode.off, !monitor.paused else { return }
        switch type {
        case .keyDown: lastKey = clock(); keyMouse = mouse()
        case .flagsChanged:
            let caps = flags.contains(.maskAlphaShift)
            guard caps != lastCaps else { return } // Shift, Control тощо мітку не чіпають
            lastCaps = caps; flash()
        default: generation &+= 1 // клік: фокус міг перейти в інше поле
        }
        if mode == IndicatorMode.change && !visible && type != .flagsChanged { return } // нема чого ні показувати, ні рухати
        schedule()
    }

    func layoutChanged() {
        guard mode != IndicatorMode.off else { return }
        let now = base(), changed = now != lastLabel
        lastLabel = now
        guard !monitor.paused else { return } // зміна на паузі не має спалахнути після неї
        lastCaps = capsOn()
        if changed { flash() }
        schedule()
    }

    /// Активною стала інша програма.
    func appChanged() {
        guard mode != IndicatorMode.off else { return }
        generation &+= 1
        lastKey = -.infinity; probe = Probe(); known = 0; fullScreen = false; fullScreenDue = true
        unwatch()
        guard !monitor.paused else { return }
        lastCaps = capsOn()
        if blocked { render() } // у виняток чи під Secure Input — сховати одразу
        schedule() // Secure Input попередньої програми гасне трохи пізніше за сповіщення: перечитати, а не чекати таймера
    }

    /// Інший простір (зокрема повноекранний).
    func spaceChanged() {
        fullScreenDue = true
        refresh()
    }

    /// Сповіщення Accessibility активної програми.
    func focusChanged(_ notification: String) {
        switch notification {
        case kAXFocusedUIElementChangedNotification, kAXFocusedWindowChangedNotification:
            generation &+= 1
            if notification == kAXFocusedWindowChangedNotification { fullScreenDue = true }
        case kAXWindowResizedNotification: fullScreenDue = true
        default: break
        }
        schedule()
    }

    private func flash() {
        flashUntil = clock() + Self.flashTime
        hideTimer?.invalidate()
        hideTimer = after(Self.flashTime) { [weak self] in self?.hideTimer = nil; self?.render() }
    }

    /// Прочитати фокус трохи згодом: програма ще обробляє натискання. Кілька подій поспіль — одне читання.
    private func schedule() {
        guard scheduled == nil else { return }
        scheduled = after(0.05) { [weak self] in self?.scheduled = nil; self?.refresh() }
    }

    func refresh() {
        guard mode != IndicatorMode.off, !monitor.paused else { unwatch(); render(); return }
        if blocked { probe = Probe(secure: secureInput()); known = 0; unwatch(); render(); return } // `secure` тримає таймер, доки не прочитаємо
        // у режимі перемикання без читання, поки нема чого показувати
        guard mode != IndicatorMode.change || clock() < flashUntil else { unwatch(); render(); return }
        if reading { again = true; return }
        let pid = front().pid, asked = generation
        let check = monitor.indicatorHideFullScreen && (fullScreenDue || clock() - fullScreenAt >= Self.tick * 0.9)
        if check { fullScreenDue = false; fullScreenAt = clock() }
        guard let queue else { finish(read(pid, check), pid: pid, asked: asked, checked: check); return }
        reading = true
        let read = self.read
        queue.async { [weak self] in
            let result = read(pid, check)
            DispatchQueue.main.async {
                guard let self else { return }
                self.reading = false
                self.finish(result, pid: pid, asked: asked, checked: check)
                if self.again { self.again = false; self.schedule() }
            }
        }
    }

    private func finish(_ result: Probe, pid: pid_t, asked: Int, checked: Bool) {
        // поки читали, змінились програма чи фокус, увімкнулись пауза, виняток або Secure Input
        guard asked == generation, pid == front().pid, !blocked, !monitor.paused, mode != IndicatorMode.off else {
            if checked { fullScreenDue = true }
            if mode != IndicatorMode.off { schedule() }
            return
        }
        if checked { fullScreen = result.fullScreen }
        probe = result; probe.fullScreen = monitor.indicatorHideFullScreen && fullScreen
        known = pid
        watchFocus()
        render()
    }

    // MARK: показ

    private var wanted: Bool {
        guard mode != IndicatorMode.off, !monitor.paused, !secureInput(), !probe.secure, !monitor.excluded.contains(front().id),
              !(monitor.indicatorHideFullScreen && probe.fullScreen) else { return false }
        switch mode {
        case IndicatorMode.always: return true
        case IndicatorMode.text: return probe.inText
        default: return clock() < flashUntil
        }
    }

    /// Набирали щойно й миша з того часу не рухалась.
    private var typing: Bool { let m = mouse(); return clock() - lastKey < Self.typingTime && abs(m.x - keyMouse.x) + abs(m.y - keyMouse.y) < 4 }
    /// У полі тексту мітка стоїть біля курсора; в інших режимах — лише під час набору, інакше біля вказівника (як у Windows).
    private var caret: NSRect? { mode == IndicatorMode.text || typing ? probe.caret : nil }

    private func render() {
        if wanted {
            panel.show(Self.label(base(), caps: lastCaps), big: monitor.indicatorBig)
            place()
            if !visible || !panel.isVisible { visible = true; panel.orderFrontRegardless() } // панель могли прибрати ззовні
        } else if visible {
            visible = false; panel.orderOut(nil)
        }
        follow()
    }

    private func place() {
        let at = caret, m = mouse(), anchor = at.map { NSPoint(x: $0.minX, y: $0.midY) } ?? m, all = screens()
        guard let screen = all.first(where: { NSMouseInRect(anchor, $0.frame, false) }) ?? all.first else { return }
        let p = Self.origin(caret: at, mouse: m, size: panel.frame.size, screen: screen.visible)
        if panel.frame.origin != p { panel.setFrameOrigin(p) }
    }

    /// Стежити за мишею — лише поки мітка видима; таймер — поки видима, у режимі «завжди» або поки чекаємо виходу з поля пароля.
    private func follow() {
        if visible, mouseMonitor == nil {
            mouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged, .leftMouseUp, .scrollWheel]) { [weak self] e in
                guard let self, self.visible else { return }
                self.place()
                if e.type == .scrollWheel || e.type == .leftMouseUp { self.schedule() }
            }
        } else if !visible, let m = mouseMonitor { NSEvent.removeMonitor(m); mouseMonitor = nil }
        // Secure Input і поле пароля не повідомляють про своє завершення без підписки — перевіряємо раз на секунду
        let waiting = mode == IndicatorMode.always || (mode == IndicatorMode.text && (secureInput() || probe.secure))
        let needsTick = visible || (waiting && !monitor.paused && !excluded)
        if needsTick, ticker == nil {
            let t = Timer(timeInterval: Self.tick, repeats: true) { [weak self] _ in
                guard let self else { return }
                self.lastCaps = self.capsOn(); self.refresh()
            }
            t.tolerance = 0.3
            RunLoop.main.add(t, forMode: .common); ticker = t
        } else if !needsTick { ticker?.invalidate(); ticker = nil }
    }

    // MARK: Accessibility

    /// У режимах «у текстових полях» і «завжди» сповіщення активної програми замість опитування.
    /// Лише після читання її фокуса: у винятках, під Secure Input і в полі пароля підписки немає.
    private func watchFocus() {
        let f = front()
        let needed = (mode == IndicatorMode.text || mode == IndicatorMode.always) && !monitor.paused && !blocked && known == f.pid && !probe.secure
        let pid = needed ? f.pid : 0
        guard pid != observed else { return }
        unwatch()
        observed = pid; attempts = 0
        if pid > 0, pid != getpid() { subscribe(pid) }
    }

    private func unwatch() {
        retry?.invalidate(); retry = nil
        if let o = observer { CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(o), .commonModes) }
        observer = nil; observed = 0
    }

    /// Підписка — поза головним потоком (чужа програма може відповідати повільно). Щойно активована програма часто ще не
    /// готова (`cannotComplete`): повторюємо кілька разів, інакше в режимі «у текстових полях» мітка так і не з'явилась би.
    private func subscribe(_ pid: pid_t) {
        attempts += 1
        let ref = Unmanaged.passUnretained(self).toOpaque()
        (queue ?? .main).async { [weak self] in
            var created: AXObserver?
            guard AXObserverCreate(pid, { _, _, name, ref in Unmanaged<Indicator>.fromOpaque(ref!).takeUnretainedValue().focusChanged(name as String) }, &created) == .success, let o = created else { return }
            let app = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(app, 0.25)
            var busy = false
            for name in [kAXFocusedUIElementChangedNotification, kAXSelectedTextChangedNotification, kAXFocusedWindowChangedNotification, kAXWindowMovedNotification, kAXWindowResizedNotification] {
                if AXObserverAddNotification(o, app, name as CFString, ref) == .cannotComplete { busy = true; break }
            }
            DispatchQueue.main.async {
                guard let self, self.observed == pid, self.observer == nil else { return }
                if busy {
                    if self.attempts < 6 {
                        self.retry?.invalidate()
                        self.retry = after(0.5) { [weak self] in
                            guard let self else { return }
                            self.retry = nil
                            if self.observed == pid, self.observer == nil { self.subscribe(pid) }
                        }
                    }
                    return
                }
                CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(o), .commonModes)
                self.observer = o
                self.schedule() // фокус міг змінитись, поки підписувались
            }
        }
    }

    /// Місце курсора з меж сусідніх символів (координати Accessibility, згори вниз). Для порожнього діапазону `NSTextView`
    /// віддає межі на рядок вище, тому спершу беремо лівий край символу після курсора, в кінці тексту — правий край символу перед ним.
    static func caretRect(at index: Int, bounds: (CFRange) -> CGRect?, string: (CFRange) -> String?) -> CGRect? {
        func caret(_ x: CGFloat, _ r: CGRect) -> CGRect { CGRect(x: x, y: r.minY, width: 0, height: r.height) }
        if let next = bounds(CFRange(location: index, length: 1)) { return caret(next.minX, next) }
        let empty = bounds(CFRange(location: index, length: 0))
        guard index > 0, let previous = bounds(CFRange(location: index - 1, length: 1)) else { return empty }
        // порожній останній рядок: під рядком із переносом
        if string(CFRange(location: index - 1, length: 1)) == "\n" { return empty.map { caret($0.minX, previous.offsetBy(dx: 0, dy: previous.height)) } }
        return caret(previous.maxX, previous)
    }

    static func systemProbe(_ pid: pid_t, _ checkFullScreen: Bool) -> Probe {
        var p = Probe()
        if checkFullScreen { p.fullScreen = FullScreen.systemProbe(frontPID: pid) }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.15)
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXFocusedUIElementAttribute as CFString, &ref) == .success, let r = ref, CFGetTypeID(r) == AXUIElementGetTypeID() else { return p }
        let el = r as! AXUIElement
        AXUIElementSetMessagingTimeout(el, 0.15)
        func string(_ name: String) -> String { var v: CFTypeRef?; AXUIElementCopyAttributeValue(el, name as CFString, &v); return v as? String ?? "" }
        if string(kAXSubroleAttribute) == kAXSecureTextFieldSubrole as String { p.secure = true; return p }
        var range: CFTypeRef?
        let hasRange = AXUIElementCopyAttributeValue(el, kAXSelectedTextRangeAttribute as CFString, &range) == .success
        let role = string(kAXRoleAttribute)
        var settable = DarwinBoolean(false)
        AXUIElementIsAttributeSettable(el, kAXValueAttribute as CFString, &settable)
        p.inText = [kAXTextFieldRole, kAXTextAreaRole, kAXComboBoxRole].contains(role) || (hasRange && settable.boolValue && role != "AXWebArea")
        guard p.inText, hasRange, let value = range, CFGetTypeID(value) == AXValueGetTypeID() else { return p }
        if IsSecureEventInputEnabled() { p.secure = true; return p } // увімкнувся, поки читали: тексту не чіпаємо
        var selection = CFRange()
        AXValueGetValue(value as! AXValue, .cfRange, &selection)
        func bounds(_ r: CFRange) -> CGRect? {
            var r = r, out: CFTypeRef?
            guard let param = AXValueCreate(.cfRange, &r),
                  AXUIElementCopyParameterizedAttributeValue(el, kAXBoundsForRangeParameterizedAttribute as CFString, param, &out) == .success,
                  let o = out, CFGetTypeID(o) == AXValueGetTypeID() else { return nil }
            var rect = CGRect.zero
            AXValueGetValue(o as! AXValue, .cgRect, &rect)
            return rect.height > 0 && rect.height < 200 ? rect : nil
        }
        var rect = caretRect(at: selection.location + selection.length, bounds: bounds) { r in
            var r = r, out: CFTypeRef?
            guard let param = AXValueCreate(.cfRange, &r),
                  AXUIElementCopyParameterizedAttributeValue(el, kAXStringForRangeParameterizedAttribute as CFString, param, &out) == .success else { return nil }
            return out as? String
        }
        // курсор не може бути вище свого поля (порожнє поле AppKit відповідає рядком вище)
        var position: CFTypeRef?, origin = CGPoint.zero
        if var r = rect, AXUIElementCopyAttributeValue(el, kAXPositionAttribute as CFString, &position) == .success, let v = position,
           AXValueGetValue(v as! AXValue, .cgPoint, &origin), r.minY < origin.y - 1 { r.origin.y += r.height; rect = r }
        // Accessibility рахує згори від головного екрана, Cocoa — знизу
        if let rect { p.caret = NSRect(x: rect.minX, y: CGDisplayBounds(CGMainDisplayID()).height - rect.maxY, width: rect.width, height: rect.height) }
        return p
    }
}
