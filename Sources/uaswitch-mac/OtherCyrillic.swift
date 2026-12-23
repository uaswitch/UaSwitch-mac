import Foundation

/// M6.4: рішення `TryOtherCyrillic` з Windows (`Converter.cs`) — чиста функція без клавіатури й розкладок.
/// `ru` — те, що на екрані (російська чи білоруська розкладка); `ua` і `en` — ті самі клавіші в українській та англійській.
/// Порядок перевірок і критерії ті самі, що в оригіналі; відповідність перевіряє `tools/othercyrillic-parity`.
enum OtherCyrillic {
    enum Target: Equatable { case ua, en }

    /// Літери, яких немає в українській абетці: ознака, що слово з російської розкладки може бути українським.
    private static let ruSignature: Set<Character> = ["ы", "э", "ъ", "ё"]

    static func decide(ru: String, ua: String, en: String, fixOther: Bool, fixUaInRu: Bool,
                       detector det: Detector, excepted: (String) -> Bool) -> Target? {
        guard fixOther || fixUaInRu, ru.utf16.count >= 3 else { return nil }
        // Евристика пароля тут безумовна, як у Windows (перемикач `SkipPasswords` на це правило не впливає).
        if excepted(ru) || Rules.looksLikeSecret(ru) { return nil }
        let ruCore = Rules.trimEnd(ru, Rules.trailingPunct), uaCore = Rules.trimEnd(ua, Rules.trailingPunct), enCore = Rules.trimEnd(en, Rules.trailingPunct)
        // Спершу українське: є ы/э/ъ/ё, слово не російське, а українське прочитання відоме.
        // Без російського списку «справжнє російське слово» не відрізнити — тоді це правило не діє.
        if fixUaInRu, det.hasRussianList, ruCore.lowercased().contains(where: { ruSignature.contains($0) }),
           !det.isRussianWord(ruCore), det.isKnownWord(uaCore, isUa: true) { return .ua }
        // Потім англійське: відоме слово, і пара «українське прочитання → англійське» проходить звичайну евристику.
        if fixOther, det.isKnownWord(enCore, isUa: false), det.shouldConvert(ua, en, curIsUa: true) { return .en }
        return nil
    }
}
