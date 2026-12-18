import Foundation

/// Збереження перемикачів меню між запусками (аналог `Settings.cs` / settings.ini у Windows).
/// Механізм macOS — UserDefaults: файл `~/Library/Preferences/<suite>.plist`, який система сама кешує й пише атомарно.
/// Зберігаються лише булеві перемикачі; набрані слова й тексти сюди не потрапляють.
/// Відсутній, пошкоджений (не булів) або невідомий запис не ламає запуск: для нього діє стандартне значення.
final class SettingsStore {
    /// Домен налаштувань справжньої програми. Тести підставляють свій окремий.
    static let suiteName = "ua.uaswitch.mac"

    struct Item {
        let key: String                                  // назва ключа: збігається з іменем у Settings.cs, де воно там є
        let path: ReferenceWritableKeyPath<Monitor, Bool>
        let standard: Bool                               // стандартне значення (як у Windows, а для суто macOS-перемикачів — як у меню)
        let inverted: Bool                               // зберігається протилежне до поля («Enabled» = !paused)
    }

    /// Усі перемикачі меню. `Enabled` у Windows відповідає «не на паузі».
    static let items: [Item] = [
        Item(key: "Enabled", path: \.paused, standard: true, inverted: true),
        Item(key: "AutoMode", path: \.autoMode, standard: true, inverted: false),
        Item(key: "EarlySwitch", path: \.earlySwitch, standard: true, inverted: false),
        Item(key: "AutoComma", path: \.autoComma, standard: true, inverted: false),
        Item(key: "SpaceAfterPunct", path: \.spaceAfterPunct, standard: true, inverted: false),
        Item(key: "FixCaps", path: \.fixCaps, standard: true, inverted: false),
        Item(key: "FixTwoCaps", path: \.fixTwoCaps, standard: true, inverted: false),
        Item(key: "SentenceCaps", path: \.sentenceCaps, standard: true, inverted: false),
        Item(key: "AutoReplace", path: \.autoReplace, standard: true, inverted: false),
        Item(key: "RespectManual", path: \.respectManual, standard: true, inverted: false),
        // Лише macOS-меню: у Settings.cs окремих ключів для них немає
        Item(key: "BackspaceUndo", path: \.backspaceUndo, standard: true, inverted: false),
        Item(key: "UndoAddsException", path: \.undoAddsException, standard: true, inverted: false),
    ]

    private let defaults: UserDefaults

    init(defaults: UserDefaults) { self.defaults = defaults }
    convenience init(suiteName: String = SettingsStore.suiteName) { self.init(defaults: UserDefaults(suiteName: suiteName) ?? .standard) }

    /// Булеве значення запису або nil, якщо його немає чи тип не той («true»/«false» текстом теж приймаємо: `defaults write -string`).
    private func stored(_ key: String) -> Bool? {
        switch defaults.object(forKey: key) {
        case let n as NSNumber where CFGetTypeID(n) == CFBooleanGetTypeID(): return n.boolValue
        case let s as String: return ["true": true, "false": false][s.lowercased()]
        default: return nil
        }
    }

    /// Застосувати збережене до Monitor; усе, чого немає чи що пошкоджено, лишається стандартним.
    @discardableResult
    func load(into m: Monitor) -> Int {
        var applied = 0
        for i in Self.items {
            let v = stored(i.key) ?? i.standard
            if stored(i.key) != nil { applied += 1 }
            m[keyPath: i.path] = i.inverted ? !v : v
        }
        return applied
    }

    /// Записати поточні значення всіх перемикачів.
    func save(from m: Monitor) {
        for i in Self.items { defaults.set(i.inverted ? !m[keyPath: i.path] : m[keyPath: i.path], forKey: i.key) }
    }

    /// Прибрати всі записи (повернення до стандартних значень).
    func reset() { for i in Self.items { defaults.removeObject(forKey: i.key) } }
}
