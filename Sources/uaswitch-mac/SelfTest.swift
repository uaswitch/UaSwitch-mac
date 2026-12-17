import Foundation

/// Перевірка без дозволів і без клавіатури: словники, детектор, таблиці розкладок.
func runSelfTest() -> Bool {
    guard loadModel() else { return false }
    var fail = 0, total = 0
    func check(_ name: String, _ ok: Bool, _ detail: String = "") { total += 1; if !ok { fail += 1 }; print("\(ok ? "OK  " : "FAIL") \(name) \(detail)") }

    // 1. Розкладки: таблиця ABC/US ↔ Ukrainian-PC зі системних даних
    let word = "ghbdsn"
    check("layouts: ghbdsn → привіт", layouts.convertText(word) == "привіт", layouts.convertText(word))
    check("layouts: руддщ → hello", layouts.convertText("руддщ") == "hello", layouts.convertText("руддщ"))
    check("layouts: Ghbdsn → Привіт", layouts.convertText("Ghbdsn") == "Привіт", layouts.convertText("Ghbdsn"))
    check("layouts: map size", layouts.enToUa.count > 50, "\(layouts.enToUa.count) пар")

    // 2. Детектор: (набрано, у розкладці UA?) → чи міняти
    func conv(_ typedLatin: String, curIsUa: Bool) -> Bool {
        let other = layouts.convertText(typedLatin)
        return detector.shouldConvert(typedLatin, other, curIsUa: curIsUa)
    }
    for (w, expect) in [("ghbdsn", true), ("lj,ht", true), ("cgfcb,j", true), ("hello", false), ("world", false), ("Telegram", false), ("PFMEA", false), ("file.txt", false), ("yt", true), ("ok", false), ("[jxe", true)] {
        check("EN→UA \(w)", conv(w, curIsUa: false) == expect, "очікували \(expect)")
    }
    for (w, expect) in [("руддщ", true), ("цщкдв", true), ("привіт", false), ("дякую", false), ("україна", false)] {
        let other = layouts.convertText(w)
        check("UA→EN \(w)", detector.shouldConvert(w, other, curIsUa: true) == expect, "очікували \(expect)")
    }
    // контекст речення
    let herb = layouts.convertText("herb")
    check("контекст: herb серед укр. слів → руки", detector.shouldConvert("herb", herb, curIsUa: false, ctxUa: 3, ctxEn: 0))
    check("контекст: herb серед англ. слів лишається", !detector.shouldConvert("herb", herb, curIsUa: false, ctxUa: 0, ctxEn: 3))

    // 3. Апостроф і ґ
    for (w, exp) in [("мясо", "м'ясо"), ("обєкт", "об'єкт"), ("компютер", "комп'ютер"), ("гудзик", "ґудзик"), ("агрус", "аґрус")] {
        let r = detector.fixSpelling(w, apo: "'", apostrophe: true, g: true)
        check("spelling \(w)", r == exp, "→ \(r ?? "nil")")
    }
    for w in ["бюро", "пюре", "буряк", "привіт", "Гордон"] {
        check("spelling не чіпає \(w)", detector.fixSpelling(w, apo: "'", apostrophe: true, g: true) == nil)
    }
    print("\(total - fail)/\(total) пройдено")
    return fail == 0
}
