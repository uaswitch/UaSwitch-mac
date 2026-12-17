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
    // 4. Раннє виправлення (порт ShouldSwitchEarly). Слово задано клавішами US: «cur» — як воно виглядає у поточній розкладці.
    /// Довжина префікса, на якій спрацює раннє виправлення (nil — не спрацює ніколи), як `early()` у src/model/early.py.
    func earlyHit(_ cur: String, curIsUa: Bool) -> Int? {
        let alt = layouts.convertText(cur)
        guard cur.count == alt.count else { return nil }
        let c = Array(cur), a = Array(alt)
        for n in 4...max(4, c.count) where n <= c.count {
            if detector.shouldSwitchEarly(String(c[0..<n]), String(a[0..<n]), curIsUa: curIsUa) { return n }
        }
        return nil
    }
    // Справжні спрацювання: UA, набране в EN, і навпаки; слово ловиться на 4-й літері, де це однозначно
    for (w, n) in [("ghbdsn", 4), ("cgfcb,j", 4), ("lj,ht", 4), ("vjkjlsq", 4)] {
        let h = earlyHit(w, curIsUa: false)
        check("early EN→UA \(w)", h != nil && h! <= n + 1, "позиція \(h.map(String.init) ?? "nil"), очікували ≤\(n + 1)")
    }
    for w in ["руддщ", "цщкдв"] { check("early UA→EN \(w)", earlyHit(w, curIsUa: true) != nil, "\(earlyHit(w, curIsUa: true).map(String.init) ?? "nil")") }
    check("early: префікс ghbd → прив", detector.shouldSwitchEarly("ghbd", layouts.convertText("ghbd"), curIsUa: false))
    check("early: 3 літери не чіпає (ghb)", !detector.shouldSwitchEarly("ghb", layouts.convertText("ghb"), curIsUa: false))
    // Цифра в префіксі блокує (цифра після 4-ї літери, як і в Windows, вже нічого не змінює)
    check("early: цифра в префіксі блокує", !detector.shouldSwitchEarly("gh2d", layouts.convertText("gh2d"), curIsUa: false))
    // Хибні спрацювання: правильні слова, назви, абревіатури, CamelCase, цифри — не спрацьовує на жодному префіксі
    let enNoFire = ["hello", "world", "stratoris", "uzhhorod", "antonov", "prepreg", "autoclave", "pfmea", "gqar", "iatf", "hexcel", "toray",
                    "solvay", "zakarpattia", "mukachevo", "kyivstar", "sharepoint", "onedrive", "confluence", "jira", "powerbi", "solidworks",
                    "catia", "teamcenter", "kanban", "kaizen", "gemba", "github", "iPhone", "GitHub", "PFMEA", "NCR", "abcd1234",
                    "Telegram", "claude", "swift", "xcode", "https", "localhost", "readme"]
    for w in enNoFire { check("early FP EN: \(w) не чіпає", earlyHit(w, curIsUa: false) == nil, "\(earlyHit(w, curIsUa: false).map(String.init) ?? "")") }
    let uaNoFire = ["препрег", "автоклав", "оснастка", "стратоліт", "склопластик", "вуглепластик", "ужгород", "антонов", "кондуктор", "стапель",
                    "лонжерон", "нервюра", "стрингер", "обшивка", "кесон", "закарпаття", "мукачево", "грунтовка", "шпаклівка", "ламінування",
                    "привіт", "дякую", "україна", "Україна", "ПРИВІТ", "ВсіМ", "слово2"]
    for w in uaNoFire {
        check("early FP UA: \(w) не чіпає", earlyHit(w, curIsUa: true) == nil, "\(earlyHit(w, curIsUa: true).map(String.init) ?? "")")
    }
    // Масові властивості: жодне слово зі словника не спрацьовує у своїй мові; більшість слів іншою мовою ловиться
    func sample(_ l: Detector.Lang, _ minLen: Int) -> [String] { l.rank.keys.filter { $0.count >= minLen && !$0.contains("'") && !$0.contains("-") }.sorted().enumerated().filter { $0.offset % 97 == 0 }.map { $0.element } }
    let ukS = sample(detector.ua, 4), enS = sample(detector.en, 4)
    let ukFP = ukS.filter { w in earlyHit(w, curIsUa: true) != nil }
    check("early: словникові UA-слова (UA-розкладка) не спрацьовують", ukFP.isEmpty, "\(ukFP.count)/\(ukS.count) \(ukFP.prefix(5))")
    let enFP = enS.filter { earlyHit($0, curIsUa: false) != nil }
    check("early: словникові EN-слова (EN-розкладка) не спрацьовують", enFP.isEmpty, "\(enFP.count)/\(enS.count) \(enFP.prefix(5))")
    // UA-слово, набране в EN: символи розкладки EN, що дають слово в UA (uaToEn)
    func asEn(_ w: String) -> String { String(w.map { layouts.uaToEn[$0] ?? $0 }) }
    let ukTP = ukS.filter { earlyHit(asEn($0), curIsUa: false) != nil }
    let ukRate = Double(ukTP.count) / Double(max(ukS.count, 1))
    check("early: UA-слова, набрані в EN, ловляться (поріг регресії ≥85%)", ukRate >= 0.85, String(format: "%.1f%% з %d", ukRate * 100, ukS.count))
    func asUa(_ w: String) -> String { String(w.map { layouts.enToUa[$0] ?? $0 }) }
    let enTP = enS.filter { earlyHit(asUa($0), curIsUa: true) != nil }
    let enRate = Double(enTP.count) / Double(max(enS.count, 1))
    check("early: EN-слова, набрані в UA, ловляться (поріг регресії ≥75%)", enRate >= 0.75, String(format: "%.1f%% з %d", enRate * 100, enS.count))
    // Після пробілу (шлях без раннього) лишився: ті самі слова
    check("після пробілу: ghbdsn досі виправляється", conv("ghbdsn", curIsUa: false))
    check("після пробілу: hello не чіпає", !conv("hello", curIsUa: false))
    print("\(total - fail)/\(total) пройдено")
    return fail == 0
}
