import Cocoa

/// Єдина точка зміни налаштувань для меню (а з M7.2 — і вікна). Власної копії значень не має: вони живуть у `Monitor`,
/// зберігає їх `SettingsStore`. Тут лише порядок дій: змінити → побічні дії → зберегти → гарячі клавіші (лише якщо змінилась
/// їх конфігурація) → сповістити інтерфейс.
final class SettingsController {
    typealias Flag = ReferenceWritableKeyPath<Monitor, Bool>

    let monitor: Monitor
    private let store: SettingsStore
    /// Привести реєстрації гарячих клавіш до стану `Monitor`; повертає інструменти, чию клавішу зареєструвати не вдалось. У тестах підміняється.
    private let applyHotkeys: (Monitor) -> [TextTool]
    /// Зняти всі реєстрації (запис нової клавіші). У тестах підміняється.
    private let unregisterHotkeys: () -> Void
    private var observers: [() -> Void] = []
    /// Інструменти, чию клавішу під час останньої реєстрації не вдалось зайняти.
    private(set) var hotkeyFailures: [TextTool] = []

    init(monitor: Monitor, store: SettingsStore = SettingsStore(),
         applyHotkeys: @escaping (Monitor) -> [TextTool] = { HotkeyCenter.shared.apply(to: $0) },
         unregisterHotkeys: @escaping () -> Void = { HotkeyCenter.shared.unregisterAll() }) {
        self.monitor = monitor; self.store = store; self.applyHotkeys = applyHotkeys; self.unregisterHotkeys = unregisterHotkeys
    }

    var windowFrame: NSRect? {
        get { store.windowFrame }
        set { store.windowFrame = newValue }
    }

    var skippedVersion: String {
        get { store.skippedVersion }
        set { store.skippedVersion = newValue }
    }
    var lastUpdateCheck: String {
        get { store.lastUpdateCheck }
        set { store.lastUpdateCheck = newValue }
    }

    /// Викликається після кожної зміни (позначки меню, значок у меню-барі).
    func addObserver(_ f: @escaping () -> Void) { observers.append(f) }
    private func notify() { observers.forEach { $0() } }

    /// Що має бути зареєстровано: літера кожного інструмента, 0 — вимкнений чи пауза. Обчислюється з `Monitor`, не зберігається.
    private var wantedHotkeys: [Int] {
        TextTool.hotkeyTools.map { !monitor.paused && monitor.hotkeyEnabled($0) ? monitor.toolKeys.key($0) : 0 }
    }

    /// Перереєструвати гарячі клавіші, лише якщо `mutate` змінив їх конфігурацію: інші налаштування реєстрацію не чіпають.
    private func updatingHotkeys(_ mutate: () -> Void) {
        let before = wantedHotkeys
        mutate()
        if wantedHotkeys != before { hotkeyFailures = applyHotkeys(monitor) }
    }

    /// Реєстрацію під час запуску робить меню-бар; сюди передає, що не вдалось.
    func noteHotkeyFailures(_ failed: [TextTool]) { hotkeyFailures = failed; notify() }
    func suspendHotkeys() { unregisterHotkeys() }
    func resumeHotkeys() { hotkeyFailures = applyHotkeys(monitor) }

    private func change(_ mutate: () -> Void) {
        updatingHotkeys(mutate)
        store.save(from: monitor)
        notify()
    }

    /// M8.4: поруч зі списками слів (у тестах — тимчасова тека). Окремо від налаштувань: експорт і скидання її не чіпають.
    lazy var stats = Stats(dir: monitor.exceptions.url.deletingLastPathComponent())

    /// Застосувати збережене (запуск програми). Нічого не пише.
    @discardableResult
    func load() -> Int { store.load(into: monitor) }

    /// Перемикач (значення поля `Monitor`: для паузи `true` означає «на паузі»). Без зміни значення нічого не робить.
    func set(_ flag: Flag, _ value: Bool) {
        guard monitor[keyPath: flag] != value else { return }
        change {
            monitor[keyPath: flag] = value
            if flag == \Monitor.paused { monitor.resetAll() } // набране до паузи чи під час неї не виправляється
        }
    }

    func toggle(_ flag: Flag) { set(flag, !monitor[keyPath: flag]) }

    func setExcluded(_ id: String, _ excluded: Bool) {
        change { monitor.excluded.set(id, excluded: excluded); monitor.resetAll() }
    }

    func resetExcluded() {
        change { monitor.excluded = ExcludedApps(); monitor.resetAll() }
    }

    /// `nil` — «Автоматично». Застосується при наступній активації програми.
    func setAppLanguage(_ id: String, _ mode: AppLanguages.Mode?) {
        change { monitor.appLanguages.set(id, mode) }
    }

    /// Вигляд значка в меню-барі; діє одразу (спостерігачі перемальовують значок).
    func setIconStyle(_ style: String) {
        guard StatusIcon.windowsStyles.contains(style), monitor.iconStyle != style else { return }
        change { monitor.iconStyle = style }
    }

    /// Коли показувати мітку біля курсора.
    func setIndicatorMode(_ mode: String) {
        guard IndicatorMode.all.contains(mode), monitor.indicatorMode != mode else { return }
        change { monitor.indicatorMode = mode }
    }

    /// Нова літера гарячої клавіші. `false` — відхилено (не літера й не цифра, зайнята іншим інструментом або системою):
    /// тоді лишається попередня.
    @discardableResult
    func setToolKey(_ tool: TextTool, _ key: Int) -> Bool {
        guard TextToolKeys.isValid(key), !TextTool.hotkeyTools.contains(where: { $0 != tool && monitor.toolKeys.key($0) == key }) else { return false }
        let old = monitor.toolKeys.key(tool), before = wantedHotkeys
        monitor.toolKeys.set(tool, key)
        if wantedHotkeys != before { // вимкнений інструмент чи пауза: реєструвати нічого
            let failed = applyHotkeys(monitor)
            if failed.contains(tool) {
                monitor.toolKeys.set(tool, old); hotkeyFailures = applyHotkeys(monitor)
                return false
            }
            hotkeyFailures = failed
        }
        store.save(from: monitor); notify()
        return true
    }

    /// Ключі сторінки «Гарячі клавіші» (як «Повернути гарячі клавіші як були» у Windows, разом із перемикачами).
    static let hotkeyKeys = ["DoubleShift", "DoubleCtrl", "HotkeyConvert", "HotkeyTranslit", "HotkeyAmount", "HotkeyCase"]

    /// Стандартні сполучення й увімкнені подвійні натискання; решту налаштувань не чіпає.
    func resetHotkeys() {
        suspendHotkeys() // інакше обмін літерами між інструментами наштовхнувся б на власну стару реєстрацію
        for item in SettingsStore.items where Self.hotkeyKeys.contains(item.key) { monitor[keyPath: item.path] = item.inverted ? !item.standard : item.standard }
        monitor.toolKeys = TextToolKeys()
        resumeHotkeys()
        store.save(from: monitor)
        notify()
    }

    var windowsLines: [String] { store.windowsLines }
    func settingsSnapshot() -> [String: Any] { store.snapshot() }

    /// Незавершений раніше імпорт (не вдалося повернути одразу): повернути стан і перечитати налаштування.
    func recoverImport(holding lock: Transfer.ImportLock? = nil) -> Transfer.Recovery? {
        let result = Transfer.recover(dir: monitor.exceptions.url.deletingLastPathComponent(), store: store, holding: lock)
        if result != nil { updatingHotkeys { store.load(into: monitor); monitor.resetAll() }; notify() }
        return result
    }

    /// Застосувати значення з імпорту. Чого у файлі немає, не змінюється.
    func apply(_ v: Transfer.Values) {
        suspendHotkeys() // як у `resetHotkeys`: обмін літерами не має наштовхуватись на власну реєстрацію
        for item in SettingsStore.items { if let x = v.flags[item.key] { monitor[keyPath: item.path] = item.inverted ? !x : x } }
        for (tool, key) in v.keys { monitor.toolKeys.set(tool, key) }
        if let e = v.excluded { monitor.excluded = e }
        if let a = v.languages { monitor.appLanguages = a }
        if let style = v.iconStyle { monitor.iconStyle = style }
        if let mode = v.indicatorMode { monitor.indicatorMode = mode }
        monitor.resetAll()
        resumeHotkeys()
        if !v.windowsLines.isEmpty { store.windowsLines = v.windowsLines }
        store.save(from: monitor)
        store.flush()
        notify()
    }

    /// Стандартні значення: записи прибираються, `Monitor` перечитує стандартні. Списки слів і автозаміну не чіпає.
    func reset() {
        updatingHotkeys {
            store.reset()
            store.load(into: monitor)
            monitor.resetAll()
        }
        notify()
    }
}
