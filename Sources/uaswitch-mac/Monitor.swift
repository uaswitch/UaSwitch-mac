import Carbon
import Cocoa
import IOKit

/// Глобальний слухач клавіатури (CGEventTap) + виправлення слова.
/// Приватність: текст нікуди не пишеться й не передається. У пам'яті живе лише код клавіш поточного слова
/// (скидається на межі слова, кліку, зміні програми, Secure Input) і мова кількох останніх слів (без самих слів).
final class Monitor {
    static let magic: Int64 = 0x55615377 // «UaSw»: позначка власних синтетичних подій
    let det: Detector, lay: Layouts
    var autoMode = true, earlySwitch = true
    var paused = false { didSet { generation &+= 1; if paused != oldValue { updateFullScreenTimer(resumed: !paused) } } } // пауза скасовує всі відкладені дії
    // Окремі перемикачі, як у Windows (Settings.cs): ком, пробілів після пунктуації, Caps Lock, двох великих, великої літери на початку речення
    /// `SkipPasswords` у Windows, лише евристика: слова, схожі на пароль («Qwe12rty», «p@ss»), автоматика не чіпає. Поля паролів, Secure Input і AXSecureTextField блокуються завжди, незалежно від цього перемикача.
    var skipPasswords = true
    var autoComma = true, spaceAfterPunct = true, fixCaps = true, fixTwoCaps = true, sentenceCaps = true
    /// Апостроф і «ґ» за словником (`FixApostrophe`, `FixG` у Windows). Впливають лише на виправлення написання, не на визначення мови.
    var fixApostrophe = true, fixG = true
    /// Backspace одразу після автовиправлення скасовує його (`BackspaceUndo` у Windows, за замовчуванням увімкнено)
    var backspaceUndo = true
    /// Автозаміна скорочень текстом після пробілу (`Settings.AutoReplace` у Windows, за замовчуванням увімкнено)
    var autoReplace = true
    /// M6.4: англійське слово з російської чи білоруської розкладки («руддщ» → «hello»; `FixOtherCyrillic`, стандартно увімкнено)
    var fixOtherCyrillic = true
    /// M6.4, бета: українське слово з російської чи білоруської розкладки («привыт» → «привіт»; `FixUaInRu`, стандартно вимкнено)
    var fixUaInRu = false
    /// Перше слово після ручної зміни розкладки не перекладається автоматично (`RespectManual` у Windows, за замовчуванням увімкнено)
    var respectManual = true
    /// Гарячі клавіші ⌃⌥+літера для виділеного тексту (`HotkeyTranslit`, `HotkeyAmount`, `HotkeyCase` у Windows, за замовчуванням увімкнено)
    var hotkeyTranslit = true, hotkeyAmount = true, hotkeyCase = true
    /// Гаряча клавіша ручного виправлення слова чи виділеного ⌃⌥L (`HotkeyConvert`, `ConvertKey` у Windows)
    var hotkeyConvert = true
    /// Літери гарячих клавіш інструментів (`TranslitKey`, `AmountKey`, `CaseKey`)
    var toolKeys = TextToolKeys()
    /// Віртуальні коди зареєстрованих гарячих клавіш: їх натискання не скидає слово (потрібне для «регістр по колу» одразу після слова)
    var ownHotkeyCodes: Set<UInt16> = []
    /// Подвійний Shift виправляє слово чи виділене (`DoubleShift` у Windows, за замовчуванням увімкнено). Зміна діє одразу, незавершений тап скидається.
    var doubleShift = true { didSet { shiftTap.resetTap() } }
    /// Подвійний Ctrl (`DoubleCtrl` у Windows, за замовчуванням увімкнено). Те саме, що подвійний Shift; стани Shift і Ctrl незалежні.
    var doubleCtrl = true { didSet { ctrlTap.resetTap() } }
    /// Годинник подвійних тапів (секунди). У тестах підміняється, щоб перевіряти 350/450 мс без очікування.
    var clock: () -> Double = { ProcessInfo.processInfo.systemUptime }
    /// Ручне виправлення, коли свіжого слова немає: виправити виділений текст (`ConvertSmart` у Windows). Колбек, щоб Monitor не залежав від `SelectionTools`.
    var onManualSelection: (() -> Void)?
    /// Програми-виключення (bundle id): там нічого не збираємо й не виправляємо (`IsExcludedApp` у Windows)
    var excluded = ExcludedApps()
    /// M6.3: мова для програм (`AppLanguages` у Windows). Порожньо = усюди «Автоматично».
    var appLanguages = AppLanguages()
    /// Поле пароля / Secure Input (у тестах підміняється; той самий критерій, що й у `SelectionTools`).
    lazy var secureNow: () -> Bool = { [unowned self] in IsSecureEventInputEnabled() || self.secureFieldFocused() }
#if UASWITCH_QA
    /// Тільки для тестів: ідентифікатор поточної розкладки та перемикання (щоб не чіпати справжню розкладку машини).
    var currentLayoutID: (() -> String?)?
    var appLangSwitch: ((_ toUa: Bool) -> Bool)?
    /// Тільки для тестів: поточна розкладка й перемикання, щоб подавати клавіші «в російській» без зміни розкладки машини.
    lazy var currentSource: () -> Layouts.Source? = { [unowned self] in lay.current() }
    var selectSource: ((Layouts.Source) -> Void)?
    private func activeLayoutID() -> String? { currentLayoutID?() ?? lay.current()?.id }
    private func switchForApp(toUa: Bool) -> Bool { appLangSwitch?(toUa) ?? switchLayout(toUa: toUa) }
    private func select(_ l: Layouts.Source) { if let s = selectSource { s(l) } else { lay.select(l) } }
#else
    private func currentSource() -> Layouts.Source? { lay.current() }
    private func activeLayoutID() -> String? { lay.current()?.id }
    private func switchForApp(toUa: Bool) -> Bool { switchLayout(toUa: toUa) }
    private func select(_ l: Layouts.Source) { lay.select(l) }
#endif
    /// Bundle id активної програми. У тестах підміняється (E2E не вводить у сторонні застосунки).
    var frontBundleID: () -> String? = { NSWorkspace.shared.frontmostApplication?.bundleIdentifier }
    /// Чи активна зараз програма з виключень. Перевіряється на кожній клавіші, перед кожним записом і перед виконанням відкладеної дії.
    func isExcludedNow() -> Bool { ownUIActive() || autoPaused || excluded.contains(frontBundleID()) }
    /// M7.2: активне власне вікно UaSwitch — у його полях нічого не збираємо й не виправляємо, гарячі клавіші й подвійні тапи не діють.
    /// Задає меню-бар (`attachSettingsWindow`); за замовчуванням `false`, бо E2E друкує у власне вікно навмисно.
    var ownUIActive: () -> Bool = { false }
    /// M8.1: вигляд значка в меню-барі (значення `IconStyle`); лише зберігається тут, як решта налаштувань.
    var iconStyle = StatusIcon.text
    /// Лише програма зі списку виключень (без автопаузи): для позначки в меню.
    func isExcludedAppNow() -> Bool { excluded.contains(frontBundleID()) }

    // M6.2: `PauseInGames` — автоматична пауза у повноекранних програмах. Окрема від ручної `paused`: вихід з fullscreen
    // ручну паузу не знімає, а ручна не заважає автопаузі. Зливається з виключеннями в `isExcludedNow` (як `IsExcludedWindow` у Windows),
    // тож усі наявні перевірки (слухач, подвійні тапи, відкладені дії, `canWrite`, `SelectionTools`) діють без дублювання.
    var pauseInGames = true { didSet { if pauseInGames != oldValue { generation &+= 1; if !pauseInGames { fullScreenGate.clear() }; updateFullScreenTimer() } } }
    /// M9.6 C: раз на добу перевіряти, чи є нова версія (`CheckUpdates`); з 0.1.2 стандартно увімкнено (у Windows — вимкнено).
    var checkUpdates = true
    private(set) var gameActive = false
    var autoPaused: Bool { pauseInGames && gameActive }
    var onAutoPauseChanged: (() -> Void)?
    lazy var fullScreenGate: FullScreenGate = { let g = FullScreenGate(); g.onChange = { [unowned self] on in self.setGameActive(on) }; return g }()
    private var fullScreenTimer: Timer?
    /// Стан змінився: слово й усі відкладені дії скидаються (після виходу з fullscreen старий текст не виправляється).
    func setGameActive(_ on: Bool) {
        guard on != gameActive else { return }
        gameActive = on; resetAll(); onAutoPauseChanged?()
    }
    /// Таймер на головному потоці (не в слухачі подій): 150 мс, див. `FullScreenGate`.
    func startFullScreenWatch() {
        fullScreenGate.probe = { FullScreen.systemProbe(frontPID: NSWorkspace.shared.frontmostApplication?.processIdentifier) }
        watchStarted = true
        fullScreenWatching = true
        updateFullScreenTimer()
    }
    private var watchStarted = false
    /// Таймер працює, лише коли його результат на щось впливає: `PauseInGames` увімкнено й немає ручної паузи.
    private func updateFullScreenTimer(resumed: Bool = false) {
        guard watchStarted, pauseInGames, !paused else {
            fullScreenTimer?.invalidate(); fullScreenTimer = nil; pendingLanguage = nil
            return
        }
        guard fullScreenTimer == nil else { return }
        if resumed { fullScreenGate.resync() }
        let t = Timer(timeInterval: FullScreenGate.interval, repeats: true) { [unowned self] _ in self.fullScreenTick() }
        t.tolerance = FullScreenGate.timerTolerance
        RunLoop.main.add(t, forMode: .common); fullScreenTimer = t
    }
#if UASWITCH_QA
    var fullScreenTimerRunning: Bool { fullScreenTimer != nil }
#endif
    /// Чи працює таймер fullscreen: тоді мова програми чекає на вердикт гейта саме для неї. У тестах виставляється вручну.
    var fullScreenWatching = false
    /// Мова програми, яка чекає на пробник fullscreen: скільки клавіш було й яка розкладка стояла на першому такті.
    private var pendingLanguage: (id: String, keys: Int, probed: Bool, layout: String?)?
    /// Натискання людини (кожне, навіть під паузою чи автопаузою): друк після активації скасовує перемикання мови.
    private var keyDowns = 0
    /// Один такт таймера: гейт (гістерезис без змін), потім мова програми, що чекає.
    func fullScreenTick() {
        fullScreenGate.tick(enabled: pauseInGames)
        guard var p = pendingLanguage else { return }
        let current = activeLayoutID()
        if !p.probed { p.probed = true; p.layout = current }
        pendingLanguage = p
        // Людина друкує, поставила паузу чи сама змінила розкладку, або активна вже інша програма — не чіпаємо.
        guard !paused, p.keys == keyDowns, p.layout == current, frontBundleID()?.caseInsensitiveCompare(p.id) == .orderedSame,
              !(pauseInGames && fullScreenGate.active) else { pendingLanguage = nil; return }
        // Досить першого негативного пробника нової програми. Позитивний — чекаємо: або гейт увімкне автопаузу, або пробник стане негативним.
        guard fullScreenGate.streak == 0 else { return }
        pendingLanguage = nil
        scheduleAppLanguage(p.id)
    }
    private func scheduleAppLanguage(_ id: String) { afterQuiet(Self.wordQuiet) { [self] in _ = applyAppLanguage(expecting: id) } }

    /// Змінилась активна програма (сповіщення системи): слово, відкладені дії й історія мов скидаються.
    func frontAppChanged() { resetAll() }

    /// Активною стала програма `bundleID` (сповіщення системи): стан скидається, а для програми з заданою мовою планується перемикання
    /// після тиші HID (наявний `afterQuiet`: покоління, пауза, автопауза, виключення, незмінність стану слова). Не постійне: лише раз при активації.
    func appActivated(bundleID: String?) {
        frontAppChanged()
        pendingLanguage = nil
        guard !appLanguages.isEmpty, let id = bundleID, appLanguages.mode(for: id) != nil else { return }
        // Поки гейт не перевірив нову програму, його стан стосується попередньої: чекаємо на такти (`fullScreenTick`).
        if paused { return } // на паузі мову не перемикаємо й вердикту гейта не чекаємо
        if pauseInGames && fullScreenWatching { pendingLanguage = (id, keyDowns, false, nil) } else { scheduleAppLanguage(id) }
    }

    /// Застосувати мову програми. Перед перемиканням заново перевіряється, що активна саме ця програма, немає пауз, виключення й захищеного поля,
    /// і що потрібна розкладка ще не ввімкнена. `true`, якщо розкладку справді перемкнуто.
    @discardableResult
    func applyAppLanguage(expecting id: String) -> Bool {
        guard !paused, !autoPaused, lay.ready else { return false }
        guard let front = frontBundleID(), front.caseInsensitiveCompare(id) == .orderedSame else { return false }
        guard !excluded.contains(front), let mode = appLanguages.mode(for: front) else { return false }
        guard !secureNow() else { return false }
        guard let target = mode == .ua ? lay.ua : lay.en else { return false }
        if activeLayoutID() == target.id { return false } // уже правильна: нічого не робимо
        let ok = switchForApp(toUa: mode == .ua)
        if verbose { log("мова для програми: \(mode.rawValue) \(ok ? "увімкнено" : "не вдалося")") } // bundle id в журнал не пишемо
        return ok
    }
    /// Виправлення, про яке сповіщають звук, блимання й статистика: ті самі випадки, що `Converter.Corrected` у Windows.
    /// Скасування (Backspace, повернення автовиправлення вручну) і перетворення виділеного сюди не входять.
    var onCorrected: ((_ auto: Bool) -> Void)?
    /// Скасоване виправлення додало НОВЕ слово у винятки (`ExceptionAdded` у Windows): про це показується сповіщення.
    var onExceptionAdded: ((String) -> Void)?
    var sound = false, flash = true // `Sound` (на macOS за замовчуванням вимкнено), `Flash`
    /// M8.3: мітка біля курсора (`IndicatorMode`, `IndicatorBig`, `IndicatorHideFullScreen` у Windows); лише зберігаються тут.
    var indicatorMode = IndicatorMode.change
    var indicatorBig = false, indicatorHideFullScreen = true
    /// Натискання клавіш, модифікаторів і кліки зі слухача — для мітки. Колбек має бути миттєвим.
    var onInput: ((CGEventType, CGEventFlags) -> Void)?
    var verbose = false

    struct Key { let code: UInt16; var shift: Bool; var caps: Bool; var late = false } // late: надруковано ще в старій розкладці (перемикання запізнилось)
    private var keys: [Key] = []
    private var trailing = 0                 // пробіли після слова
    private var wordLayout: Layouts.Source?  // розкладка, в якій слово набирали
    private var shown: Layouts.Source?       // розкладка, чиє прочитання зараз на екрані
    private var shownCount = 0               // скільки символів слова на екрані
    private var blocked = false              // поле пароля / Secure Input — слово не збираємо
    private var earlyDone = false            // слово вже виправлено на льоту (за першими буквами)
    private var earlyTimer: Timer?           // дебаунс раннього виправлення: поки йдуть літери, не міняємо
    private var tailTimer: Timer?            // дописати хвіст слова, набраний у старій розкладці
    private var lagFrom: String?, lagUntil = 0.0 // розкладка до раннього виправлення і до якого часу літери в ній вважаємо запізнілими
    private static let settle = 0.04, lagWindow = 0.5, wordQuiet = 0.02 // wordQuiet: скільки HID має мовчати перед заміною після пробілу
    private var focus: (pid: pid_t, el: AXUIElement?)? // де почали слово: відкладена заміна не має потрапити в інше поле чи застосунок
    enum Fix: Equatable { case none, caps, twoCaps, sentence } // CaseFix у Windows
    private var recentWords: [String] = []   // попередні слова речення як на екрані (через один пробіл) — для ком і великої літери; не довше 8
    private var screenText: String?          // як слово виглядає на екрані, якщо відрізняється від прочитання клавіш («м'ясо», «Привіт, як»)
    private var commaDone = false            // у цьому слові кому чи пробіл уже вставлено
    private var autoFix = Fix.none, autoLayout = false // що автоматика зробила зі словом: подвійний Shift скасовує саме це
    /// Однолітерне слово перед поточним, через один пробіл (`Word.Prev` у Windows): «z ghbdsn» → «я привіт». `layout` — прочитання на екрані.
    private struct Prev { let key: Key; var layout: Layouts.Source }
    private var prev: Prev?
    private var prevConverted = false        // попереднє слово перекладене разом із поточним (`PrevConverted`): скасування повертає обидва
    private var capsOn = false               // Caps Lock за прапорами останньої події
    private var manualLayout = false        // розкладку перед цим словом змінила людина (не ми): розкладку слова авто не чіпає
    private var lastLayout: String?, lastFocus: (pid: pid_t, el: AXUIElement?)? // розкладка і поле, де був початок попереднього слова
    private var ownTarget: String?           // розкладка, на яку щойно перемкнули ми самі
    private var noAuto = false               // людина вже втрутилась у це слово (ручне перемикання) — авто його не чіпає
    private var recent: [Int8] = []          // 1 = укр., 2 = англ., 0 = кінець речення
    private var tap: CFMachPort?
    private var tapSource: CFRunLoopSource?
    private var tapFailed = false
#if UASWITCH_QA
    /// Діагностика (лише тести): подія без вмісту — лише номер, затримки й лічильники, жодних клавіш чи тексту.
    var trace: ((String) -> Void)?
#endif
    /// У production порожній: повідомлення навіть не складається.
    private func diag(_ message: @autoclosure () -> String) {
#if UASWITCH_QA
        trace?(message())
#endif
    }
    /// `true` — вивід перехопив тест (`dryRun`); у production такого шляху немає.
    private func intercepted(_ erase: Int, _ text: String) -> Bool {
#if UASWITCH_QA
        if let d = dryRun { d(erase, text); return true }
#endif
        return false
    }
    private func ms() -> String { String(format: "%.1f", ProcessInfo.processInfo.systemUptime * 1000) }
    private static let timebase: Double = { var t = mach_timebase_info_data_t(); mach_timebase_info(&t); return Double(t.numer) / Double(t.denom) }()
    // Подвійний Shift / Ctrl: два незалежні детектори однієї логіки
    private var shiftTap = DoubleTap(), ctrlTap = DoubleTap()
    private(set) var seen = 0
    /// Лічильник дій людини (клавіші без нашої гарячої клавіші, кліки мишею): послідовне виправлення (M5.6) припиняється, якщо він змінився.
    private(set) var inputs = 0
    private(set) var stats = (auto: 0, manual: 0, skippedSecure: 0, skippedExcluded: 0, tail: 0, comma: 0, undone: 0, replaced: 0)

    /// Слова-винятки й примусовий переклад (локальні файли, як exceptions.txt і force.txt у Windows).
    let exceptions: WordList, force: WordList
    /// Автозаміна: скорочення → текст (локальний файл `autoreplace.txt`, формат як у Windows).
    let replacements: AutoReplace
    /// Скасування автовиправлення подвійним Shift додає слово у винятки (як `UndoAddsException` у Windows).
    /// За замовчуванням увімкнено, як у Windows (так задумано: слово, яке людина сама скасувала, більше не виправляється).
    /// Це єдине місце, де програма пише набране слово на диск (локально, у exceptions.txt); вимикається в меню.
    var undoAddsException = true
    private var autoOriginal: String?        // що було набрано до автовиправлення (для винятку при скасуванні)
    private var autoFrom: Layouts.Source?    // M6.4: російська/білоруська розкладка, з якої виправили слово (`AutoFrom`): скасування повертає в неї

    /// Стан слова до автодії: за ним Backspace повертає все як було (аналог `ArmedVersion`/`UndoAuto` у Windows).
    private struct Snap { let keys: [Key], shown: Layouts.Source?, wordLayout: Layouts.Source?, shownCount: Int, screenText: String?
                          let autoFix: Fix, autoLayout: Bool, earlyDone: Bool, commaDone: Bool, recentWords: [String], autoOriginal: String?, lagFrom: String?
                          let prev: Prev?, prevConverted: Bool }
    /// Що зробити, коли людина натисне Backspace одразу після автодії. Живе до наступної клавіші чи кліку.
    private struct Undo { let erase: Int, text: String, snap: Snap, exception: String?, layout: Layouts.Source? }
    private var undo: Undo?
    private func snap() -> Snap { Snap(keys: keys, shown: shown, wordLayout: wordLayout, shownCount: shownCount, screenText: screenText, autoFix: autoFix, autoLayout: autoLayout, earlyDone: earlyDone, commaDone: commaDone, recentWords: recentWords, autoOriginal: autoOriginal, lagFrom: lagFrom, prev: prev, prevConverted: prevConverted) }

    /// Запам'ятати, як скасувати щойно виконану заміну слова: на екрані зараз `shownCount + trailing` символів, треба повернути початкові.
    private func armUndo(_ s: Snap, exception: String? = nil, layout: Layouts.Source? = nil) {
        guard backspaceUndo, let sh = s.shown, let orig = s.screenText ?? reading(sh, s.keys) else { return }
        var erase = shownCount + trailing, text = orig + String(repeating: " ", count: trailing)
        // ця дія переклала й попереднє слово: скасування повертає обидва
        if prevConverted, !s.prevConverted, let p = s.prev, let old = reading(p.layout, [p.key]) { erase += old.count + 1; text = old + " " + text }
        undo = Undo(erase: erase, text: text, snap: s, exception: exception, layout: layout)
    }

    /// Справжній Backspace застосунок уже обробив (слухач не вміє «з'їдати» клавіші): він стер один символ, решту стираємо й друкуємо оригінал.
    private func undoNow(_ u: Undo) {
        let mark = seen, count = hidKeyCount()
        later { [self] in
            // людина вже друкує далі (зокрема клавіша, яка ще не дійшла до нас) або перейшла в інше поле
            guard seen == mark, canWrite(), !keysArrived(since: count) else { reset(); return }
            earlyTimer?.invalidate(); tailTimer?.invalidate()
            if !intercepted(max(0, u.erase - 1), u.text) {
                let src = CGEventSource(stateID: .privateState)
                for _ in 0..<max(0, u.erase - 1) { post(src, key: 51) }
                typeString(src, u.text)
            }
            let s = u.snap
            keys = s.keys; shown = s.shown; wordLayout = s.wordLayout; shownCount = s.shownCount; screenText = s.screenText
            autoFix = s.autoFix; autoLayout = s.autoLayout; earlyDone = s.earlyDone; commaDone = s.commaDone; recentWords = s.recentWords
            autoOriginal = s.autoOriginal; lagFrom = s.lagFrom; autoFrom = nil
            if prevConverted != s.prevConverted, let p = s.prev { rememberPrev(p.layout) }
            prev = s.prev; prevConverted = s.prevConverted
            if u.layout != nil, let p = s.shown { selectOwn(p) } // розкладка, в якій слово набирали
            noAuto = true // слово вже скасовано людиною: авто його більше не чіпає
            if let w = u.exception { addException(w) }
            autoOriginal = nil
            stats.undone += 1
            if verbose { log("Backspace: автовиправлення скасовано") }
        }
    }

    init(detector: Detector, layouts: Layouts, dataDir: URL = WordList.defaultDir) {
        det = detector; lay = layouts
        exceptions = WordList(dir: dataDir, file: "exceptions.txt", header: WordList.exceptionsHeader)
        force = WordList(dir: dataDir, file: "force.txt", header: WordList.forceHeader)
        replacements = AutoReplace(dir: dataDir)
        replacements.addDefaultsOnce() // `.дата`, `.час`: один раз, видалені людиною не повертаються
    }

    // MARK: tap

    /// `false` без «Контролю вводу»: `tapCreate` і без дозволу повертає слухач, який мовчить.
    func start() -> Bool {
        guard Permission.inputMonitoring.granted else { return false }
        if tap != nil { return true }
        let mask: CGEventMask = (1 << CGEventType.keyDown.rawValue) | (1 << CGEventType.flagsChanged.rawValue)
            | (1 << CGEventType.leftMouseDown.rawValue) | (1 << CGEventType.rightMouseDown.rawValue)
        // listenOnly: програма лише СЛУХАЄ натискання (потрібен «Контроль вводу»); жодну клавішу не змінює і не гальмує.
        guard let t = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .listenOnly,
                                        eventsOfInterest: mask, callback: { _, type, ev, ref in
            let m = Unmanaged<Monitor>.fromOpaque(ref!).takeUnretainedValue()
            m.handle(type, ev)
            return Unmanaged.passUnretained(ev)
        }, userInfo: Unmanaged.passUnretained(self).toOpaque()) else {
            if !tapFailed { tapFailed = true; journal(.listenerFailed) } // `syncTap` пробує щодві секунди
            return false
        }
        tapFailed = false
        tap = t
        let src = CFMachPortCreateRunLoopSource(nil, t, 0)
        tapSource = src
        CFRunLoopAddSource(CFRunLoopGetMain(), src, .commonModes)
        return true
    }

    /// Повністю зупинити слухач: tap знято з run loop й інвалідовано, таймери скасовано. Після цього Monitor можна звільняти
    /// (tap тримає на нього вказівник без утримування, тому звільняти не зупинивши не можна).
    func stop() {
        paused = true
        watchStarted = false; fullScreenTimer?.invalidate(); fullScreenTimer = nil; fullScreenWatching = false; pendingLanguage = nil
        earlyTimer?.invalidate(); tailTimer?.invalidate()
        removeTap()
        reset()
    }
    private func removeTap() {
        if let t = tap { CGEvent.tapEnable(tap: t, enable: false); CFMachPortInvalidate(t) }
        if let s = tapSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), s, .commonModes) }
        tap = nil; tapSource = nil
    }
    var listening: Bool { tap != nil }
    /// «Контроль вводу» відкликали — слухач знімається; повернули — створюється знову. Пауза людини не змінюється.
    func syncTap() {
        if Permission.inputMonitoring.granted { if tap == nil, start() { resetAll() } }
        else if tap != nil { removeTap(); resetAll() }
    }
    deinit { stop() }

    func reset() { generation &+= 1; prev = nil; prevConverted = false; manualLayout = false; undo = nil; autoOriginal = nil; autoFrom = nil; recentWords = []; screenText = nil; commaDone = false; autoFix = .none; autoLayout = false; earlyTimer?.invalidate(); tailTimer?.invalidate(); lagFrom = nil; keys.removeAll(); trailing = 0; shown = nil; blocked = false; focus = nil; shownCount = 0; earlyDone = false; noAuto = false }
    func resetAll() { reset(); recent.removeAll(); lastLayout = nil; lastFocus = nil; ownTarget = nil }

    func handle(_ type: CGEventType, _ ev: CGEvent) { // internal: тести подають події напряму, без tap і без HID
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            journal(.listenerDisabled(.keyboard, byTimeout: type == .tapDisabledByTimeout))
            if let t = tap { CGEvent.tapEnable(tap: t, enable: true) }
            return
        }
        let mark = ev.getIntegerValueField(.eventSourceUserData)
        if mark == Self.magic || PostProbe.isProbe(mark) { return }
        onInput?(type, ev.flags)
        if type == .keyDown || type == .flagsChanged { capsOn = ev.flags.contains(.maskAlphaShift) }
        if type == .leftMouseDown || type == .rightMouseDown { inputs &+= 1; reset(); return }
        if type == .flagsChanged { handleFlags(ev); return }
        if type == .keyDown { keyDowns &+= 1 }
        guard type == .keyDown, !paused else { return }
        if isExcludedNow() { reset(); stats.skippedExcluded += 1; return } // програма-виняток: слова не збираємо, нічого не чіпаємо
        seen += 1; generation &+= 1 // нова клавіша: усі відкладені дії попереднього стану втрачають чинність
        shiftTap.keyPressed(); ctrlTap.keyPressed()
#if UASWITCH_QA
        if let tr = trace {
            let evSec = Double(ev.timestamp) * Self.timebase / 1e9
            tr("tap key#\(seen) t=\(ms()) lat=\(String(format: "%.1f", (ProcessInfo.processInfo.systemUptime - evSec) * 1000))ms keys=\(keys.count)")
        }
#endif

        // Secure Input (поле пароля в будь-якій програмі) — нічого не збираємо й не чіпаємо.
        if IsSecureEventInputEnabled() { if !keys.isEmpty { stats.skippedSecure += 1 }; reset(); return }

        let code = UInt16(ev.getIntegerValueField(.keyboardEventKeycode))
        let f = ev.flags
        let armed = undo; undo = nil // скасування можливе лише для найближчої клавіші після автодії
        if f.contains(.maskControl), f.contains(.maskAlternate), !f.contains(.maskCommand), ownHotkeyCodes.contains(code) { return } // наша гаряча клавіша: слово лишається
        inputs &+= 1
        if f.contains(.maskCommand) || f.contains(.maskControl) || f.contains(.maskAlternate) { reset(); return }

        switch code {
        case 51: // Backspace
            if let u = armed { undoNow(u); return } // одразу після автовиправлення — скасовує його
            if trailing > 0 { trailing -= 1 } else if !keys.isEmpty { keys.removeLast(); shownCount = max(0, shownCount - 1); screenText = nil }
            if keys.isEmpty { reset() }
        case 49: // Пробіл
            if keys.isEmpty || blocked { reset(); return }
            // Спершу рахуємо пробіл, потім викликаємо правила: `afterQuiet` може виконати дію негайно (HID уже мовчить),
            // і вона має бачити `trailing == 1`, інакше своя ж перевірка відхилила б заміну.
            trailing += 1
            if trailing == 1 { wordEnded() }
            if trailing > 1 { flushTail(); reset() }
        case _ where Layouts.charKeys.contains(code):
            guard let cur = currentSource() else { reset(); return }
            var late = false
            if trailing > 0 {
                flushTail(); pushHistory()
                // Наступне слово через рівно один пробіл — речення триває: переносимо екранні слова (як `Recent` у Windows)
                var carry = trailing == 1 ? recentWords + (onScreen() ?? "").split(separator: " ").map(String.init) : []
                if carry.count > 8 { carry.removeFirst(carry.count - 8) }
                // Попереднє слово — рівно одна клавіша й один пробіл, не змінена ні автоматикою, ні людиною
                var single: Prev?
                if trailing == 1, keys.count == 1, autoFix == .none, !autoLayout, autoFrom == nil, !noAuto, screenText == nil, let l = shown { single = Prev(key: keys[0], layout: l) }
                reset(); recentWords = carry; prev = single
            }
            if keys.isEmpty {
                wordLayout = cur; shown = cur
                let here = focusNow() // один запит до Accessibility і для поля пароля, і для фокуса
                blocked = here.el.map(isSecureElement) ?? false
                focus = here
                // Мова змінилась між словами в тому самому полі, і це зробили не ми — отже, людина сама (Windows: `Word.ManualLayout`)
                if let f = focus, let last = lastLayout, last != cur.id, ownTarget != cur.id, let lf = lastFocus, Self.sameFocus(lf, f) { manualLayout = true }
                if ownTarget == cur.id { ownTarget = nil }
                if let f = focus, let lf = lastFocus, !Self.sameFocus(lf, f) { prev = nil } // інше поле: попереднє слово не тут
                lastLayout = cur.id; lastFocus = focus
            } else if cur.id != wordLayout?.id {
                // Розкладка ще не встигла перемкнутись після раннього виправлення: літера пішла в старій (аналог FixTail у Windows)
                if earlyDone, cur.id == lagFrom, ProcessInfo.processInfo.systemUptime < lagUntil { late = true }
                else { reset(); wordLayout = cur; shown = cur }
            }
            if blocked { return }
            if keys.count >= 64 { reset(); return }
            keys.append(Key(code: code, shift: f.contains(.maskShift), caps: f.contains(.maskAlphaShift), late: late))
            shownCount += 1; screenText = nil
            if late || hasLate { scheduleTail() } else if keys.count >= 4 { earlyCheck() }
        default: reset() // Enter, Tab, стрілки, Esc тощо — межа
        }
    }

    // MARK: подвійний Shift / Ctrl

    private func handleFlags(_ ev: CGEvent) {
        let f = ev.flags
        let shift = f.contains(.maskShift), ctrl = f.contains(.maskControl)
        let cmdAlt = f.contains(.maskCommand) || f.contains(.maskAlternate)
        let active = !paused && !isExcludedNow() // пауза й програми-виключення: тапи не накопичуються
        let now = clock()
        // Кожен детектор бачить інший модифікатор як «сторонній»: його поява під час тапу чи між тапами скидає стан.
        let fireShift = shiftTap.feed(down: shift, enabled: doubleShift && active, others: ctrl || cmdAlt, now: now)
        let fireCtrl = ctrlTap.feed(down: ctrl, enabled: doubleCtrl && active, others: shift || cmdAlt, now: now)
        if fireShift || fireCtrl { later { self.manualConvert() } }
    }

    // MARK: автоматика

    private func reading(_ s: Layouts.Source, _ ks: [Key]? = nil) -> String? {
        var out = ""
        for k in ks ?? keys { guard let c = lay.char(key: k.code, shift: k.shift, caps: k.caps, in: s) else { return nil }; out.append(c) }
        return out
    }

    private func pushHistory() {
        guard let w = wordLayout, let t = reading(w) else { return }
        // Російська/білоруська: мову визначають літери слова, як `AutoDetector.Context` у Windows (кирилиця — українська сторона контексту).
        if w.isOtherCyrillic { if let v = Self.cyrillicContext(t) { remember(v) }; return }
        let end = t.last.map { ".!?…".contains($0) } ?? false
        remember(end ? 0 : (w.isUa ? 1 : 2))
    }
    private func remember(_ v: Int8) {
        recent.append(v)
        if recent.count > 12 { recent.removeFirst(recent.count - 12) }
    }
    /// 0 — кінець речення, 1 — кирилиця, 2 — латиниця, nil — у слові немає літер (у контекст не входить).
    static func cyrillicContext(_ word: String) -> Int8? {
        let w = Rules.trimEnd(word, ",;:)»\"")
        guard let last = w.last else { return nil }
        if ".!?…".contains(last) { return 0 }
        if w.unicodeScalars.contains(where: { ("а"..."я").contains($0) || ("А"..."Я").contains($0) || "іїєґІЇЄҐ".unicodeScalars.contains($0) }) { return 1 }
        return w.unicodeScalars.contains(where: { ("a"..."z").contains($0) || ("A"..."Z").contains($0) }) ? 2 : nil
    }

    private func context() -> (ua: Int, en: Int) {
        var ua = 0, en = 0
        for v in recent.reversed().prefix(6) { if v == 0 { break }; if v == 1 { ua += 1 } else { en += 1 } }
        return (ua, en)
    }

    private func earlyReady() -> (cur: Layouts.Source, alt: Layouts.Source, ct: String, at: String)? {
        guard autoMode, earlySwitch, !earlyDone, !noAuto, !(manualLayout && respectManual), !hasLate, trailing == 0, keys.count >= 4, lay.ready, !keys.contains(where: { $0.caps != capsOn }),
              let cur = shown, let ua = lay.ua, let en = lay.en, cur.id == ua.id || cur.id == en.id else { return nil }
        let alt = cur.id == ua.id ? en : ua
        guard let ct = reading(cur), let at = reading(alt), earlyWants(ct, at, curIsUa: cur.isUa) else { return nil }
        return (cur, alt, ct, at)
    }

    /// Раннє виправлення: після літери (від 4-ї) дивимось, чи початок слова вже не схожий на поточну мову.
    /// Заміну робимо не одразу, а коли літери вщухли на `settle`: слухач лише читає події, тож літери, які вже в черзі,
    /// застосунок отримає раніше за наші Backspace — і заміна стерла б чужий фрагмент.
    private func earlyCheck() {
        guard earlyReady() != nil else { return }
        earlyTimer?.invalidate()
        let gen = generation // дію прив'язано до цього слова/стану
        earlyTimer = after(Self.settle) { [self] in afterQuiet(Self.settle, gen: gen) { [self] in
            diag("early fire t=\(ms()) keys=\(keys.count) sinceHIDKey=\(String(format: "%.1f", CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: .keyDown) * 1000))ms")
            guard let r = earlyReady() else { return }
            let from = r.cur.id, s = snap()
            let p = prevFix(from: r.cur, to: r.alt)
            if replace(with: r.at, layout: r.alt, auto: true, prefix: p) {
                if p != nil { prevSwitched(to: r.alt) }
                armUndo(s, exception: r.ct.lowercased(), layout: r.alt)
                earlyDone = true; autoLayout = true; autoOriginal = r.ct.lowercased(); lagFrom = from; lagUntil = ProcessInfo.processInfo.systemUptime + Self.lagWindow
            }
        } }
    }

    /// Покоління стану: збільшується при reset, stop, паузі й кожній новій клавіші. Відкладена дія прив'язана до покоління,
    /// у якому її запланували, і після будь-якої з цих подій не виконується.
    private(set) var generation = 0
#if UASWITCH_QA
    /// Скільки відкладених дій скасовано через перевищення очікування тиші (для тестів).
    private(set) var droppedQuiet = 0
    /// Скільки замін скасовано, бо між рішенням і записом з'явилось нове натискання (для тестів).
    private(set) var droppedKeys = 0
#endif
    /// Скільки секунд пройшло від останнього натискання на справжній клавіатурі (за HID). У тестах підміняється.
    var hidIdle: () -> Double = { CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: .keyDown) }
    /// Системний лічильник натискань (HID): повторна звірка перед записом. У тестах підміняється.
    var hidKeyCount: () -> UInt32 = { CGEventSource.counterForEventType(.hidSystemState, eventType: .keyDown) }
    /// Лічильник, з яким `afterQuiet` визнав клавіатуру тихою; чинний лише під час виконання відкладеної дії.
    private var quietKeyCount: UInt32?
    static let quietLimit = 0.3
#if UASWITCH_QA
    /// Тільки для тестів: замість синтетичних подій викликає цей блок (скільки стерто, що надруковано).
    var dryRun: ((_ erase: Int, _ text: String) -> Void)?
#endif
#if UASWITCH_QA
    /// Тільки для тестів: задати слово з клавіш у розкладці, ніби його щойно набрали.
    func primeWord(codes: [UInt16], layout: Layouts.Source) {
        reset(); keys = codes.map { Key(code: $0, shift: false, caps: false) }; wordLayout = layout; shown = layout; shownCount = codes.count
    }
#endif

    /// Виконати `act`, коли справжня клавіатура мовчить щонайменше `quiet` секунд (за HID, а не за таймером головного потоку).
    /// Слухач лише читає події: літера, яка вже набрана, але ще не дійшла до нашого колбека (головний потік зайнятий),
    /// застосунок отримає раніше за наші Backspace, і заміна стерла б менше, ніж треба. Рахуємо тишу за годинником HID: він знає про всі натискання.
    /// Дію скасовано (без виконання), якщо: змінилось покоління стану (reset/stop/пауза/нова клавіша), Monitor на паузі,
    /// або тиші не дочекались за `quietLimit` (краще нічого не міняти, ніж замінити не те).
    static let confirmDelay = 0.002
    func afterQuiet(_ quiet: Double, gen: Int? = nil, state: (keys: Int, trailing: Int)? = nil, waited: Double = 0, confirm: Bool = false, _ act: @escaping () -> Void) {
        let g = gen ?? generation, st = state ?? (keys.count, trailing)
        // покоління, пауза й стан слова мають збігатися з моментом планування — і зараз, і при підтвердженні
        guard g == generation, !paused, st == (keys.count, trailing), !isExcludedNow() else { return }
        let count = hidKeyCount() // до перевірки тиші: натискання після цього читання виявить звірка перед записом
        let since = hidIdle()
        if since >= quiet {
            // HID-годинник оновлюється за долі мілісекунди після відправки клавіші: першу «тишу» підтверджуємо ще раз через `confirmDelay`
            if confirm { quietKeyCount = count; defer { quietKeyCount = nil }; act(); return }
            if waited + Self.confirmDelay > Self.quietLimit {
#if UASWITCH_QA
                droppedQuiet += 1
#endif
                diag("quiet dropped t=\(ms())"); return
            }
            _ = after(Self.confirmDelay) { [weak self] in self?.afterQuiet(quiet, gen: g, state: st, waited: waited + Self.confirmDelay, confirm: true, act) }
            return
        }
        let wait = quiet - since + 0.002
        if waited + wait > Self.quietLimit {
#if UASWITCH_QA
            droppedQuiet += 1
#endif
            diag("quiet dropped t=\(ms()) waited=\(String(format: "%.0f", waited * 1000))ms"); return
        }
        _ = after(wait) { [weak self] in self?.afterQuiet(quiet, gen: g, state: st, waited: waited + wait, act) }
    }

    /// Остання звірка безпосередньо перед відправкою: перевірки перед записом (`canWrite`, Accessibility) тривають десятки мілісекунд,
    /// і клавішу, натиснуту за цей час, застосунок отримає раніше за наші Backspace. Гонку це звужує, а не усуває повністю:
    /// натискання між звіркою й відправкою (або ще не враховане лічильником) лишається непоміченим.
    private func keysArrived(since count: UInt32) -> Bool {
        guard hidKeyCount() != count else { return false }
#if UASWITCH_QA
        droppedKeys += 1
#endif
        diag("write dropped: new key t=\(ms())")
        return true
    }

    // MARK: хвіст, набраний у старій розкладці (FixTail)

    private var hasLate: Bool { keys.contains { $0.late } }
    private func scheduleTail() { tailTimer?.invalidate(); tailTimer = after(Self.settle) { [self] in fixTail() } }
    private func flushTail() { if hasLate { fixTail() } }

    /// Від першої запізнілої літери стираємо хвіст (разом із пробілами) і дописуємо його в розкладці слова.
    private func fixTail() {
        tailTimer?.invalidate()
        guard let first = keys.firstIndex(where: { $0.late }), let l = wordLayout else { return }
        let count = hidKeyCount()
        guard canWrite() else { return }
        var text = ""
        for k in keys[first...] {
            guard let c = lay.char(key: k.code, shift: k.shift, caps: k.caps, in: l) else { reset(); return }
            text.append(c)
        }
        let erase = keys.count - first + trailing, typed = text + String(repeating: " ", count: trailing)
        diag("fixTail t=\(ms()) erase=\(erase) type=\(typed.count)")
        let src = CGEventSource(stateID: .privateState)
        // нова клавіша: нічого не пишемо й пробуємо знову, коли вона дійде (пробіл сам таймер хвоста не перезапускає)
        if keysArrived(since: count) { scheduleTail(); return }
        if !intercepted(erase, typed) {
            for _ in 0..<erase { post(src, key: 51) }
            typeString(src, typed)
        }
        selectOwn(l); shown = l; screenText = nil
        for i in first..<keys.count { keys[i].late = false }
        stats.tail += 1
        if verbose { log("tail: дописано \(keys.count - first) літ. після запізнілого перемикання") }
    }

    /// Слово закінчилось пробілом: рішення ухвалює `decide` (Decision.swift), тут — лише його виконання. Саму дію виконуємо через `later`
    /// (лише якщо за цей час нічого не набрано й слово не скасовано людиною).
    private func wordEnded() {
        guard !noAuto, lay.ready, let cur = shown else { return }
        var input = WordInput(cur: cur) { [unowned self] source, fix in reading(source, Self.flipped(keys, fix)) }
        input.canReplace = !blocked && !hasLate && !keys.isEmpty
        input.earlyDone = earlyDone; input.manualLayout = manualLayout; input.capsOn = capsOn
        input.context = context()
        input.wantsSentenceCap = { [unowned self] in wantsSentenceCap($0) }
        let n = keys.count // до виконання блоку користувач міг уже друкувати далі — тоді нічого не чіпаємо
        func schedule(_ act: @escaping () -> Void) { afterQuiet(Self.wordQuiet) { if self.trailing == 1, self.keys.count == n, !self.noAuto { act() } } }
        func fixText(_ f: String, comma: Bool = false) { let s = snap(); if replace(with: f, layout: nil, auto: true) { if comma { commaDone = true }; armUndo(s) } }

        switch decide(input).action {
        case .none: return
        case .autoReplace(let repl, let suffix): autoReplaceWord(repl, suffix: suffix)
        case .otherCyrillic(let toUa): otherCyrillicWord(cur, toUa: toUa)
        case .spell(let f): schedule { fixText(f) }
        case .split(let f): schedule { fixText(f, comma: true) }
        case .comma: schedule { self.tryComma() }
        case .apply(let fix, let toAlt):
            guard let ua = lay.ua, let en = lay.en else { return }
            let alt = cur.id == ua.id ? en : ua
            schedule { self.applyAuto(fix, toAlt ? alt : nil) }
        }
    }

    /// `TryOtherCyrillic` у Windows: слово набрано з російською чи білоруською розкладкою, а призначалось для української чи англійської.
    /// Усі захисти запису — ті самі, що й в інших правил (`afterQuiet`, `canWrite`: пауза, виключення, Secure Input, поле пароля, фокус, нові клавіші).
    private func otherCyrillicWord(_ cur: Layouts.Source, toUa: Bool) {
        guard let ua = lay.ua, let en = lay.en, let ru = reading(cur), let text = reading(toUa ? ua : en) else { return }
        let n = keys.count, to = toUa ? ua : en
        afterQuiet(Self.wordQuiet) { [self] in
            guard toUa ? fixUaInRu : fixOtherCyrillic, autoMode, trailing == 1, keys.count == n, !noAuto else { return }
            let s = snap()
            guard replace(with: text, layout: to, auto: true) else { return }
            armUndo(s, exception: ru.lowercased(), layout: to) // Backspace повертає російське прочитання й розкладку
            autoOriginal = ru.lowercased(); autoFrom = cur; autoLayout = true; autoFix = .none
            if verbose { log(toUa ? "Українське слово з російської чи білоруської розкладки" : "Англійське слово з російської чи білоруської розкладки") }
        }
    }

    /// Скорочення → текст (збіг знайшов `decide`).
    private func autoReplaceWord(_ repl: String, suffix: String) {
        let n = keys.count
        afterQuiet(Self.wordQuiet) { [self] in
            guard autoReplace, trailing == 1, keys.count == n, !noAuto else { return } // за цей час людина вже друкує далі
            let s = snap()
            let text = AutoReplace.expand(repl) + suffix
            guard replace(with: text, layout: nil, auto: true) else { return }
            screenText = text.replacingOccurrences(of: "\n", with: " ") // для ком і великої літери наступного слова
            commaDone = true // до цього слова інші правила вже не застосовуємо
            armUndo(s) // Backspace одразу після заміни повертає набране скорочення
            stats.replaced += 1
            if verbose { log("автозаміна: скорочення замінено (\(text.count) симв.)") } // ні скорочення, ні тексту в журнал не пишемо
        }
    }

    static func flipped(_ ks: [Key], _ fix: Fix) -> [Key] {
        var k = ks
        switch fix {
        case .caps: for i in k.indices { k[i].caps.toggle() }
        case .twoCaps: if k.count > 1 { k[1].shift.toggle() }
        case .sentence: if !k.isEmpty { k[0].shift.toggle() }
        case .none: break
        }
        return k
    }

    /// Виправлення регістру (і мови, якщо `target`): змінюємо модифікатори клавіш слова й друкуємо його заново.
    private func applyAuto(_ fix: Fix, _ target: Layouts.Source?) {
        guard let l = target ?? shown else { return }
        let fk = Self.flipped(keys, fix)
        guard var t = reading(l, fk) else { return }
        let p = target.flatMap { to in shown.flatMap { prevFix(from: $0, to: to) } }
        // переклад на українську — одразу з апострофом і «ґ» (vzcj → м'ясо); разом із попереднім словом, як у Windows, — без них
        if p == nil, target?.isUa == true, let spelled = spelledUa(t) { t = spelled }
        let orig = shown.flatMap { reading($0) }?.lowercased() // що було набрано: для винятку при скасуванні
        let before = keys, s = snap()
        keys = fk
        if replace(with: t, layout: target, auto: true, prefix: p) {
            if p != nil, let to = target { prevSwitched(to: to) }
            armUndo(s, exception: target != nil || fix != .sentence ? orig : nil, layout: target) // лише велика літера на початку речення у винятки не потрапляє
            if target != nil || fix != .sentence { autoOriginal = orig } // лише велика літера на початку речення у винятки не потрапляє
            autoFix = fix; if target != nil { autoLayout = true } // після раннього виправлення мова вже змінена автоматикою
            if fix == .caps { turnCapsOff() }
        } else if !keys.isEmpty { keys = before }
    }

    /// `SpellUa` у Windows: апостроф і «ґ» за словником (з урахуванням перемикачів) для слова з можливими розділовими знаками в кінці.
    func spelledUa(_ text: String) -> String? {
        let core = Rules.trimEnd(text, Rules.trailingPunct)
        guard let f = det.fixSpelling(core, apo: "'", apostrophe: fixApostrophe, g: fixG), f.count >= core.count else { return nil }
        return f + String(text.dropFirst(core.count))
    }

    /// Кома перед підрядним (`CommaRules`): « слово » → «, слово ». Дописуємо через стирання хвоста, як `TryComma` у Windows.
    @discardableResult
    private func tryComma() -> Bool {
        guard autoComma, !commaDone, trailing >= 1, let sh = shown, sh.isUa, let word = onScreen() else { return false }
        let w = Rules.commaWhere(recentWords, word)
        let count = quietKeyCount ?? hidKeyCount()
        guard w >= 0, canWrite() else { return false }
        let s = snap()
        let tail = (w == 1 ? recentWords[recentWords.count - 1] + " " : "") + word + String(repeating: " ", count: trailing)
        if keysArrived(since: count) { return false } // кому не ставимо; стан і undo не чіпаємо
        if !intercepted(tail.count + 1, ", " + tail) {
            let src = CGEventSource(stateID: .privateState)
            for _ in 0..<(tail.count + 1) { post(src, key: 51) }
            typeString(src, ", " + tail)
        }
        let target = recentWords.count - 1 - w // слово, після якого стала кома
        if target >= 0 && target < recentWords.count { recentWords[target] += "," }
        commaDone = true
        if backspaceUndo { undo = Undo(erase: tail.count + 2, text: " " + tail, snap: s, exception: nil, layout: nil) }
        stats.comma += 1
        onCorrected?(true)
        return true
    }

    private func onScreen() -> String? { screenText ?? shown.flatMap { reading($0) } }

    // Програми з власною автозаміною: там велику літеру на початку речення ставить сама програма
    private static let ownAutocorrect: Set<String> = ["com.microsoft.Word", "com.microsoft.Outlook", "com.microsoft.Powerpoint",
                                                      "com.microsoft.onenote.mac", "com.microsoft.Excel", "org.libreoffice.script"]
    private func wantsSentenceCap(_ text: String) -> Bool {
        sentenceCaps && !capsOn && !(NSWorkspace.shared.frontmostApplication?.bundleIdentifier.map(Self.ownAutocorrect.contains) ?? false)
            && Rules.wantsSentenceCap(text, recent: recentWords)
    }

    /// Вимкнути справжній Caps Lock (лише якщо він увімкнений: інакше натискання його б увімкнуло).
    private func turnCapsOff() {
        capsOn = false
#if UASWITCH_QA
        if dryRun != nil { return } // тест: справжній Caps Lock не чіпаємо
#endif
        let svc = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching(kIOHIDSystemClass))
        guard svc != 0 else { return }
        defer { IOObjectRelease(svc) }
        var conn: io_connect_t = 0
        guard IOServiceOpen(svc, mach_task_self_, UInt32(kIOHIDParamConnectType), &conn) == KERN_SUCCESS else { return }
        defer { IOServiceClose(conn) }
        var on = false
        if IOHIDGetModifierLockState(conn, Int32(kIOHIDCapsLockState), &on) == KERN_SUCCESS, on {
            IOHIDSetModifierLockState(conn, Int32(kIOHIDCapsLockState), false)
        }
    }

    /// Евристика «схоже на пароль» (лише автоматика, як `AutoCheckCore` у Windows); ручне виправлення її не застосовує, як `ConvertSmart`.
    func looksSecret(_ s: String) -> Bool { skipPasswords && Rules.looksLikeSecret(s) }

    /// Захист перед будь-яким записом у чуже поле: Secure Input, поле пароля, той самий застосунок і елемент.
    func canWrite() -> Bool { // internal: перевіряють тести
        if isExcludedNow() { reset(); stats.skippedExcluded += 1; return false } // програма-виняток: ніколи нічого не пишемо
#if UASWITCH_QA
        if dryRun != nil { if Permission.verifyWrite() { return true }; reset(); return false } // тест: нічого не пишемо в систему
#endif
        guard !IsSecureEventInputEnabled(), !secureFieldFocused() else { stats.skippedSecure += 1; reset(); return false }
        guard focusUnchanged() else { reset(); return false } // окремий, найсвіжіший запит фокуса — не об'єднувати з перевіркою пароля
        guard Permission.verifyWrite() else { reset(); return false } // без «Доступності» нічого не пишемо й не перемикаємо
        return true
    }

    // MARK: регістр по колу для щойно набраного слова (CycleWordCase у Windows)

    /// Малі → ВЕЛИКІ → З Великої для слова, яке щойно набрали (разом із пробілами після нього). `false`, якщо слова немає чи його
    /// не можна змінити однозначно (змінений текст на екрані, запізніла літера, поле пароля, виняток, пауза): тоді працює виділений текст.
    func cycleWordCase() -> Bool {
        guard !paused, !isExcludedNow(), lay.ready, !keys.isEmpty, !blocked, !hasLate, screenText == nil, let cur = shown, let text = reading(cur),
              text.count == keys.count, let next = TextTools.cycleCase(text), next != text, next.count == text.count else { return false }
        // Як у Windows: підбираємо Shift/Caps для кожної літери, яка змінилась, щоб наступне натискання продовжило цикл
        var nk = keys, allFound = true
        for (i, (a, b)) in zip(text, next).enumerated() where a != b {
            let k = keys[i]; var found = false
            for (sh, cp) in [(!k.shift, k.caps), (k.shift, !k.caps), (!k.shift, !k.caps)] where lay.char(key: k.code, shift: sh, caps: cp, in: cur) == b {
                nk[i].shift = sh; nk[i].caps = cp; found = true; break
            }
            if !found { allFound = false }
        }
        guard replace(with: next, layout: nil, auto: false) else { return false }
        if allFound { keys = nk; screenText = nil } else { screenText = next }
        noAuto = true; earlyDone = false; autoLayout = false; autoFix = .none; autoFrom = nil; undo = nil; prev = nil; prevConverted = false // регістр людина обрала сама: далі слово автоматика не чіпає
        return true
    }

    // MARK: ручне виправлення

    func manualConvert() {
        undo = nil
        if isExcludedNow() { reset(); return }
        let signal = autoFrom == nil && autoFix == .none && !autoLayout // повернення автовиправлення (`RevertAuto`) без сигналу
        // Слово, яке щойно набрали, має пріоритет; без нього — виділений текст (ConvertSmart у Windows)
        if keys.isEmpty, !paused { onManualSelection?(); return }
        guard lay.ready, !keys.isEmpty, !blocked, !paused, let cur = shown, let ua = lay.ua, let en = lay.en else { return }
        if let from = autoFrom { // M6.4: скасувати виправлення з російської/білоруської — назад у той самий текст і розкладку
            if let t = reading(from), replace(with: t, layout: from, auto: false, signal: signal) { autoFrom = nil; noAuto = true; autoLayout = false; learnException() }
            return
        }
        if autoFix != .none { // як RevertAuto у Windows: спершу повертаємо регістр, який виправила автоматика
            keys = Self.flipped(keys, autoFix); autoFix = .none
            if !autoLayout { // автоматика змінила лише регістр — подвійний Shift скасовує саме його
                if let t = reading(cur), replace(with: t, layout: nil, auto: false, signal: signal) { noAuto = true; learnException() }
                return
            }
        }
        let target = cur.id == ua.id ? en : ua
        guard let t = reading(target) else { return }
        // повернення автовиправлення повертає й перекладене разом із ним попереднє слово (`RevertAuto`); звичайне ручне його не чіпає
        var p: (old: String, new: String)?
        if prevConverted, let q = prev, let old = reading(q.layout, [q.key]), let new = reading(target, [q.key]) { p = (old, new) }
        if replace(with: t, layout: target, auto: false, signal: signal, prefix: p) {
            if p != nil { prevSwitched(to: target) }
            prev = nil; prevConverted = false
            noAuto = true; earlyDone = false; autoLayout = false; learnException()
        } // ручний вибір людини: авто це слово більше не чіпає
    }

    /// Скасування автовиправлення людиною: слово більше не виправляти (`RevertAuto` у Windows), якщо це дозволено.
    private func learnException() {
        defer { autoOriginal = nil }
        if let o = autoOriginal { addException(o) }
    }

    private func addException(_ word: String) {
        guard undoAddsException else { return }
        let new = !exceptions.contains(word)
        guard exceptions.add(word), new else { return }
        if verbose { log("Скасовано автовиправлення, слово додано у винятки") } // самого слова в журнал не пишемо
        onExceptionAdded?(WordList.norm(word))
    }

    // MARK: попереднє однолітерне слово (`withPrev` у Converter.cs)

    /// Що було і що має стати на місці попереднього слова, якщо його перекладати разом із поточним; `nil` — не чіпати.
    private func prevFix(from cur: Layouts.Source, to alt: Layouts.Source) -> (old: String, new: String)? {
        guard !prevConverted, let p = prev, p.layout.id == cur.id, let old = reading(cur, [p.key]), let new = reading(alt, [p.key]),
              !exceptions.contains(old), Detector.singleLetterWord(new, isUa: !cur.isUa), !Detector.singleLetterWord(old, isUa: cur.isUa) else { return nil }
        return (old, new)
    }
    /// Попереднє слово щойно перекладено в `target` (туди чи назад): оновлюємо його прочитання й контекст речення.
    private func prevSwitched(to target: Layouts.Source) {
        guard let p = prev, let old = reading(p.layout, [p.key]), let new = reading(target, [p.key]) else { return }
        if recentWords.last == old { recentWords[recentWords.count - 1] = new }
        rememberPrev(target)
        prev?.layout = target; prevConverted.toggle()
    }
    private func rememberPrev(_ layout: Layouts.Source) { if !recent.isEmpty { recent[recent.count - 1] = layout.isUa ? 1 : 2 } }

    // MARK: заміна тексту синтетичними подіями

    @discardableResult
    private func replace(with text: String, layout: Layouts.Source?, auto: Bool, signal: Bool = true, prefix: (old: String, new: String)? = nil) -> Bool {
        let count = quietKeyCount ?? hidKeyCount()
        guard canWrite() else { return false }
        let src = CGEventSource(stateID: .privateState)
        // слово + пробіли після нього; з `prefix` — ще пробіл і попереднє слово, однією заміною
        let erase = shownCount + trailing + (prefix.map { $0.old.count + 1 } ?? 0)
        let typed = (prefix.map { $0.new + " " } ?? "") + text + String(repeating: " ", count: trailing)
        diag("replace t=\(ms()) erase=\(erase) type=\(typed.count) keys=\(keys.count)")
        // Відкладене автовиправлення лишає стан слова: нова клавіша дійде й запланує його знову. Ручна дія вже могла змінити
        // стан (`autoFix`, клавіші), тож слово забуваємо — як і при відмові `canWrite`.
        if keysArrived(since: count) { if !auto { reset() }; return false }
        earlyTimer?.invalidate(); tailTimer?.invalidate()
        if !intercepted(erase, typed) {
            for _ in 0..<erase { post(src, key: 51) }
            typeString(src, typed)
        }
        if let l = layout { selectOwn(l); shown = l; wordLayout = l } // далі слово продовжують набирати вже в новій розкладці
        shownCount = text.count; screenText = text
        for i in keys.indices { keys[i].late = false } // слово надруковано заново цілком
        if auto { stats.auto += 1 } else { stats.manual += 1 }
        if signal { onCorrected?(auto) }
        return true
    }

    private func post(_ src: CGEventSource?, key: CGKeyCode) {
        for down in [true, false] {
            let e = CGEvent(keyboardEventSource: src, virtualKey: key, keyDown: down)
            e?.flags = []
            e?.setIntegerValueField(.eventSourceUserData, value: Self.magic)
            e?.post(tap: .cghidEventTap)
        }
    }

    /// Друкує текст; перенесення рядка — Shift+Return (як `AddText` у Windows: у чатах це новий рядок, а не відправка).
    private func typeString(_ src: CGEventSource?, _ s: String) {
        var first = true
        for part in s.split(separator: "\n", omittingEmptySubsequences: false) {
            if !first {
                for down in [true, false] {
                    let e = CGEvent(keyboardEventSource: src, virtualKey: 36, keyDown: down)
                    e?.flags = .maskShift
                    e?.setIntegerValueField(.eventSourceUserData, value: Self.magic)
                    e?.post(tap: .cghidEventTap)
                }
            }
            first = false
            typeText(src, String(part))
        }
    }

    private func typeText(_ src: CGEventSource?, _ s: String) {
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

    /// Звернення до Accessibility; підміняються лише в тестовій збірці.
#if UASWITCH_QA
    var focusedElement: () -> AXUIElement? = Monitor.systemFocusedElement
    var isSecureElement: (AXUIElement) -> Bool = Monitor.isSecureField
#else
    private func focusedElement() -> AXUIElement? { Self.systemFocusedElement() }
    private func isSecureElement(_ el: AXUIElement) -> Bool { Self.isSecureField(el) }
#endif
    static func systemFocusedElement() -> AXUIElement? {
        let sys = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(sys, 0.15)
        var f: CFTypeRef?
        guard AXUIElementCopyAttributeValue(sys, kAXFocusedUIElementAttribute as CFString, &f) == .success, let el = f else { return nil }
        return (el as! AXUIElement)
    }
    private func focusNow() -> (pid: pid_t, el: AXUIElement?) { (NSWorkspace.shared.frontmostApplication?.processIdentifier ?? 0, focusedElement()) }

    /// Фокус (застосунок і елемент) той самий, що на початку слова. Без Accessibility порівнюється лише застосунок.
    private func focusUnchanged() -> Bool { focus.map { Self.sameFocus($0, focusNow()) } ?? false }
    static func sameFocus(_ f: (pid: pid_t, el: AXUIElement?), _ now: (pid: pid_t, el: AXUIElement?)) -> Bool {
        guard now.pid == f.pid else { return false }
        switch (f.el, now.el) { case (nil, nil): return true; case let (a?, b?): return CFEqual(a, b); default: return false }
    }

    /// Перемкнути розкладку самі: ця зміна не вважається ручною.
    /// Розкладки (для виправлення виділеного: напрямок перекладу й цільова розкладка беруться з `Layouts.convertDirected`).
    var layouts: Layouts { lay }
    /// Перемкнути розкладку на українську чи англійську як своє перемикання (наступне слово не вважається ручною зміною мови).
    /// `false`, якщо потрібної розкладки немає чи система не прийняла перемикання.
    func switchLayout(toUa: Bool) -> Bool {
        guard let t = toUa ? lay.ua : lay.en else { return false }
        if t.id == lay.current()?.id { return true }
        ownTarget = t.id
        guard lay.select(t) else { ownTarget = nil; return false }
        return true
    }
    private func selectOwn(_ l: Layouts.Source) { if l.id != currentSource()?.id { ownTarget = l.id }; select(l) }

    /// Поле пароля за Accessibility (AXSecureTextField) — додатково до Secure Input.
    func secureFieldFocused() -> Bool { focusedElement().map(isSecureElement) ?? false }
    static func isSecureField(_ el: AXUIElement) -> Bool {
        var sub: CFTypeRef?
        AXUIElementCopyAttributeValue(el, kAXSubroleAttribute as CFString, &sub)
        return (sub as? String) == (kAXSecureTextFieldSubrole as String)
    }
}

/// Виконати після завершення поточного колбека tap (через run loop, а не GCD: працює і у вкладених циклах тесту).
func later(_ f: @escaping () -> Void) {
    CFRunLoopPerformBlock(CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue, f)
    CFRunLoopWakeUp(CFRunLoopGetMain())
}

func log(_ s: String) { FileHandle.standardError.write(Data((s + "\n").utf8)) }

/// Виконати через `s` секунд у run loop (common modes: працює й у вкладених циклах тесту).
func after(_ s: Double, _ f: @escaping () -> Void) -> Timer {
    let t = Timer(timeInterval: s, repeats: false) { _ in f() }
    RunLoop.main.add(t, forMode: .common)
    return t
}

/// Подвійний тап одного модифікатора (Shift чи Ctrl), як у Windows: натискання ≤ 350 мс, інтервал між тапами ≤ 450 мс (нестрого, у цілих мілісекундах),
/// без інших клавіш і модифікаторів ні під час натискання, ні при відпусканні.
struct DoubleTap {
    static let maxHoldMs = 350, maxGapMs = 450 // Windows: TapMaxHoldMs, DoubleTapMs; порівняння нестроге (<=), у цілих мілісекундах
    private static func ms(_ d: Double) -> Int { d.isFinite ? Int((d * 1000).rounded()) : Int.max }
    private var downAt = 0.0, lastTapAt = -Double.infinity, tainted = false, isDown = false, lastOthers = false

    mutating func resetTap() { lastTapAt = -.infinity }
    /// Звичайна клавіша: поточний тап зіпсовано, незавершений скинуто.
    mutating func keyPressed() { tainted = true; lastTapAt = -.infinity }

    /// Подія зміни модифікаторів. `down` — цей модифікатор затиснуто, `others` — затиснуто якийсь інший.
    /// Повертає true, коли завершився другий тап поспіль.
    mutating func feed(down: Bool, enabled: Bool, others: Bool, now: Double) -> Bool {
        defer { isDown = down; lastOthers = others }
        guard enabled else { resetTap(); return false }
        if others && !lastOthers { resetTap() }
        if down && !isDown { downAt = now; tainted = others; return false }
        if down { if others { tainted = true }; return false }
        guard isDown else { return false }
        guard !tainted, !others, Self.ms(now - downAt) <= Self.maxHoldMs else { resetTap(); return false }
        if Self.ms(now - lastTapAt) <= Self.maxGapMs { resetTap(); return true }
        lastTapAt = now
        return false
    }
}
