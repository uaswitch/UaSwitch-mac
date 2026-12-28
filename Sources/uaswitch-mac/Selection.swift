import Carbon
import Cocoa

/// Інструменти для виділеного тексту (`TransformSelection`, `TransliterateSelection`, `AmountSelection`, `CycleCase` у Windows):
/// транслітерація, сума прописом, регістр по колу. Чисті функції — у `TextTools.swift`, тут безпечне читання й заміна виділеного.
/// Приватність: виділений текст нікуди не пишеться й не логується; буфер обміну (якщо без нього не обійтись) відновлюється.

enum TextTool: CaseIterable {
    case translit, amount, cycleCase
    /// Ручне виправлення слова чи виділеного (`ConvertSmart`/`ConvertSelection` у Windows). Гаряча клавіша ⌃⌥L (M5.5) викликає `Monitor.manualConvert`, а не цей інструмент напряму.
    case fixLayout

    /// Інструменти з гарячими клавішами ⌃⌥+літера. Порядок задає ідентифікатор Carbon і пріоритет при збігу літер.
    static let hotkeyTools: [TextTool] = [.translit, .amount, .cycleCase, .fixLayout]
    /// Інструменти для виділеного тексту, що запускаються через `SelectionTools` (пункти підменю «Текстові інструменти»).
    static let selectionTools: [TextTool] = [.translit, .amount, .cycleCase]
    /// Чи показувати людині повідомлення, коли виділеного немає чи воно не підходить (у Windows `ConvertSelection` мовчить).
    var notifies: Bool { self != .fixLayout }

    /// Ключ налаштування гарячої клавіші у Windows (`HotkeyTranslit`, `HotkeyAmount`, `HotkeyCase`).
    var title: String { switch self { case .translit: return "Транслітерація виділеного"; case .amount: return "Сума прописом"; case .cycleCase: return "Зміна регістру"; case .fixLayout: return "Виправити виділений текст" } }
    /// Повідомлення, якщо виділеного немає чи воно не підходить (ті самі, що у Windows)
    var failTitle: String { switch self { case .translit: return "Виділіть текст українською"; case .amount: return "Виділіть суму числом"; case .cycleCase: return "Виділіть текст"; case .fixLayout: return "Виділіть текст" } }
    var failText: String {
        switch self {
        case .translit: return "Наприклад, ім'я та прізвище: «Шевченко Олександр»."
        case .amount: return "Наприклад: 1250,50 або 1 250.50 грн."
        case .cycleCase: return "Або натисніть одразу після слова — зміниться його регістр: малі → ВЕЛИКІ → З великої."
        case .fixLayout: return "Виділіть текст, набраний не в тій розкладці."
        }
    }
    /// Результат інструмента: новий текст і (лише для `fixLayout`) напрямок перекладу — `true`, якщо результат українською.
    /// Напрямок бере єдине джерело — `Layouts.convertDirected`.
    func apply(_ s: String, layouts: Layouts) -> (text: String, toUa: Bool?)? {
        switch self {
        case .translit: return TextTools.hasCyrillic(s) ? (TextTools.transliterate(s), nil) : nil
        case .amount: return TextTools.amountInWords(s).map { ($0, nil) }
        case .cycleCase: return TextTools.cycleCase(s).map { ($0, nil) }
        case .fixLayout: guard layouts.ready else { return nil }; let r = layouts.convertDirected(s); return (r.text, r.toUa)
        }
    }
}

/// Літери гарячих клавіш (`TranslitKey`, `AmountKey`, `CaseKey`, `ConvertKey` у Windows): літера A–Z або цифра 0–9; сполучення завжди ⌃⌥ + клавіша.
struct TextToolKeys: Equatable {
    var translit: Int = 84 // 'T'
    var amount: Int = 83   // 'S'
    var cycleCase: Int = 82 // 'R'
    var convert: Int = 76   // 'L' (Layout): ручне виправлення слова чи виділеного

    static func isValid(_ k: Int) -> Bool { (65...90).contains(k) || (48...57).contains(k) }
    func key(_ t: TextTool) -> Int { switch t { case .translit: return translit; case .amount: return amount; case .cycleCase: return cycleCase; case .fixLayout: return convert } }
    mutating func set(_ t: TextTool, _ k: Int) { switch t { case .translit: translit = k; case .amount: amount = k; case .cycleCase: cycleCase = k; case .fixLayout: convert = k } }
    /// Символ для меню: «T»
    func label(_ t: TextTool) -> String { String(UnicodeScalar(UInt8(key(t)))) }

    /// Віртуальний код клавіші (ANSI) за літерою чи цифрою: не залежить від розкладки, тож працює і в UA.
    static func keyCode(_ k: Int) -> UInt16? {
        let m: [Character: UInt16] = ["A": 0, "S": 1, "D": 2, "F": 3, "H": 4, "G": 5, "Z": 6, "X": 7, "C": 8, "V": 9, "B": 11, "Q": 12, "W": 13, "E": 14, "R": 15,
                                      "Y": 16, "T": 17, "1": 18, "2": 19, "3": 20, "4": 21, "6": 22, "5": 23, "9": 25, "7": 26, "8": 28, "0": 29, "O": 31, "U": 32,
                                      "I": 34, "P": 35, "L": 37, "J": 38, "K": 40, "N": 45, "M": 46]
        guard isValid(k), let sc = Unicode.Scalar(UInt32(k)) else { return nil }
        return m[Character(sc)]
    }
}

// MARK: читання й заміна виділеного

/// Фокус: застосунок і елемент (для перевірки, що за час операції людина нікуди не перейшла).
struct SelectionFocus {
    let pid: pid_t
    let el: AXUIElement?
    /// Вікно елемента (для послідовного виправлення, M5.6); `nil` — Accessibility його не віддала.
    var win: AXUIElement? = nil
    func sameWindow(_ o: SelectionFocus?) -> Bool {
        guard let o else { return false }
        switch (win, o.win) { case (nil, nil): return true; case let (a?, b?): return CFEqual(a, b); default: return false }
    }
    func same(_ o: SelectionFocus?) -> Bool { o.map { Monitor.sameFocus((pid, el), ($0.pid, $0.el)) } ?? false }
}

enum SelectionRead: Equatable { case text(String), empty, unavailable }

/// Спосіб читати й міняти виділене. Системна реалізація — `SystemSelectionIO`; у тестах підставляється підробна.
protocol SelectionIO: AnyObject {
    func focus() -> SelectionFocus?
    /// Прочитати виділене. `.unavailable` — прочитати не вдалось (ні Accessibility, ні буфер).
    func read(_ done: @escaping (SelectionRead) -> Void)
    /// Замінити виділене на `text` (`original` — що було прочитано). `true`, якщо заміну виконано.
    func write(_ text: String, original: String, _ done: @escaping (Bool) -> Void)
    /// Операцію скасовано після читання: прибрати за собою (відновити буфер обміну).
    func abort()
    /// M5.6. Позиція каретки (UTF-16), якщо виділення порожнє і Accessibility її віддає; інакше `nil`.
    func caretPosition() -> Int?
    /// M5.6. Виділити ще одне слово ліворуч від `tail` (каретка стоїть одразу після `tail`) і прочитати виділене (`prevWord + tail`).
    func extendLeft(tail: String, caret: Int?, _ done: @escaping (ExtendRead) -> Void)
    /// M5.6. Зняти виділення, лишивши каретку в кінці (після невдалого розширення).
    func collapseSelection(caret: Int?)
}

enum ExtendRead: Equatable { case text(String), notCollapsed, failed }

extension SelectionIO { // типові реалізації: підробні IO без розширення просто «не вміють»
    func caretPosition() -> Int? { nil }
    func extendLeft(tail: String, caret: Int?, _ done: @escaping (ExtendRead) -> Void) { done(.failed) }
    func collapseSelection(caret: Int?) {}
}

/// Стан послідовного виправлення (`_extTail/_extTick/_extFg` у Windows): що саме ми щойно виправили і де.
struct ExtendState {
    var tail: String // виправлений текст: його повторно не конвертуємо
    var at: Double // `Monitor.clock()` на момент завершення виправлення
    var toUa: Bool // напрямок виправлення: зліва додаємо лише слова того самого напрямку
    var focus: SelectionFocus? // програма, вікно й поле
    var caret: Int? // очікувана каретка (кінець `tail`), якщо Accessibility її віддає
    var inputs: Int // `Monitor.inputs` на той момент: нове натискання чи клік обривають послідовність
    var bundle: String?
}

enum Outcome: Equatable {
    case done, word, noSelection, unchanged, busy, failed
    case extended // M5.6: виправлення розширено на слово ліворуч
    case switchFailed // текст замінено, але розкладку не перемкнуто (запис не повторюється)
    case blocked(String) // причина: технічна, без тексту
}

final class SelectionTools {
    let monitor: Monitor
    var io: SelectionIO
    /// Повідомлення людині (заголовок, текст): виділеного немає чи воно не підходить.
    var onNotify: ((String, String) -> Void)?
    /// Поле пароля / Secure Input: у тестах підміняється.
    lazy var isSecure: () -> Bool = { [unowned self] in self.monitor.secureNow() }
    static let noAccess = "немає дозволу «Доступність»"
    static let maxLength = 100_000 // довші виділення не чіпаємо (захист від випадково виділеного документа)
    private(set) var busy = false
    /// Вікно послідовного виправлення, мс (`ExtendWindowMs` у Windows): повторний тригер у цей час розширює виправлення на слово ліворуч.
    static let extendWindowMs = 1500
    private(set) var extend: ExtendState?
    private var watchdog: Timer?
    private(set) var stats = (done: 0, word: 0, blocked: 0)
    /// Перемкнути розкладку після `fixLayout` (`true` — на українську). У тестах підміняється.
    lazy var switchLayout: (Bool) -> Bool = { [unowned self] toUa in self.monitor.switchLayout(toUa: toUa) }

    init(monitor: Monitor, io: SelectionIO = SystemSelectionIO()) { self.monitor = monitor; self.io = io }

    /// Виконати інструмент для виділеного тексту. `viaMenu` — запуск з меню (а не гарячою клавішею): слово, що щойно набрали, не чіпаємо.
    func run(_ tool: TextTool, viaMenu: Bool, completion: ((Outcome) -> Void)? = nil) {
        func finish(_ o: Outcome, notify: Bool = false) {
            watchdog?.invalidate(); busy = false
            if case .blocked = o { stats.blocked += 1 }
            if notify { onNotify?(tool.failTitle, tool.failText) }
            completion?(o)
        }
        guard !busy else { completion?(.busy); return }
        guard !monitor.paused else { extend = nil; stats.blocked += 1; completion?(.blocked("пауза")); return }
        guard !monitor.isExcludedNow() else { extend = nil; stats.blocked += 1; completion?(.blocked("програма-виняток")); return }
        guard Permission.verifyWrite() else { // нічого не читаємо: ні AX, ні буфера, ні ⌘C
            extend = nil; stats.blocked += 1
            onNotify?(Permission.accessibility.missingTitle, Permission.accessibility.explanation)
            completion?(.blocked(Self.noAccess)); return
        }
        guard !isSecure() else { extend = nil; stats.blocked += 1; completion?(.blocked("поле пароля")); return }
        // Послідовне виправлення (ConvertSmart → ExtendBackward у Windows): лише для ручного виправлення, не з меню
        if tool != .fixLayout || viaMenu { extend = nil }
        else if let st = extend {
            if extendValid(st) { runExtend(st, completion: completion); return }
            extend = nil
        }
        // Регістр по колу одразу після слова (гарячою клавішею): змінює саме це слово (як у Windows)
        if tool == .cycleCase, !viaMenu, monitor.cycleWordCase() { stats.word += 1; completion?(.word); return }
        busy = true
        watchdog = after(6) { [weak self] in self?.busy = false; self?.io.abort() } // читання не завершилось: не блокуємо назавжди
        let f0 = io.focus()
        io.read { [self] r in
            guard case .text(let text) = r else { io.abort(); finish(r == .unavailable ? .blocked("виділене недоступне") : .noSelection, notify: r == .empty && tool.notifies); return }
            guard text.utf16.count <= Self.maxLength else { io.abort(); finish(.blocked("надто довге виділення")); return }
            guard !text.allSatisfy({ $0.isWhitespace }), let applied = tool.apply(text, layouts: monitor.layouts), applied.text != text else { io.abort(); finish(.unchanged, notify: tool.notifies); return }
            let result = applied.text
            // Перед записом: нічого не змінилось (дозвіл, пауза, виняток, пароль, фокус)
            guard Permission.verifyWrite() else { io.abort(); finish(.blocked(Self.noAccess)); return }
            guard !monitor.paused, !monitor.isExcludedNow(), !isSecure(), f0 != nil ? f0!.same(io.focus()) : true else { io.abort(); finish(.blocked("умови змінились")); return }
            io.write(result, original: text) { [self] ok in
                monitor.resetAll()
                guard ok else { finish(.failed); return }
                stats.done += 1
                // fixLayout: після заміни — розкладка на мову результату. Перед перемиканням знову перевіряємо контекст;
                // якщо перемкнути не вдалось, текст не чіпаємо вдруге
                if let toUa = applied.toUa {
                    guard !monitor.paused, !monitor.isExcludedNow(), !isSecure(), f0 != nil ? f0!.same(io.focus()) : true else { finish(.blocked("умови змінились")); return }
                    let switched = switchLayout(toUa)
                    // Запам'ятовуємо виправлене: повторний тригер у межах 1500 мс додасть слово ліворуч
                    extend = ExtendState(tail: result, at: monitor.clock(), toUa: toUa, focus: io.focus(), caret: io.caretPosition(), inputs: monitor.inputs, bundle: monitor.frontBundleID())
                    finish(switched ? .done : .switchFailed); return
                }
                finish(.done)
            }
        }
    }
}

// MARK: послідовне виправлення ліворуч (M5.6)

extension SelectionTools {
    /// Стан ще чинний: у межах 1500 мс (включно, ціле число мс, як `<=` у Windows), без нового вводу, той самий застосунок, вікно й поле.
    func extendValid(_ st: ExtendState) -> Bool {
        let ms = Int(((monitor.clock() - st.at) * 1000).rounded())
        guard ms >= 0, ms <= Self.extendWindowMs, st.inputs == monitor.inputs, st.bundle == monitor.frontBundleID() else { return false }
        guard let f = st.focus, let now = io.focus() else { return false }
        return f.same(now) && f.sameWindow(now)
    }

    fileprivate func runExtend(_ st: ExtendState, completion: ((Outcome) -> Void)?) {
        func finish(_ o: Outcome) { watchdog?.invalidate(); busy = false; if case .blocked = o { stats.blocked += 1 }; completion?(o) }
        /// Невдача: послідовність закінчується, виділення знімаємо (текст не змінювався), буфер обміну повертаємо
        func stop(_ o: Outcome, collapse: Bool) { extend = nil; if collapse { io.collapseSelection(caret: st.caret) }; io.abort(); finish(o) }
        busy = true
        watchdog = after(6) { [weak self] in self?.busy = false; self?.io.abort() }
        let f0 = io.focus()
        io.extendLeft(tail: st.tail, caret: st.caret) { [self] r in
            switch r {
            case .notCollapsed: // людина виділила щось своє: це звичайне виправлення виділеного
                extend = nil; watchdog?.invalidate(); busy = false
                run(.fixLayout, viaMenu: false, completion: completion)
            case .failed:
                stop(.blocked("виділення зсунулося не так, як очікували"), collapse: false)
            case .text(let text):
                let ts = Array(st.tail.unicodeScalars), xs = Array(text.unicodeScalars)
                guard xs.count > ts.count, Array(xs.suffix(ts.count)) == ts else { stop(.blocked("виділення зсунулося не так, як очікували"), collapse: true); return }
                guard text.utf16.count <= Self.maxLength else { stop(.blocked("надто довге виділення"), collapse: true); return }
                let newPart = String(String.UnicodeScalarView(xs.prefix(xs.count - ts.count)))
                // Тільки нова частина зліва; виправлений хвіст не чіпаємо. Напрямок має збігатися з першим виправленням,
                // інакше це вже правильний текст — не псуємо його
                let conv = monitor.layouts.convertDirected(newPart)
                guard !newPart.allSatisfy({ $0.isWhitespace }), conv.toUa == st.toUa, conv.text != newPart else { stop(.unchanged, collapse: true); return }
                guard Permission.verifyWrite(), !monitor.paused, !monitor.isExcludedNow(), !isSecure(), monitor.inputs == st.inputs, let f0, f0.same(io.focus()), f0.sameWindow(io.focus()) else {
                    stop(.blocked("умови змінились"), collapse: true); return
                }
                let combined = conv.text + st.tail
                io.write(combined, original: text) { [self] ok in
                    monitor.resetAll()
                    guard ok else { extend = nil; finish(.failed); return }
                    stats.done += 1
                    monitor.onCorrected?(false) // розширення ліворуч — теж виправлення, як `ExtendBackward`
                    extend = ExtendState(tail: combined, at: monitor.clock(), toUa: st.toUa, focus: io.focus(), caret: io.caretPosition(), inputs: monitor.inputs, bundle: monitor.frontBundleID())
                    finish(.extended)
                }
            }
        }
    }
}

// MARK: системна реалізація

/// Буфер обміну повністю (усі елементи й типи), щоб повернути його після тимчасового використання.
struct PasteboardBackup {
    let items: [[NSPasteboard.PasteboardType: Data]]
    init(_ pb: NSPasteboard) {
        items = (pb.pasteboardItems ?? []).map { it in
            var d: [NSPasteboard.PasteboardType: Data] = [:]
            for t in it.types { if let x = it.data(forType: t) { d[t] = x } }
            return d
        }
    }
    func restore(to pb: NSPasteboard) {
        pb.clearContents()
        let objs: [NSPasteboardItem] = items.map { d in
            let it = NSPasteboardItem(); for (t, x) in d { it.setData(x, forType: t) }; return it
        }
        if !objs.isEmpty { pb.writeObjects(objs) }
    }
}

final class SystemSelectionIO: SelectionIO {
    /// Спершу Accessibility (без буфера обміну); вимкнено в тестах буфера.
#if UASWITCH_QA
    var useAX = true
#else
    private let useAX = true
#endif
    /// Синтетичні клавіші; у тестах підміняються, щоб у систему нічого не пішло.
    var chord: (CGKeyCode, CGEventFlags) -> Void = { SystemSelectionIO.postChord($0, $1) }
    var keys: (CGKeyCode, CGEventFlags, Int) -> Void = { SystemSelectionIO.postKey($0, $1, times: $2) }
    private var allowed: Bool { Permission.verifyWrite() }
    let pasteboard: NSPasteboard
    /// Яким шляхом виконано останнє читання й запис: "ax" чи "pasteboard" (для діагностики й тестів; без тексту)
    private(set) var lastReadPath = "", lastWritePath = ""
#if UASWITCH_QA
    /// Діагностика (лише тести): стан резервного розширення — довжини й ознаки, без вмісту.
    var trace: ((String) -> Void)?
#endif
    /// У production порожній: повідомлення навіть не складається.
    private func diag(_ message: @autoclosure () -> String) {
#if UASWITCH_QA
        trace?(message())
#endif
    }
    private var backup: PasteboardBackup?
    private var countAfterCopy: Int?
    /// `changeCount` у мить резервної копії: поки він той самий, повертати нічого.
    private var backupCount = 0
    static let transientType = NSPasteboard.PasteboardType("org.nspasteboard.TransientType") // менеджери буфера не зберігають такий вміст

    init(pasteboard: NSPasteboard = .general) { self.pasteboard = pasteboard }

    func focus() -> SelectionFocus? {
        let f = Self.focusSnapshot()
        var w: CFTypeRef?
        let win: AXUIElement? = f.el.flatMap { AXUIElementCopyAttributeValue($0, kAXWindowAttribute as CFString, &w) == .success ? (w as! AXUIElement?) : nil }
        return SelectionFocus(pid: f.pid, el: f.el, win: win)
    }
    static func focusSnapshot() -> (pid: pid_t, el: AXUIElement?) {
        let sys = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(sys, 0.15)
        var f: CFTypeRef?
        let el: AXUIElement? = AXUIElementCopyAttributeValue(sys, kAXFocusedUIElementAttribute as CFString, &f) == .success ? (f as! AXUIElement?) : nil
        return (NSWorkspace.shared.frontmostApplication?.processIdentifier ?? 0, el)
    }

    // MARK: читання

    func read(_ done: @escaping (SelectionRead) -> Void) {
        guard allowed else { done(.unavailable); return }
        if useAX, let el = Self.focusSnapshot().el, case .text(let s) = Self.axSelected(el) { lastReadPath = "ax"; done(.text(s)); return }
        lastReadPath = "pasteboard"
        readViaPasteboard(done)
    }

    static func axSelected(_ el: AXUIElement) -> SelectionRead {
        AXUIElementSetMessagingTimeout(el, 0.3)
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, kAXSelectedTextAttribute as CFString, &v) == .success, let s = v as? String else { return .unavailable }
        return s.isEmpty ? .empty : .text(s) // порожнє значення не вважаємо вироком: деякі застосунки не віддають виділене через AX
    }

    /// Деякі редактори (VS Code тощо) без виділення копіюють увесь рядок — такий випадок пропускаємо (у Windows так робить лише ConvertSelection).
    static func isWholeLineCopy(_ t: String) -> Bool { t.hasSuffix("\n") && t.firstIndex(of: "\n") == t.index(before: t.endIndex) }

    private func readViaPasteboard(_ done: @escaping (SelectionRead) -> Void) {
        Self.waitModifiersReleased(1.0) { [self] ok in
            guard ok, allowed else { done(.unavailable); return }
            backup = PasteboardBackup(pasteboard)
            let before = pasteboard.changeCount
            backupCount = before
            chord(8, .maskCommand) // ⌘C
            var waited = 0.0
            func poll() {
                if pasteboard.changeCount != before {
                    countAfterCopy = pasteboard.changeCount
                    let t = pasteboard.string(forType: .string)
                    done(t.map { $0.isEmpty || Self.isWholeLineCopy($0) ? .empty : .text($0) } ?? .empty)
                } else if waited >= 0.7 { done(.empty) }
                else { waited += 0.01; _ = after(0.01) { poll() } }
            }
            poll()
        }
    }

    // MARK: заміна

    func write(_ text: String, original: String, _ done: @escaping (Bool) -> Void) {
        guard allowed else { abort(); done(false); return }
        if useAX, let el = Self.focusSnapshot().el, Self.axReplace(el, original: original, with: text) { lastWritePath = "ax"; backup = nil; done(true); return }
        lastWritePath = "pasteboard"
        writeViaPasteboard(text, done)
    }

    /// Заміна через Accessibility з перевіркою результату: застосунок міг відповісти «успіх» і нічого не змінити.
    /// Без читання `AXValue` перевірити неможливо — тоді повертаємо false й працює вставка з буфера.
    static func axReplace(_ el: AXUIElement, original: String, with text: String) -> Bool {
        var settable = DarwinBoolean(false)
        guard AXUIElementIsAttributeSettable(el, kAXSelectedTextAttribute as CFString, &settable) == .success, settable.boolValue else { return false }
        guard case .text(let cur) = axSelected(el), cur == original else { return false } // виділення змінилось
        var vv: CFTypeRef?, rv: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, kAXValueAttribute as CFString, &vv) == .success, let before = vv as? String,
              AXUIElementCopyAttributeValue(el, kAXSelectedTextRangeAttribute as CFString, &rv) == .success, let rvv = rv, CFGetTypeID(rvv) == AXValueGetTypeID() else { return false }
        var range = CFRange()
        guard AXValueGetValue(rvv as! AXValue, .cfRange, &range), range.length > 0 else { return false }
        let ns = before as NSString
        guard range.location >= 0, range.location + range.length <= ns.length else { return false }
        let expected = ns.replacingCharacters(in: NSRange(location: range.location, length: range.length), with: text)
        guard AXUIElementSetAttributeValue(el, kAXSelectedTextAttribute as CFString, text as CFString) == .success else { return false }
        var after: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, kAXValueAttribute as CFString, &after) == .success, let a = after as? String else { return false }
        return a == expected
    }

    private func writeViaPasteboard(_ text: String, _ done: @escaping (Bool) -> Void) {
        Self.waitModifiersReleased(1.0) { [self] ok in
            guard ok, allowed else { abort(); done(false); return }
            if backup == nil { backup = PasteboardBackup(pasteboard); backupCount = pasteboard.changeCount }
            let it = NSPasteboardItem()
            it.setString(text, forType: .string); it.setData(Data(), forType: Self.transientType)
            pasteboard.clearContents(); pasteboard.writeObjects([it])
            let mine = pasteboard.changeCount
            chord(9, .maskCommand) // ⌘V
            _ = after(0.25) { [self] in // застосунок має встигнути прочитати буфер
                if pasteboard.changeCount == mine { backup?.restore(to: pasteboard) } // не чіпаємо, якщо людина за цей час скопіювала щось своє
                backup = nil; countAfterCopy = nil
                done(true)
            }
        }
    }

    func abort() {
        // порожній ⌘C буфера не змінив — не переписуємо; нову копію людини після нашої не затираємо
        if let b = backup, pasteboard.changeCount != backupCount, countAfterCopy == nil || pasteboard.changeCount == countAfterCopy { b.restore(to: pasteboard) }
        backup = nil; countAfterCopy = nil
    }

    // MARK: розширення ліворуч (M5.6)

    private static func axValueAndRange(_ el: AXUIElement) -> (text: NSString, range: CFRange)? {
        var vv: CFTypeRef?, rv: CFTypeRef?
        AXUIElementSetMessagingTimeout(el, 0.3)
        guard AXUIElementCopyAttributeValue(el, kAXValueAttribute as CFString, &vv) == .success, let t = vv as? String,
              AXUIElementCopyAttributeValue(el, kAXSelectedTextRangeAttribute as CFString, &rv) == .success, let rvv = rv, CFGetTypeID(rvv) == AXValueGetTypeID() else { return nil }
        var r = CFRange()
        guard AXValueGetValue(rvv as! AXValue, .cfRange, &r), r.location >= 0, r.length >= 0, r.location + r.length <= (t as NSString).length else { return nil }
        return (t as NSString, r)
    }

    private static func axSetRange(_ el: AXUIElement, _ loc: Int, _ len: Int) -> Bool {
        var r = CFRange(location: loc, length: len)
        guard let v = AXValueCreate(.cfRange, &r) else { return false }
        return AXUIElementSetAttributeValue(el, kAXSelectedTextRangeAttribute as CFString, v) == .success
    }

    func caretPosition() -> Int? {
        guard useAX, let el = Self.focusSnapshot().el, let v = Self.axValueAndRange(el), v.range.length == 0 else { return nil }
        return v.range.location
    }

    func collapseSelection(caret: Int?) {
        guard allowed else { return }
        if useAX, let c = caret, let el = Self.focusSnapshot().el, Self.axSetRange(el, c, 0) { return }
        keys(124, [], 1) // стрілка вправо: каретка в кінець виділення (виділення завжди закінчується в кінці виправленого)
    }

    /// Слово ліворуч у тексті поля: пробіли до нього й саме слово (до наступного пробілу).
    static func wordStart(before end: Int, in s: NSString) -> Int {
        func sp(_ i: Int) -> Bool { let c = s.character(at: i); return c == 0x20 || c == 0x09 || c == 0x0A || c == 0x0D || c == 0xA0 }
        var i = end
        while i > 0, sp(i - 1) { i -= 1 }
        guard i > 0 else { return end }
        while i > 0, !sp(i - 1) { i -= 1 }
        return i
    }

    func extendLeft(tail: String, caret: Int?, _ done: @escaping (ExtendRead) -> Void) {
        guard allowed else { done(.failed); return }
        // 1) Accessibility: точний діапазон; виділяємо й перевіряємо, що виділене саме те, що очікуємо
        if useAX, let c = caret, let el = Self.focusSnapshot().el, let v = Self.axValueAndRange(el) {
            if v.range.length > 0 { done(.notCollapsed); return }
            let tl = (tail as NSString).length
            guard v.range.location == c, c >= tl, v.text.substring(with: NSRange(location: c - tl, length: tl)) == tail else { done(.failed); return }
            let start = Self.wordStart(before: c - tl, in: v.text)
            guard start < c - tl, Self.axSetRange(el, start, c - start) else { done(.failed); return }
            let want = v.text.substring(with: NSRange(location: start, length: c - start))
            guard case .text(let got) = Self.axSelected(el), got == want else { _ = Self.axSetRange(el, c, 0); done(.failed); return }
            lastReadPath = "ax"
            done(.text(got)); return
        }
        // 2) Резервно: Option+Shift+Left (слово + слова хвоста) і перевірка результату копіюванням. Лише коли AX не дає діапазону
        guard caret == nil else { done(.failed); return }
        let words = max(1, tail.split(whereSeparator: { $0.isWhitespace }).count)
        Self.waitModifiersReleased(1.0) { [self] ok in
            guard ok, allowed else { done(.failed); return }
            keys(123, [.maskAlternate, .maskShift], words + 1)
            _ = after(0.08) { [self] in
                lastReadPath = "pasteboard"
                readViaPasteboard { [self] r in
                    if case .text(let t) = r { diag("extend fallback: прочитано \(t.count) символів, хвіст \(tail.count), закінчується хвостом: \(t.hasSuffix(tail))") } else { diag("extend fallback: прочитати виділене не вдалось (\(r))") }
                    guard case .text(let t) = r else { abort(); done(.failed); return } // нічого не скопіювалось: виділення немає, каретку не чіпаємо
                    guard t.hasSuffix(tail), t.count > tail.count else { collapseSelection(caret: nil); abort(); done(.failed); return } // не те виділення: знімаємо, текст не чіпали
                    done(.text(t))
                }
            }
        }
    }

    // MARK: синтетичні клавіші

    /// Клавіша `times` разів з модифікаторами Shift/Option «як з клавіатури» (стрілки): модифікатори натискаються й відпускаються
    /// окремими `flagsChanged`-подіями (інакше система вважає їх затиснутими, як було б із ⌘). Події позначені нашим маркером: `Monitor` їх ігнорує.
    static func postKey(_ key: CGKeyCode, _ flags: CGEventFlags, times: Int = 1) {
        let src = CGEventSource(stateID: .hidSystemState)
        func post(_ code: CGKeyCode, down: Bool, flags f: CGEventFlags, modifier: Bool = false) {
            let e = CGEvent(keyboardEventSource: src, virtualKey: code, keyDown: down)
            if modifier { e?.type = .flagsChanged }
            e?.flags = modifier ? f : f.union(.maskSecondaryFn) // справжні стрілки несуть прапорець Fn
            e?.setIntegerValueField(.eventSourceUserData, value: Monitor.magic)
            e?.post(tap: .cghidEventTap)
        }
        var mods: [(CGKeyCode, CGEventFlags)] = []
        if flags.contains(.maskShift) { mods.append((0x38, .maskShift)) }
        if flags.contains(.maskAlternate) { mods.append((0x3A, .maskAlternate)) }
        var cur: CGEventFlags = []
        for (c, f) in mods { cur.insert(f); post(c, down: true, flags: cur, modifier: true) }
        for _ in 0..<max(1, times) { post(key, down: true, flags: cur); post(key, down: false, flags: cur) }
        for (c, f) in mods.reversed() { cur.remove(f); post(c, down: false, flags: cur, modifier: true); _ = f }
    }

    /// Чекаємо, поки людина відпустить модифікатори (гаряча клавіша ⌃⌥): інакше ⌘C/⌘V піде разом із ними.
    /// Стан модифікаторів сесії на момент останнього тайм-ауту очікування (лише біти прапорців; для діагностики).
    nonisolated(unsafe) static var lastHeldFlags: UInt64 = 0
    static func waitModifiersReleased(_ timeout: Double, _ done: @escaping (Bool) -> Void) {
        let held: () -> Bool = {
            let f = CGEventSource.flagsState(.combinedSessionState)
            let h = !f.intersection([.maskControl, .maskAlternate, .maskShift, .maskCommand]).isEmpty
            if h { lastHeldFlags = f.rawValue }
            return h
        }
        var waited = 0.0
        func poll() {
            if !held() { done(true) } else if waited >= timeout { done(false) } else { waited += 0.02; _ = after(0.02) { poll() } }
        }
        poll()
    }

    /// ⌘+клавіша «як з клавіатури»: Command натискається й відпускається окремими подіями, а не лише прапорцем на подіях клавіші.
    /// Інакше система вважає Command затиснутим, поки не прийде справжня подія модифікатора (так було б видно у ⌘-кліках інших програм).
    static func postChord(_ key: CGKeyCode, _ flags: CGEventFlags) {
        let src = CGEventSource(stateID: .hidSystemState)
        func post(_ code: CGKeyCode, down: Bool, flags f: CGEventFlags, modifier: Bool = false) {
            let e = CGEvent(keyboardEventSource: src, virtualKey: code, keyDown: down)
            if modifier { e?.type = .flagsChanged }
            e?.flags = f
            e?.setIntegerValueField(.eventSourceUserData, value: Monitor.magic)
            e?.post(tap: .cghidEventTap)
        }
        precondition(flags == .maskCommand, "підтримано лише ⌘")
        post(0x37, down: true, flags: .maskCommand, modifier: true)
        post(key, down: true, flags: .maskCommand)
        post(key, down: false, flags: .maskCommand)
        post(0x37, down: false, flags: [], modifier: true)
    }
}

// MARK: глобальні гарячі клавіші

/// Гарячі клавіші ⌃⌥+літера через Carbon `RegisterEventHotKey` (як `RegisterHotKey` у Windows): система віддає натискання нам і
/// не передає застосунку; дозволів не потребує. Реєструються лише ввімкнені інструменти, на паузі — жоден.
/// Зміна набору не знімає робочу реєстрацію наперед: нова клавіша спершу реєструється, і лише при успіху стара знімається;
/// при невдачі (клавіша зайнята системою, іншою програмою чи іншим нашим інструментом) попередня комбінація лишається.
final class HotkeyCenter {
    static let shared = HotkeyCenter()
    var handler: ((TextTool) -> Void)?
    private var registered: [TextTool: (key: Int, ref: EventHotKeyRef)] = [:]
    private var installed = false
    private static let signature: OSType = 0x55615478 // «UaTx»
    static let modifiers = UInt32(controlKey | optionKey)

    /// Літера, з якою інструмент зараз справді зареєстрований (nil — ні).
    func registeredKey(_ t: TextTool) -> Int? { registered[t]?.key }

    /// Чи займає системна комбінація (Системні налаштування → Клавіатура → Комбінації клавіш) саме ⌃⌥+цю клавішу. Лише ввімкнені.
    static func systemConflict(keyCode: UInt16, modifiers: UInt32 = HotkeyCenter.modifiers) -> Bool {
        var arr: Unmanaged<CFArray>?
        guard CopySymbolicHotKeys(&arr) == noErr, let list = arr?.takeRetainedValue() as? [[String: Any]] else { return false }
        return list.contains {
            ($0["kHISymbolicHotKeyEnabled"] as? Bool ?? (($0["kHISymbolicHotKeyEnabled"] as? Int) == 1))
                && ($0["kHISymbolicHotKeyCode"] as? Int) == Int(keyCode) && ($0["kHISymbolicHotKeyModifiers"] as? Int) == Int(modifiers)
        }
    }

    /// Привести реєстрації до вказаного набору. Повертає інструменти, для яких не вдалось зареєструвати нову клавішу
    /// (їхня попередня реєстрація, якщо була, лишається). Дублікати літер відхиляються: перший за порядком отримує клавішу.
    @discardableResult
    func set(_ tools: [(TextTool, Int)]) -> [TextTool] {
        if !installed { install() }
        let wanted = Set(tools.map { $0.0 })
        for (t, r) in registered where !wanted.contains(t) { UnregisterEventHotKey(r.ref); registered[t] = nil }
        var failed: [TextTool] = []
        var claimed = Set<Int>()
        for (tool, key) in tools {
            if claimed.contains(key) { failed.append(tool); journal(.hotkeyRejected(tool, status: nil)); log("гаряча клавіша ⌃⌥\(Self.label(key)) уже призначена іншому інструменту"); continue }
            claimed.insert(key)
            if registered[tool]?.key == key { continue } // уже зареєстровано
            guard let code = TextToolKeys.keyCode(key), !Self.systemConflict(keyCode: code) else {
                failed.append(tool); journal(.hotkeyRejected(tool, status: nil)); log("гаряча клавіша ⌃⌥\(Self.label(key)) відхилена (недійсна чи зайнята системною комбінацією)"); continue
            }
            var ref: EventHotKeyRef?
            let id = EventHotKeyID(signature: Self.signature, id: UInt32(TextTool.hotkeyTools.firstIndex(of: tool)! + 1))
            let st = RegisterEventHotKey(UInt32(code), Self.modifiers, id, GetApplicationEventTarget(), 0, &ref)
            if st == noErr, let r = ref {
                if let old = registered[tool] { UnregisterEventHotKey(old.ref) } // стару знімаємо лише після успіху нової
                registered[tool] = (key, r)
            } else { failed.append(tool); journal(.hotkeyRejected(tool, status: st)); log("гаряча клавіша ⌃⌥\(Self.label(key)) не зареєстрована (код \(st))") }
        }
        if !registered.isEmpty, NSWorkspace.shared.isVoiceOverEnabled { log("VoiceOver увімкнено: його модифікатор ⌃⌥ може перехоплювати гарячі клавіші ⌃⌥+літера") }
        return failed
    }

    func unregisterAll() { for (_, r) in registered { UnregisterEventHotKey(r.ref) }; registered.removeAll() }
    private static func label(_ k: Int) -> String { String(UnicodeScalar(UInt8(truncatingIfNeeded: k))) }

    private func install() {
        installed = true
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, ev, _ -> OSStatus in
            var hk = EventHotKeyID()
            guard GetEventParameter(ev, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &hk) == noErr,
                  hk.signature == HotkeyCenter.signature, (1...TextTool.hotkeyTools.count).contains(Int(hk.id)) else { return OSStatus(eventNotHandledErr) }
            let tool = TextTool.hotkeyTools[Int(hk.id) - 1]
            HotkeyCenter.shared.handler?(tool)
            return noErr
        }, 1, &spec, nil, nil)
    }

    /// Дія гарячої клавіші: `fixLayout` — це `Monitor.manualConvert` (слово → повтор назад → виділене), інші — інструменти для виділеного.
    /// Для ручного виправлення спершу чекаємо, поки людина відпустить ⌃⌥: інакше синтетичний ввід замінника йшов би при затиснутих модифікаторах.
    static func perform(_ tool: TextTool, monitor: Monitor, tools: SelectionTools,
                        waitReleased: (Double, @escaping (Bool) -> Void) -> Void = SystemSelectionIO.waitModifiersReleased) {
        guard tool == .fixLayout else { tools.run(tool, viaMenu: false); return }
        waitReleased(1.0) { ok in if ok { monitor.manualConvert() } }
    }
}

extension Monitor {
    func hotkeyEnabled(_ t: TextTool) -> Bool { switch t { case .translit: return hotkeyTranslit; case .amount: return hotkeyAmount; case .cycleCase: return hotkeyCase; case .fixLayout: return hotkeyConvert } }
}

extension HotkeyCenter {
    /// Літера для меню: та, з якою інструмент справді зареєстрований; якщо не зареєстрований (вимкнено, пауза, невдача) — налаштована.
    func shownLabel(_ t: TextTool, in m: Monitor) -> String {
        if let k = registeredKey(t), TextToolKeys.isValid(k) { return String(UnicodeScalar(UInt8(k))) }
        return m.toolKeys.label(t)
    }
    /// Привести реєстрацію у відповідність до стану: лише ввімкнені інструменти й не на паузі (як `_hotkeys.Set(id, HotkeyX && Enabled)` у Windows).
    /// `ownHotkeyCodes` Monitor-а містить лише справді зареєстровані клавіші.
    @discardableResult
    func apply(to m: Monitor) -> [TextTool] {
        let want = TextTool.hotkeyTools.filter { !m.paused && m.hotkeyEnabled($0) }.map { ($0, m.toolKeys.key($0)) }
        let failed = set(want)
        _ = want // ownHotkeyCodes — лише справді зареєстровані клавіші (разом зі збереженими попередніми при невдачі зміни)
        m.ownHotkeyCodes = Set(TextTool.hotkeyTools.compactMap { registeredKey($0) }.compactMap { TextToolKeys.keyCode($0) })
        return failed
    }
}
