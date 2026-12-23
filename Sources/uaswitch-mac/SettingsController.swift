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
    private var observers: [() -> Void] = []

    init(monitor: Monitor, store: SettingsStore = SettingsStore(),
         applyHotkeys: @escaping (Monitor) -> [TextTool] = { HotkeyCenter.shared.apply(to: $0) }) {
        self.monitor = monitor; self.store = store; self.applyHotkeys = applyHotkeys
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
        if wantedHotkeys != before { _ = applyHotkeys(monitor) }
    }

    private func change(_ mutate: () -> Void) {
        updatingHotkeys(mutate)
        store.save(from: monitor)
        notify()
    }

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

    /// Нова літера гарячої клавіші. `false` — відхилено (не літера й не цифра, зайнята іншим інструментом або системою):
    /// тоді лишається попередня.
    @discardableResult
    func setToolKey(_ tool: TextTool, _ key: Int) -> Bool {
        guard TextToolKeys.isValid(key), !TextTool.hotkeyTools.contains(where: { $0 != tool && monitor.toolKeys.key($0) == key }) else { return false }
        let old = monitor.toolKeys.key(tool), before = wantedHotkeys
        monitor.toolKeys.set(tool, key)
        if wantedHotkeys != before, applyHotkeys(monitor).contains(tool) { // вимкнений інструмент чи пауза: реєструвати нічого
            monitor.toolKeys.set(tool, old); _ = applyHotkeys(monitor)
            return false
        }
        store.save(from: monitor); notify()
        return true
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
