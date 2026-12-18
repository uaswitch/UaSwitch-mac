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
    print("\(total - fail)/\(total) пройдено")
    return fail == 0
}
