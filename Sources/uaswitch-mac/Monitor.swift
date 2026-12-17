import Carbon
import Cocoa

/// Глобальний слухач клавіатури (CGEventTap) + виправлення слова.
/// Приватність: текст нікуди не пишеться й не передається. У пам'яті живе лише код клавіш поточного слова
/// (скидається на межі слова, кліку, зміні програми, Secure Input) і мова кількох останніх слів (без самих слів).
final class Monitor {
    static let magic: Int64 = 0x55615377 // «UaSw»: позначка власних синтетичних подій
    private let det: Detector, lay: Layouts
    var autoMode = true, earlySwitch = true, paused = false
    var onCorrected: ((_ auto: Bool) -> Void)?
    var verbose = false

    private struct Key { let code: UInt16; let shift: Bool; let caps: Bool }
    private var keys: [Key] = []
    private var trailing = 0                 // пробіли після слова
    private var wordLayout: Layouts.Source?  // розкладка, в якій слово набирали
    private var shown: Layouts.Source?       // розкладка, чиє прочитання зараз на екрані
    private var shownCount = 0               // скільки символів слова на екрані
    private var blocked = false              // поле пароля / Secure Input — слово не збираємо
    private var earlyDone = false            // слово вже виправлено на льоту (за першими буквами)
    private var noAuto = false               // людина вже втрутилась у це слово (ручне перемикання) — авто його не чіпає
    private var recent: [Int8] = []          // 1 = укр., 2 = англ., 0 = кінець речення
    private var tap: CFMachPort?
    // Подвійний Shift
    private var shiftDownAt = 0.0, lastTapAt = 0.0, otherKey = false, shiftIsDown = false
    private(set) var seen = 0
    private(set) var stats = (auto: 0, manual: 0, skippedSecure: 0)

    init(detector: Detector, layouts: Layouts) { det = detector; lay = layouts }

    // MARK: tap

    func start() -> Bool {
        let mask: CGEventMask = (1 << CGEventType.keyDown.rawValue) | (1 << CGEventType.flagsChanged.rawValue)
            | (1 << CGEventType.leftMouseDown.rawValue) | (1 << CGEventType.rightMouseDown.rawValue)
        // listenOnly: програма лише СЛУХАЄ натискання (потрібен «Моніторинг введення»); жодну клавішу не змінює і не гальмує.
        guard let t = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .listenOnly,
                                        eventsOfInterest: mask, callback: { _, type, ev, ref in
            let m = Unmanaged<Monitor>.fromOpaque(ref!).takeUnretainedValue()
            m.handle(type, ev)
            return Unmanaged.passUnretained(ev)
        }, userInfo: Unmanaged.passUnretained(self).toOpaque()) else { return false }
        tap = t
        CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, t, 0), .commonModes)
        return true
    }

    func reset() { keys.removeAll(); trailing = 0; shown = nil; blocked = false; shownCount = 0; earlyDone = false; noAuto = false }
    func resetAll() { reset(); recent.removeAll() }

    private func handle(_ type: CGEventType, _ ev: CGEvent) {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput { if let t = tap { CGEvent.tapEnable(tap: t, enable: true) }; return }
        if ev.getIntegerValueField(.eventSourceUserData) == Self.magic { return }
        if type == .leftMouseDown || type == .rightMouseDown { reset(); return }
        if type == .flagsChanged { handleFlags(ev); return }
        guard type == .keyDown, !paused else { return }
        seen += 1
        otherKey = true; lastTapAt = 0

        // Secure Input (поле пароля в будь-якій програмі) — нічого не збираємо й не чіпаємо.
        if IsSecureEventInputEnabled() { if !keys.isEmpty { stats.skippedSecure += 1 }; reset(); return }

        let code = UInt16(ev.getIntegerValueField(.keyboardEventKeycode))
        let f = ev.flags
        if f.contains(.maskCommand) || f.contains(.maskControl) || f.contains(.maskAlternate) { reset(); return }

        switch code {
        case 51: // Backspace
            if trailing > 0 { trailing -= 1 } else if !keys.isEmpty { keys.removeLast(); shownCount = max(0, shownCount - 1) }
            if keys.isEmpty { reset() }
        case 49: // Пробіл
            if keys.isEmpty || blocked { reset(); return }
            if trailing == 0 { wordEnded() }
            trailing += 1
            if trailing > 1 { reset() }
        case _ where Layouts.charKeys.contains(code):
            guard let cur = lay.current() else { reset(); return }
            if trailing > 0 { pushHistory(); reset() }
            if keys.isEmpty {
                wordLayout = cur; shown = cur
                blocked = secureFieldFocused()
            } else if cur.id != wordLayout?.id { reset(); wordLayout = cur; shown = cur }
            if blocked { return }
            if keys.count >= 64 { reset(); return }
            keys.append(Key(code: code, shift: f.contains(.maskShift), caps: f.contains(.maskAlphaShift)))
            shownCount += 1
            if keys.count >= 4 { earlyCheck() }
        default: reset() // Enter, Tab, стрілки, Esc тощо — межа
        }
    }

    // MARK: подвійний Shift

    private func handleFlags(_ ev: CGEvent) {
        let down = ev.flags.contains(.maskShift)
        let now = ProcessInfo.processInfo.systemUptime
        let others = ev.flags.intersection([.maskCommand, .maskControl, .maskAlternate])
        if down && !shiftIsDown { shiftDownAt = now; otherKey = !others.isEmpty }
        else if !down && shiftIsDown && !otherKey && now - shiftDownAt < 0.35 {
            if now - lastTapAt < 0.45 { lastTapAt = 0; later { self.manualConvert() } } else { lastTapAt = now }
        }
        shiftIsDown = down
    }

    // MARK: автоматика

    private func reading(_ s: Layouts.Source) -> String? {
        var out = ""
        for k in keys { guard let c = lay.char(key: k.code, shift: k.shift, caps: k.caps, in: s) else { return nil }; out.append(c) }
        return out
    }

    private func pushHistory() {
        guard let w = wordLayout, let t = reading(w) else { return }
        let end = t.last.map { ".!?…".contains($0) } ?? false
        recent.append(end ? 0 : (w.isUa ? 1 : 2))
        if recent.count > 12 { recent.removeFirst(recent.count - 12) }
    }

    private func context() -> (ua: Int, en: Int) {
        var ua = 0, en = 0
        for v in recent.reversed().prefix(6) { if v == 0 { break }; if v == 1 { ua += 1 } else { en += 1 } }
        return (ua, en)
    }

    /// Раннє виправлення: після кожної літери (від 4-ї) дивимось, чи початок слова вже не схожий на поточну мову.
    private func earlyCheck() {
        guard autoMode, earlySwitch, !earlyDone, !noAuto, trailing == 0, lay.ready,
              let cur = shown, let ua = lay.ua, let en = lay.en, cur.id == ua.id || cur.id == en.id else { return }
        let alt = cur.id == ua.id ? en : ua
        guard let ct = reading(cur), let at = reading(alt), det.shouldSwitchEarly(ct, at, curIsUa: cur.isUa) else { return }
        let n = keys.count // якщо до виконання блоку користувач устиг набрати ще — нічого не чіпаємо (перевіримо на наступній літері)
        later { if self.trailing == 0, self.keys.count == n, !self.earlyDone, !self.noAuto { self.replace(with: at, layout: alt, auto: true); self.earlyDone = true } }
    }

    private func wordEnded() {
        guard autoMode, !noAuto, lay.ready, let cur = shown, let ua = lay.ua, let en = lay.en, cur.id == ua.id || cur.id == en.id else { return }
        let alt = cur.id == ua.id ? en : ua
        guard let ct = reading(cur), let at = reading(alt) else { return }
        let (cu, ce) = context()
        if !earlyDone, det.shouldConvert(ct, at, curIsUa: cur.isUa, ctxUa: cu, ctxEn: ce) {
            let n = keys.count // до виконання блоку користувач міг уже друкувати далі — тоді нічого не чіпаємо
            later { if self.trailing == 1, self.keys.count == n { self.replace(with: at, layout: alt, auto: true) } }
        } else if cur.isUa, let fixed = det.fixSpelling(ct, apo: "'", apostrophe: true, g: true) {
            let n = keys.count
            later { if self.trailing == 1, self.keys.count == n { self.replace(with: fixed, layout: nil, auto: true) } }
        }
    }

    // MARK: ручне виправлення

    func manualConvert() {
        guard lay.ready, !keys.isEmpty, !blocked, !paused, let cur = shown, let ua = lay.ua, let en = lay.en else {
            if verbose { log("manual: немає щойно набраного слова (виправлення виділеного не входить у прототип)") }
            return
        }
        let target = cur.id == ua.id ? en : ua
        guard let t = reading(target) else { return }
        replace(with: t, layout: target, auto: false)
        noAuto = true; earlyDone = false // ручний вибір людини: авто це слово більше не чіпає
    }

    // MARK: заміна тексту синтетичними подіями

    private func replace(with text: String, layout: Layouts.Source?, auto: Bool) {
        guard !IsSecureEventInputEnabled(), !secureFieldFocused() else { stats.skippedSecure += 1; reset(); return }
        let src = CGEventSource(stateID: .privateState)
        let erase = shownCount + trailing // слово + пробіли після нього
        for _ in 0..<erase { post(src, key: 51) }
        typeString(src, text + String(repeating: " ", count: trailing))
        if let l = layout { lay.select(l); shown = l; wordLayout = l } // далі слово продовжують набирати вже в новій розкладці
        shownCount = text.count
        if auto { stats.auto += 1 } else { stats.manual += 1 }
        onCorrected?(auto)
    }

    private func post(_ src: CGEventSource?, key: CGKeyCode) {
        for down in [true, false] {
            let e = CGEvent(keyboardEventSource: src, virtualKey: key, keyDown: down)
            e?.flags = []
            e?.setIntegerValueField(.eventSourceUserData, value: Self.magic)
            e?.post(tap: .cghidEventTap)
        }
    }

    private func typeString(_ src: CGEventSource?, _ s: String) {
        let u = Array(s.utf16)
        var i = 0
        while i < u.count {
            let chunk = Array(u[i..<min(i + 16, u.count)]); i += 16
            for down in [true, false] {
                let e = CGEvent(keyboardEventSource: src, virtualKey: 0, keyDown: down)
                e?.keyboardSetUnicodeString(stringLength: chunk.count, unicodeString: chunk)
                e?.flags = []
                e?.setIntegerValueField(.eventSourceUserData, value: Self.magic)
                e?.post(tap: .cghidEventTap)
            }
        }
    }

    /// Поле пароля за Accessibility (AXSecureTextField) — додатково до Secure Input.
    func secureFieldFocused() -> Bool {
        let sys = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(sys, 0.15)
        var f: CFTypeRef?
        guard AXUIElementCopyAttributeValue(sys, kAXFocusedUIElementAttribute as CFString, &f) == .success, let el = f else { return false }
        var sub: CFTypeRef?
        AXUIElementCopyAttributeValue(el as! AXUIElement, kAXSubroleAttribute as CFString, &sub)
        return (sub as? String) == (kAXSecureTextFieldSubrole as String)
    }
}

/// Виконати після завершення поточного колбека tap (через run loop, а не GCD: працює і у вкладених циклах тесту).
func later(_ f: @escaping () -> Void) {
    CFRunLoopPerformBlock(CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue, f)
    CFRunLoopWakeUp(CFRunLoopGetMain())
}

func log(_ s: String) { FileHandle.standardError.write(Data((s + "\n").utf8)) }
