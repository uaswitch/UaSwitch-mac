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
        Item(key: "FixApostrophe", path: \.fixApostrophe, standard: true, inverted: false),
        Item(key: "FixG", path: \.fixG, standard: true, inverted: false),
        Item(key: "FixCaps", path: \.fixCaps, standard: true, inverted: false),
        Item(key: "FixTwoCaps", path: \.fixTwoCaps, standard: true, inverted: false),
        Item(key: "SentenceCaps", path: \.sentenceCaps, standard: true, inverted: false),
        Item(key: "SkipPasswords", path: \.skipPasswords, standard: true, inverted: false),
        Item(key: "PauseInGames", path: \.pauseInGames, standard: true, inverted: false),
        Item(key: "AutoReplace", path: \.autoReplace, standard: true, inverted: false),
        Item(key: "RespectManual", path: \.respectManual, standard: true, inverted: false),
        Item(key: "FixOtherCyrillic", path: \.fixOtherCyrillic, standard: true, inverted: false),
        Item(key: "FixUaInRu", path: \.fixUaInRu, standard: false, inverted: false),
        Item(key: "HotkeyTranslit", path: \.hotkeyTranslit, standard: true, inverted: false),
        Item(key: "HotkeyAmount", path: \.hotkeyAmount, standard: true, inverted: false),
        Item(key: "HotkeyCase", path: \.hotkeyCase, standard: true, inverted: false),
        Item(key: "HotkeyConvert", path: \.hotkeyConvert, standard: true, inverted: false),
        Item(key: "DoubleShift", path: \.doubleShift, standard: true, inverted: false),
        Item(key: "DoubleCtrl", path: \.doubleCtrl, standard: true, inverted: false),
        Item(key: "Sound", path: \.sound, standard: false, inverted: false),
        Item(key: "Flash", path: \.flash, standard: true, inverted: false),
        Item(key: "IndicatorBig", path: \.indicatorBig, standard: false, inverted: false),
        Item(key: "IndicatorHideFullScreen", path: \.indicatorHideFullScreen, standard: true, inverted: false),
        Item(key: "CheckUpdates", path: \.checkUpdates, standard: false, inverted: false),
        // Лише macOS-меню: у Settings.cs окремих ключів для них немає
        Item(key: "BackspaceUndo", path: \.backspaceUndo, standard: true, inverted: false),
        Item(key: "UndoAddsException", path: \.undoAddsException, standard: true, inverted: false),
    ]

    private let defaults: UserDefaults

    init(defaults: UserDefaults) { self.defaults = defaults }
    /// У `.app` домен збігається з bundle ID: тоді це `standard` (власне ім'я як suite система не приймає).
    convenience init(suiteName: String = SettingsStore.suiteName) {
        self.init(defaults: suiteName == Bundle.main.bundleIdentifier ? .standard : UserDefaults(suiteName: suiteName) ?? .standard)
    }

    /// Булеве значення запису або nil, якщо його немає чи тип не той («true»/«false» текстом теж приймаємо: `defaults write -string`).
    private func stored(_ key: String) -> Bool? {
        switch defaults.object(forKey: key) {
        case let n as NSNumber where CFGetTypeID(n) == CFBooleanGetTypeID(): return n.boolValue
        case let s as String: return ["true": true, "false": false][s.lowercased()]
        case nil: return legacy(key).flatMap { ["true": true, "false": false][$0.lowercased()] }
        default: return nil
        }
    }

    /// Ключі, які імпорт M7.7 ще вважав «лише для Windows» і міг запам'ятати рядком.
    private static let adopted: Set<String> = [StatusIcon.key, "Sound", "Flash", IndicatorMode.key, "IndicatorBig", "IndicatorHideFullScreen", "CheckUpdates"]
    private func legacy(_ key: String) -> String? {
        guard Self.adopted.contains(key) else { return nil }
        return defaults.stringArray(forKey: Self.windowsLinesKey)?.last { $0.hasPrefix(key + "=") }.map { String($0.dropFirst(key.count + 1)) }
    }

    /// Ключ списку програм-виключень: як `ExcludedApps` у Settings.cs, але значення — bundle id через кому.
    static let excludedKey = "ExcludedApps"

    /// Збережений список виключень або nil (немає запису чи він пошкоджений): тоді діє стандартний.
    /// Порожній рядок — свідомо порожній список. Масив рядків теж приймаємо (`defaults write -array`).
    private func storedExcluded() -> ExcludedApps? {
        switch defaults.object(forKey: Self.excludedKey) {
        case let s as String: return ExcludedApps.parse(s)
        case let a as [String]: return ExcludedApps(a)
        default: return nil
        }
    }

    /// Ключ мови для програм: як `AppLanguages` у Settings.cs, але імена — bundle id (`com.apple.TextEdit=UA;…`).
    static let appLanguagesKey = "AppLanguages"
    /// Збережене або nil (немає запису чи тип не той): тоді всюди «Автоматично». Словник `{id: "UA"}` теж приймаємо (`defaults write -dict`).
    private func storedAppLanguages() -> AppLanguages? {
        switch defaults.object(forKey: Self.appLanguagesKey) {
        case let s as String: return AppLanguages.parse(s)
        case let d as [String: String]: return AppLanguages(d.compactMap { k, v in AppLanguages.Mode(rawValue: v.uppercased()).map { (k, $0) } })
        default: return nil
        }
    }

    /// Ключі літер гарячих клавіш (`TranslitKey`, `AmountKey`, `CaseKey`, `ConvertKey` у Windows): код літери A–Z чи цифри 0–9 числом; текст з одним символом теж приймається.
    static let toolKeyNames: [(TextTool, String)] = [(.translit, "TranslitKey"), (.amount, "AmountKey"), (.cycleCase, "CaseKey"), (.fixLayout, "ConvertKey")]
    private func storedKey(_ name: String) -> Int? {
        var v: Int?
        switch defaults.object(forKey: name) {
        case let n as NSNumber where CFGetTypeID(n) != CFBooleanGetTypeID(): v = n.doubleValue == n.doubleValue.rounded() ? n.intValue : nil
        case let s as String: if s.utf8.count == 1 { v = Int(s.uppercased().utf8.first!) } else { v = Int(s) }
        default: break
        }
        return v.flatMap { TextToolKeys.isValid($0) ? $0 : nil } // не літера й не цифра → стандартна
    }

    /// Вигляд значка: власний запис, а доки його немає — рядок, запам'ятований імпортом із Windows до M8.1.
    private func storedIconStyle() -> String? {
        return [defaults.string(forKey: StatusIcon.key), legacy(StatusIcon.key)].compactMap { $0 }.first { StatusIcon.windowsStyles.contains($0) }
    }

    /// Режим мітки: власний запис або рядок, запам'ятований імпортом до M8.3; невідомий → стандартний.
    private func storedIndicatorMode() -> String? {
        [defaults.string(forKey: IndicatorMode.key), legacy(IndicatorMode.key)].compactMap { $0 }.first { IndicatorMode.all.contains($0) }
    }

    /// Застосувати збережене до Monitor; усе, чого немає чи що пошкоджено, лишається стандартним.
    @discardableResult
    func load(into m: Monitor) -> Int {
        var applied = 0
        if let e = storedExcluded() { m.excluded = e; applied += 1 } else { m.excluded = ExcludedApps() }
        if let a = storedAppLanguages() { m.appLanguages = a; applied += 1 } else { m.appLanguages = AppLanguages() }
        var keys = TextToolKeys()
        for (tool, name) in Self.toolKeyNames { if let k = storedKey(name) { keys.set(tool, k); applied += 1 } }
        m.toolKeys = keys
        if let style = storedIconStyle() { m.iconStyle = style; applied += 1 } else { m.iconStyle = StatusIcon.text }
        if let mode = storedIndicatorMode() { m.indicatorMode = mode; applied += 1 } else { m.indicatorMode = IndicatorMode.change }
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
        defaults.set(m.excluded.joined, forKey: Self.excludedKey)
        defaults.set(m.appLanguages.joined, forKey: Self.appLanguagesKey)
        defaults.set(m.iconStyle, forKey: StatusIcon.key)
        defaults.set(m.indicatorMode, forKey: IndicatorMode.key)
        for (tool, name) in Self.toolKeyNames { defaults.set(m.toolKeys.key(tool), forKey: name) }
    }

    /// Положення й розмір вікна налаштувань (не налаштування: `reset` його не чіпає).
    static let windowFrameKey = "SettingsWindowFrame"
    var windowFrame: NSRect? {
        get { defaults.string(forKey: Self.windowFrameKey).map(NSRectFromString).flatMap { $0.width > 0 && $0.height > 0 ? $0 : nil } }
        set { if let newValue { defaults.set(NSStringFromRect(newValue), forKey: Self.windowFrameKey) } }
    }

    /// M9.6 C: стан перевірки оновлень. Не налаштування, в експорт не входить. Ключі власні: `SkippedVersion` із Windows
    /// стосується іншої нумерації версій і лишається рядком «лише для Windows».
    var skippedVersion: String {
        get { defaults.string(forKey: "MacSkippedVersion") ?? "" }
        set { defaults.set(newValue, forKey: "MacSkippedVersion") }
    }
    var lastUpdateCheck: String {
        get { defaults.string(forKey: "MacLastUpdateCheck") ?? "" }
        set { defaults.set(newValue, forKey: "MacLastUpdateCheck") }
    }

    /// Рядки налаштувань, які розуміє лише Windows (прийшли з імпортом): повертаються в наступний експорт.
    var windowsLines: [String] {
        // ключ, який macOS уже підтримує, інакше потрапив би в експорт двічі й старе значення перемогло б
        get { (defaults.stringArray(forKey: Self.windowsLinesKey) ?? []).filter { !Self.adopted.contains(String($0.prefix { $0 != "=" })) } }
        set { if newValue.isEmpty { defaults.removeObject(forKey: Self.windowsLinesKey) } else { defaults.set(newValue, forKey: Self.windowsLinesKey) } }
    }

    /// Усі ключі, які змінює імпорт, — для журналу відновлення.
    private static var importKeys: [String] { items.map(\.key) + toolKeyNames.map(\.1) + [excludedKey, appLanguagesKey, windowsLinesKey, StatusIcon.key, IndicatorMode.key] }
    private static let windowsLinesKey = "WindowsSettings"
    /// Точні записи зараз (чого немає, того й у знімку немає).
    func snapshot() -> [String: Any] { Dictionary(uniqueKeysWithValues: Self.importKeys.compactMap { k in defaults.object(forKey: k).map { (k, $0) } }) }
    func restore(_ s: [String: Any]) { for k in Self.importKeys { if let v = s[k] { defaults.set(v, forKey: k) } else { defaults.removeObject(forKey: k) } }; flush() }
    /// Передати записи системі до того, як прибирати журнал імпорту.
    func flush() { defaults.synchronize() }

    /// Прибрати всі записи (повернення до стандартних значень).
    func reset() { windowsLines = [];  for i in Self.items { defaults.removeObject(forKey: i.key) }; defaults.removeObject(forKey: Self.excludedKey); defaults.removeObject(forKey: Self.appLanguagesKey); defaults.removeObject(forKey: StatusIcon.key); defaults.removeObject(forKey: IndicatorMode.key); for (_, n) in Self.toolKeyNames { defaults.removeObject(forKey: n) } }
}
