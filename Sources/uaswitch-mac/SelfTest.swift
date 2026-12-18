import Foundation
import CoreGraphics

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
    // 5. Коми (CommaRules.cs): приклади з коментарів Windows-коду
    func comma(_ recent: String, _ word: String) -> Int { Rules.commaWhere(recent.split(separator: " ").map(String.init), word) }
    check("кома: «знаю що» → перед «що»", comma("знаю", "що") == 0)
    check("кома: «прийшов бо» → перед «бо»", comma("прийшов", "бо") == 0)
    check("кома: «знаю де він» → перед «де»", comma("знаю де", "він") == 1)
    check("кома: «місто в якому» → перед «в»", comma("місто в", "якому") == 1)
    check("кома: «місто яке» → перед «яке»", comma("місто", "яке") == 0)
    check("кома: «такий як я» — без коми", comma("такий як", "я") == -1)
    check("кома: «тому що» — без коми", comma("тому", "що") == -1)
    check("кома: «так як» — без коми", comma("так", "як") == -1)
    check("кома: «для того щоб» — без коми", comma("для того", "щоб") == -1)
    check("кома: «будь який» — без коми", comma("будь", "який") == -1)
    check("кома: уже є кома — не додаємо", comma("знаю,", "що") == -1)
    check("кома: слово з цифрою перед — ні", comma("5", "що") == -1)
    check("кома: англійське слово перед — ні", comma("hello", "що") == -1)
    check("кома: англійське слово — ні", comma("знаю", "that") == -1)
    check("кома: початок без попереднього слова — ні", comma("", "що") == -1)
    check("кома: звичайне слово — ні", comma("знаю", "дім") == -1)
    check("кома: «в якому» без слова перед — ні", comma("в", "якому") == -1)
    // 6. Пробіл після розділового знака, файли й домени
    check("пробіл: «Привіт,як» ділиться", Rules.splitAtPunct("Привіт,як")?.punct == ",")
    check("пробіл: два знаки — ні", Rules.splitAtPunct("а,б,в") == nil)
    check("пробіл: знак у кінці — ні", Rules.splitAtPunct("привіт,") == nil)
    check("пробіл: цифра — ні", Rules.splitAtPunct("a1,b") == nil)
    check("пробіл: обидві частини у словнику UA", detector.isKnownWord("привіт", isUa: true) && detector.isKnownWord("як", isUa: true))
    check("пробіл: не слово зі словника", !detector.isKnownWord("ghbdsn", isUa: true))
    check("внутрішня пунктуація: «Привіт,як»", Rules.hasInnerPunct("Привіт,як"))
    check("внутрішня пунктуація: дефіс — ні", !Rules.hasInnerPunct("віт-вот"))
    check("файл/домен: file.txt, google.com, e.g", Rules.looksLikeFileOrDomain("file.txt") && Rules.looksLikeFileOrDomain("google.com") && Rules.looksLikeFileOrDomain("e.g"))
    check("файл/домен: слово з крапкою в кінці — ні", !Rules.looksLikeFileOrDomain("hello."))
    check("пароль: Qwe12rty, p@ss, a1b2", Rules.looksLikeSecret("Qwe12rty") && Rules.looksLikeSecret("p@ss") && Rules.looksLikeSecret("a1b2"))
    check("пароль: звичайне слово — ні", !Rules.looksLikeSecret("привіт") && !Rules.looksLikeSecret("hello,"))
    // 7. Регістр: пРИВІТ, ПРивіт
    check("Caps Lock: пРИВІТ, hELLO", Rules.isCapsPattern("пРИВІТ") && Rules.isCapsPattern("hELLO"))
    check("Caps Lock: Привіт, ПРИВІТ, привіт, п — ні", !Rules.isCapsPattern("Привіт") && !Rules.isCapsPattern("ПРИВІТ") && !Rules.isCapsPattern("привіт") && !Rules.isCapsPattern("п"))
    check("дві великі: ПРивіт, HEllo", Rules.isTwoCapsPattern("ПРивіт") && Rules.isTwoCapsPattern("HEllo"))
    check("дві великі: ПРИВІТ, Привіт, ПРи, PFMEA — ні", !Rules.isTwoCapsPattern("ПРИВІТ") && !Rules.isTwoCapsPattern("Привіт") && !Rules.isTwoCapsPattern("ПРи") && !Rules.isTwoCapsPattern("PFMEA"))
    // 8. Велика літера на початку речення
    func cap(_ recent: String, _ w: String) -> Bool { Rules.wantsSentenceCap(w, recent: recent.split(separator: " ").map(String.init)) }
    check("речення: після «справи.» — велика", cap("Як справи.", "добре"))
    check("речення: після «Так!» — велика", cap("Так!", "добре"))
    check("речення: після «чому?» — велика", cap("Чому?", "бо"))
    check("речення: після «(так.)» — велика", cap("(так.)", "добре"))
    check("речення: без попереднього слова — ні", !cap("", "добре"))
    check("речення: без крапки — ні", !cap("Як справи", "добре"))
    check("речення: «вул.» — скорочення, ні", !cap("Київ вул.", "шевченка"))
    check("речення: «грн.» — скорочення, ні", !cap("100 грн.", "добре") && !cap("це грн.", "добре"))
    check("речення: «тощо...» — три крапки, ні", !cap("тощо...", "добре") && !cap("тощо…", "добре"))
    check("речення: ініціали «т.д.», «5.» — ні", !cap("і т.д.", "добре") && !cap("це 5.", "добре"))
    check("речення: слово вже з великої — ні", !cap("Так.", "Добре"))
    check("речення: слово з цифрою чи знаком — ні", !cap("Так.", "a1") && !cap("Так.", "a@b"))
    check("речення: розділовий знак у кінці слова — так", cap("Так.", "добре,"))
    check("речення: англійською — так", cap("Hello.", "world"))
    // 9. Факти macOS про Shift і Caps Lock (за таблицями розкладок, без введення)
    if let ua = layouts.ua, let en = layouts.en {
        func ch(_ code: UInt16, _ sh: Bool, _ cp: Bool, _ l: Layouts.Source) -> String { layouts.char(key: code, shift: sh, caps: cp, in: l).map { String($0) } ?? "nil" }
        let g = [ch(5, false, false, ua), ch(5, true, false, ua), ch(5, false, true, ua), ch(5, true, true, ua)]
        check("macOS UA: клавіша g без/Shift/Caps/Shift+Caps", g == ["п", "П", "П", "П"], g.joined(separator: " "))
        let h = [ch(4, false, false, en), ch(4, true, false, en), ch(4, false, true, en), ch(4, true, true, en)]
        check("macOS EN: клавіша h без/Shift/Caps/Shift+Caps", h == ["h", "H", "H", "H"], h.joined(separator: " "))
    }
    // Дані e2e: «якщо» — це клавіші zroj (раніше помилково було zrof = «якща»)
    check("дані e2e: «якщо» = клавіші zroj", layouts.convertText("якщо") == "zroj", layouts.convertText("якщо"))
    check("дані e2e: zrof — не слово (якща)", layouts.convertText("zrof") == "якща" && !detector.isKnownWord("якща", isUa: true))
    check("ранній вибір: «zroj» → «якщо» на 4-й літері", detector.shouldSwitchEarly("zroj", layouts.convertText("zroj"), curIsUa: false))
    check("ранній вибір: «zrof» → «якща» не спрацьовує", !detector.shouldSwitchEarly("zrof", layouts.convertText("zrof"), curIsUa: false))
    // 10. Слова-винятки й примусовий переклад (Exceptions.cs, ForceList.cs) — у тимчасовій теці, не в справжніх списках
    let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("uaswitch-selftest-\(ProcessInfo.processInfo.processIdentifier)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: tmp) }
    let ex = WordList(dir: tmp, file: "exceptions.txt", header: WordList.exceptionsHeader)
    check("список: спершу порожній, файлу ще немає", ex.all.isEmpty && !FileManager.default.fileExists(atPath: ex.url.path))
    ex.add("Шт,"); ex.add("ghbd"); ex.add("ghbdtnxrf"); ex.add("ab")
    check("список: нормалізація (регістр, кінцева пунктуація)", ex.contains("шт") && ex.contains("ШТ.") && ex.contains("Шт,"))
    check("список: точний збіг, не префікс для коротких (<4)", ex.blocks("ab") && !ex.blocks("abc") && !ex.blocks("шта"))
    check("список: запис довжини 4+ блокує слова з цим початком", ex.blocks("ghbdsn") && ex.blocks("GHBD,") && !ex.blocks("ghb"))
    ex.add("qwertyui")
    check("список: «qwer» не заблоковано записом «qwertyui», а «qwertyuiop» — так", !ex.blocks("qwer") && ex.blocks("qwertyuiop"))
    check("список: повторне додавання не дублює", { let n = ex.all.count; ex.add("шт"); return ex.all.count == n }())
    let ex2 = WordList(dir: tmp, file: "exceptions.txt", header: WordList.exceptionsHeader)
    check("список зберігається між запусками", ex2.contains("шт") && ex2.blocks("ghbdsn") && ex2.all == ex.all, "\(ex2.all)")
    let fileText = (try? String(contentsOf: ex.url, encoding: .utf8)) ?? ""
    check("файл: заголовок-коментар і по слову в рядку", fileText.hasPrefix(WordList.exceptionsHeader + "\n") && fileText.split(separator: "\n").count == 6, fileText.replacingOccurrences(of: "\n", with: " | "))
    try? (fileText + "# коментар\n  \nпривіт,\n").write(to: ex.url, atomically: true, encoding: .utf8)
    check("ручна правка файлу підхоплюється; коментарі й порожні рядки ігноруються", ex.contains("привіт") && !ex.contains("# коментар") && !ex.contains("коментар"))
    ex.remove("Шт"); ex.setAll(["a1", "B2"])
    check("видалення й повна заміна списку", !ex.contains("шт") && ex.all == ["a1", "b2"])
    let fo = WordList(dir: tmp, file: "force.txt", header: WordList.forceHeader)
    fo.add("GTA"); fo.add("пеф")
    check("примусовий список окремий файл, без префіксів", fo.contains("gta") && fo.contains("ПЕФ,") && !fo.blocks("gtax") == true && !fo.contains("gtax"), "\(fo.all)")
    check("примусовий і винятки не змішуються", !ex.contains("gta") && FileManager.default.fileExists(atPath: fo.url.path))
    // TypedForced: «пеф» (кирилиця, не слово) → «gta»; правильне «gta» не стане «пеф»
    check("typedForced: пеф → gta", Rules.typedForced(cur: "пеф", alt: "gta", curIsUa: true, curListed: true, curKnownUa: false))
    check("typedForced: слово зі словника не примушуємо", !Rules.typedForced(cur: "привіт", alt: "ghbdsn", curIsUa: true, curListed: true, curKnownUa: true))
    check("typedForced: у EN-розкладці — ні", !Rules.typedForced(cur: "gta", alt: "пеф", curIsUa: false, curListed: true, curKnownUa: false))
    check("typedForced: переклад не латиниця — ні", !Rules.typedForced(cur: "пеф", alt: "пе1", curIsUa: true, curListed: true, curKnownUa: false))
    check("typedForced: не в списку — ні", !Rules.typedForced(cur: "пеф", alt: "gta", curIsUa: true, curListed: false, curKnownUa: false))
    check("дані e2e: «gta» у UA-розкладці = «пеф»", layouts.convertText("gta") == "пеф", layouts.convertText("gta"))
    // Прапорець «скасування додає виняток» за замовчуванням увімкнений, як UndoAddsException у Windows (tap не запускаємо, списки — у тимчасовій теці)
    let mon = Monitor(detector: detector, layouts: layouts, dataDir: tmp.appendingPathComponent("monitor", isDirectory: true))
    check("undoAddsException за замовчуванням увімкнений", mon.undoAddsException)
    check("respectManual за замовчуванням увімкнений (як RespectManual у Windows)", mon.respectManual)
    check("backspaceUndo за замовчуванням увімкнений (як BackspaceUndo у Windows)", mon.backspaceUndo)
    // 11. Автозаміна (AutoReplace.cs): формат файлу, пошук, регістр, пріоритети, змінні, значення за замовчуванням — у тимчасовій теці
    let ard = tmp.appendingPathComponent("autoreplace", isDirectory: true)
    let ar = AutoReplace(dir: ard)
    check("автозаміна: спершу порожньо, файлу немає", ar.count == 0 && !FileManager.default.fileExists(atPath: ar.url.path))
    ar.addDefaultsOnce()
    check("автозаміна: стандартні .дата → {дата}, .час → {час}", ar.all().map { "\($0.key)=\($0.text)" } == [".дата={дата}", ".час={час}"], "\(ar.all())")
    ar.setAll(ar.all().filter { $0.key != ".час" })
    ar.addDefaultsOnce()
    check("автозаміна: видалене стандартне не повертається", !ar.contains(".час") && ar.contains(".дата"))
    let ar2 = AutoReplace(dir: tmp.appendingPathComponent("autoreplace-user", isDirectory: true))
    ar2.setAll([(".ДАТА", "мій текст")]); ar2.addDefaultsOnce()
    check("автозаміна: стандартні не перезаписують власний запис, .час додається", ar2.tryMatch(".дата")?.repl == "мій текст" && ar2.contains(".час"), "\(ar2.all())")
    ar.setAll([("спс", "дякую"), ("  адр  ", "вул. Тестова, 1"), ("", "нічого"), ("порожньо", ""), ("тел", "+380 00 000 00 00"), ("шапка", "Добрий день,\r\nколего!\tТаб\\Кінець"), ("СПС", "інше")])
    check("автозаміна: порожні відкидаються, ключ обрізається, дубль (без регістру) міняє текст", ar.count == 4 && ar.tryMatch("спс")?.repl == "інше" && ar.contains("адр") && !ar.contains("порожньо"), "\(ar.all())")
    check("автозаміна: перше написання скорочення лишається", ar.all().contains { $0.key == "спс" } && !ar.all().contains { $0.key == "СПС" })
    check("автозаміна: CRLF у тексті → один \\n", ar.tryMatch("шапка")?.repl == "Добрий день,\nколего!\tТаб\\Кінець", "\(ar.tryMatch("шапка")?.repl ?? "nil")")
    let arText = (try? String(contentsOf: ar.url, encoding: .utf8)) ?? ""
    check("автозаміна: файл — заголовок і «скорочення<TAB>текст» з екрануванням", arText.hasPrefix(AutoReplace.header + "\n") && arText.contains("шапка\tДобрий день,\\nколего!\\tТаб\\\\Кінець\n") && !arText.contains("\r"), arText.replacingOccurrences(of: "\n", with: " ⏎ "))
    let ar3 = AutoReplace(dir: ard)
    check("автозаміна: список переживає перезапуск (туди й назад)", ar3.all().map { $0.key + "|" + $0.text } == ar.all().map { $0.key + "|" + $0.text })
    // Файл у форматі Windows: BOM, CRLF, коментар, рядок без табуляції, табуляція на початку
    let winFile = "\u{FEFF}# коментар\r\nбв\tбуду відсутній\r\nбезтабу\r\n\tпорожнє скорочення\r\n#х\tне запис\r\nпс\tз новим\\nрядком\r\n"
    let wd = tmp.appendingPathComponent("autoreplace-win", isDirectory: true)
    try? FileManager.default.createDirectory(at: wd, withIntermediateDirectories: true)
    try? winFile.write(to: wd.appendingPathComponent("autoreplace.txt"), atomically: true, encoding: .utf8)
    let arw = AutoReplace(dir: wd)
    check("автозаміна: файл Windows (BOM, CRLF, коментарі, \\n) читається", arw.all().map { $0.key } == ["бв", "пс"] && arw.tryMatch("пс")?.repl == "з новим\nрядком" && arw.tryMatch("бв")?.repl == "буду відсутній", "\(arw.all())")
    // Ручна правка файлу підхоплюється без перезапуску
    try? (arText + "нов\tдодано вручну\n").write(to: ar.url, atomically: true, encoding: .utf8)
    check("автозаміна: ручна правка файлу підхоплюється", ar.tryMatch("нов")?.repl == "додано вручну")
    ar.setAll(ar.all().filter { $0.key != "нов" })
    // TryMatch: регістр, розділові знаки в кінці
    check("автозаміна: без урахування регістру", ar.tryMatch("спс")?.repl == "інше" && ar.tryMatch("СПС")?.repl == "Інше" && ar.tryMatch("Спс")?.repl == "Інше")
    check("автозаміна: велика літера скорочення → велика літера тексту", ar.tryMatch("Адр")?.repl == "Вул. Тестова, 1" && ar.tryMatch("адр")?.repl == "вул. Тестова, 1")
    check("автозаміна: кінцеві знаки зберігаються (суфікс)", ar.tryMatch("спс,")?.suffix == "," && ar.tryMatch("спс?!")?.suffix == "?!" && ar.tryMatch("спс")?.suffix == "")
    check("автозаміна: не скорочення / лише знаки / знак усередині — не збігається", ar.tryMatch("спсс") == nil && ar.tryMatch(",") == nil && ar.tryMatch("") == nil && ar.tryMatch("с.пс") == nil && ar.tryMatch("спс)") == nil)
    check("автозаміна: Enter-подібний \\n у суфіксі не береться (лише .,!?;:)", ar.tryMatch("спс\n") == nil)
    check("автозаміна: IsPrefix без урахування регістру", ar.isPrefix("сп") && ar.isPrefix("СПС") && ar.isPrefix("а") && !ar.isPrefix("спсс") && !ar.isPrefix("ябл"))
    // Скорочення, набране в іншій розкладці (порядок TryAutoReplace)
    let sps = layouts.convertText("спс")
    check("автозаміна: «cgc» у EN = «спс» у UA → знайдено через іншу розкладку", sps == "cgc" && ar.resolve(typed: "cgc", alt: layouts.convertText("cgc"))?.repl == "інше")
    check("автозаміна: Cgc → велика літера", ar.resolve(typed: "Cgc", alt: layouts.convertText("Cgc"))?.repl == "Інше")
    check("автозаміна: набране як є сильніше за іншу розкладку", { let a = AutoReplace(dir: tmp.appendingPathComponent("ar-prio", isDirectory: true)); a.setAll([("cgc", "англ."), ("спс", "укр.")]); return a.resolve(typed: "cgc", alt: "спс")?.repl == "англ." }())
    check("автозаміна: інша розкладка із знаком у кінці не береться", ar.resolve(typed: "xx", alt: "спс,") == nil && ar.resolve(typed: "xx", alt: "спс.") == nil)
    let ar4 = AutoReplace(dir: tmp.appendingPathComponent("ar-dot", isDirectory: true)); ar4.addDefaultsOnce()
    let dotTyped = "." + String(layouts.convertText("дата").prefix(4)) // у EN-розкладці: «.lfnf»
    check("автозаміна: «.lfnf» (EN) → .дата → {дата}", ar4.resolve(typed: dotTyped, alt: layouts.convertText(dotTyped))?.repl == "{дата}", "typed=\(dotTyped) alt=\(layouts.convertText(dotTyped))")
    check("автозаміна: ранній вибір не втручається, поки набирається скорочення", ar.isTypingAbbreviation(cur: "спс", alt: "cgc") && ar4.isTypingAbbreviation(cur: ".lfn", alt: ".дат") && !ar.isTypingAbbreviation(cur: "ghbd", alt: "прив"))
    // Змінні: {дата}, {час}, {буфер} (і англійською); буфер читається лише за потреби
    var cal = DateComponents(); cal.year = 2026; cal.month = 3; cal.day = 7; cal.hour = 9; cal.minute = 5
    let when = Calendar.current.date(from: cal)!
    var clipReads = 0
    let exp = AutoReplace.expand("{дата} {date} {час} {time}", now: when, clipboard: { clipReads += 1; return "X" })
    check("автозаміна: {дата}/{час} у форматі Windows (дд.мм.рррр, гг:хх)", exp == "07.03.2026 07.03.2026 09:05 09:05" && clipReads == 0, exp)
    check("автозаміна: {буфер}/{clipboard}; вміст буфера не розкривається вдруге", AutoReplace.expand("[{буфер}|{clipboard}]", now: when, clipboard: { "a{дата}" }) == "[a{дата}|a{дата}]")
    check("автозаміна: порожній буфер → порожньо; текст без змінних не чіпається", AutoReplace.expand("a{буфер}b", clipboard: { nil }) == "ab" && AutoReplace.expand("просто текст") == "просто текст")
    check("автозаміна: EraseCount — перенесення рядка одне натискання, \\r не рахується", AutoReplace.eraseCount("ab") == 2 && AutoReplace.eraseCount("a\nb") == 3 && AutoReplace.eraseCount("a\r\nb") == 3 && AutoReplace.eraseCount("") == 0)
    check("автозаміна: escape/unescape — туди й назад", AutoReplace.unescape(AutoReplace.escape("a\\b\nc\td\\n")) == "a\\b\nc\td\\n" && AutoReplace.unescape("x\\") == "x\\" && AutoReplace.unescape("\\q") == "q")
    check("автозаміна: перемикач за замовчуванням увімкнений, стандартні скорочення додано (як у Windows)", mon.autoReplace && mon.replacements.contains(".дата") && mon.replacements.contains(".час"))
    // 12. Збереження налаштувань (Settings.cs → UserDefaults): окремий домен, справжні налаштування не чіпаємо
    let realBefore = SettingsStore.items.map { UserDefaults(suiteName: SettingsStore.suiteName)!.object(forKey: $0.key) as? Bool }
    let suite = "ua.uaswitch.mac.selftest-\(ProcessInfo.processInfo.processIdentifier)"
    let ud = UserDefaults(suiteName: suite)!
    ud.removePersistentDomain(forName: suite)
    defer { ud.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Preferences/\(suite).plist")) }
    func fresh() -> Monitor { Monitor(detector: detector, layouts: layouts, dataDir: tmp.appendingPathComponent("monitor-set", isDirectory: true)) }
    func flags(_ m: Monitor) -> [Bool] { SettingsStore.items.map { m[keyPath: $0.path] } }
    let store = SettingsStore(defaults: ud)
    let m0 = fresh()
    check("налаштування: стандартні значення Monitor збігаються зі стандартними в сховищі", SettingsStore.items.allSatisfy { m0[keyPath: $0.path] == ($0.inverted ? !$0.standard : $0.standard) })
    check("налаштування: у сховищі всі перемикачі меню з унікальними ключами", SettingsStore.items.count == 12 && Set(SettingsStore.items.map { $0.key }).count == 12)
    check("налаштування: без запису лишаються стандартні, нічого не застосовано", store.load(into: m0) == 0 && SettingsStore.items.allSatisfy { m0[keyPath: $0.path] == ($0.inverted ? !$0.standard : $0.standard) })
    check("налаштування: завантаження нічого не пише у сховище", SettingsStore.items.allSatisfy { ud.object(forKey: $0.key) == nil })
    // усе вимкнено (і пауза увімкнена) → «перезапуск» → відновлено
    for i in SettingsStore.items { m0[keyPath: i.path] = i.inverted ? true : false }
    store.save(from: m0)
    let m1 = fresh()
    check("налаштування: після перезапуску вимкнене лишається вимкненим (пауза — увімкненою)", store.load(into: m1) == 13 /* 12 перемикачів + список виключень */ && m1.paused && !m1.autoMode && !m1.earlySwitch && !m1.autoComma && !m1.spaceAfterPunct && !m1.fixCaps && !m1.fixTwoCaps && !m1.sentenceCaps && !m1.autoReplace && !m1.respectManual && !m1.backspaceUndo && !m1.undoAddsException)
    check("налаштування: «Enabled» у сховищі — протилежне до паузи (як у Windows)", ud.object(forKey: "Enabled") as? Bool == false && ud.object(forKey: "AutoMode") as? Bool == false)
    // один перемикач
    m1.autoReplace = true; store.save(from: m1)
    let m2 = fresh(); store.load(into: m2)
    check("налаштування: окремий перемикач відновлюється незалежно від інших", m2.autoReplace && !m2.autoComma && m2.paused)
    // увімкнення назад
    for i in SettingsStore.items { m2[keyPath: i.path] = i.inverted ? false : true }
    store.save(from: m2)
    let m3 = fresh(); store.load(into: m3)
    check("налаштування: повторне ввімкнення зберігається", flags(m3) == flags(fresh()) && !m3.paused)
    // частково відсутні: лише один запис, решта стандартні
    store.reset()
    check("налаштування: reset прибирає всі записи", SettingsStore.items.allSatisfy { ud.object(forKey: $0.key) == nil })
    ud.set(false, forKey: "AutoComma")
    let m4 = fresh()
    check("налаштування: відсутні записи → стандартні, наявний застосовано", store.load(into: m4) == 1 && !m4.autoComma && m4.autoMode && m4.autoReplace && !m4.paused)
    // пошкоджені: не булеві значення
    store.reset()
    ud.set("абракадабра", forKey: "AutoMode"); ud.set(42, forKey: "EarlySwitch"); ud.set([1, 2], forKey: "AutoComma")
    ud.set(["a": 1], forKey: "FixCaps"); ud.set(Data([0xFF, 0x00]), forKey: "SentenceCaps"); ud.set(3.5, forKey: "AutoReplace"); ud.set("", forKey: "Enabled")
    let m5 = fresh()
    check("налаштування: пошкоджені значення (текст, число, масив, словник, дані) → стандартні", store.load(into: m5) == 0 && flags(m5) == flags(fresh()))
    ud.set("FALSE", forKey: "AutoMode"); ud.set("true", forKey: "FixCaps"); ud.set(0, forKey: "FixTwoCaps")
    let m6 = fresh()
    check("налаштування: текст true/false приймається, число 0 — ні (не булеве)", store.load(into: m6) == 2 && !m6.autoMode && m6.fixCaps && m6.fixTwoCaps)
    ud.set(true, forKey: "НевідомийКлюч"); ud.set(false, forKey: "FixApostrophe")
    let m7 = fresh()
    check("налаштування: невідомі ключі (з Windows) ігноруються", store.load(into: m7) == 2 && flags(m7).count == 12)
    // ізоляція: справжній домен не змінено
    check("налаштування: тести не чіпали справжній домен", SettingsStore.items.map { UserDefaults(suiteName: SettingsStore.suiteName)!.object(forKey: $0.key) as? Bool } == realBefore)
    // 13. Відкладені дії afterQuiet: покоління стану, пауза, stop, перевищення очікування (без жодного вводу, без tap)
    do {
        func spin(_ t: Double) { let end = Date().addingTimeInterval(t); while Date() < end { RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.005)) } }
        func make(idle: @escaping () -> Double) -> Monitor { let m = fresh(); m.hidIdle = idle; return m }
        var fired = 0
        // а) тиша вже є → дія виконується
        let a = make { 1.0 }; a.afterQuiet(0.02) { fired += 1 }
        check("afterQuiet: підтвердження тиші — одразу не виконується", fired == 0)
        spin(0.05)
        check("afterQuiet: HID мовчить → дія виконується", fired == 1)
        // б) тиша настає за ~50 мс → дія виконується пізніше, не одразу
        fired = 0; let t0 = Date(); var idleSince = t0.addingTimeInterval(0.05)
        let b = make { max(0, Date().timeIntervalSince(idleSince) + 0.02) }
        idleSince = t0.addingTimeInterval(0.05)
        b.afterQuiet(0.02) { fired += 1 }
        check("afterQuiet: клавіатура ще не мовчить → одразу не виконується", fired == 0)
        spin(0.4)
        check("afterQuiet: після настання тиші дія виконується", fired == 1, "droppedQuiet=\(b.droppedQuiet)")
        // в) тиша не настає понад 0.3 с → дія скасована
        fired = 0; let c = make { 0.0 }
        c.afterQuiet(0.02) { fired += 1 }
        spin(0.5)
        check("afterQuiet: тиші немає понад 0.3 с → дію скасовано, не виконано", fired == 0 && c.droppedQuiet == 1)
        // г) reset до виконання
        fired = 0; let d = make { 0.0 }
        d.afterQuiet(0.02) { fired += 1 }; d.reset(); d.hidIdle = { 1.0 }
        spin(0.1)
        check("afterQuiet: reset скасовує відкладену дію", fired == 0)
        // д) stop
        fired = 0; let e = make { 0.0 }
        e.afterQuiet(0.02) { fired += 1 }; e.stop(); e.hidIdle = { 1.0 }
        spin(0.1)
        check("afterQuiet: stop скасовує відкладену дію", fired == 0)
        // е) пауза (навіть якщо її одразу зняли: покоління вже інше)
        fired = 0; let f = make { 0.0 }
        f.afterQuiet(0.02) { fired += 1 }; f.paused = true; f.paused = false; f.hidIdle = { 1.0 }
        spin(0.1)
        check("afterQuiet: пауза (навіть знята одразу) скасовує відкладену дію", fired == 0)
        // є) нова дія (нове слово) не страждає від скасування старої
        fired = 0; let g = make { 0.0 }
        g.afterQuiet(0.02) { fired += 100 }; g.reset(); g.hidIdle = { 1.0 }
        g.afterQuiet(0.02) { fired += 1 }
        spin(0.1)
        check("afterQuiet: стару дію скасовано, нову (нове покоління) виконано", fired == 1)
        // ж) на паузі нова дія не плануватиметься
        fired = 0; let h = make { 1.0 }; h.paused = true
        h.afterQuiet(0.02) { fired += 1 }; spin(0.05)
        check("afterQuiet: на паузі дія не виконується", fired == 0)
        // з) покоління змінюють reset/stop/пауза
        let k = fresh(); let g0 = k.generation
        k.reset(); let g1 = k.generation; k.paused = true; let g2 = k.generation; k.stop(); let g3 = k.generation
        check("afterQuiet: reset, пауза й stop збільшують покоління", g1 > g0 && g2 > g1 && g3 > g2)
    }
    // 13б. Підтвердження тиші через 2 мс: HID змінився між двома перевірками, або змінились пауза/покоління
    do {
        func spin(_ t: Double) { let end = Date().addingTimeInterval(t); while Date() < end { RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.005)) } }
        // HID: перша перевірка «тихо», друга (через 2 мс) — клавіша щойно натиснута → дію не виконуємо, чекаємо нової тиші
        var calls = 0, fired = 0
        let a = fresh(); a.hidIdle = { calls += 1; return calls == 1 ? 1.0 : (calls == 2 ? 0.0 : 1.0) }
        a.afterQuiet(0.02) { fired += 1 }
        spin(0.003 + 0.0)
        check("підтвердження: HID змінився між двома перевірками → дію не виконано", fired == 0 && calls >= 2)
        spin(0.2)
        check("підтвердження: після нової тиші дію виконано рівно раз", fired == 1)
        // HID стабільно тихий → рівно дві перевірки
        calls = 0; fired = 0
        let b = fresh(); b.hidIdle = { calls += 1; return 1.0 }
        b.afterQuiet(0.02) { fired += 1 }; spin(0.05)
        check("підтвердження: стабільна тиша → дві перевірки HID і одне виконання", calls == 2 && fired == 1, "calls=\(calls)")
        // пауза між перевірками
        fired = 0
        let c = fresh(); c.hidIdle = { 1.0 }
        c.afterQuiet(0.02) { fired += 1 }; c.paused = true; spin(0.05)
        check("підтвердження: пауза між перевірками → дію не виконано", fired == 0)
        // покоління (reset) між перевірками
        fired = 0
        let d = fresh(); d.hidIdle = { 1.0 }
        d.afterQuiet(0.02) { fired += 1 }; d.reset(); spin(0.05)
        check("підтвердження: reset між перевірками → дію не виконано", fired == 0)
        // HID змінюється при кожному підтвердженні → за 0.3 с скасовано
        fired = 0; var n = 0
        let e = fresh(); e.hidIdle = { n += 1; return n % 2 == 1 ? 1.0 : 0.0 }
        e.afterQuiet(0.02) { fired += 1 }; spin(0.5)
        check("підтвердження: HID постійно «мигає» → дію скасовано за ліміт, не виконано", fired == 0 && e.droppedQuiet == 1, "dropped=\(e.droppedQuiet)")
    }
    // 14. Регресія: пробіл → wordEnded → afterQuiet (негайне й відкладене виконання, захист поколінням). Без tap, без запису в систему
    if let en = layouts.en {
        func space() -> CGEvent { CGEvent(keyboardEventSource: nil, virtualKey: 49, keyDown: true)! }
        func spin(_ t: Double) { let end = Date().addingTimeInterval(t); while Date() < end { RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.005)) } }
        func make(_ idle: @escaping () -> Double) -> (Monitor, () -> [(Int, String)]) {
            let m = fresh(); m.autoReplace = true; m.hidIdle = idle
            m.replacements.setAll([(key: "btw", text: "by the way")])
            var got: [(Int, String)] = []
            m.dryRun = { got.append(($0, $1)) }
            return (m, { got })
        }
        let btw: [UInt16] = [11, 17, 13]
        for (name, idle) in [("HID мовчить 1 с", 1.0), ("HID мовчить рівно 20 мс", 0.020), ("HID мовчить 25 мс", 0.025)] {
            let (m, got) = make { idle }
            m.primeWord(codes: btw, layout: en)
            m.handle(.keyDown, space()); spin(0.05) // 2 мс підтвердження тиші
            check("регресія пробіл+автозаміна, негайно (\(name)): заміна виконана одразу", got().count == 1 && got()[0].0 == 4 && got()[0].1 == "by the way ")
        }
        // відкладене: спершу HID не мовчить, потім затихає
        var quiet = false
        let (m2, got2) = make { quiet ? 1.0 : 0.0 }
        m2.primeWord(codes: btw, layout: en)
        m2.handle(.keyDown, space())
        check("регресія: відкладене виконання — одразу нічого", got2().isEmpty)
        quiet = true; spin(0.1)
        check("регресія: відкладене виконання — заміна після тиші, з пробілом", got2().count == 1 && got2()[0].0 == 4 && got2()[0].1 == "by the way ")
        // захист поколінням залишається: нова клавіша до виконання скасовує
        quiet = false
        let (m3, got3) = make { quiet ? 1.0 : 0.0 }
        m3.primeWord(codes: btw, layout: en)
        m3.handle(.keyDown, space())
        m3.handle(.keyDown, CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: true)!) // нова літера до тиші
        quiet = true; spin(0.1)
        check("регресія: нова клавіша до виконання скасовує відкладену заміну (generation)", got3().isEmpty)
        // reset / пауза до виконання
        quiet = false
        let (m4, got4) = make { quiet ? 1.0 : 0.0 }
        m4.primeWord(codes: btw, layout: en); m4.handle(.keyDown, space()); m4.reset()
        let (m5, got5) = make { quiet ? 1.0 : 0.0 }
        m5.primeWord(codes: btw, layout: en); m5.handle(.keyDown, space()); m5.paused = true; m5.paused = false
        quiet = true; spin(0.1)
        check("регресія: reset і пауза до виконання скасовують відкладену заміну", got4().isEmpty && got5().isEmpty)
        // другий пробіл: слово вже не міняємо
        let (m6, got6) = make { 1.0 }
        m6.primeWord(codes: btw, layout: en)
        m6.handle(.keyDown, space()); spin(0.05); let after1 = got6().count; m6.handle(.keyDown, space())
        check("регресія: другий пробіл не повторює заміну", after1 == 1 && got6().count == 1)
        // вимкнена автозаміна не спрацьовує
        let (m7, got7) = make { 1.0 }
        m7.autoReplace = false; m7.autoMode = false
        m7.primeWord(codes: btw, layout: en); m7.handle(.keyDown, space())
        check("регресія: вимкнена автозаміна — без заміни", got7().isEmpty)
    }
    // 15. Програми-виключення (IsExcludedApp у Windows → bundle id): список, збереження, поведінка Monitor без жодного вводу
    do {
        func spin(_ t: Double) { let end = Date().addingTimeInterval(t); while Date() < end { RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.005)) } }
        // а) список: розбір, регістр, розділювачі, дублікати, стандартні значення
        let p1 = ExcludedApps.parse(" Com.Apple.Terminal ; org.x.A,,org.x.a , b.c ")
        check("виключення: розбір «,» і «;», обрізання пробілів, дублікати без урахування регістру", p1.list == ["Com.Apple.Terminal", "org.x.A", "b.c"], "\(p1.list)")
        check("виключення: порівняння без урахування регістру", p1.contains("com.apple.terminal") && p1.contains("ORG.X.A") && !p1.contains("org.x.b"))
        check("виключення: невідома програма (без bundle id) не виключена", !p1.contains(nil) && !p1.contains(""))
        check("виключення: порожній рядок — порожній список", ExcludedApps.parse("").list.isEmpty && ExcludedApps.parse(" , ; ").list.isEmpty)
        var p2 = ExcludedApps(); let n0 = p2.list.count
        p2.set("com.example.Some", excluded: true); p2.set("COM.EXAMPLE.SOME", excluded: true)
        check("виключення: додавання без дублікатів", p2.list.count == n0 + 1 && p2.contains("com.example.some"))
        p2.set("COM.example.some", excluded: false)
        check("виключення: прибирання без урахування регістру", p2.list.count == n0 && !p2.contains("com.example.some"))
        let std = ExcludedApps()
        check("виключення: стандартний список — термінали, менеджери паролів, віддалений стіл, VM; без дублікатів",
              ["com.apple.Terminal", "com.googlecode.iterm2", "org.keepassxc.keepassxc", "com.1password.1password", "com.bitwarden.desktop", "com.microsoft.rdc.macos", "com.parallels.desktop.console"].allSatisfy(std.contains)
              && std.list.count == Set(std.list.map { $0.lowercased() }).count && std.list.allSatisfy { !$0.contains(",") && !$0.contains(";") && !$0.contains(" ") })
        check("виключення: parse(joined) повертає той самий список", ExcludedApps.parse(std.joined) == std)

        // б) збереження в ізольованому домені
        let suite2 = "ua.uaswitch.mac.selftest-excl-\(ProcessInfo.processInfo.processIdentifier)"
        let ud2 = UserDefaults(suiteName: suite2)!; ud2.removePersistentDomain(forName: suite2)
        defer { ud2.removePersistentDomain(forName: suite2); try? FileManager.default.removeItem(atPath: NSHomeDirectory() + "/Library/Preferences/\(suite2).plist") }
        let st = SettingsStore(defaults: ud2)
        let mA = fresh()
        check("виключення: без запису — стандартний список, нічого не застосовано", st.load(into: mA) == 0 && mA.excluded == ExcludedApps())
        mA.excluded.set("com.example.Mine", excluded: true); mA.excluded.set("com.apple.Terminal", excluded: false)
        st.save(from: mA)
        let mB = fresh(); st.load(into: mB)
        check("виключення: збереження й відновлення після «перезапуску»", mB.excluded == mA.excluded && mB.excluded.contains("com.example.mine") && !mB.excluded.contains("com.apple.Terminal"))
        mA.excluded = ExcludedApps([]); st.save(from: mA)
        let mC = fresh(); st.load(into: mC)
        check("виключення: свідомо порожній список зберігається порожнім (не стандартним)", mC.excluded.list.isEmpty)
        for bad: Any in [42, 3.5, ["a": 1], Data([1, 2]), [1, 2], true] { ud2.set(bad, forKey: SettingsStore.excludedKey)
            let mD = fresh(); st.load(into: mD)
            if mD.excluded != ExcludedApps() { check("виключення: пошкоджений запис → стандартний список", false, "\(bad)") }
        }
        check("виключення: пошкоджені записи (число, словник, дані, масив чисел, булів) → стандартний список", true)
        ud2.set(["a.b.C", "d.e.f"], forKey: SettingsStore.excludedKey)
        let mE = fresh(); st.load(into: mE)
        check("виключення: масив рядків теж приймається", mE.excluded.list == ["a.b.C", "d.e.f"])
        st.reset()
        check("виключення: reset прибирає запис", ud2.object(forKey: SettingsStore.excludedKey) == nil)

        // в) поведінка Monitor (без tap, без вводу): dryRun фіксує, що було б надруковано
        if let en = layouts.en {
            func space() -> CGEvent { CGEvent(keyboardEventSource: nil, virtualKey: 49, keyDown: true)! }
            func shiftEv(_ down: Bool) -> CGEvent { let e = CGEvent(source: nil)!; e.type = .flagsChanged; e.flags = down ? .maskShift : []; return e }
            var front: String? = "com.example.allowed"
            func make(_ idle: @escaping () -> Double = { 1.0 }) -> (Monitor, () -> [(Int, String)]) {
                let m = fresh(); m.autoReplace = true; m.hidIdle = idle; m.frontBundleID = { front }
                m.excluded = ExcludedApps(["com.example.excluded"])
                m.replacements.setAll([(key: "btw", text: "by the way")])
                var got: [(Int, String)] = []
                m.dryRun = { got.append(($0, $1)) }
                return (m, { got })
            }
            let btw: [UInt16] = [11, 17, 13]
            // дозволена програма: працює як раніше
            front = "com.example.allowed"
            let (a, ga) = make(); a.primeWord(codes: btw, layout: en); a.handle(.keyDown, space()); spin(0.05)
            check("виключення: у дозволеній програмі автозамінa працює", ga().count == 1)
            // виключена: ні автозаміни, ні автовиправлення
            front = "com.example.excluded"
            let (b, gb) = make(); b.primeWord(codes: btw, layout: en); b.handle(.keyDown, space()); spin(0.05)
            check("виключення: у виключеній програмі автозаміна не спрацьовує", gb().isEmpty)
            let (b2, gb2) = make(); b2.replacements.setAll([]); b2.primeWord(codes: [5, 4, 11, 2, 1, 45], layout: en); b2.handle(.keyDown, space()); spin(0.05)
            check("виключення: у виключеній програмі автовиправлення розкладки не спрацьовує", gb2().isEmpty)
            check("виключення: слово у виключеній програмі скинуто, лічильник пропусків росте", b.stats.skippedExcluded >= 1)
            // регістр bundle id
            front = "COM.Example.EXCLUDED"
            let (b3, gb3) = make(); b3.primeWord(codes: btw, layout: en); b3.handle(.keyDown, space()); spin(0.05)
            check("виключення: bundle id порівнюється без урахування регістру", gb3().isEmpty)
            // програма без bundle id не виключена
            front = nil
            let (b4, gb4) = make(); b4.primeWord(codes: btw, layout: en); b4.handle(.keyDown, space()); spin(0.05)
            check("виключення: програма без bundle id не виключена", gb4().count == 1)
            // перехід дозволена → виключена до виконання відкладеної дії
            front = "com.example.allowed"; var quiet = false
            let (c, gc) = make { quiet ? 1.0 : 0.0 }
            c.primeWord(codes: btw, layout: en); c.handle(.keyDown, space()); spin(0.03)
            front = "com.example.excluded"; quiet = true; spin(0.1)
            check("виключення: перехід у виключену програму до виконання скасовує відкладену заміну", gc().isEmpty)
            // перехід назад: старе слово не повертається, нове працює
            front = "com.example.allowed"; c.frontAppChanged(); spin(0.05)
            check("виключення: після повернення в дозволену програму стара заміна не виконується", gc().isEmpty)
            c.primeWord(codes: btw, layout: en); c.handle(.keyDown, space()); spin(0.05)
            check("виключення: у дозволеній програмі нове слово знову замінюється", gc().count == 1)
            // зміна програми скидає слово (і без виключень)
            front = "com.example.allowed"; quiet = false
            let (d, gd) = make { quiet ? 1.0 : 0.0 }
            d.primeWord(codes: btw, layout: en); d.handle(.keyDown, space()); d.frontAppChanged(); quiet = true; spin(0.1)
            check("виключення: зміна активної програми скидає слово й відкладену дію", gd().isEmpty)
            // подвійний Shift (ручне виправлення)
            front = "com.example.excluded"
            let (e, ge) = make(); e.primeWord(codes: btw, layout: en)
            for d in [true, false, true, false] { e.handle(.flagsChanged, shiftEv(d)) }
            spin(0.05)
            check("виключення: подвійний Shift у виключеній програмі нічого не робить", ge().isEmpty)
            front = "com.example.allowed"
            let (f, gf) = make(); f.primeWord(codes: btw, layout: en)
            for d in [true, false, true, false] { f.handle(.flagsChanged, shiftEv(d)) }
            spin(0.05)
            check("виключення: подвійний Shift у дозволеній програмі виправляє слово", gf().count == 1)
            // manualConvert напряму
            front = "com.example.excluded"
            let (g, gg) = make(); g.primeWord(codes: btw, layout: en); g.manualConvert()
            check("виключення: ручне виправлення у виключеній програмі заблоковане", gg().isEmpty)
            // зміна списку на льоту: прибрали з виключень — працює
            front = "com.example.excluded"
            let (h, gh) = make(); h.excluded.set("com.example.excluded", excluded: false)
            h.primeWord(codes: btw, layout: en); h.handle(.keyDown, space()); spin(0.05)
            check("виключення: після видалення зі списку програма знову обробляється", gh().count == 1)
            // зміна програми під час очікування тиші не дає запису навіть на останній перевірці (canWrite)
            front = "com.example.allowed"
            let (k, gk) = make(); k.primeWord(codes: btw, layout: en); k.handle(.keyDown, space())
            front = "com.example.excluded"; spin(0.05)
            check("виключення: перехід між «пробіл» і підтвердженням тиші (2 мс) — запису немає", gk().isEmpty)
            front = nil
        }
    }
    print("\(total - fail)/\(total) пройдено")
    return fail == 0
}
