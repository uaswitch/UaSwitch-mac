import Foundation
import AppKit
import Carbon
import CoreGraphics

/// Перевірка без дозволів і без клавіатури: словники, детектор, таблиці розкладок.
func runSelfTest() -> Bool {
    guard loadModel() else { return false }
    Permission.delivery = { _ in true } // selftest нічого не надсилає в систему
    Permission.probe = { _ in true } // наявні перевірки не залежать від дозволів машини; відмови — у SelfTestPermissions.swift
    if let spec = ProcessInfo.processInfo.environment["UASWITCH_CRASH_IMPORT"] { crashImportChild(spec, detector: detector, layouts: layouts) }
    // дочірній процес перевірки замка: лише пробує його взяти
    if let path = ProcessInfo.processInfo.environment["UASWITCH_LOCK_PROBE"] {
        if case .busy = Startup.InstanceLock.acquire(URL(fileURLWithPath: path)) { exit(0) } else { exit(1) }
    }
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
    selfTestListStorage(tmp: tmp.appendingPathComponent("storage", isDirectory: true), check: check) // M7.5
    // 12. Збереження налаштувань (Settings.cs → UserDefaults): окремий домен, справжні налаштування не чіпаємо
    // у `.app` справжній домен — власний bundle ID: як і `SettingsStore`, читаємо його через `standard`, бо suite з такою назвою дає nil
    let realDomain = SettingsStore.suiteName == Bundle.main.bundleIdentifier ? UserDefaults.standard : UserDefaults(suiteName: SettingsStore.suiteName)!
    let realBefore = SettingsStore.items.map { realDomain.object(forKey: $0.key) as? Bool }
    let suite = TestDefaults.suite("selftest-\(ProcessInfo.processInfo.processIdentifier)")
    let ud = UserDefaults(suiteName: suite)!
    ud.removePersistentDomain(forName: suite)
    defer { TestDefaults.remove(suite) }
    // тестовий домен не повинен з'являтися в ~/Library/Preferences: інакше порожні файли накопичуються з кожним запуском
    ud.set(true, forKey: "probe"); ud.synchronize()
    let preferences = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Preferences/\((suite as NSString).lastPathComponent).plist")
    check("налаштування: тестовий домен лежить у тимчасовій теці, а не в Preferences", FileManager.default.fileExists(atPath: suite + ".plist") && !FileManager.default.fileExists(atPath: preferences.path), suite)
    TestDefaults.remove(suite)
    check("налаштування: прибирання не лишає файла тестового домену", !FileManager.default.fileExists(atPath: suite + ".plist") && ud.object(forKey: "probe") == nil)
    func fresh() -> Monitor { let m = Monitor(detector: detector, layouts: layouts, dataDir: tmp.appendingPathComponent("monitor-set", isDirectory: true)); m.hidKeyCount = { 0 }; return m }
    func flags(_ m: Monitor) -> [Bool] { SettingsStore.items.map { m[keyPath: $0.path] } }
    let store = SettingsStore(defaults: ud)
    let m0 = fresh()
    check("налаштування: стандартні значення Monitor збігаються зі стандартними в сховищі", SettingsStore.items.allSatisfy { m0[keyPath: $0.path] == ($0.inverted ? !$0.standard : $0.standard) })
    check("налаштування: у сховищі всі перемикачі меню з унікальними ключами", SettingsStore.items.count == 29 && Set(SettingsStore.items.map { $0.key }).count == 29)
    check("налаштування: без запису лишаються стандартні, нічого не застосовано", store.load(into: m0) == 0 && SettingsStore.items.allSatisfy { m0[keyPath: $0.path] == ($0.inverted ? !$0.standard : $0.standard) })
    check("налаштування: завантаження нічого не пише у сховище", SettingsStore.items.allSatisfy { ud.object(forKey: $0.key) == nil })
    // усе вимкнено (і пауза увімкнена) → «перезапуск» → відновлено
    for i in SettingsStore.items { m0[keyPath: i.path] = i.inverted ? true : false }
    store.save(from: m0)
    let m1 = fresh()
    check("налаштування: після перезапуску вимкнене лишається вимкненим (пауза — увімкненою)", store.load(into: m1) == 37 /* 29 перемикачів + список виключень + 4 літери гарячих клавіш + вигляд значка + режим мітки */ && m1.paused && !m1.autoMode && !m1.earlySwitch && !m1.autoComma && !m1.spaceAfterPunct && !m1.fixCaps && !m1.fixTwoCaps && !m1.sentenceCaps && !m1.autoReplace && !m1.respectManual && !m1.backspaceUndo && !m1.undoAddsException && !m1.hotkeyTranslit && !m1.hotkeyAmount && !m1.hotkeyCase && !m1.hotkeyConvert && !m1.doubleShift && !m1.doubleCtrl && !m1.fixOtherCyrillic && !m1.fixUaInRu && !m1.fixApostrophe && !m1.fixG && !m1.sound && !m1.flash && !m1.indicatorBig && !m1.indicatorHideFullScreen && !m1.checkUpdates)
    check("налаштування: «Enabled» у сховищі — протилежне до паузи (як у Windows)", ud.object(forKey: "Enabled") as? Bool == false && ud.object(forKey: "AutoMode") as? Bool == false)
    // один перемикач
    m1.autoReplace = true; store.save(from: m1)
    let m2 = fresh(); store.load(into: m2)
    check("налаштування: окремий перемикач відновлюється незалежно від інших", m2.autoReplace && !m2.autoComma && m2.paused)
    // увімкнення назад
    for i in SettingsStore.items { m2[keyPath: i.path] = i.inverted ? false : true }
    store.save(from: m2)
    let m3 = fresh(); store.load(into: m3)
    check("налаштування: повторне ввімкнення зберігається", flags(m3) == SettingsStore.items.map { !$0.inverted } && !m3.paused)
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
    ud.set(true, forKey: "НевідомийКлюч"); ud.set(false, forKey: "Theme")
    let m7 = fresh()
    check("налаштування: невідомі ключі (з Windows) ігноруються", store.load(into: m7) == 2 && flags(m7).count == 29)
    // M5.3: DoubleShift / DoubleCtrl (стандартно true, як у Windows) — збереження, відновлення, пошкоджені значення
    do {
        store.reset()
        let d0 = fresh()
        check("DoubleShift/DoubleCtrl: стандартно увімкнені (як у Windows)", d0.doubleShift && d0.doubleCtrl && SettingsStore.items.filter { $0.key.hasPrefix("Double") }.allSatisfy { $0.standard && !$0.inverted } && SettingsStore.items.filter { $0.key.hasPrefix("Double") }.count == 2)
        check("DoubleShift/DoubleCtrl: без запису нічого не застосовано", store.load(into: d0) == 0 && d0.doubleShift && d0.doubleCtrl)
        d0.doubleShift = false; store.save(from: d0)
        check("DoubleShift/DoubleCtrl: у сховищі під іменами Windows", ud.object(forKey: "DoubleShift") as? Bool == false && ud.object(forKey: "DoubleCtrl") as? Bool == true)
        let d1 = fresh()
        check("DoubleShift: вимкнений відновлюється, DoubleCtrl лишається ввімкненим", store.load(into: d1) >= 2 && !d1.doubleShift && d1.doubleCtrl)
        d1.doubleCtrl = false; d1.doubleShift = true; store.save(from: d1)
        let d2 = fresh(); store.load(into: d2)
        check("DoubleShift/DoubleCtrl: незалежне збереження кожного", d2.doubleShift && !d2.doubleCtrl)
        store.reset()
        ud.set("абракадабра", forKey: "DoubleShift"); ud.set(5, forKey: "DoubleCtrl")
        let d3 = fresh()
        check("DoubleShift/DoubleCtrl: пошкоджені значення → стандартні (увімкнено)", store.load(into: d3) == 0 && d3.doubleShift && d3.doubleCtrl)
        ud.set(["a": 1], forKey: "DoubleShift"); ud.set(Data([1, 2]), forKey: "DoubleCtrl")
        let d4 = fresh()
        check("DoubleShift/DoubleCtrl: словник і дані → стандартні", store.load(into: d4) == 0 && d4.doubleShift && d4.doubleCtrl)
        ud.set("false", forKey: "DoubleShift")
        let d5 = fresh()
        check("DoubleShift: текст «false» приймається", store.load(into: d5) == 1 && !d5.doubleShift && d5.doubleCtrl)
        store.reset()
        check("DoubleShift/DoubleCtrl: reset прибирає записи", ud.object(forKey: "DoubleShift") == nil && ud.object(forKey: "DoubleCtrl") == nil)
    }
    // ізоляція: справжній домен не змінено
    // M6.1: SkipPasswords — лише евристика «слово схоже на пароль»; справжні поля паролів блокуються завжди
    do {
        let suite61 = TestDefaults.suite("selftest.m61")
        let udp = UserDefaults(suiteName: suite61)!
        defer { TestDefaults.remove(suite61) }
        let sp = SettingsStore(defaults: udp)
        let p0 = fresh()
        check("SkipPasswords: стандартно увімкнено (як у Windows), ключ у сховищі", p0.skipPasswords && SettingsStore.items.contains { $0.key == "SkipPasswords" && $0.standard && !$0.inverted })
        check("SkipPasswords: евристика за замовчуванням діє на «Qwe12rty», «p@ss», «a1b2»", ["Qwe12rty", "p@ss", "a1b2"].allSatisfy { p0.looksSecret($0) } && !p0.looksSecret("привіт") && !p0.looksSecret("hello,"))
        p0.skipPasswords = false; sp.save(from: p0)
        check("SkipPasswords: вимкнене зберігається під ключем SkipPasswords", udp.object(forKey: "SkipPasswords") as? Bool == false)
        let p1 = fresh(); _ = sp.load(into: p1)
        check("SkipPasswords: вимкнене відновлюється після перезапуску, інше стандартне", !p1.skipPasswords && p1.autoMode && p1.autoComma)
        check("SkipPasswords: вимкнена евристика не вважає слово схожим на пароль", !p1.looksSecret("Qwe12rty") && !p1.looksSecret("p@ss") && !p1.looksSecret("a1b2"))
        p1.skipPasswords = true; sp.save(from: p1)
        let p2 = fresh(); _ = sp.load(into: p2)
        check("SkipPasswords: повторне вмикання зберігається", p2.skipPasswords && p2.looksSecret("Qwe12rty"))
        sp.reset()
        check("SkipPasswords: reset прибирає запис і повертає стандартне значення", udp.object(forKey: "SkipPasswords") == nil && { let r = fresh(); r.skipPasswords = false; _ = sp.load(into: r); return r.skipPasswords }())
        // Автоматичне й ручне виправлення, як у Windows: евристика лише в AutoCheckCore (wordEnded), не в ConvertSmart (manualConvert)
        if let en = layouts.en {
            func spin(_ t: Double) { settle(t) }
            func space() -> CGEvent { CGEvent(keyboardEventSource: nil, virtualKey: 49, keyDown: true)! }
            func make(_ skip: Bool) -> (Monitor, () -> [(Int, String)]) {
                let m = fresh(); m.skipPasswords = skip; m.hidIdle = { 1.0 }; m.frontBundleID = { "com.example.allowed" }
                var got: [(Int, String)] = []; m.dryRun = { got.append(($0, $1)) }
                return (m, { got })
            }
            let word: [UInt16] = [5, 4, 11, 2, 1, 45, 18] // «ghbdsn1» у US: літери з цифрою — схоже на пароль
            let (a, ga) = make(true); a.primeWord(codes: word, layout: en); a.handle(.keyDown, space()); spin(0.05)
            check("SkipPasswords: увімкнено — автоматика не чіпає слово з літер і цифри", ga().isEmpty)
            let (c, gc) = make(false); c.primeWord(codes: [5, 4, 11, 2, 1, 45], layout: en); c.handle(.keyDown, space()); spin(0.05)
            check("SkipPasswords: вимкнено — звичайне слово без цифр виправляється як і раніше (регресія)", gc().count == 1)
            let (d, gd) = make(true); d.primeWord(codes: [5, 4, 11, 2, 1, 45], layout: en); d.handle(.keyDown, space()); spin(0.05)
            check("SkipPasswords: увімкнено — звичайне слово виправляється (регресія)", gd().count == 1)
            _ = c
            // Реальний вплив перемикача в `wordEnded`: «ghbd__sn» схоже на пароль; його переклад є в списку примусового,
            // а евристика пароля стоїть перед цим списком
            if let cs = Layouts.charKeys.first(where: { layouts.char(key: $0, shift: true, caps: false, in: en) == "_" }) {
                func typed(_ skip: Bool) -> [(Int, String)] {
                    let (m, got) = make(skip)
                    for (code, shift) in [(5, false), (4, false), (11, false), (2, false), (Int(cs), true), (Int(cs), true), (1, false), (45, false), (49, false)] {
                        let ev = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(code), keyDown: true)!; ev.flags = shift ? .maskShift : []
                        m.currentSource = { en }; m.selectSource = { _ in }; m.earlySwitch = false; m.force.setAll(["прив__іт"])
                        m.handle(.keyDown, ev)
                    }
                    spin(0.05); m.force.setAll([]); return got()
                }
                let on = typed(true), off = typed(false)
                check("SkipPasswords: увімкнено — wordEnded не чіпає «ghbd__sn»", on.isEmpty, "\(on)")
                check("SkipPasswords: вимкнено — wordEnded виправляє «ghbd__sn»", off.count == 1 && off[0].1 == "прив__іт ", "\(off)")
            } else { check("SkipPasswords: клавіша «_» є в US", false) }
            // ручне виправлення (подвійний Shift → manualConvert) від перемикача не залежить
            let (e, ge) = make(true); e.primeWord(codes: word, layout: en); e.manualConvert()
            let (f, gf) = make(false); f.primeWord(codes: word, layout: en); f.manualConvert()
            check("SkipPasswords: ручне виправлення однакове при вимкненому й увімкненому (як ConvertSmart у Windows)", ge().count == 1 && gf().count == 1 && ge()[0] == gf()[0])
        }
    }
    // M6.2: PauseInGames — автопауза у повноекранних програмах
    do {
        let suite = TestDefaults.suite("selftest.m62")
        let udg = UserDefaults(suiteName: suite)!; udg.removePersistentDomain(forName: suite)
        let sg = SettingsStore(defaults: udg)
        let g0 = fresh()
        check("PauseInGames: стандартно увімкнено (як у Windows), ключ у сховищі", g0.pauseInGames && !g0.gameActive && !g0.autoPaused && SettingsStore.items.contains { $0.key == "PauseInGames" && $0.standard && !$0.inverted })
        g0.pauseInGames = false; sg.save(from: g0)
        let g1 = fresh(); _ = sg.load(into: g1)
        check("PauseInGames: вимкнене зберігається й відновлюється, інше стандартне", udg.object(forKey: "PauseInGames") as? Bool == false && !g1.pauseInGames && g1.autoMode)
        sg.reset(); let g2 = fresh(); g2.pauseInGames = false; _ = sg.load(into: g2)
        check("PauseInGames: reset прибирає запис і повертає стандартне значення", udg.object(forKey: "PauseInGames") == nil && g2.pauseInGames)
        TestDefaults.remove(suite)
        // Чиста логіка визначення (без системи): кілька моніторів, розгорнуті вікна, шар, прозорість, чужий pid
        let d1 = CGRect(x: 0, y: 0, width: 1440, height: 900), d2 = CGRect(x: 1440, y: 0, width: 1920, height: 1080)
        func win(_ pid: pid_t, _ r: CGRect, layer: Int = 0, alpha: Double = 1) -> WindowInfo { WindowInfo(pid: pid, layer: layer, alpha: alpha, bounds: r) }
        check("fullscreen: вікно на весь дисплей активної програми", FullScreen.isFullScreen(frontPID: 7, windows: [win(7, d1)], displays: [d1]))
        check("fullscreen: розгорнуте вікно (рядок меню й Dock лишаються) — ні", !FullScreen.isFullScreen(frontPID: 7, windows: [win(7, CGRect(x: 0, y: 25, width: 1440, height: 800))], displays: [d1]))
        check("fullscreen: звичайне вікно — ні", !FullScreen.isFullScreen(frontPID: 7, windows: [win(7, CGRect(x: 100, y: 100, width: 800, height: 600))], displays: [d1]))
        check("fullscreen: другий монітор — достатньо накрити один дисплей", FullScreen.isFullScreen(frontPID: 7, windows: [win(7, d2)], displays: [d1, d2]))
        check("fullscreen: вікно через обидва монітори накриває один із них", FullScreen.isFullScreen(frontPID: 7, windows: [win(7, d1.union(d2))], displays: [d1, d2]))
        check("fullscreen: допуск у кілька точок", FullScreen.isFullScreen(frontPID: 7, windows: [win(7, d1.insetBy(dx: -1, dy: -1)), ], displays: [d1]) && FullScreen.isFullScreen(frontPID: 7, windows: [win(7, CGRect(x: 1, y: 1, width: 1439, height: 899))], displays: [d1]))
        check("fullscreen: вікно іншої програми на весь екран, а активна — ні", !FullScreen.isFullScreen(frontPID: 7, windows: [win(9, d1), win(7, CGRect(x: 0, y: 0, width: 300, height: 300))], displays: [d1]))
        check("fullscreen: не шар 0 (меню, панелі) і прозоре вікно — ні", !FullScreen.isFullScreen(frontPID: 7, windows: [win(7, d1, layer: 25), win(7, d1, alpha: 0)], displays: [d1]))
        check("fullscreen: без дисплеїв чи вікон — ні", !FullScreen.isFullScreen(frontPID: 7, windows: [win(7, d1)], displays: []) && !FullScreen.isFullScreen(frontPID: 7, windows: [], displays: [d1]))
        // Гістерезис: активація на 4-му такті поспіль, коротке fullscreen не активує, відновлення одразу
        do {
            let g = FullScreenGate(); var probeNow = true, events: [Bool] = []
            g.probe = { probeNow }; g.onChange = { events.append($0) }
            g.tick(enabled: true); g.tick(enabled: true); g.tick(enabled: true)
            check("PauseInGames: після трьох перевірок пауза ще не активна", !g.active && events.isEmpty)
            g.tick(enabled: true)
            check("PauseInGames: на четвертій перевірці поспіль пауза активується", g.active && events == [true])
            g.tick(enabled: true); check("PauseInGames: далі без повторних подій", events == [true])
            probeNow = false; g.tick(enabled: true)
            check("PauseInGames: вихід з fullscreen відновлює роботу одразу", !g.active && events == [true, false])
            events = []; probeNow = true
            g.tick(enabled: true); g.tick(enabled: true); g.tick(enabled: true); probeNow = false; g.tick(enabled: true); probeNow = true; g.tick(enabled: true); g.tick(enabled: true); g.tick(enabled: true)
            check("PauseInGames: короткочасний fullscreen (3 такти) не активує, лічильник скидається", !g.active && events.isEmpty)
            g.tick(enabled: true); check("PauseInGames: після скидання потрібні знову чотири такти", g.active && events == [true])
            g.tick(enabled: false)
            check("PauseInGames: вимкнення під час паузи знімає її й більше не опитує", !g.active && events == [true, false] && { var asked = false; g.probe = { asked = true; return true }; g.tick(enabled: false); return !asked }())
        }
        // Інтеграція з Monitor: автоматика мовчить під час паузи, відкладене не виконується після відновлення
        if let en = layouts.en {
            func spin(_ t: Double) { settle(t) }
            func space() -> CGEvent { CGEvent(keyboardEventSource: nil, virtualKey: 49, keyDown: true)! }
            let word: [UInt16] = [5, 4, 11, 2, 1, 45] // «ghbdsn» → «привіт»
            var front: String? = "com.example.allowed"
            func make() -> (Monitor, () -> [(Int, String)]) {
                let m = fresh(); m.hidIdle = { 1.0 }; m.frontBundleID = { front }; m.excluded = ExcludedApps(["com.example.excluded"])
                var got: [(Int, String)] = []; m.dryRun = { got.append(($0, $1)) }
                return (m, { got })
            }
            let (a, ga) = make(); a.primeWord(codes: word, layout: en); a.handle(.keyDown, space()); spin(0.05)
            check("PauseInGames: без fullscreen слово виправляється (регресія)", ga().count == 1)
            let (b, gb) = make(); b.setGameActive(true); b.primeWord(codes: word, layout: en); b.handle(.keyDown, space()); spin(0.05)
            check("PauseInGames: під час автопаузи виправлення немає", gb().isEmpty && b.autoPaused && b.isExcludedNow())
            let (c, gc) = make(); c.primeWord(codes: word, layout: en); c.handle(.keyDown, space()); c.setGameActive(true); spin(0.05)
            check("PauseInGames: відкладена дія скасована входом у fullscreen", gc().isEmpty)
            c.setGameActive(false); spin(0.05)
            check("PauseInGames: після відновлення старий текст не виправляється", gc().isEmpty)
            c.primeWord(codes: word, layout: en); c.handle(.keyDown, space()); spin(0.05)
            check("PauseInGames: після відновлення нові слова знову виправляються", gc().count == 1)
            let (d, gd) = make(); d.pauseInGames = false; d.setGameActive(true); d.primeWord(codes: word, layout: en); d.handle(.keyDown, space()); spin(0.05)
            check("PauseInGames: вимкнено — fullscreen нічого не блокує", !d.autoPaused && gd().count == 1)
            // незалежність від ручної паузи
            let (e, ge) = make(); e.paused = true; e.setGameActive(true); e.setGameActive(false)
            check("PauseInGames: вихід із fullscreen не скасовує ручну паузу", e.paused && !e.autoPaused)
            e.primeWord(codes: word, layout: en); e.handle(.keyDown, space()); spin(0.05)
            check("PauseInGames: ручна пауза після виходу з fullscreen і далі блокує", ge().isEmpty)
            let (f, gf) = make(); f.setGameActive(true); f.paused = true; f.paused = false
            f.primeWord(codes: word, layout: en); f.handle(.keyDown, space()); spin(0.05)
            check("PauseInGames: зняття ручної паузи не скасовує автопаузу", f.autoPaused && gf().isEmpty)
            // ExcludedApps: поводяться незалежно й разом
            front = "com.example.excluded"
            let (h, gh) = make(); h.primeWord(codes: word, layout: en); h.handle(.keyDown, space()); spin(0.05)
            h.setGameActive(true); h.setGameActive(false)
            check("PauseInGames: виключена програма лишається виключеною до, під час і після fullscreen", gh().isEmpty && h.isExcludedNow() && h.isExcludedAppNow())
            front = "com.example.allowed"
            check("PauseInGames: автопауза не робить звичайну програму «виключеною» в меню", { h.setGameActive(true); return h.isExcludedNow() && !h.isExcludedAppNow() }())
        }
    }
    // M6.3: AppLanguages — мова для програм (bundle id); у тестах справжня розкладка машини не змінюється
    do {
        let suite = TestDefaults.suite("selftest.m63")
        let uda = UserDefaults(suiteName: suite)!; uda.removePersistentDomain(forName: suite)
        let sa = SettingsStore(defaults: uda)
        let a0 = fresh()
        check("AppLanguages: стандартно порожньо (усюди «Автоматично»), нічого не запам'ятовується само", a0.appLanguages.isEmpty && a0.appLanguages.mode(for: "com.apple.TextEdit") == nil && a0.appLanguages.mode(for: nil) == nil)
        var al = AppLanguages()
        al.set("com.apple.TextEdit", .ua); al.set("com.example.Chat", .en)
        check("AppLanguages: вибір UA, EN; регістр bundle id не важливий; програми незалежні", al.mode(for: "com.apple.textedit") == .ua && al.mode(for: "COM.EXAMPLE.CHAT") == .en && al.mode(for: "com.other.app") == nil && al.count == 2)
        al.set("com.apple.TextEdit", .en)
        check("AppLanguages: зміна режиму однієї програми не чіпає іншу", al.mode(for: "com.apple.TextEdit") == .en && al.mode(for: "com.example.Chat") == .en)
        al.set("com.apple.TextEdit", nil)
        check("AppLanguages: «Автоматично» прибирає запис, інші лишаються", al.mode(for: "com.apple.TextEdit") == nil && al.mode(for: "com.example.Chat") == .en && al.count == 1)
        check("AppLanguages: розбір рядка (; і ,, регістр коду, сміття пропускається)", { let p = AppLanguages.parse(" a.b = ua ; c.d=EN, bad, =UA, e.f=XX ,"); return p.count == 2 && p.mode(for: "a.b") == .ua && p.mode(for: "c.d") == .en }())
        check("AppLanguages: рядок для збереження стабільний і відновлюється", AppLanguages.parse(al.joined) == al && AppLanguages.parse("b.b=EN;a.a=UA").joined == "a.a=UA;b.b=EN")
        a0.appLanguages = AppLanguages([("com.apple.TextEdit", .ua), ("com.example.Chat", .en)]); sa.save(from: a0)
        check("AppLanguages: збережено під ключем AppLanguages", uda.string(forKey: "AppLanguages") == "com.apple.TextEdit=UA;com.example.Chat=EN")
        let a1 = fresh(); _ = sa.load(into: a1)
        check("AppLanguages: відновлюється після перезапуску", a1.appLanguages == a0.appLanguages && a1.appLanguages.mode(for: "com.example.Chat") == .en)
        uda.set(42, forKey: "AppLanguages"); let a2 = fresh(); _ = sa.load(into: a2)
        check("AppLanguages: пошкоджений запис (число) → порожньо", a2.appLanguages.isEmpty)
        uda.set(["x.y": "ua", "z.z": "??"], forKey: "AppLanguages"); let a3 = fresh(); _ = sa.load(into: a3)
        check("AppLanguages: словник приймається, некоректні коди пропускаються", a3.appLanguages.count == 1 && a3.appLanguages.mode(for: "x.y") == .ua)
        sa.reset(); let a4 = fresh(); a4.appLanguages = a0.appLanguages; _ = sa.load(into: a4)
        check("AppLanguages: reset прибирає запис, далі порожньо", uda.object(forKey: "AppLanguages") == nil && a4.appLanguages.isEmpty)
        TestDefaults.remove(suite)
        if layouts.ready, let uaL = layouts.ua, let enL = layouts.en {
            func spin(_ t: Double) { settle(t) }
            let realBefore = layouts.current()?.id
            var front: String? = "com.example.ua", cur: String? = enL.id, secure = false, calls: [Bool] = []
            func make() -> Monitor {
                let m = fresh(); m.hidIdle = { 1.0 }; m.frontBundleID = { front }; m.currentLayoutID = { cur }; m.secureNow = { secure }
                m.appLangSwitch = { calls.append($0); return true }
                m.excluded = ExcludedApps(["com.example.excluded"])
                m.appLanguages = AppLanguages([("com.example.ua", .ua), ("com.example.en", .en), ("com.example.excluded", .ua)])
                calls = []; return m
            }
            var m = make()
            check("AppLanguages: UA-програма, зараз EN → перемикаємо на UA", m.applyAppLanguage(expecting: "com.example.ua") && calls == [true])
            m = make(); front = "com.example.en"; cur = uaL.id
            check("AppLanguages: EN-програма, зараз UA → перемикаємо на EN", m.applyAppLanguage(expecting: "com.example.en") && calls == [false])
            m = make(); front = "com.example.en"; cur = enL.id
            check("AppLanguages: розкладка вже правильна → не перемикаємо повторно", !m.applyAppLanguage(expecting: "com.example.en") && calls.isEmpty)
            m = make(); front = "com.example.auto"; cur = enL.id
            check("AppLanguages: програма без запису («Автоматично») → розкладку не чіпаємо", !m.applyAppLanguage(expecting: "com.example.auto") && calls.isEmpty)
            m = make(); front = "com.example.other"; cur = enL.id
            check("AppLanguages: активна вже інша програма → не перемикаємо", !m.applyAppLanguage(expecting: "com.example.ua") && calls.isEmpty)
            front = "com.example.ua"; cur = enL.id
            m = make(); m.paused = true
            check("AppLanguages: ручна пауза → не застосовується", !m.applyAppLanguage(expecting: "com.example.ua") && calls.isEmpty)
            m = make(); m.setGameActive(true)
            check("AppLanguages: автопауза (fullscreen) → не застосовується", !m.applyAppLanguage(expecting: "com.example.ua") && calls.isEmpty)
            m = make(); m.setGameActive(true); m.pauseInGames = false
            check("AppLanguages: PauseInGames вимкнено — fullscreen не блокує", m.applyAppLanguage(expecting: "com.example.ua") && calls == [true])
            front = "com.example.excluded"; m = make()
            check("AppLanguages: програма-виняток → не застосовується", !m.applyAppLanguage(expecting: "com.example.excluded") && calls.isEmpty)
            front = "com.example.ua"; m = make(); secure = true
            check("AppLanguages: захищене поле / Secure Input → не застосовується", !m.applyAppLanguage(expecting: "com.example.ua") && calls.isEmpty)
            secure = false
            // зміна активної програми: планування через наявний afterQuiet
            front = "com.example.ua"; cur = enL.id; m = make(); m.appActivated(bundleID: "com.example.ua"); spin(0.15)
            check("AppLanguages: активація програми з мовою → одне перемикання", calls == [true])
            spin(0.1); check("AppLanguages: постійно не перемикаємо (без нової активації нічого не відбувається)", calls == [true])
            cur = uaL.id; calls = []; spin(0.1)
            check("AppLanguages: людина може змінити розкладку вручну — UaSwitch не повертає її", calls.isEmpty)
            front = "com.example.auto"; cur = enL.id; m = make(); m.appActivated(bundleID: "com.example.auto"); spin(0.15)
            check("AppLanguages: активація програми без запису → нічого", calls.isEmpty)
            front = "com.example.ua"; m = make(); m.appActivated(bundleID: "com.example.ua"); front = "com.example.en"; spin(0.15)
            check("AppLanguages: програму змінили до виконання → відкладене перемикання не виконано", calls.isEmpty)
            front = "com.example.ua"; m = make(); m.appActivated(bundleID: "com.example.ua"); m.reset(); spin(0.15)
            check("AppLanguages: скидання стану (клавіша/клік) до виконання → відкладене скасовано", calls.isEmpty)
            front = "com.example.ua"; m = make(); m.appActivated(bundleID: "com.example.ua"); m.paused = true; spin(0.15)
            check("AppLanguages: пауза до виконання → відкладене скасовано", calls.isEmpty)
            front = "com.example.ua"; m = make(); m.appActivated(bundleID: "com.example.ua"); m.setGameActive(true); spin(0.15)
            check("AppLanguages: автопауза до виконання → відкладене скасовано", calls.isEmpty)
            front = "com.example.ua"; m = make(); m.appLanguages = AppLanguages(); m.appActivated(bundleID: "com.example.ua"); spin(0.15)
            check("AppLanguages: порожній список → нічого (регресія попередньої поведінки)", calls.isEmpty)
            // M6.5: мова програми чекає на вердикт fullscreen саме для неї (гонка з PauseInGames)
            var full = false
            func watched(_ id: String = "com.example.ua") -> Monitor {
                front = id; cur = enL.id; full = false
                let m = make(); m.fullScreenWatching = true; m.fullScreenGate.probe = { full }; return m
            }
            func ticks(_ m: Monitor, _ n: Int) { for _ in 0..<n { m.fullScreenTick() }; spin(0.08) }
            func press(_ m: Monitor) { let ev = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: true)!; ev.flags = []; m.handle(.keyDown, ev) }
            m = watched(); m.appActivated(bundleID: "com.example.ua"); spin(0.1)
            check("M6.5: до першого пробника мову не застосовано", calls.isEmpty)
            ticks(m, 1); check("M6.5: звичайне вікно — перемикання після першого негативного пробника", calls == [true])
            ticks(m, 8); check("M6.5: і лише один раз", calls == [true])
            // вхід у fullscreen
            m = watched(); full = true; m.appActivated(bundleID: "com.example.ua"); ticks(m, 1)
            check("M6.5: вхід: позитивний пробник — чекаємо", calls.isEmpty && !m.autoPaused)
            ticks(m, 7); check("M6.5: вхід: активація fullscreen-програми — мову не застосовано", calls.isEmpty && m.autoPaused)
            full = false; ticks(m, 4)
            check("M6.5: вхід: вихід із fullscreen без нової активації мову не вмикає", calls.isEmpty && !m.autoPaused)
            // вихід із fullscreen
            m = watched("com.example.auto"); full = true; ticks(m, 4)
            check("M6.5: вихід: передумова — автопауза активна", m.autoPaused)
            front = "com.example.ua"; full = false; m.appActivated(bundleID: "com.example.ua"); spin(0.1)
            check("M6.5: вихід: застарілий стан гейта не губить мову", calls.isEmpty && m.autoPaused)
            ticks(m, 1); check("M6.5: вихід: перший пробник знімає автопаузу й застосовує мову", !m.autoPaused && calls == [true])
            m = watched(); full = true; m.appActivated(bundleID: "com.example.ua"); ticks(m, 2); full = false; ticks(m, 1)
            check("M6.5: короткий fullscreen (2 такти) не активує паузу, мова — після негативного пробника", calls == [true] && !m.autoPaused)
            m = watched(); m.appActivated(bundleID: "com.example.ua"); press(m); ticks(m, 2)
            check("M6.5: набір до першого пробника скасовує перемикання", calls.isEmpty)
            m = watched(); m.appActivated(bundleID: "com.example.ua"); m.fullScreenTick(); press(m); spin(0.08)
            check("M6.5: набір після пробника, до виконання, скасовує перемикання", calls.isEmpty)
            m = watched(); m.appActivated(bundleID: "com.example.ua")
            m.handle(.leftMouseDown, CGEvent(mouseEventSource: nil, mouseType: .leftMouseDown, mouseCursorPosition: .zero, mouseButton: .left)!); ticks(m, 1)
            check("M6.5: клік до пробника не скасовує", calls == [true])
            m = watched(); m.appActivated(bundleID: "com.example.ua"); front = "com.example.auto"; ticks(m, 2); front = "com.example.ua"; ticks(m, 2)
            check("M6.5: фокус змінився до пробника — не перемикаємо", calls.isEmpty)
            m = watched(); m.appActivated(bundleID: "com.example.ua"); m.fullScreenTick(); front = "com.example.auto"; spin(0.08)
            check("M6.5: фокус змінився після пробника, до виконання — не перемикаємо", calls.isEmpty)
            m = watched(); full = true; m.appActivated(bundleID: "com.example.ua"); ticks(m, 1); cur = "інша.розкладка"; full = false; ticks(m, 2)
            check("M6.5: людина змінила розкладку, поки чекали на негативний пробник — не перемикаємо", calls.isEmpty)
            m = watched(); m.appActivated(bundleID: "com.example.ua"); front = "com.example.auto"; m.appActivated(bundleID: "com.example.auto"); front = "com.example.ua"; ticks(m, 2)
            check("M6.5: нова активація скасовує попереднє очікування", calls.isEmpty)
            m = watched(); m.appActivated(bundleID: "com.example.ua"); m.paused = true; ticks(m, 1); m.paused = false; ticks(m, 2)
            check("M6.5: ручна пауза під час очікування скасовує", calls.isEmpty)
            m = watched(); m.pauseInGames = false; full = true; m.appActivated(bundleID: "com.example.ua"); spin(0.15)
            check("M6.5: PauseInGames вимкнено — без очікування тактів", calls == [true])
            check("AppLanguages: справжню розкладку машини не змінено", layouts.current()?.id == realBefore)
        }
    }
    check("налаштування: тести не чіпали справжній домен", SettingsStore.items.map { realDomain.object(forKey: $0.key) as? Bool } == realBefore)
    // 13. Відкладені дії afterQuiet: покоління стану, пауза, stop, перевищення очікування (без жодного вводу, без tap)
    do {
        func spin(_ t: Double) { settle(t) }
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
        fired = 0; var polls = 0; let c = make { polls += 1; return 0.0 }
        c.afterQuiet(0.02) { fired += 1 }
        waitFor { c.droppedQuiet > 0 }; spin(0.1)
        // 13 затримок по 22 мс = 286 мс вміщаються в ліміт, чотирнадцята — ні
        check("afterQuiet: тиші немає понад 0.3 с → дію скасовано, не виконано", fired == 0 && c.droppedQuiet == 1 && polls == 14, "polls=\(polls)")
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
        func spin(_ t: Double) { settle(t) }
        // HID: перша перевірка «тихо», друга (через 2 мс) — клавіша щойно натиснута → дію не виконуємо, чекаємо нової тиші
        var calls = 0, fired = 0
        let a = fresh(); a.hidIdle = { calls += 1; return calls == 1 ? 1.0 : (calls == 2 ? 0.0 : 1.0) }
        a.afterQuiet(0.02) { fired += 1 }
        waitFor { calls >= 2 }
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
        e.afterQuiet(0.02) { fired += 1 }; waitFor { e.droppedQuiet > 0 }; spin(0.1)
        // пара «2 мс + 22 мс» = 24 мс: дванадцять пар і ще 2 мс = 290 мс, наступні 22 мс уже за лімітом
        check("підтвердження: HID постійно «мигає» → дію скасовано за ліміт, не виконано", fired == 0 && e.droppedQuiet == 1 && n == 26, "dropped=\(e.droppedQuiet) polls=\(n)")
    }
    // 13в. Нова клавіша між рішенням про тишу й записом (B v0.1.1): нічого не пишемо частково, розкладку не чіпаємо
    if let en = layouts.en, let ua = layouts.ua {
        func spin(_ t: Double) { settle(t) }
        /// `count` — системний лічильник натискань; `inCanWrite` і `afterDecision` — моменти, коли з'являється клавіша.
        final class Race { var count: UInt32 = 100; var inCanWrite = false; var afterDecision = false; var got: [(Int, String)] = []; var selected: [String] = [] }
        func make() -> (Monitor, Race) {
            let m = fresh(), r = Race()
            m.currentSource = { en }; m.selectSource = { r.selected.append($0.id) } // розкладка «не встигає» перемкнутись: далі літери запізнілі
            m.frontBundleID = { if r.inCanWrite { r.count += 1 }; return "ua.uaswitch.selftest" }
            m.hidIdle = { if r.afterDecision { r.count += 1 }; return 1.0 }
            m.hidKeyCount = { r.count }; m.dryRun = { r.got.append(($0, $1)) }
            return (m, r)
        }
        func key(_ m: Monitor, _ c: UInt16) { let e = CGEvent(keyboardEventSource: nil, virtualKey: c, keyDown: true)!; e.flags = []; m.handle(.keyDown, e) }
        func ghbd(_ m: Monitor) { for c: UInt16 in [5, 4, 11, 2] { key(m, c) } }
        check("гонка: Secure Input вимкнено (умова перевірок нижче)", waitFor { !IsSecureEventInputEnabled() })
        do { let (m, r) = make(); ghbd(m); spin(0.2)
            check("гонка: без нової клавіші раннє виправлення діє", r.got.count == 1 && r.got[0] == (4, "прив") && r.selected == [ua.id] && m.droppedKeys == 0, "\(r.got)") }
        for (name, set) in [("після рішення про тишу", { (r: Race, on: Bool) in r.afterDecision = on }), ("під час canWrite", { (r: Race, on: Bool) in r.inCanWrite = on })] {
            let (m, r) = make(); ghbd(m); set(r, true); spin(0.2)
            check("гонка, клавіша \(name): ні стирання, ні вставлення, ні перемикання", r.got.isEmpty && r.selected.isEmpty && m.droppedKeys == 1 && m.stats.auto == 0, "got=\(r.got) selected=\(r.selected.count) dropped=\(m.droppedKeys)")
            set(r, false); key(m, 1); spin(0.2)
            check("гонка, клавіша \(name): наступна клавіша дійшла → заміна всіх 5 літер", r.got.count == 1 && r.got[0] == (5, "приві") && r.selected == [ua.id] && m.droppedKeys == 1, "\(r.got)")
        }
        // власні події збільшують лічильник між операціями: кожна заміна читає його заново
        do { let (m, r) = make(); ghbd(m); spin(0.2); r.count += 7; key(m, 1); spin(0.2)
            check("гонка: лічильник, що виріс до наступної клавіші, не скасовує дописування хвоста", r.got.count == 2 && r.got[1] == (1, "і") && m.droppedKeys == 0, "\(r.got)") }
        for space in [false, true] {
            let (m, r) = make(); ghbd(m); spin(0.2)
            var once = false
            m.frontBundleID = { if once { once = false; r.count += 1 }; return "ua.uaswitch.selftest" }
            key(m, 1); once = true
            waitFor { m.droppedKeys == 1 }
            check("гонка fixTail\(space ? " + пробіл" : ""): хвіст не стерто й не дописано", r.got.count == 1 && m.droppedKeys == 1 && m.stats.tail == 0, "got=\(r.got) dropped=\(m.droppedKeys)")
            if space { key(m, 49) }
            spin(0.3)
            check("гонка fixTail\(space ? " + пробіл" : ""): повторна спроба дописує хвіст цілком, один раз", r.got.count == 2 && r.got[1] == (space ? (2, "і ") : (1, "і")) && m.stats.tail == 1, "got=\(r.got)")
        }
        do { let (m, r) = make(); var selection = 0; m.onManualSelection = { selection += 1 }
            m.primeWord(codes: [5, 4, 11, 2], layout: en); r.inCanWrite = true; m.manualConvert(); r.inCanWrite = false
            check("гонка, ручне виправлення: нічого не пишемо й не перемикаємо", r.got.isEmpty && r.selected.isEmpty && m.droppedKeys == 1 && m.stats.manual == 0, "\(r.got)")
            m.manualConvert()
            check("гонка, ручне виправлення: слово забуто, наступний виклик не чіпає його застарілий стан", r.got.isEmpty && selection == 1) }
        // Кома (`tryComma`) і скасування через Backspace (`undoNow`) пишуть повз `replace`: та сама звірка. Окремі теки — скасування додає винятки
        var dirs = 0
        func isolated(_ layout: Layouts.Source) -> (Monitor, Race) {
            dirs += 1
            let (_, r) = make()
            let m = Monitor(detector: detector, layouts: layouts, dataDir: tmp.appendingPathComponent("race-\(dirs)", isDirectory: true))
            m.sentenceCaps = false; m.currentSource = { layout }; m.selectSource = { r.selected.append($0.id) }
            m.frontBundleID = { if r.inCanWrite { r.count += 1 }; return "ua.uaswitch.selftest" }
            m.hidIdle = { if r.afterDecision { r.count += 1 }; return 1.0 }
            m.hidKeyCount = { r.count }; m.dryRun = { r.got.append(($0, $1)) }
            return (m, r)
        }
        func znaiuShcho(_ m: Monitor) { for c: UInt16 in [35, 16, 3, 47, 49, 31, 38, 49] { key(m, c) } } // «знаю що » в UA
        do { let (m, r) = isolated(ua); znaiuShcho(m); spin(0.2)
            check("гонка, кома: без нової клавіші — одна кома", r.got.count == 1 && r.got[0] == (4, ", що ") && m.stats.comma == 1, "\(r.got)")
            key(m, 51); spin(0.1)
            check("гонка, кома: без нової клавіші Backspace скасовує кому", r.got.count == 2 && r.got[1] == (4, " що ") && m.stats.undone == 1, "\(r.got)") }
        for (name, set) in [("після рішення про тишу", { (r: Race, on: Bool) in r.afterDecision = on }), ("під час canWrite", { (r: Race, on: Bool) in r.inCanWrite = on })] {
            let (m, r) = isolated(ua); znaiuShcho(m); set(r, true); spin(0.2); set(r, false)
            check("гонка, кома, клавіша \(name): нічого не стерто й не вставлено", r.got.isEmpty && r.selected.isEmpty && m.stats.comma == 0, "got=\(r.got) comma=\(m.stats.comma)")
            key(m, 51); spin(0.1)
            check("гонка, кома, клавіша \(name): скасованої коми нема чим «скасовувати» — Backspace звичайний", r.got.isEmpty && m.stats.undone == 0, "\(r.got)")
            key(m, 38); spin(0.2)
            check("гонка, кома, клавіша \(name): скасована кома пізніше не з'являється", r.got.isEmpty && m.stats.comma == 0, "\(r.got)")
        }
        for (name, lateKey) in [("під час canWrite", false), ("між Backspace і відкладеним записом", true)] {
            let (m, r) = isolated(en); ghbd(m); spin(0.2)
            r.inCanWrite = !lateKey; key(m, 51); if lateKey { r.count += 1 }; spin(0.1); r.inCanWrite = false
            check("гонка, Backspace, клавіша \(name): нічого не стерто й не вставлено, розкладку не повернуто", r.got.count == 1 && r.selected == [ua.id], "got=\(r.got) selected=\(r.selected.count)")
            check("гонка, Backspace, клавіша \(name): скасування не зараховано й виняток не додано", m.stats.undone == 0 && !m.exceptions.contains("ghbd"), "undone=\(m.stats.undone)")
            key(m, 51); spin(0.1)
            check("гонка, Backspace, клавіша \(name): наступний Backspace звичайний, застарілого скасування немає", r.got.count == 1 && m.stats.undone == 0, "\(r.got)")
        }
        do { let (m, r) = isolated(en); ghbd(m); spin(0.2); key(m, 51); spin(0.1)
            check("гонка, Backspace: без нової клавіші скасування повне", r.got.count == 2 && r.got[1] == (3, "ghbd") && r.selected == [ua.id, en.id] && m.stats.undone == 1 && m.exceptions.contains("ghbd"), "\(r.got)") }
    }
    // 13г. E2E: розпізнавання конфлікту подвійного Ctrl зі скороченням диктування (без читання системних налаштувань)
    do {
        func hk(_ mask: UInt64, enabled: Bool = true, type: String = "modifier") -> [String: Any] {
            ["164": ["enabled": NSNumber(value: enabled), "value": ["type": type, "parameters": [NSNumber(value: mask), NSNumber(value: ~mask)]]]]
        }
        check("диктування: Control (будь-який, лівий) — конфлікт", dictationUsesControl(hotkeys: hk(0x40000), dictationEnabled: true) && dictationUsesControl(hotkeys: hk(0x40001), dictationEnabled: true))
        check("диктування: Command — не конфлікт", !dictationUsesControl(hotkeys: hk(0x100008), dictationEnabled: true))
        check("диктування: вимкнене, скорочення вимкнене, інший тип чи без запису — не конфлікт",
              !dictationUsesControl(hotkeys: hk(0x40000), dictationEnabled: false) && !dictationUsesControl(hotkeys: hk(0x40000, enabled: false), dictationEnabled: true)
                  && !dictationUsesControl(hotkeys: hk(0x40000, type: "standard"), dictationEnabled: true) && !dictationUsesControl(hotkeys: nil, dictationEnabled: true))
    }
    // 14. Регресія: пробіл → wordEnded → afterQuiet (негайне й відкладене виконання, захист поколінням). Без tap, без запису в систему
    if let en = layouts.en {
        func space() -> CGEvent { CGEvent(keyboardEventSource: nil, virtualKey: 49, keyDown: true)! }
        func spin(_ t: Double) { settle(t) }
        func make(_ idle: @escaping () -> Double) -> (Monitor, () -> [(Int, String)]) {
            let m = fresh(); m.autoReplace = true; m.hidIdle = idle
            m.frontBundleID = { "ua.uaswitch.selftest" } // не залежати від того, яка програма зараз попереду: серед них є винятки
            m.replacements.setAll([(key: "btw", text: "by the way")])
            var got: [(Int, String)] = []
            m.dryRun = { got.append(($0, $1)) }
            return (m, { got })
        }
        let btw: [UInt16] = [11, 17, 13]
        // `handle` читає справжній Secure Input: поки він увімкнений (поле пароля в будь-якій програмі), монітор за задумом нічого не заміняє
        check("регресія: Secure Input вимкнено (умова перевірок заміни нижче)", waitFor { !IsSecureEventInputEnabled() })
        for (name, idle) in [("HID мовчить 1 с", 1.0), ("HID мовчить рівно 20 мс", 0.020), ("HID мовчить 25 мс", 0.025)] {
            var polls = 0
            let (m, got) = make { polls += 1; return idle }
            m.primeWord(codes: btw, layout: en)
            m.handle(.keyDown, space())
            waitFor { !got().isEmpty }; spin(0.05) // чекаємо саму заміну; пауза після неї ловить повтор
            // «негайно» = без відкладання: лише два опитування HID (перше й 2 мс підтвердження)
            check("регресія пробіл+автозаміна, негайно (\(name)): заміна виконана одразу", polls == 2 && got().count == 1 && got()[0].0 == 4 && got()[0].1 == "by the way ", "polls=\(polls) got=\(got().count)")
        }
        // відкладене: спершу HID не мовчить, потім затихає
        var quiet = false
        let (m2, got2) = make { quiet ? 1.0 : 0.0 }
        m2.primeWord(codes: btw, layout: en)
        m2.handle(.keyDown, space())
        check("регресія: відкладене виконання — одразу нічого", got2().isEmpty)
        quiet = true; waitFor { !got2().isEmpty }; spin(0.1)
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
        m6.handle(.keyDown, space()); waitFor { !got6().isEmpty }; let after1 = got6().count; m6.handle(.keyDown, space())
        check("регресія: другий пробіл не повторює заміну", after1 == 1 && got6().count == 1)
        // вимкнена автозаміна не спрацьовує
        let (m7, got7) = make { 1.0 }
        m7.autoReplace = false; m7.autoMode = false
        m7.primeWord(codes: btw, layout: en); m7.handle(.keyDown, space())
        check("регресія: вимкнена автозаміна — без заміни", got7().isEmpty)
    }
    // 15. Програми-виключення (IsExcludedApp у Windows → bundle id): список, збереження, поведінка Monitor без жодного вводу
    do {
        func spin(_ t: Double) { settle(t) }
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
        let suite2 = TestDefaults.suite("selftest-excl-\(ProcessInfo.processInfo.processIdentifier)")
        let ud2 = UserDefaults(suiteName: suite2)!; ud2.removePersistentDomain(forName: suite2)
        defer { TestDefaults.remove(suite2) }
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
            // M5.3: налаштування DoubleShift
            do {
                front = "com.example.allowed"
                let (a, ga) = make(); a.doubleShift = false; a.primeWord(codes: btw, layout: en)
                for d in [true, false, true, false] { a.handle(.flagsChanged, shiftEv(d)) }
                spin(0.05)
                check("DoubleShift вимкнений: подвійний Shift не виправляє слово", ga().isEmpty)
                a.doubleShift = true // повторне ввімкнення діє одразу, без перезапуску
                for d in [true, false, true, false] { a.handle(.flagsChanged, shiftEv(d)) }
                spin(0.05)
                check("DoubleShift: повторне ввімкнення — подвійний Shift знову виправляє слово", ga().count == 1)
                for d in [true, false, true, false] { a.handle(.flagsChanged, shiftEv(d)) }
                spin(0.05)
                check("DoubleShift: повторне ручне виправлення слова повертає назад", ga().count == 2 && ga()[1].1 != ga()[0].1)
                // вимкнення на льоту: перший тап зроблено, налаштування вимкнули й ввімкнули — незавершений стан скинуто
                let (b, gb) = make(); b.primeWord(codes: btw, layout: en)
                // вікна подвійного тапу — за годинником Monitor: підставний, щоб повільна машина не розвела тапи далі, ніж задумано
                var now = 100.0; b.clock = { now }
                func pause() { spin(0.05); now += 0.05 }
                for d in [true, false] { b.handle(.flagsChanged, shiftEv(d)) }
                b.doubleShift = false; b.doubleShift = true
                for d in [true, false] { b.handle(.flagsChanged, shiftEv(d)) }
                pause()
                check("DoubleShift: перемикання налаштування скидає незавершений подвійний тап", gb().isEmpty)
                for d in [true, false] { b.handle(.flagsChanged, shiftEv(d)) }
                pause()
                check("DoubleShift: після скидання повний подвійний тап знову працює", gb().count == 1)
                // вимкнений DoubleShift не блокує ручні шляхи: меню/колбек виділеного й прямий виклик
                let (c, gc) = make(); c.doubleShift = false; c.primeWord(codes: btw, layout: en); c.manualConvert()
                check("DoubleShift вимкнений: manualConvert (меню, гаряча клавіша) працює", gc().count == 1)
                var calls = 0; let (e2, ge2) = make(); e2.doubleShift = false; e2.onManualSelection = { calls += 1 }
                for d in [true, false, true, false] { e2.handle(.flagsChanged, shiftEv(d)) }
                spin(0.05)
                check("DoubleShift вимкнений: виправлення виділеного подвійним Shift не викликається", calls == 0 && ge2().isEmpty)
                e2.manualConvert()
                check("DoubleShift вимкнений: пункт меню (manualConvert без слова) викликає виділене", calls == 1)
            }
            // M5.4: подвійний Ctrl та спільний детектор з Shift (годинник підмінено — 350/450 мс без очікування)
            do {
                front = "com.example.allowed"
                func fl(_ f: CGEventFlags) -> CGEvent { let e = CGEvent(source: nil)!; e.type = .flagsChanged; e.flags = f; return e }
                let C = CGEventFlags.maskControl, S = CGEventFlags.maskShift, A = CGEventFlags.maskAlternate, M = CGEventFlags.maskCommand
                var t = 100.0
                func mk(_ prime: Bool = true) -> (Monitor, () -> [(Int, String)]) {
                    let (m, g) = make(); m.clock = { t }; if prime { m.primeWord(codes: btw, layout: en) }; return (m, g)
                }
                /// Тап: натиснути, почекати `hold`, відпустити, і почекати `gap` до наступної дії.
                func tap(_ m: Monitor, _ f: CGEventFlags, hold: Double = 0.08, gap: Double = 0.1) {
                    m.handle(.flagsChanged, fl(f)); t += hold; m.handle(.flagsChanged, fl([])); t += gap
                }
                func arrow() -> CGEvent { CGEvent(keyboardEventSource: nil, virtualKey: 123, keyDown: true)! }
                func fired(_ g: () -> [(Int, String)]) -> Int { spin(0.05); return g().count }
                let (a, ga) = mk()
                tap(a, C); tap(a, C)
                check("подвійний Ctrl виправляє слово", fired(ga) == 1)
                tap(a, C); tap(a, C)
                check("подвійний Ctrl: повторне виправлення повертає слово назад", fired(ga) == 2 && ga()[1].1 != ga()[0].1)
                tap(a, C)
                check("подвійний Ctrl: одинарний тап нічого не робить", fired(ga) == 2)
                let (a3, ga3) = mk()
                tap(a3, C); tap(a3, C); tap(a3, C)
                check("подвійний Ctrl: три тапи — одне виправлення (третій починає нову пару)", fired(ga3) == 1)
                // межі часу
                let (b, gb) = mk()
                tap(b, C, hold: 0.36); tap(b, C, hold: 0.36)
                check("подвійний Ctrl: довге утримання (≥350 мс) — не тап", fired(gb) == 0)
                tap(b, C, hold: 0.34); tap(b, C, hold: 0.34)
                check("подвійний Ctrl: утримання 340 мс ще тап", fired(gb) == 1)
                let (b2, gb2) = mk()
                tap(b2, C, gap: 0.5); tap(b2, C)
                check("подвійний Ctrl: інтервал між тапами 500+ мс — не подвійний", fired(gb2) == 0)
                tap(b2, C, gap: 0.2); tap(b2, C)
                check("подвійний Ctrl: інтервал значно менший за 450 мс — подвійний", fired(gb2) == 1)
                // точні межі як у Windows (нестрого): утримання ≤ 350 мс, інтервал між відпусканнями тапів ≤ 450 мс
                for (nm, f) in [("Ctrl", C), ("Shift", S)] {
                    let (p1, g1) = mk(); tap(p1, f, hold: 0.35); tap(p1, f, hold: 0.35)
                    check("межа: \(nm) утримання рівно 350 мс — тап", fired(g1) == 1)
                    let (p2, g2) = mk(); tap(p2, f, hold: 0.351); tap(p2, f, hold: 0.351)
                    check("межа: \(nm) утримання 351 мс — не тап", fired(g2) == 0)
                    let (p3, g3) = mk(); tap(p3, f, hold: 0.35); tap(p3, f, hold: 0.351)
                    check("межа: \(nm) другий тап 351 мс — не подвійний", fired(g3) == 0)
                    let (p4, g4) = mk(); tap(p4, f, hold: 0.08, gap: 0.37); tap(p4, f, hold: 0.08)
                    check("межа: \(nm) інтервал між тапами рівно 450 мс — подвійний", fired(g4) == 1)
                    let (p5, g5) = mk(); tap(p5, f, hold: 0.08, gap: 0.371); tap(p5, f, hold: 0.08)
                    check("межа: \(nm) інтервал 451 мс — не подвійний", fired(g5) == 0)
                    let (p6, g6) = mk(); tap(p6, f, hold: 0.35, gap: 0.1); tap(p6, f, hold: 0.35) // 100+350 = 450
                    check("межа: \(nm) обидва межові значення разом — подвійний", fired(g6) == 1)
                }
                // інша клавіша й інший модифікатор
                let (c, gc) = mk()
                c.handle(.flagsChanged, fl(C)); c.handle(.keyDown, arrow()); t += 0.05; c.handle(.flagsChanged, fl([])); t += 0.1
                tap(c, C)
                check("подвійний Ctrl: Ctrl + інша клавіша — не тап", fired(gc) == 0)
                let (c2, gc2) = mk()
                tap(c2, C); c2.handle(.keyDown, arrow()); t += 0.05; tap(c2, C)
                check("подвійний Ctrl: клавіша між тапами скидає пару", fired(gc2) == 0)
                for (name, other) in [("Shift", S), ("Option", A), ("Command", M)] {
                    let (d, gd) = mk()
                    d.handle(.flagsChanged, fl([C, other])); t += 0.05; d.handle(.flagsChanged, fl([])); t += 0.1; tap(d, C)
                    check("подвійний Ctrl: Ctrl + \(name) (натиснуті разом) — не тап", fired(gd) == 0)
                    let (d2, gd2) = mk()
                    d2.handle(.flagsChanged, fl(C)); t += 0.03; d2.handle(.flagsChanged, fl([C, other])); t += 0.03
                    d2.handle(.flagsChanged, fl(C)); t += 0.03; d2.handle(.flagsChanged, fl([])); t += 0.1; tap(d2, C)
                    check("подвійний Ctrl: \(name) під час утримання Ctrl — не тап", fired(gd2) == 0)
                    let (d3, gd3) = mk()
                    d3.handle(.flagsChanged, fl(C)); t += 0.03; d3.handle(.flagsChanged, fl([C, other])); t += 0.03
                    d3.handle(.flagsChanged, fl(other)); t += 0.03; d3.handle(.flagsChanged, fl([])); t += 0.1; tap(d3, C)
                    check("подвійний Ctrl: перевірка при відпусканні (\(name) ще затиснуто) — не тап", fired(gd3) == 0)
                }
                // змішані тапи
                func mix(_ name: String, _ seq: [CGEventFlags], expect n: Int, _ extra: ((Monitor) -> Void)? = nil) {
                    let (m, g) = mk(); for f in seq { tap(m, f) }; extra?(m)
                    check(name, fired(g) == n)
                }
                mix("змішані тапи Ctrl→Shift не запускають виправлення", [C, S], expect: 0)
                mix("змішані тапи Shift→Ctrl не запускають виправлення", [S, C], expect: 0)
                mix("Ctrl, Shift, Ctrl: Shift між тапами Ctrl скидає пару", [C, S, C], expect: 0)
                mix("Shift, Ctrl, Shift: Ctrl між тапами Shift скидає пару", [S, C, S], expect: 0)
                mix("після змішаних тапів подвійний Shift працює (регресія)", [C, S, S, S], expect: 1)
                mix("після змішаних тапів подвійний Ctrl працює", [S, C, C, C], expect: 1)
                // лівий і правий Ctrl: події мають той самий прапорець; різниця лише в коді клавіші
                let (f, gf) = mk()
                for code in [59, 62] as [Int64] {
                    for down in [true, false] { let ev = fl(down ? C : []); ev.setIntegerValueField(.keyboardEventKeycode, value: code); f.handle(.flagsChanged, ev); t += 0.05 }
                }
                check("подвійний Ctrl: лівий, потім правий Ctrl", fired(gf) == 1)
                let (f2, gf2) = mk()
                for code in [62, 59] as [Int64] { for _ in 0..<2 { for down in [true, false] { let ev = fl(down ? C : []); ev.setIntegerValueField(.keyboardEventKeycode, value: code); f2.handle(.flagsChanged, ev); t += 0.05 } } }
                check("подвійний Ctrl: два правих тапи, потім два лівих — дві пари", fired(gf2) == 2)
                // вимкнення й повторне ввімкнення
                let (g, gg) = mk(); g.doubleCtrl = false
                tap(g, C); tap(g, C)
                check("DoubleCtrl вимкнений: подвійний Ctrl не виправляє слово", fired(gg) == 0)
                g.doubleCtrl = true
                tap(g, C); tap(g, C)
                check("DoubleCtrl: повторне ввімкнення без перезапуску — виправляє", fired(gg) == 1)
                g.doubleCtrl = false; tap(g, S); tap(g, S)
                check("DoubleCtrl вимкнений не впливає на DoubleShift", fired(gg) == 2)
                let (h, gh) = mk(); h.doubleShift = false
                tap(h, S); tap(h, S); tap(h, C); tap(h, C)
                check("DoubleShift вимкнений не блокує DoubleCtrl", fired(gh) == 1)
                let (h2, gh2) = mk()
                tap(h2, C); h2.doubleCtrl = false; h2.doubleCtrl = true; tap(h2, C)
                check("DoubleCtrl: перемикання налаштування скидає незавершений тап", fired(gh2) == 0)
                tap(h2, C)
                check("DoubleCtrl: після скидання повна пара знову працює", fired(gh2) == 1)
                // виділене за відсутності слова
                var calls = 0
                let (i, gi) = mk(false); i.onManualSelection = { calls += 1 }
                tap(i, C); tap(i, C); spin(0.05)
                check("подвійний Ctrl без слова викликає виправлення виділеного", calls == 1 && gi().isEmpty)
                i.doubleCtrl = false; tap(i, C); tap(i, C); spin(0.05)
                check("DoubleCtrl вимкнений: виділене не виправляється", calls == 1)
                i.manualConvert()
                check("DoubleCtrl вимкнений: пункт меню (manualConvert) працює", calls == 2)
                // пауза й виключені програми
                let (j, gj) = mk(); j.paused = true
                tap(j, C); tap(j, C)
                check("пауза: подвійний Ctrl нічого не робить", fired(gj) == 0)
                var calls2 = 0; j.onManualSelection = { calls2 += 1 }; tap(j, C); tap(j, C); spin(0.05)
                check("пауза: виділене подвійним Ctrl не виправляється", calls2 == 0)
                front = "com.example.excluded"
                let (k, gk) = mk()
                tap(k, C); tap(k, C)
                check("виключена програма: подвійний Ctrl нічого не робить", fired(gk) == 0)
                // перехід у виключену програму між тапами: тап не накопичується
                front = "com.example.allowed"
                let (k2, gk2) = mk()
                tap(k2, C); front = "com.example.excluded"; tap(k2, C); front = "com.example.allowed"; tap(k2, C)
                check("виключена програма між тапами скидає пару", fired(gk2) == 0)
                // регресія подвійного Shift
                let (n, gn) = mk()
                tap(n, S); tap(n, S)
                check("регресія: подвійний Shift виправляє слово", fired(gn) == 1)
                tap(n, S); tap(n, S)
                check("регресія: подвійний Shift повертає слово назад", fired(gn) == 2)
                tap(n, S, hold: 0.4); tap(n, S, hold: 0.4)
                check("регресія: довге утримання Shift — не тап", fired(gn) == 2)
                tap(n, S, gap: 0.5); tap(n, S)
                check("регресія: інтервал 500 мс між тапами Shift — не подвійний", fired(gn) == 2)
                n.handle(.flagsChanged, fl(S)); n.handle(.keyDown, arrow()); t += 0.05; n.handle(.flagsChanged, fl([])); t += 0.1; tap(n, S)
                check("регресія: Shift + клавіша — не тап", fired(gn) == 2)
                let (n2, gn2) = mk()
                n2.handle(.flagsChanged, fl([S, C])); t += 0.05; n2.handle(.flagsChanged, fl([])); t += 0.1
                tap(n2, S)
                check("регресія: Shift + Ctrl разом — не тап", fired(gn2) == 0)
            }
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
    // 16. TextTools (порт TextTools.cs): транслітерація КМУ №55, сума прописом, регістр по колу.
    // Очікувані значення одержано запуском оригінального TextTools.cs (.NET) на тих самих входах; повне порівняння
    // на ≈ 180 тис. випадкових рядків відтворюється командою tools/texttools-parity/run.sh (див. README в тій теці).
    do {
        // (вхід, транслітерація, регістр по колу або nil, сума прописом або nil)
        let cases: [(String, String, String?, String?)] = [
            ("Шевченко Олександр", "Shevchenko Oleksandr", "шевченко олександр", nil),
            ("Згурський", "Zghurskyi", "згурський", nil),
            ("Зґрунтуватися", "Zgruntuvatysia", "зґрунтуватися", nil),
            ("Єнакієве Їжак Йосип Юрій Яна", "Yenakiieve Yizhak Yosyp Yurii Yana", "єнакієве їжак йосип юрій яна", nil),
            ("ЄВРОПА", "YEVROPA", "Європа", nil),
            ("ЗГОРДИ", "ZGHORDY", "Згорди", nil),
            ("зГорда", "zGhorda", "згорда", nil),
            ("Зг", "Zgh", "зг", nil),
            ("ЗГ", "ZGH", "Зг", nil),
            ("М'ЯСО", "MIASO", "М'ясо", nil),
            ("м'ясо", "miaso", "М'ЯСО", nil),
            ("Дем'ян", "Demian", "дем'ян", nil),
            ("мʼясо", "miaso", "МʼЯСО", nil),
            ("м’ясо", "miaso", "М’ЯСО", nil),
            ("м`ясо", "miaso", "М`ЯСО", nil),
            ("'привіт", "pryvit", "'ПРИВІТ", nil),
            ("Ьо", "o", "ьо", nil),
            ("щука Щербак ЩЕРБАК", "shchuka Shcherbak SHCHERBAK", "щука щербак щербак", nil),
            ("Привіт, Світе! 123", "Pryvit, Svite! 123", "привіт, світе! 123", nil),
            ("hello Привіт", "hello Pryvit", "hello привіт", nil),
            ("ЇЇ Йй ЮЯ", "YII Yi YUIA", "її йй юя", nil),
            ("Олексій-Іван", "Oleksii-Ivan", "олексій-іван", nil),
            ("ЮЛІЯ", "YULIIA", "Юлія", nil),
            ("Ы Э ё", "Ы Э ё", "ы э ё", nil),
            ("hello world", "hello world", "HELLO WORLD", nil),
            ("HELLO WORLD", "HELLO WORLD", "Hello World", nil),
            ("Hello World", "Hello World", "hello world", nil),
            ("привіт", "pryvit", "ПРИВІТ", nil),
            ("ПРИВІТ", "PRYVIT", "Привіт", nil),
            ("Привіт", "Pryvit", "привіт", nil),
            ("привіт світе", "pryvit svite", "ПРИВІТ СВІТЕ", nil),
            ("олександр-іван", "oleksandr-ivan", "ОЛЕКСАНДР-ІВАН", nil),
            ("«привіт світе» (тест)", "«pryvit svite» (test)", "«ПРИВІТ СВІТЕ» (ТЕСТ)", nil),
            ("123", "123", nil, "Сто двадцять три гривні 00 копійок"),
            ("", "", nil, nil),
            ("  ", "  ", nil, nil),
            ("ß", "ß", "ß", nil),
            ("ǆ", "ǆ", "Ǆ", nil),
            ("ǅ", "ǅ", "ǆ", nil),
            ("ǄǄ", "ǄǄ", "Ǆǆ", nil),
            ("мАМА", "mAMA", "мама", nil),
            ("1250,50", "1250,50", nil, "Одна тисяча двісті п'ятдесят гривень 50 копійок"),
            ("1 250.5 грн", "1 250.5 hrn", "1 250.5 ГРН", "Одна тисяча двісті п'ятдесят гривень 50 копійок"),
            ("₴1250", "₴1250", nil, "Одна тисяча двісті п'ятдесят гривень 00 копійок"),
            ("0", "0", nil, "Нуль гривень 00 копійок"),
            ("0,00", "0,00", nil, "Нуль гривень 00 копійок"),
            ("1", "1", nil, "Одна гривня 00 копійок"),
            ("2", "2", nil, "Дві гривні 00 копійок"),
            ("5", "5", nil, "П'ять гривень 00 копійок"),
            ("11", "11", nil, "Одинадцять гривень 00 копійок"),
            ("12", "12", nil, "Дванадцять гривень 00 копійок"),
            ("21", "21", nil, "Двадцять одна гривня 00 копійок"),
            ("22", "22", nil, "Двадцять дві гривні 00 копійок"),
            ("25", "25", nil, "Двадцять п'ять гривень 00 копійок"),
            ("100", "100", nil, "Сто гривень 00 копійок"),
            ("101", "101", nil, "Сто одна гривня 00 копійок"),
            ("111", "111", nil, "Сто одинадцять гривень 00 копійок"),
            ("1000", "1000", nil, "Одна тисяча гривень 00 копійок"),
            ("1001", "1001", nil, "Одна тисяча одна гривня 00 копійок"),
            ("2000", "2000", nil, "Дві тисячі гривень 00 копійок"),
            ("5000", "5000", nil, "П'ять тисяч гривень 00 копійок"),
            ("11000", "11000", nil, "Одинадцять тисяч гривень 00 копійок"),
            ("21000", "21000", nil, "Двадцять одна тисяча гривень 00 копійок"),
            ("1000000", "1000000", nil, "Один мільйон гривень 00 копійок"),
            ("2000000", "2000000", nil, "Два мільйони гривень 00 копійок"),
            ("1000000000", "1000000000", nil, "Один мільярд гривень 00 копійок"),
            ("1000000000000", "1000000000000", nil, "Один трильйон гривень 00 копійок"),
            ("999999999999999", "999999999999999", nil, "Дев'ятсот дев'яносто дев'ять трильйонів дев'ятсот дев'яносто дев'ять мільярдів дев'ятсот дев'яносто дев'ять мільйонів дев'ятсот дев'яносто дев'ять тисяч дев'ятсот дев'яносто дев'ять гривень 00 копійок"),
            ("1 000 000", "1 000 000", nil, "Один мільйон гривень 00 копійок"),
            ("1'000'000", "1000000", nil, "Один мільйон гривень 00 копійок"),
            ("1’000’000", "1000000", nil, "Один мільйон гривень 00 копійок"),
            ("1250 грн.", "1250 hrn.", "1250 ГРН.", "Одна тисяча двісті п'ятдесят гривень 00 копійок"),
            ("1250 ГРН", "1250 HRN", "1250 Грн", "Одна тисяча двісті п'ятдесят гривень 00 копійок"),
            ("UAH 1250", "UAH 1250", "Uah 1250", "Одна тисяча двісті п'ятдесят гривень 00 копійок"),
            ("1\u{a0}250,50", "1\u{a0}250,50", nil, "Одна тисяча двісті п'ятдесят гривень 50 копійок"),
            ("1\u{202f}250,50", "1\u{202f}250,50", nil, "Одна тисяча двісті п'ятдесят гривень 50 копійок"),
            ("1,5", "1,5", nil, "Одна гривня 50 копійок"),
            ("1,05", "1,05", nil, "Одна гривня 05 копійок"),
            ("1.505", "1.505", nil, nil),
            ("1,234", "1,234", nil, nil),
            ("1 2345", "1 2345", nil, nil),
            ("12 34", "12 34", nil, nil),
            ("-5", "-5", nil, nil),
            ("abc", "abc", "ABC", nil),
            ("", "", nil, nil),
            ("1000000000000000", "1000000000000000", nil, nil),
            ("5 гривня", "5 hryvnia", "5 ГРИВНЯ", "П'ять гривень 00 копійок"),
            ("грн 5", "hrn 5", "ГРН 5", "П'ять гривень 00 копійок"),
            ("1250,50 грн грн", "1250,50 hrn hrn", "1250,50 ГРН ГРН", "Одна тисяча двісті п'ятдесят гривень 50 копійок"),
            ("٣٤٥", "٣٤٥", nil, nil),
        ]
        var bad: [String] = []
        for (input, tr, cyc, amt) in cases {
            if TextTools.transliterate(input) != tr { bad.append("translit(\(input)) = \(TextTools.transliterate(input))") }
            if TextTools.cycleCase(input) != cyc { bad.append("cycle(\(input)) = \(String(describing: TextTools.cycleCase(input)))") }
            if TextTools.amountInWords(input) != amt { bad.append("amount(\(input)) = \(String(describing: TextTools.amountInWords(input)))") }
        }
        check("TextTools: \(cases.count) прикладів Windows (транслітерація, регістр, сума) збігаються з оригіналом", bad.isEmpty, bad.prefix(3).joined(separator: "; "))
        func t(_ s: String) -> String { TextTools.transliterate(s) }
        // транслітерація: правила окремо
        check("транслітерація: Шевченко Олександр, Згурський (зг → zgh)", t("Шевченко Олександр") == "Shevchenko Oleksandr" && t("Згурський") == "Zghurskyi")
        check("транслітерація: початок слова Є Ї Й Ю Я → Ye Yi Y Yu Ya, всередині ie i i iu ia", t("Єнакієве Їжак Йосип Юрій Яна") == "Yenakiieve Yizhak Yosyp Yurii Yana")
        check("транслітерація: ь не передається, ґ → g, г → h", t("Ьо") == "o" && t("ґанок") == "ganok" && t("гора") == "hora")
        check("транслітерація: апостроф ' ’ ʼ ` не передається (початок, середина, кінець слова)",
              t("м'ясо") == "miaso" && t("м’ясо") == "miaso" && t("мʼясо") == "miaso" && t("м`ясо") == "miaso" && t("'привіт") == "pryvit" && t("Дем'ян") == "Demian")
        check("транслітерація: ВЕЛИКІ літери слова → ВЕЛИКІ (ЩЕРБАК → SHCHERBAK), Щербак → Shcherbak", t("ЩЕРБАК") == "SHCHERBAK" && t("Щербак") == "Shcherbak")
        check("транслітерація: одна велика літера слова з 1 букви → Велика (не allUpper)", t("Є") == "Ye" && t("Ю") == "Yu")
        check("транслітерація: «ЗГ» → ZGH, «Зг» → Zgh, «зГ» → zGh", t("ЗГ") == "ZGH" && t("Зг") == "Zgh" && t("зГ") == "zGh")
        check("транслітерація: не кирилиця, цифри, розділові знаки, російські ы э ё лишаються", t("hello 123, Ы Э ё!") == "hello 123, Ы Э ё!")
        check("транслітерація: дефіс, лапки, дужки зберігаються", t("«Олексій-Іван» (тест)") == "«Oleksii-Ivan» (test)")
        check("транслітерація: порожній рядок і пробіли", t("") == "" && t("  ") == "  ")
        check("транслітерація: символи поза BMP (емодзі) лишаються", t("Так 😀 ні") == "Tak 😀 ni")
        // регістр по колу
        func c(_ s: String) -> String? { TextTools.cycleCase(s) }
        check("регістр по колу: малі → ВЕЛИКІ → З Великої → малі (привіт)", c("привіт") == "ПРИВІТ" && c("ПРИВІТ") == "Привіт" && c("Привіт") == "привіт")
        check("регістр по колу: кілька слів і дефіс (З Великої кожне слово)", c("ПРИВІТ СВІТЕ") == "Привіт Світе" && c("ОЛЕКСАНДР-ІВАН") == "Олександр-Іван" && c("«ПРИВІТ СВІТЕ»") == "«Привіт Світе»")
        check("регістр по колу: мішаний регістр → малі", c("мАМА") == "мама" && c("ПриВіт") == "привіт")
        check("регістр по колу: без літер → nil", c("123") == nil && c("") == nil && c(" -- ") == nil && c("😀") == nil)
        check("регістр по колу: один символ, без різниці верхнього й титульного: A → a", c("A") == "a" && c("a") == "A")
        check("регістр по колу: ß лишається (простий регістр, як .NET)", c("ß") == "ß")
        check("регістр по колу: ǅ (титульна) → малі, ǆ → ВЕЛИКА", c("ǅ") == "ǆ" && c("ǆ") == "Ǆ")
        check("регістр по колу: малі й «З Великої» повертаються до початку за 3 кроки", ["привіт світе", "Hello World", "Привіт Світе"].allSatisfy { w in
            c(w).flatMap(c).flatMap(c) == w })
        // HasCyrillic
        let cyr: [(String, Bool)] = [("Шевченко Олександр", true), ("Згурський", true), ("Зґрунтуватися", true), ("Єнакієве Їжак Йосип Юрій Яна", true), ("ЄВРОПА", true), ("ЗГОРДИ", true), ("зГорда", true), ("Зг", true), ("ЗГ", true), ("М'ЯСО", true), ("м'ясо", true), ("Дем'ян", true), ("мʼясо", true), ("м’ясо", true), ("м`ясо", true), ("'привіт", true), ("Ьо", true), ("щука Щербак ЩЕРБАК", true), ("Привіт, Світе! 123", true), ("hello Привіт", true), ("ЇЇ Йй ЮЯ", true), ("Олексій-Іван", true), ("ЮЛІЯ", true), ("Ы Э ё", true), ("hello world", false), ("HELLO WORLD", false), ("Hello World", false), ("привіт", true), ("ПРИВІТ", true), ("Привіт", true), ("привіт світе", true), ("олександр-іван", true), ("«привіт світе» (тест)", true), ("123", false), ("", false), ("  ", false), ("ß", false), ("ǆ", false), ("ǅ", false), ("ǄǄ", false), ("мАМА", true), ("1250,50", false), ("1 250.5 грн", true), ("₴1250", false), ("0", false), ("0,00", false), ("1", false), ("2", false), ("5", false), ("11", false), ("12", false), ("21", false), ("22", false), ("25", false), ("100", false), ("101", false), ("111", false), ("1000", false), ("1001", false), ("2000", false), ("5000", false), ("11000", false), ("21000", false), ("1000000", false), ("2000000", false), ("1000000000", false), ("1000000000000", false), ("999999999999999", false), ("1 000 000", false), ("1'000'000", false), ("1’000’000", false), ("1250 грн.", true), ("1250 ГРН", true), ("UAH 1250", false), ("1\u{a0}250,50", false), ("1\u{202f}250,50", false), ("1,5", false), ("1,05", false), ("1.505", false), ("1,234", false), ("1 2345", false), ("12 34", false), ("-5", false), ("abc", false), ("", false), ("1000000000000000", false), ("5 гривня", true), ("грн 5", true), ("1250,50 грн грн", true), ("٣٤٥", false), ("5,٣", false), ("ёЁ", true), ("ґҐєЄіІїЇ", true), ("abc", false), ("😀", false)]
        check("hasCyrillic: кирилиця (А–ї, ґ Ґ є Є і І ї Ї) так, латиниця й цифри ні", cyr.allSatisfy { TextTools.hasCyrillic($0.0) == $0.1 })
        // сума прописом: форми
        func a(_ s: String) -> String? { TextTools.amountInWords(s) }
        check("сума: формат «1250,50» і крапка «1250.50», один знак копійок = десятки (1,5 → 50)", a("1250,50") == a("1250.50") && a("1,5") == "Одна гривня 50 копійок" && a("1,05") == "Одна гривня 05 копійок")
        check("сума: розділювачі тисяч пробіл, ', ’, nbsp, вузький nbsp", Set(["1 250,50", "1'250,50", "1’250,50", "1\u{a0}250,50", "1\u{202f}250,50"].map { a($0) }) == ["Одна тисяча двісті п'ятдесят гривень 50 копійок"])
        check("сума: валюта грн, грн., ГРН, гривня/гривні/гривень, UAH, ₴ до і після числа", Set(["1250 грн", "1250 грн.", "1250 ГРН", "грн 1250", "₴1250", "1250 ₴", "UAH 1250", "1250 uah", "1250 гривень", "1250 гривні", "1250 гривня"].map { a($0) }) == ["Одна тисяча двісті п'ятдесят гривень 00 копійок"])
        check("сума: форми гривня/гривні/гривень (1, 2, 5, 11, 21, 22, 25, 101)", ["1": "гривня", "2": "гривні", "5": "гривень", "11": "гривень", "21": "гривня", "22": "гривні", "25": "гривень", "101": "гривня", "112": "гривень"].allSatisfy { (k, v) in a(k)?.contains(" " + v + " ") == true })
        check("сума: форми копійка/копійки/копійок (1, 2, 5, 11, 21)", ["0,01": "копійка", "0,02": "копійки", "0,05": "копійок", "0,11": "копійок", "0,21": "копійка"].allSatisfy { (k, v) in a(k)?.hasSuffix(" " + v) == true })
        check("сума: нуль, тисячі жіночого роду (одна, дві), мільйони чоловічого", a("0") == "Нуль гривень 00 копійок" && a("2000") == "Дві тисячі гривень 00 копійок" && a("21000") == "Двадцять одна тисяча гривень 00 копійок" && a("2000000") == "Два мільйони гривень 00 копійок")
        check("сума: до 999 трильйонів (15 цифр), 16 цифр — nil", a("1000000000000") == "Один трильйон гривень 00 копійок" && a("1000000000000000") == nil && a("999999999999999")?.hasPrefix("Дев'ятсот дев'яносто дев'ять трильйонів") == true)
        check("сума: слово з великої літери, апостроф ASCII (п'ять)", a("5") == "П'ять гривень 00 копійок")
        // неправильні значення
        let wrong = ["", "  ", "abc", "-5", "+5", "1,234", "1.505", "1 2345", "12 34", "1,", ".5", "1,5,5", "1e5", "№5", "5 грн 5", "1 000 00", "٣٤٥", "5,٣", "٣,5", "1000000000000000", "грн", "₴", "1 250,50 USD"]
        check("сума: неправильні значення → nil", wrong.allSatisfy { a($0) == nil }, wrong.filter { a($0) != nil }.joined(separator: " | "))
        check("сума: дві позначки валюти — обидві прибираються (як в оригіналі)", a("1250,50 грн грн") == "Одна тисяча двісті п'ятдесят гривень 50 копійок")
        check("сума: пробіли й переноси навколо обрізаються", a("\t 1250,50 \n") == "Одна тисяча двісті п'ятдесят гривень 50 копійок")
        // допоміжні
        check("numberToWords: приклади", TextTools.numberToWords(0, feminine: true) == "нуль" && TextTools.numberToWords(21, feminine: true) == "двадцять одна" && TextTools.numberToWords(21, feminine: false) == "двадцять один"
              && TextTools.numberToWords(1_001_001, feminine: false) == "один мільйон одна тисяча один" && TextTools.numberToWords(12_345, feminine: true) == "дванадцять тисяч триста сорок п'ять")
        check("form: 1, 2–4, 5–20 і хвости 11–14", TextTools.form(1, "а", "б", "в") == "а" && TextTools.form(3, "а", "б", "в") == "б" && TextTools.form(0, "а", "б", "в") == "в" && TextTools.form(111, "а", "б", "в") == "в" && TextTools.form(114, "а", "б", "в") == "в" && TextTools.form(122, "а", "б", "в") == "б")
    }
    // 17. Інструменти для виділеного тексту: логіка й захист (без системних викликів: підробне читання/запис, жодного вводу)
    do {
        func spin(_ t: Double) { settle(t) }
        final class FakeIO: SelectionIO {
            var pid: pid_t = 100, read: SelectionRead = .text(""), writeOK = true
            var reads = 0, aborts = 0, writes: [(String, String)] = []
            var onWrite: (() -> Void)?
            var duringRead: (() -> Void)?, hold: ((@escaping (SelectionRead) -> Void) -> Void)?
            func focus() -> SelectionFocus? { SelectionFocus(pid: pid, el: nil) }
            func read(_ done: @escaping (SelectionRead) -> Void) { reads += 1; if let h = hold { h(done); return }; duringRead?(); done(read) }
            func write(_ text: String, original: String, _ done: @escaping (Bool) -> Void) { writes.append((original, text)); onWrite?(); done(writeOK) }
            func abort() { aborts += 1 }
        }
        var front: String? = "com.example.allowed", secure = false
        var switched: [Bool] = [], switchOK = true // підробне перемикання розкладки: сама розкладка машини не чіпається
        func make(_ sel: SelectionRead) -> (Monitor, FakeIO, SelectionTools) {
            let m = fresh(); m.frontBundleID = { front }; m.excluded = ExcludedApps(["com.example.excluded"])
            let io = FakeIO(); io.read = sel
            let t = SelectionTools(monitor: m, io: io); t.isSecure = { secure }
            t.switchLayout = { switched.append($0); return switchOK }
            return (m, io, t)
        }
        func run(_ tool: TextTool, _ sel: SelectionRead, menu: Bool = true, setup: ((Monitor, FakeIO) -> Void)? = nil) -> (Outcome?, FakeIO, [String], Monitor) {
            front = "com.example.allowed"; secure = false; switched = []
            let (m, io, t) = make(sel); setup?(m, io)
            var out: Outcome?, notes: [String] = []
            t.onNotify = { title, _ in notes.append(title) }
            t.run(tool, viaMenu: menu) { out = $0 }
            return (out, io, notes, m)
        }
        // а) успішні операції: Windows-приклади
        var r = run(.translit, .text("Шевченко Олександр"))
        check("виділене: транслітерація — заміна «Shevchenko Oleksandr»", r.0 == .done && r.1.writes.count == 1 && r.1.writes[0].0 == "Шевченко Олександр" && r.1.writes[0].1 == "Shevchenko Oleksandr" && r.2.isEmpty)
        r = run(.amount, .text("1250,50"))
        check("виділене: сума прописом", r.0 == .done && r.1.writes.first?.1 == "Одна тисяча двісті п'ятдесят гривень 50 копійок")
        r = run(.cycleCase, .text("привіт світе"))
        check("виділене: регістр по колу (меню): малі → ВЕЛИКІ", r.0 == .done && r.1.writes.first?.1 == "ПРИВІТ СВІТЕ")
        // б) нічого робити: повідомлення, запису немає, буфер відновлюється (abort)
        r = run(.translit, .text("hello world"))
        check("виділене: транслітерація без кирилиці — без заміни, повідомлення Windows, abort", r.0 == .unchanged && r.1.writes.isEmpty && r.1.aborts == 1 && r.2 == ["Виділіть текст українською"])
        r = run(.amount, .text("не число"))
        check("виділене: сума з нечислом — без заміни, повідомлення", r.0 == .unchanged && r.1.writes.isEmpty && r.2 == ["Виділіть суму числом"])
        r = run(.cycleCase, .text("123"))
        check("виділене: регістр без літер — без заміни, повідомлення", r.0 == .unchanged && r.1.writes.isEmpty && r.2 == ["Виділіть текст"])
        r = run(.cycleCase, .text("   "))
        check("виділене: лише пробіли — без заміни", r.0 == .unchanged && r.1.writes.isEmpty)
        r = run(.translit, .empty)
        check("виділене: нічого не виділено — повідомлення, без запису", r.0 == .noSelection && r.1.writes.isEmpty && r.2 == ["Виділіть текст українською"] && r.1.aborts == 1)
        r = run(.translit, .unavailable)
        check("виділене: прочитати не вдалось — блок без повідомлення і без запису", r.0 == .blocked("виділене недоступне") && r.1.writes.isEmpty && r.2.isEmpty)
        r = run(.translit, .text(String(repeating: "а", count: SelectionTools.maxLength + 1)))
        check("виділене: надто довге виділення не чіпаємо", r.0 == .blocked("надто довге виділення") && r.1.writes.isEmpty)
        r = run(.translit, .text("Привіт")) { _, io in io.writeOK = false }
        check("виділене: невдалий запис → failed", r.0 == .failed)
        // в) захист до читання
        r = run(.translit, .text("Привіт")) { m, _ in m.paused = true }
        check("виділене: пауза — нічого не читаємо й не пишемо", r.0 == .blocked("пауза") && r.1.reads == 0 && r.1.writes.isEmpty)
        r = run(.translit, .text("Привіт")) { m, _ in front = "com.example.excluded" }
        check("виділене: програма-виняток — нічого не читаємо й не пишемо", r.0 == .blocked("програма-виняток") && r.1.reads == 0 && r.1.writes.isEmpty)
        front = "com.example.allowed"
        do { front = "com.example.allowed"; secure = true
            let (_, io, t) = make(.text("Привіт")); var out: Outcome?; t.isSecure = { true }; t.run(.translit, viaMenu: true) { out = $0 }
            check("виділене: поле пароля / Secure Input — нічого не читаємо й не пишемо", out == .blocked("поле пароля") && io.reads == 0 && io.writes.isEmpty); secure = false }
        // г) захист між читанням і записом
        r = run(.translit, .text("Привіт")) { _, io in io.duringRead = { io.pid = 200 } }
        check("виділене: фокус змінився між читанням і записом — запису немає, abort", r.0 == .blocked("умови змінились") && r.1.writes.isEmpty && r.1.aborts == 1)
        r = run(.translit, .text("Привіт")) { _, io in io.duringRead = { front = "com.example.excluded" } }
        check("виділене: програма стала виключеною між читанням і записом — запису немає", r.0 == .blocked("умови змінились") && r.1.writes.isEmpty)
        front = "com.example.allowed"
        r = run(.translit, .text("Привіт")) { m, io in io.duringRead = { m.paused = true } }
        check("виділене: пауза між читанням і записом — запису немає", r.0 == .blocked("умови змінились") && r.1.writes.isEmpty)
        r = run(.translit, .text("Привіт")) { _, io in io.duringRead = { secure = true } }
        check("виділене: поле пароля між читанням і записом — запису немає", r.0 == .blocked("умови змінились") && r.1.writes.isEmpty)
        secure = false
        // д) одночасні запуски
        do { front = "com.example.allowed"
            let (_, io, t) = make(.text("Привіт")); var held: ((SelectionRead) -> Void)?; io.hold = { held = $0 }
            var o1: Outcome?, o2: Outcome?
            t.run(.translit, viaMenu: true) { o1 = $0 }; t.run(.translit, viaMenu: true) { o2 = $0 }
            check("виділене: другий запуск під час першого → busy", o2 == .busy && t.busy && o1 == nil)
            held?(.text("Привіт"))
            check("виділене: після завершення перший виконано, знову вільно", o1 == .done && !t.busy && io.writes.count == 1) }
        // е) після заміни слово Monitor скидається
        do { front = "com.example.allowed"
            let (m, io, t) = make(.text("Привіт")); _ = io
            if let en = layouts.en { m.primeWord(codes: [4, 14, 37, 37, 31], layout: en)
                let before = m.cycleWordCase() // слово є, але dryRun не задано: перевіряємо лише скидання нижче
                _ = before }
            var out: Outcome?; t.run(.translit, viaMenu: true) { out = $0 }
            check("виділене: після заміни слово Monitor скинуто (resetAll)", out == .done && !m.cycleWordCase()) }
        // є) регістр по колу для щойно набраного слова (гаряча клавіша) і гарячі клавіші, що не скидають слово
        if let en = layouts.en {
            front = "com.example.allowed"
            func prime(trailingSpace: Bool = false) -> (Monitor, () -> [(Int, String)], SelectionTools) {
                let (m, io, t) = make(.text("мама")); _ = io
                m.autoMode = false; m.autoReplace = false
                var got: [(Int, String)] = []; m.dryRun = { got.append(($0, $1)) }
                m.primeWord(codes: [4, 14, 37, 37, 31], layout: en) // h e l l o
                if trailingSpace { m.handle(.keyDown, CGEvent(keyboardEventSource: nil, virtualKey: 49, keyDown: true)!) }
                return (m, { got }, t)
            }
            var (m, got, t) = prime()
            var o: Outcome?; t.run(.cycleCase, viaMenu: false) { o = $0 }
            check("слово: гаряча клавіша одразу після слова — «hello» → «HELLO», без читання виділеного", o == .word && got().last?.0 == 5 && got().last?.1 == "HELLO")
            t.run(.cycleCase, viaMenu: false) { o = $0 }; let second = got().last
            t.run(.cycleCase, viaMenu: false) { o = $0 }; let third = got().last
            check("слово: цикл продовжується — «HELLO» → «Hello» → «hello»", second?.1 == "Hello" && third?.1 == "hello" && got().count == 3)
            (m, got, t) = prime(trailingSpace: true)
            t.run(.cycleCase, viaMenu: false) { o = $0 }
            check("слово: пробіл після слова стирається й повертається", o == .word && got().last?.0 == 6 && got().last?.1 == "HELLO ")
            (m, got, t) = prime()
            let ioM = (t.io as! FakeIO); ioM.read = .text("мама")
            t.run(.cycleCase, viaMenu: true) { o = $0 }
            check("слово: з меню слово не чіпаємо — працює виділений текст", o == .done && got().isEmpty && ioM.writes.first?.1 == "МАМА")
            (m, got, t) = prime(); m.paused = true
            check("слово: пауза — не змінюємо", !m.cycleWordCase() && got().isEmpty)
            (m, got, t) = prime(); front = "com.example.excluded"
            check("слово: програма-виняток — не змінюємо", !m.cycleWordCase() && got().isEmpty); front = "com.example.allowed"
            // гаряча клавіша ⌃⌥ не скидає слово, інша комбінація — скидає
            func chord(_ code: CGKeyCode, _ f: CGEventFlags) -> CGEvent { let e = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: true)!; e.flags = f; return e }
            (m, got, t) = prime(); m.ownHotkeyCodes = [15]
            m.handle(.keyDown, chord(15, [.maskControl, .maskAlternate]))
            check("слово: ⌃⌥ + зареєстрована клавіша не скидає слово", m.cycleWordCase() && got().last?.1 == "HELLO")
            (m, got, t) = prime(); m.ownHotkeyCodes = [15]
            m.handle(.keyDown, chord(8, [.maskControl, .maskAlternate]))
            check("слово: інша ⌃⌥-комбінація скидає слово", !m.cycleWordCase())
            (m, got, t) = prime(); m.ownHotkeyCodes = []
            m.handle(.keyDown, chord(15, [.maskControl, .maskAlternate]))
            check("слово: ⌃⌥ + незареєстрована клавіша (інструмент вимкнено) скидає слово", !m.cycleWordCase())
            (m, got, t) = prime(); m.ownHotkeyCodes = [15]
            m.handle(.keyDown, chord(15, [.maskControl, .maskAlternate, .maskCommand]))
            check("слово: з ⌘ це вже не наша клавіша — слово скидається", !m.cycleWordCase())
            // M5.5: ⌃⌥L — ручне виправлення через наявний manualConvert (слово → повтор назад → виділене)
            do {
                var waited = 0
                let ok: (Double, @escaping (Bool) -> Void) -> Void = { _, d in waited += 1; d(true) }
                (m, got, t) = prime(); m.ownHotkeyCodes = [37]
                m.handle(.keyDown, chord(37, [.maskControl, .maskAlternate]))
                HotkeyCenter.perform(.fixLayout, monitor: m, tools: t, waitReleased: ok)
                check("⌃⌥L: слово не псується натисканням і виправляється через manualConvert після відпускання модифікаторів", waited == 1 && got().count == 1 && got()[0].0 == 5 && got()[0].1 == "руддщ")
                m.handle(.keyDown, chord(37, [.maskControl, .maskAlternate]))
                HotkeyCenter.perform(.fixLayout, monitor: m, tools: t, waitReleased: ok)
                check("⌃⌥L: повторне виправлення повертає слово назад", got().count == 2 && got()[1].1 == "hello")
                (m, got, t) = prime(); m.ownHotkeyCodes = [37]
                HotkeyCenter.perform(.fixLayout, monitor: m, tools: t, waitReleased: { _, d in d(false) })
                check("⌃⌥L: модифікатори не відпущено вчасно — нічого не змінюємо", got().isEmpty)
                var calls = 0
                let (mm, _, tt) = make(.text("ghbdsn")); mm.onManualSelection = { calls += 1 }
                HotkeyCenter.perform(.fixLayout, monitor: mm, tools: tt, waitReleased: ok)
                check("⌃⌥L: без свіжого слова викликається виправлення виділеного", calls == 1)
                (m, got, t) = prime(); m.paused = true
                HotkeyCenter.perform(.fixLayout, monitor: m, tools: t, waitReleased: ok)
                check("⌃⌥L: пауза — нічого не робить", got().isEmpty)
                (m, got, t) = prime(); front = "com.example.excluded"
                HotkeyCenter.perform(.fixLayout, monitor: m, tools: t, waitReleased: ok)
                check("⌃⌥L: програма-виняток — нічого не робить", got().isEmpty); front = "com.example.allowed"
                (m, got, t) = prime(); calls = 0; m.onManualSelection = { calls += 1 }; m.paused = true
                HotkeyCenter.perform(.fixLayout, monitor: m, tools: t, waitReleased: ok)
                check("⌃⌥L: на паузі виділене не виправляється", calls == 0)
                // інші інструменти йдуть через SelectionTools, а не manualConvert
                let (m5, io5, t5) = make(.text("мама")); var tw = 0
                HotkeyCenter.perform(.cycleCase, monitor: m5, tools: t5, waitReleased: { _, d in tw += 1; d(true) })
                check("⌃⌥R (інший інструмент) не чекає модифікаторів і працює через SelectionTools", tw == 0 && io5.writes.first?.1 == "МАМА")
                // подвійне ⌃⌥L швидко не вважається подвійним Ctrl
                let (m6, g6, _) = prime(); m6.ownHotkeyCodes = [37]; var tm = 100.0; m6.clock = { tm }
                func fl(_ f: CGEventFlags) -> CGEvent { let e = CGEvent(source: nil)!; e.type = .flagsChanged; e.flags = f; return e }
                for _ in 0..<2 {
                    m6.handle(.flagsChanged, fl(.maskControl)); tm += 0.03; m6.handle(.flagsChanged, fl([.maskControl, .maskAlternate])); tm += 0.03
                    m6.handle(.keyDown, chord(37, [.maskControl, .maskAlternate])); tm += 0.03
                    m6.handle(.flagsChanged, fl(.maskControl)); tm += 0.03; m6.handle(.flagsChanged, fl([])); tm += 0.08
                }
                spin(0.05)
                check("⌃⌥L двічі поспіль не вважається подвійним Ctrl (виправлення лише від гарячої клавіші)", g6().isEmpty)
            }
        }
        // M5.5: реєстрація Carbon — дублікати, невдала зміна без втрати робочої комбінації, системні комбінації (локальні екземпляри, цифри 1–4)
        do {
            let A = HotkeyCenter(), B = HotkeyCenter()
            defer { A.unregisterAll(); B.unregisterAll() }
            check("реєстрація: чотири різні комбінації ⌃⌥ реєструються", A.set([(.translit, 49), (.amount, 50), (.cycleCase, 51), (.fixLayout, 52)]).isEmpty && TextTool.hotkeyTools.allSatisfy { A.registeredKey($0) != nil })
            A.unregisterAll()
            check("реєстрація: дубльована літера відхиляється, перша лишається", A.set([(.translit, 49), (.fixLayout, 49)]) == [.fixLayout] && A.registeredKey(.translit) == 49 && A.registeredKey(.fixLayout) == nil)
            check("реєстрація: чужа зайнята клавіша відхиляється системою (Carbon)", B.set([(.amount, 49)]) == [.amount] && B.registeredKey(.amount) == nil)
            check("реєстрація: недійсний код відхиляється", B.set([(.amount, 33)]) == [.amount])
            B.set([(.amount, 50)])
            let failed = A.set([(.translit, 50), (.fixLayout, 52)])
            check("зміна клавіші на зайняту: невдача, попередня робоча комбінація лишається", failed == [.translit] && A.registeredKey(.translit) == 49 && A.registeredKey(.fixLayout) == 52)
            check("після невдачі попередня комбінація досі зареєстрована (повторна реєстрація тієї ж літери — без помилки)", A.set([(.translit, 49), (.fixLayout, 52)]).isEmpty && B.set([(.cycleCase, 49)]) == [.cycleCase])
            check("зміна клавіші на вільну: нова діє, стара звільняється", A.set([(.translit, 53), (.fixLayout, 52)]).isEmpty && A.registeredKey(.translit) == 53 && B.set([(.cycleCase, 49)]).isEmpty)
            A.set([(.fixLayout, 52)])
            check("вимкнений інструмент знімається з реєстрації", A.registeredKey(.translit) == nil && A.registeredKey(.fixLayout) == 52)
            // apply(to:): ownHotkeyCodes — лише справді зареєстровані; пауза знімає все; вимкнений ⌃⌥L не реєструється
            let C = HotkeyCenter(); defer { C.unregisterAll() }
            let mc = fresh(); mc.toolKeys = TextToolKeys(translit: 54, amount: 55, cycleCase: 56, convert: 57)
            check("apply: усі чотири зареєстровано, ownHotkeyCodes містить код ⌃⌥L-клавіші", C.apply(to: mc).isEmpty && mc.ownHotkeyCodes.count == 4 && mc.ownHotkeyCodes.contains(TextToolKeys.keyCode(57)!))
            mc.hotkeyConvert = false; C.apply(to: mc)
            check("apply: вимкнена ⌃⌥L знімається, її код не в ownHotkeyCodes", C.registeredKey(.fixLayout) == nil && !mc.ownHotkeyCodes.contains(TextToolKeys.keyCode(57)!) && mc.ownHotkeyCodes.count == 3)
            mc.hotkeyConvert = true; mc.toolKeys.set(.fixLayout, 49); let blocker = HotkeyCenter(); defer { blocker.unregisterAll() }; blocker.set([(.amount, 49)])
            let f2 = C.apply(to: mc)
            check("apply: невдала зміна літери ⌃⌥L не втрачає попередню (ownHotkeyCodes без нової, але з робочими)", f2 == [.fixLayout] && C.registeredKey(.fixLayout) == nil && mc.ownHotkeyCodes.count == 3)
            mc.toolKeys.set(.fixLayout, 57); C.apply(to: mc); mc.toolKeys.set(.fixLayout, 49); C.apply(to: mc)
            check("apply: після успішної реєстрації невдала зміна зберігає робочу комбінацію", C.registeredKey(.fixLayout) == 57 && mc.ownHotkeyCodes.contains(TextToolKeys.keyCode(57)!) && !mc.ownHotkeyCodes.contains(TextToolKeys.keyCode(49)!))
            check("меню: після невдалої зміни показується фактично зареєстрована літера (9), а не налаштована (1)", C.shownLabel(.fixLayout, in: mc) == "9" && mc.toolKeys.label(.fixLayout) == "1")
            mc.paused = true; C.apply(to: mc)
            check("меню: коли нічого не зареєстровано, показується налаштована літера", C.shownLabel(.fixLayout, in: mc) == "1")
            check("apply: пауза знімає всі гарячі клавіші", mc.ownHotkeyCodes.isEmpty && TextTool.hotkeyTools.allSatisfy { C.registeredKey($0) == nil })
            // системні комбінації: стандартні ⌃⌥T/S/R/L не зайняті ввімкненими системними; перевірка справді бачить системні (⌃⌥ — не їх модифікатори, тож контроль: Cmd+Tab)
            check("системні комбінації: стандартні ⌃⌥T, ⌃⌥S, ⌃⌥R, ⌃⌥L не конфліктують із системними", TextTool.hotkeyTools.allSatisfy { !HotkeyCenter.systemConflict(keyCode: TextToolKeys.keyCode(TextToolKeys().key($0))!) })
            check("системні комбінації: перевірка бачить відомі системні (⌘Tab зайнято системою)", HotkeyCenter.systemConflict(keyCode: 48, modifiers: 256) || HotkeyCenter.systemConflict(keyCode: 48, modifiers: 768))
        }
        // з) ручне виправлення виділеного (fixLayout): напрямок, розкладка після заміни, захисти, пріоритет слова
        do {
            switched = []; switchOK = true
            r = run(.fixLayout, .text("ghbdsn"))
            check("виправити виділене: латиниця → кирилиця, розкладка → UA", r.0 == .done && r.1.writes.first?.1 == layouts.convertText("ghbdsn") && r.1.writes.first?.1 == "привіт" && switched == [true] && r.2.isEmpty)
            switched = []; r = run(.fixLayout, .text("руддщ"))
            check("виправити виділене: кирилиця → латиниця, розкладка → EN", r.0 == .done && r.1.writes.first?.1 == "hello" && switched == [false])
            switched = []; r = run(.fixLayout, .text("Ghbdsn, vbh!"))
            check("виправити виділене: регістр і розділові знаки зберігаються", r.0 == .done && r.1.writes.first?.1 == layouts.convertText("Ghbdsn, vbh!") && r.1.writes.first?.1.hasPrefix("Привіт") == true && switched == [true])
            // змішаний текст: напрямок за переважанням літер (єдине джерело — Layouts.convertDirected)
            switched = []; r = run(.fixLayout, .text("ghbdsn руд"))
            let d1 = layouts.convertDirected("ghbdsn руд")
            check("виправити виділене: змішаний текст — переважає латиниця → UA, кирилиця лишається", r.0 == .done && d1.toUa && r.1.writes.first?.1 == d1.text && switched == [d1.toUa] && r.1.writes.first?.1.hasSuffix("руд") == true)
            switched = []; r = run(.fixLayout, .text("hel привітик"))
            let d2 = layouts.convertDirected("hel привітик")
            check("виправити виділене: змішаний текст — переважає кирилиця → EN", r.0 == .done && !d2.toUa && switched == [false] && r.1.writes.first?.1 == d2.text)
            check("виправити виділене: напрямок і текст дає один виклик convertDirected (convertText — той самий результат)", layouts.convertText("ghbdsn") == layouts.convertDirected("ghbdsn").text && layouts.convertText("руддщ") == layouts.convertDirected("руддщ").text)
            // нічого міняти
            switched = []; r = run(.fixLayout, .text("12345 007"))
            check("виправити виділене: unchanged (лише цифри) — запису й перемикання немає, повідомлення мовчить", r.0 == .unchanged && r.1.writes.isEmpty && r.1.aborts == 1 && switched.isEmpty && r.2.isEmpty)
            r = run(.fixLayout, .text("   "))
            check("виправити виділене: лише пробіли — без запису", r.0 == .unchanged && r.1.writes.isEmpty && switched.isEmpty)
            r = run(.fixLayout, .empty)
            check("виправити виділене: порожнє виділення — noSelection, запису немає, abort, без повідомлення (як у Windows)", r.0 == .noSelection && r.1.writes.isEmpty && r.1.aborts == 1 && r.2.isEmpty && switched.isEmpty)
            r = run(.fixLayout, .unavailable)
            check("виправити виділене: прочитати не вдалось — блок", r.0 == .blocked("виділене недоступне") && r.1.writes.isEmpty && switched.isEmpty)
            r = run(.fixLayout, .text(String(repeating: "a", count: SelectionTools.maxLength + 1)))
            check("виправити виділене: ліміт 100 000 символів", r.0 == .blocked("надто довге виділення") && r.1.writes.isEmpty && switched.isEmpty)
            r = run(.fixLayout, .text(String(repeating: "a", count: SelectionTools.maxLength)))
            check("виправити виділене: рівно 100 000 символів дозволено", r.0 == .done && r.1.writes.count == 1)
            // захисти: ні читання, ні запису, ні перемикання
            switched = []
            r = run(.fixLayout, .text("ghbdsn")) { m, _ in m.paused = true }
            check("виправити виділене: пауза — нічого не читаємо, не пишемо, не перемикаємо", r.0 == .blocked("пауза") && r.1.reads == 0 && r.1.writes.isEmpty && switched.isEmpty)
            r = run(.fixLayout, .text("ghbdsn")) { _, _ in front = "com.example.excluded" }
            check("виправити виділене: програма-виняток — нічого не робимо", r.0 == .blocked("програма-виняток") && r.1.reads == 0 && r.1.writes.isEmpty && switched.isEmpty)
            front = "com.example.allowed"
            do { secure = true
                let (_, io, t) = make(.text("ghbdsn")); var out: Outcome?; t.isSecure = { true }; t.run(.fixLayout, viaMenu: true) { out = $0 }
                check("виправити виділене: поле пароля / Secure Input — нічого не робимо", out == .blocked("поле пароля") && io.reads == 0 && io.writes.isEmpty && switched.isEmpty); secure = false }
                // M6.2: автопауза (fullscreen) блокує інструменти виділеного тим самим механізмом, що й виключення
                for tool in [TextTool.fixLayout, .translit] {
                    let (m, io, t) = make(.text("ghbdsn")); m.setGameActive(true); t.isSecure = { false }; var o: Outcome?; t.run(tool, viaMenu: true) { o = $0 }
                    check("PauseInGames: автопауза блокує «\(tool.title)», нічого не читаємо й не пишемо", { if case .blocked = o { return true }; return false }() && io.reads == 0 && io.writes.isEmpty && switched.isEmpty)
                }
                // M6.1: захист справжніх полів паролів не залежить від SkipPasswords
                for tool in [TextTool.fixLayout, .translit, .amount, .cycleCase] {
                    let (m, io, t) = make(.text("ghbdsn")); m.skipPasswords = false; t.isSecure = { true }; var o: Outcome?; t.run(tool, viaMenu: true) { o = $0 }
                    check("SkipPasswords вимкнено: поле пароля / Secure Input блокує «\(tool.title)»", o == .blocked("поле пароля") && io.reads == 0 && io.writes.isEmpty && switched.isEmpty)
                }
                do { let (m, io, t) = make(.text("Qwe12rty")); m.skipPasswords = true; t.isSecure = { false }; var o: Outcome?; t.run(.fixLayout, viaMenu: true) { o = $0 }
                    var o2: Outcome?; let (m2, io2, t2) = make(.text("Qwe12rty")); m2.skipPasswords = false; t2.isSecure = { false }; t2.run(.fixLayout, viaMenu: true) { o2 = $0 }
                    check("SkipPasswords: виправлення виділеного не застосовує евристику (як ConvertSmart): однаковий результат", o == o2 && io.writes.count == io2.writes.count) }
            r = run(.fixLayout, .text("ghbdsn")) { _, io in io.duringRead = { io.pid = 200 } }
            check("виправити виділене: фокус змінився між читанням і записом — запису й перемикання немає", r.0 == .blocked("умови змінились") && r.1.writes.isEmpty && r.1.aborts == 1 && switched.isEmpty)
            r = run(.fixLayout, .text("ghbdsn")) { m, io in io.duringRead = { m.paused = true } }
            check("виправити виділене: пауза між читанням і записом — запису немає", r.0 == .blocked("умови змінились") && r.1.writes.isEmpty && switched.isEmpty)
            r = run(.fixLayout, .text("ghbdsn")) { _, io in io.duringRead = { front = "com.example.excluded" } }
            front = "com.example.allowed"
            check("виправити виділене: виняток між читанням і записом — запису немає", r.0 == .blocked("умови змінились") && r.1.writes.isEmpty && switched.isEmpty)
            r = run(.fixLayout, .text("ghbdsn")) { _, io in io.duringRead = { secure = true } }; secure = false
            check("виправити виділене: поле пароля між читанням і записом — запису немає", r.0 == .blocked("умови змінились") && r.1.writes.isEmpty && switched.isEmpty)
            // невдалий запис: розкладку не чіпаємо
            r = run(.fixLayout, .text("ghbdsn")) { _, io in io.writeOK = false }
            check("виправити виділене: запис не вдався → failed, розкладку не перемикаємо", r.0 == .failed && switched.isEmpty)
            // фокус змінився вже після запису, перед перемиканням: розкладку не чіпаємо, запису вдруге немає
            do { front = "com.example.allowed"
                let (_, io, t) = make(.text("ghbdsn")); var out: Outcome?
                final class Hop { var n = 0 }
                let hop = Hop(); io.onWrite = { io.pid = 300; hop.n += 1 }
                switched = []; t.run(.fixLayout, viaMenu: true) { out = $0 }
                check("виправити виділене: фокус змінився після запису — перемикання не виконується, запис один", out == .blocked("умови змінились") && switched.isEmpty && io.writes.count == 1 && hop.n == 1) }
            // перемкнути не вдалось: текст не пишемо вдруге
            switchOK = false; switched = []
            r = run(.fixLayout, .text("ghbdsn"))
            check("виправити виділене: перемикання не вдалось → switchFailed, запис лише один", r.0 == .switchFailed && r.1.writes.count == 1 && switched == [true])
            switchOK = true
            // інші інструменти розкладку не перемикають
            switched = []; r = run(.translit, .text("Привіт"))
            check("інші інструменти розкладку не перемикають", r.0 == .done && switched.isEmpty)
            // пріоритет слова й виділеного в manualConvert
            if let en = layouts.en {
                let ghbdsn: [UInt16] = [5, 4, 11, 2, 1, 45]
                func monitorWithWord(_ prime: Bool) -> (Monitor, () -> [(Int, String)], () -> Int) {
                    let m = fresh(); m.frontBundleID = { front }; m.excluded = ExcludedApps(["com.example.excluded"])
                    m.autoMode = false; m.autoReplace = false
                    var got: [(Int, String)] = [], calls = 0
                    m.dryRun = { got.append(($0, $1)) }
                    m.onManualSelection = { calls += 1 }
                    if prime { m.primeWord(codes: ghbdsn, layout: en) }
                    return (m, { got }, { calls })
                }
                front = "com.example.allowed"
                var (m, got, calls) = monitorWithWord(true); m.manualConvert()
                check("ручне виправлення: свіже слово має пріоритет — слово виправлено, виділене не читається", got().count == 1 && got()[0].1 == "привіт" && calls() == 0)
                m.manualConvert()
                check("ручне виправлення: повторне — слово повертається назад, виділене не читається", got().count == 2 && got()[1].1 == "ghbdsn" && calls() == 0)
                m.manualConvert()
                check("ручне виправлення: третє — знову «привіт»", got().count == 3 && got()[2].1 == "привіт" && calls() == 0)
                (m, got, calls) = monitorWithWord(false); m.manualConvert()
                check("ручне виправлення: слова немає — працює виділений текст (колбек)", got().isEmpty && calls() == 1)
                (m, got, calls) = monitorWithWord(true); m.paused = true; m.manualConvert()
                check("ручне виправлення: пауза — ні слово, ні виділене", got().isEmpty && calls() == 0)
                (m, got, calls) = monitorWithWord(false); front = "com.example.excluded"; m.manualConvert(); front = "com.example.allowed"
                check("ручне виправлення: виняток — ні слово, ні виділене", got().isEmpty && calls() == 0)
                // слово є, але після нього позначка миші/зміни програми скинула його: далі виділений текст
                (m, got, calls) = monitorWithWord(true); m.frontAppChanged(); m.manualConvert()
                check("ручне виправлення: після зміни програми слово скинуто — виділений текст", got().isEmpty && calls() == 1)
                // подвійний Shift з тим самим маршрутом
                func shiftEv(_ down: Bool) -> CGEvent { let e = CGEvent(source: nil)!; e.type = .flagsChanged; e.flags = down ? .maskShift : []; return e }
                (m, got, calls) = monitorWithWord(false)
                for d in [true, false, true, false] { m.handle(.flagsChanged, shiftEv(d)) }
                spin(0.05)
                check("ручне виправлення: подвійний Shift без слова викликає виправлення виділеного", calls() == 1 && got().isEmpty)
                // після виправлення виділеного слово скинуто: подвійний Shift вдруге знову читає виділене (не старе слово)
                let (m2, io2, t2) = make(.text("ghbdsn")); m2.onManualSelection = { t2.run(.fixLayout, viaMenu: false) }
                m2.primeWord(codes: ghbdsn, layout: en); _ = m2.cycleWordCase()
                var tick2 = 0.0; m2.clock = { tick2 } // після 1500 мс послідовне виправлення (M5.6) не діє: наступний виклик — знову виділене
                switched = []; t2.run(.fixLayout, viaMenu: false)
                tick2 = 5.0; m2.manualConvert()
                check("ручне виправлення: після заміни виділеного стан слова скинуто, наступний виклик (поза 1500 мс) — знову виділене", io2.writes.count == 2 && switched == [true, true])
            }
        }
        // ж) літери гарячих клавіш і налаштування
        check("гарячі клавіші: стандартні ⌃⌥T, ⌃⌥S, ⌃⌥R, ⌃⌥L", TextToolKeys().label(.fixLayout) == "L" && TextToolKeys.keyCode(76) == 37 && TextToolKeys().label(.translit) == "T" && TextToolKeys().label(.amount) == "S" && TextToolKeys().label(.cycleCase) == "R")
        check("гарячі клавіші: літери й цифри мають коди, інше — ні", TextToolKeys.keyCode(84) == 17 && TextToolKeys.keyCode(82) == 15 && TextToolKeys.keyCode(83) == 1 && TextToolKeys.keyCode(55) == 26 && TextToolKeys.keyCode(64) == nil && TextToolKeys.keyCode(97) == nil && TextToolKeys.keyCode(0) == nil)
        check("гарячі клавіші: усі літери A–Z і цифри 0–9 мають унікальні коди", Set((65...90).compactMap { TextToolKeys.keyCode($0) } + (48...57).compactMap { TextToolKeys.keyCode($0) }).count == 36)
        check("інструменти: повідомлення й назви як у Windows", TextTool.hotkeyTools.count == 4 && TextTool.selectionTools.count == 3 && !TextTool.selectionTools.contains(.fixLayout) && TextTool.allCases.count == 4 && !TextTool.fixLayout.notifies && TextTool.amount.failText == "Наприклад: 1250,50 або 1 250.50 грн." && TextTool.translit.failTitle == "Виділіть текст українською")
        do {
            let suite3 = TestDefaults.suite("selftest-tools-\(ProcessInfo.processInfo.processIdentifier)")
            let ud3 = UserDefaults(suiteName: suite3)!; ud3.removePersistentDomain(forName: suite3)
            defer { TestDefaults.remove(suite3) }
            let st3 = SettingsStore(defaults: ud3)
            let a = fresh()
            check("налаштування: гарячі клавіші за замовчуванням увімкнені, літери T S R", a.hotkeyTranslit && a.hotkeyAmount && a.hotkeyCase && a.toolKeys == TextToolKeys())
            a.hotkeyTranslit = false; a.hotkeyCase = false; a.toolKeys.set(.amount, 55); st3.save(from: a)
            let b = fresh(); st3.load(into: b)
            check("налаштування: вимкнені гарячі клавіші й змінена літера зберігаються", !b.hotkeyTranslit && b.hotkeyAmount && !b.hotkeyCase && b.toolKeys.amount == 55 && b.toolKeys.translit == 84)
            for (bad, name) in [(ud3, "TranslitKey")] { _ = bad; _ = name }
            ud3.set(33, forKey: "TranslitKey"); ud3.set("ab", forKey: "AmountKey"); ud3.set(true, forKey: "CaseKey")
            let c = fresh(); st3.load(into: c)
            check("налаштування: некоректні літери (знак, довгий текст, булів) → стандартні", c.toolKeys == TextToolKeys())
            ud3.set("r", forKey: "TranslitKey"); ud3.set(57, forKey: "AmountKey"); ud3.set(["x"], forKey: "CaseKey"); ud3.set(65.5, forKey: "HotkeyAmount")
            let d = fresh(); st3.load(into: d)
            // M5.5: HotkeyConvert / ConvertKey
            let e0 = fresh()
            check("налаштування: ⌃⌥L за замовчуванням увімкнена, літера L", e0.hotkeyConvert && e0.toolKeys.convert == 76 && SettingsStore.items.contains { $0.key == "HotkeyConvert" && $0.standard } && SettingsStore.toolKeyNames.contains { $0.1 == "ConvertKey" })
            e0.hotkeyConvert = false; e0.toolKeys.set(.fixLayout, 57); st3.save(from: e0)
            check("налаштування: у сховищі під іменами Windows (HotkeyConvert, ConvertKey)", ud3.object(forKey: "HotkeyConvert") as? Bool == false && (ud3.object(forKey: "ConvertKey") as? Int) == 57)
            let e1 = fresh(); st3.load(into: e1)
            check("налаштування: вимкнена ⌃⌥L і змінена літера відновлюються, інші літери не змінились", !e1.hotkeyConvert && e1.toolKeys.convert == 57 && e1.hotkeyTranslit)
            ud3.set("l", forKey: "ConvertKey"); let e2 = fresh(); st3.load(into: e2)
            check("налаштування: ConvertKey «l» → L", e2.toolKeys.convert == 76)
            for bad: Any in [33, "ab", true, ["x"], 65.5] { ud3.set(bad, forKey: "ConvertKey"); let e3 = fresh(); st3.load(into: e3); if e3.toolKeys.convert != 76 { check("налаштування: некоректний ConvertKey → L", false) } }
            check("налаштування: некоректний ConvertKey (знак, довгий текст, булів, масив, дріб) → L", true)
            ud3.set(5, forKey: "HotkeyConvert"); let e4 = fresh(); st3.load(into: e4)
            check("налаштування: пошкоджений HotkeyConvert → увімкнено", e4.hotkeyConvert)
            st3.reset()
            check("налаштування: reset прибирає HotkeyConvert і ConvertKey", ud3.object(forKey: "HotkeyConvert") == nil && ud3.object(forKey: "ConvertKey") == nil)
            check("налаштування: літера малою, число, масив, дріб — «r» → R, 57 → 9, решта стандартні", d.toolKeys.translit == 82 && d.toolKeys.amount == 57 && d.toolKeys.cycleCase == 82 && d.hotkeyAmount)
        }
        // з) буфер обміну: повна резервна копія й відновлення (на приватному буфері, справжній не чіпаємо)
        do {
            let pb = NSPasteboard(name: NSPasteboard.Name("ua.uaswitch.mac.selftest-pb-\(ProcessInfo.processInfo.processIdentifier)"))
            defer { pb.releaseGlobally() }
            pb.clearContents()
            let i1 = NSPasteboardItem(); i1.setString("перший", forType: .string); i1.setData(Data([1, 2, 3]), forType: NSPasteboard.PasteboardType("ua.test.custom"))
            let i2 = NSPasteboardItem(); i2.setString("другий", forType: .string)
            pb.writeObjects([i1, i2])
            let bk = PasteboardBackup(pb)
            pb.clearContents(); pb.setString("тимчасове", forType: .string)
            bk.restore(to: pb)
            let back = pb.pasteboardItems ?? []
            check("буфер: відновлення повертає елементи, типи й дані", back.count == 2 && back[0].string(forType: .string) == "перший" && back[0].data(forType: NSPasteboard.PasteboardType("ua.test.custom")) == Data([1, 2, 3]) && back[1].string(forType: .string) == "другий")
            pb.clearContents()
            PasteboardBackup(pb).restore(to: pb)
            check("буфер: порожній буфер відновлюється порожнім", (pb.pasteboardItems ?? []).isEmpty)
        }
        check("буфер: копіювання цілого рядка без виділення (VS Code) розпізнається", SystemSelectionIO.isWholeLineCopy("рядок\n") && !SystemSelectionIO.isWholeLineCopy("рядок") && !SystemSelectionIO.isWholeLineCopy("а\nб\n") && !SystemSelectionIO.isWholeLineCopy("\n\n"))
    }
    // 18. Послідовне виправлення ліворуч (M5.6, ExtendBackward): підробне текстове поле, жодного вводу й системних викликів
    do {
        final class FieldIO: SelectionIO {
            var text: NSString, sel: NSRange
            var pid: pid_t = 100, win: pid_t = 1, field: pid_t = 2
            var ax = true, misselect = false, writeOK = true, holdSelect = false
            var writes: [(String, String)] = [], collapses = 0, aborts = 0, extendCalls = 0
            init(_ t: String, selecting s: String) { text = t as NSString; sel = text.range(of: s, options: .backwards) }
            func focus() -> SelectionFocus? { SelectionFocus(pid: pid, el: AXUIElementCreateApplication(field), win: AXUIElementCreateApplication(win)) }
            func read(_ done: @escaping (SelectionRead) -> Void) { done(sel.length == 0 ? .empty : .text(text.substring(with: sel))) }
            func write(_ t: String, original: String, _ done: @escaping (Bool) -> Void) {
                writes.append((original, t))
                guard writeOK, sel.length > 0, text.substring(with: sel) == original else { done(false); return }
                text = text.replacingCharacters(in: sel, with: t) as NSString; sel = NSRange(location: sel.location + (t as NSString).length, length: 0); done(true)
            }
            func abort() { aborts += 1 }
            func caretPosition() -> Int? { ax && sel.length == 0 ? sel.location : nil }
            func extendLeft(tail: String, caret: Int?, _ done: @escaping (ExtendRead) -> Void) {
                extendCalls += 1
                if ax, let c = caret {
                    if sel.length > 0 { done(.notCollapsed); return }
                    let tl = (tail as NSString).length
                    guard sel.location == c, c >= tl, text.substring(with: NSRange(location: c - tl, length: tl)) == tail else { done(.failed); return }
                    let s = SystemSelectionIO.wordStart(before: c - tl, in: text)
                    guard s < c - tl else { done(.failed); return }
                    sel = NSRange(location: s, length: c - s); done(.text(text.substring(with: sel))); return
                }
                guard caret == nil, sel.length == 0 else { done(.failed); return }
                if misselect { collapses += 1; done(.failed); return } // як справжній: не те виділення → зняти й відмовитись
                let c = sel.location, tl = (tail as NSString).length
                guard c >= tl else { done(.failed); return }
                let s = SystemSelectionIO.wordStart(before: c - tl, in: text)
                guard s < c - tl else { collapses += 1; done(.failed); return }
                sel = NSRange(location: s, length: c - s); done(.text(text.substring(with: sel)))
            }
            func collapseSelection(caret: Int?) { collapses += 1; sel = NSRange(location: sel.location + sel.length, length: 0) }
        }
        /// Обгортка: після успішного виділення виконує дію (імітує зміну фокуса між виділенням і записом)
        final class WrapIO: SelectionIO {
            let inner: FieldIO, afterSelect: () -> Void
            init(_ i: FieldIO, _ a: @escaping () -> Void) { inner = i; afterSelect = a }
            func focus() -> SelectionFocus? { inner.focus() }
            func read(_ d: @escaping (SelectionRead) -> Void) { inner.read(d) }
            func write(_ t: String, original: String, _ d: @escaping (Bool) -> Void) { inner.write(t, original: original, d) }
            func abort() { inner.abort() }
            func caretPosition() -> Int? { inner.caretPosition() }
            func extendLeft(tail: String, caret: Int?, _ d: @escaping (ExtendRead) -> Void) { inner.extendLeft(tail: tail, caret: caret) { [self] r in afterSelect(); d(r) } }
            func collapseSelection(caret: Int?) { inner.collapseSelection(caret: caret) }
        }
        var now = 10.0, front: String? = "com.example.allowed", secure = false
        var switched: [Bool] = []
        func conv(_ s: String) -> String { layouts.convertDirected(s).text }
        func make(_ text: String, _ select: String) -> (Monitor, FieldIO, SelectionTools) {
            front = "com.example.allowed"; secure = false; switched = []; now = 10.0
            let m = fresh(); m.frontBundleID = { front }; m.excluded = ExcludedApps(["com.example.excluded"]); m.clock = { now }
            let io = FieldIO(text, selecting: select)
            let t = SelectionTools(monitor: m, io: io); t.isSecure = { secure }; t.switchLayout = { switched.append($0); return true }
            return (m, io, t)
        }
        @discardableResult func go(_ t: SelectionTools, menu: Bool = false) -> Outcome? { var o: Outcome?; t.run(.fixLayout, viaMenu: menu) { o = $0 }; return o }
        func keyEv(_ code: CGKeyCode, _ flags: CGEventFlags = []) -> CGEvent { let e = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: true)!; e.flags = flags; return e }
        let full = "ghbdsn vbh ntrcn", want = conv("ghbdsn") + " " + conv("vbh") + " " + conv("ntrcn")
        // M8.2: сигнал — лише за розширення; перше виправлення виділеного (`ConvertSelection`) мовчить
        do {
            let (m, _, t) = make(full, "ntrcn")
            var events = 0; m.onCorrected = { _ in events += 1 }
            let o1 = go(t), first = events
            now = 10.4; let o2 = go(t)
            check("M8.2: виправлення виділеного без події, розширення ліворуч — одна подія", o1 == .done && first == 0 && o2 == .extended && events == 1, "\(first) → \(events)")
        }
        // а) послідовність із трьох слів
        do {
            let (_, io, t) = make(full, "ntrcn")
            let o1 = go(t)
            check("M5.6: перше виправлення виділеного — як раніше (done, одне слово, розкладка перемкнута)", o1 == .done && io.text as String == "ghbdsn vbh " + conv("ntrcn") && switched == [true] && t.extend?.tail == conv("ntrcn"))
            now = 10.4; let o2 = go(t)
            check("M5.6: другий тригер розширює на одне слово ліворуч", o2 == .extended && io.text as String == "ghbdsn " + conv("vbh") + " " + conv("ntrcn"))
            check("M5.6: у запис пішла лише нова частина; виправлений хвіст не конвертувався вдруге", io.writes.count == 2 && io.writes[1].0 == "vbh " + conv("ntrcn") && io.writes[1].1 == conv("vbh") + " " + conv("ntrcn"))
            check("M5.6: розкладку при розширенні не перемикаємо вдруге", switched == [true])
            now = 10.9; let o3 = go(t)
            check("M5.6: третій тригер продовжує розширення, текст виправлено цілком", o3 == .extended && io.text as String == want && io.writes.count == 3)
            now = 11.2; let o4 = go(t)
            check("M5.6: ліворуч слів немає — зупинка без запису, виділення знято, стан очищено", o4 == .blocked("виділення зсунулося не так, як очікували") && io.text as String == want && io.writes.count == 3 && t.extend == nil && io.sel.length == 0)
            now = 11.3; let o5 = go(t)
            check("M5.6: після зупинки наступний тригер — звичайний (немає виділення → noSelection), текст не чіпаємо", o5 == .noSelection && io.text as String == want && io.writes.count == 3)
        }
        // б) межі 1500 мс (від завершення попереднього виправлення; ціле число мс, нестрого, як у Windows)
        for (dt, ok, label) in [(1.499, true, "1499"), (1.5, true, "1500"), (1.501, false, "1501"), (3.0, false, "3000")] {
            let (_, io, t) = make(full, "ntrcn"); go(t); now = 10.0 + dt
            let o = go(t)
            check("M5.6: межа \(label) мс — \(ok ? "розширює" : "не розширює")", ok ? (o == .extended && io.writes.count == 2) : (o == .noSelection && io.writes.count == 1 && t.extend == nil))
        }
        do { let (_, io, t) = make(full, "ntrcn"); go(t); now = 9.0
            check("M5.6: годинник ішов назад — розширення не виконується", go(t) == .noSelection && io.writes.count == 1) }
        // в) зміна фокуса, вікна, поля, програми
        for (what, change) in [("програма (pid)", { (io: FieldIO) in io.pid = 200 }), ("вікно", { io in io.win = 7 }), ("текстове поле", { io in io.field = 9 })] as [(String, (FieldIO) -> Void)] {
            let (_, io, t) = make(full, "ntrcn"); go(t); change(io); now = 10.2
            check("M5.6: змінилось \(what) — розширення не виконується, текст не чіпаємо", go(t) == .noSelection && io.text as String == "ghbdsn vbh " + conv("ntrcn") && io.writes.count == 1 && io.extendCalls == 0 && t.extend == nil)
        }
        do { let (_, io, t) = make(full, "ntrcn"); go(t); front = "com.example.other"; now = 10.2
            check("M5.6: змінилась активна програма (bundle id) — розширення не виконується", go(t) == .noSelection && io.extendCalls == 0) }
        // г) зміна тексту в полі
        do { let (_, io, t) = make(full, "ntrcn"); go(t)
            io.text = "ghbdsn vbh інше" as NSString; io.sel = NSRange(location: io.text.length, length: 0); now = 10.2
            let o = go(t)
            check("M5.6: хвіст у полі змінився — зупинка без запису, текст незмінний", o == .blocked("виділення зсунулося не так, як очікували") && io.text as String == "ghbdsn vbh інше" && io.writes.count == 1 && t.extend == nil) }
        do { let (_, io, t) = make(full, "ntrcn"); go(t); io.sel = NSRange(location: 3, length: 0); now = 10.2
            check("M5.6: каретка не там, де очікували — зупинка без запису", go(t) == .blocked("виділення зсунулося не так, як очікували") && io.writes.count == 1 && io.text as String == "ghbdsn vbh " + conv("ntrcn")) }
        do { let (_, io, t) = make(full, "ntrcn"); go(t); io.sel = NSRange(location: 0, length: 6); now = 10.2
            let o = go(t)
            check("M5.6: людина виділила своє — це звичайне виправлення виділеного, а не розширення", o == .done && io.text as String == conv("ghbdsn") + " vbh " + conv("ntrcn")) }
        // д) нове натискання, клік, пауза, виняток, Secure Input
        do { let (m, io, t) = make(full, "ntrcn"); go(t); m.handle(.keyDown, keyEv(0)); now = 10.2
            check("M5.6: нове натискання клавіші обриває послідовність", go(t) == .noSelection && io.extendCalls == 0 && io.writes.count == 1) }
        do { let (m, io, t) = make(full, "ntrcn"); go(t); m.handle(.leftMouseDown, CGEvent(mouseEventSource: nil, mouseType: .leftMouseDown, mouseCursorPosition: .zero, mouseButton: .left)!); now = 10.2
            check("M5.6: клік мишею обриває послідовність", go(t) == .noSelection && io.extendCalls == 0) }
        do { let (m, io, t) = make(full, "ntrcn"); m.ownHotkeyCodes = [37]; go(t); m.handle(.keyDown, keyEv(37, [.maskControl, .maskAlternate])); now = 10.2
            check("M5.6: сама гаряча клавіша ⌃⌥L послідовність не обриває", go(t) == .extended && io.writes.count == 2) }
        do { let (m, io, t) = make(full, "ntrcn"); go(t); m.paused = true; now = 10.2
            check("M5.6: пауза — розширення блоковано, стан очищено", go(t) == .blocked("пауза") && io.extendCalls == 0 && t.extend == nil); m.paused = false
            check("M5.6: після паузи розширення не відновлюється", go(t) == .noSelection) }
        do { let (_, io, t) = make(full, "ntrcn"); go(t); front = "com.example.excluded"; now = 10.2
            check("M5.6: програма-виняток — розширення блоковано", go(t) == .blocked("програма-виняток") && io.extendCalls == 0 && t.extend == nil) }
        do { let (_, io, t) = make(full, "ntrcn"); go(t); secure = true; now = 10.2
            check("M5.6: Secure Input / поле пароля — розширення блоковано", go(t) == .blocked("поле пароля") && io.extendCalls == 0 && t.extend == nil) }
        do { let (m, io, t) = make(full, "ntrcn"); go(t); now = 10.2
            let o = { var o: Outcome?; t.run(.fixLayout, viaMenu: true) { o = $0 }; return o }()
            _ = m
            check("M5.6: запуск з меню не розширює (меню — окремий виклик, не повтор)", o == .noSelection && io.extendCalls == 0) }
        do { let (_, io, t) = make(full, "ntrcn"); go(t); now = 10.2
            var o: Outcome?; t.run(.translit, viaMenu: true) { o = $0 }
            check("M5.6: інший інструмент скидає послідовність", t.extend == nil && o != nil && io.extendCalls == 0) }
        // е) захисні сценарії
        do { let (_, io, t) = make(full, "ntrcn"); go(t); io.writeOK = false; now = 10.2
            check("M5.6: невдалий запис при розширенні → failed, стан очищено, текст незмінний", go(t) == .failed && t.extend == nil && io.text as String == "ghbdsn vbh " + conv("ntrcn")) }
        do { // вже правильний текст зліва (напрямок протилежний) не псуємо
            let (_, io, t) = make("привіт ntrcn", "ntrcn"); go(t); now = 10.2
            let o = go(t)
            check("M5.6: ліворуч уже кирилиця — не конвертуємо у зворотний бік, зупинка, виділення знято", o == .unchanged && io.text as String == "привіт " + conv("ntrcn") && io.writes.count == 1 && io.sel.length == 0 && t.extend == nil) }
        do { let (_, io, t) = make("123 ntrcn", "ntrcn"); go(t); now = 10.2
            check("M5.6: ліворуч лише цифри (без змін) — зупинка без запису", go(t) == .unchanged && io.writes.count == 1 && t.extend == nil && io.sel.length == 0) }
        do { // тримається пауза/зміна фокуса під час виділення
            let (_, io, t) = make(full, "ntrcn"); go(t); now = 10.2
            let orig = io.text as String
            // фокус змінюється після виділення, до запису: запис не виконується
            final class Hop: @unchecked Sendable { var fire: (() -> Void)? }
            let hop = Hop(); hop.fire = { io.pid = 300 }
            let wrapped = WrapIO(io) { hop.fire?() }
            t.io = wrapped
            check("M5.6: фокус змінився між виділенням і записом — запису немає, виділення знято", go(t) == .blocked("умови змінились") && io.text as String == orig && io.writes.count == 1 && io.collapses == 1)
        }
        // є) резервний шлях (немає AX-діапазону): перевірка виділення, знімання при невідповідності
        do { let (_, io, t) = make(full, "ntrcn"); io.ax = false; go(t)
            check("M5.6: без AX стан без каретки (резервний шлях)", t.extend != nil && t.extend?.caret == nil); now = 10.2
            check("M5.6: резервний шлях (Option+Shift+Left) розширює, коли виділення перевірено", go(t) == .extended && io.text as String == "ghbdsn " + conv("vbh") + " " + conv("ntrcn")) }
        do { let (_, io, t) = make(full, "ntrcn"); io.ax = false; go(t); io.misselect = true; now = 10.2
            let o = go(t)
            check("M5.6: резервний шлях: невдале виділення — відмова, виділення знято, текст і буфер не змінено", o == .blocked("виділення зсунулося не так, як очікували") && io.text as String == "ghbdsn vbh " + conv("ntrcn") && io.collapses == 1 && io.writes.count == 1 && io.aborts >= 1 && t.extend == nil) }
        // ж) регресія ручних тригерів: слово має пріоритет; без слова — виділене, потім розширення
        do { let (m, io, t) = make(full, "ntrcn")
            var words = 0; m.dryRun = { _, _ in words += 1 }
            m.onManualSelection = { t.run(.fixLayout, viaMenu: false) }
            m.manualConvert()
            check("M5.6: manualConvert без слова → виправлення виділеного (спільний шлях Shift/Ctrl/⌃⌥L)", io.text as String == "ghbdsn vbh " + conv("ntrcn") && t.extend != nil)
            now = 10.3; m.manualConvert()
            check("M5.6: повторний manualConvert у межах 1500 мс → розширення", io.text as String == "ghbdsn " + conv("vbh") + " " + conv("ntrcn")) }
        do { let (m, _, t) = make(full, "ntrcn"); var sel = 0
            m.onManualSelection = { sel += 1; t.run(.fixLayout, viaMenu: false) }
            m.paused = true; m.manualConvert()
            check("M5.6: пауза — manualConvert нічого не запускає", sel == 0 && t.extend == nil) }
    }
    // M6.4: FixOtherCyrillic і FixUaInRu (TryOtherCyrillic). Розкладки RU/BE — справжні встановлені в системі (навіть вимкнені);
    // нічого не вмикається й не перемикається: поточну розкладку й перемикання підмінено, друк — через dryRun.
    do {
        func spin(_ t: Double) { settle(t) }
        let realLayout = layouts.current()?.id
        let data = FileManager.default.temporaryDirectory.appendingPathComponent("uaswitch-selftest-m64-\(ProcessInfo.processInfo.processIdentifier)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: data) }
        func src(_ n: String) -> Layouts.Source? { Layouts.installed("com.apple.keylayout." + n) }
        let ua = layouts.ua!, us = layouts.en!
        /// Коди клавіш за тим, що вони дають у розкладці `l` (для «набору» конкретного тексту саме в ній).
        func codes(_ text: String, _ l: Layouts.Source) -> [UInt16]? {
            var out: [UInt16] = []
            for ch in text { guard let k = Layouts.charKeys.first(where: { layouts.char(key: $0, shift: false, caps: false, in: l) == ch }) else { return nil }; out.append(k) }
            return out
        }
        func read(_ ks: [UInt16], _ l: Layouts.Source) -> String { String(ks.compactMap { layouts.char(key: $0, shift: false, caps: false, in: l) }) }
        check("M6.4: російський список завантажено (ru.txt.gz)", detector.hasRussianList && detector.isRussianWord("стороны") && detector.isRussianWord("Этот") && !detector.isRussianWord("привыт"))

        func decide(_ ru: String, _ u: String, _ e: String, other: Bool = true, uaInRu: Bool = true, excepted: Bool = false) -> OtherCyrillic.Target? {
            OtherCyrillic.decide(ru: ru, ua: u, en: e, fixOther: other, fixUaInRu: uaInRu, detector: detector, excepted: { _ in excepted })
        }
        check("M6.4: руддщ → англійська", decide("руддщ", "руддщ", "hello") == .en)
        check("M6.4: привыт → українська", decide("привыт", "привіт", "ghbdsn") == .ua)
        check("M6.4: хвостовий розділовий знак не заважає", decide("привыт,", "привіт,", "ghbdsn,") == .ua)
        check("M6.4: FixUaInRu вимкнено — привыт не чіпаємо", decide("привыт", "привіт", "ghbdsn", uaInRu: false) == nil)
        check("M6.4: FixOtherCyrillic вимкнено — руддщ не чіпаємо, привыт працює", decide("руддщ", "руддщ", "hello", other: false) == nil && decide("привыт", "привіт", "ghbdsn", other: false) == .ua)
        check("M6.4: обидва вимкнені", decide("руддщ", "руддщ", "hello", other: false, uaInRu: false) == nil)
        check("M6.4: коротше 3 символів", decide("шы", "ші", "is") == nil)
        check("M6.4: слово-виняток", decide("привыт", "привіт", "ghbdsn", excepted: true) == nil && decide("руддщ", "руддщ", "hello", excepted: true) == nil)
        check("M6.4: схоже на пароль", decide("руддщ1", "руддщ1", "hello1") == nil && decide("ру@дщ", "ру@дщ", "he@lo") == nil)
        check("M6.4: без ы/э/ъ/ё українське не вгадуємо", decide("привт", "привіт", "ghbdn") != .ua)

        for name in ["Russian", "RussianWin", "Russian-Phonetic", "Byelorussian"] {
            guard let l = src(name) else { check("M6.4: розкладка \(name) є в системі", false); continue }
            check("M6.4: \(name) визначається як російська/білоруська (TIS)", l.isOtherCyrillic && !l.isUa, l.language)
            // англійське й українське слова набрані саме в цій розкладці: читання — з її справжньої карти
            if let k = codes("hello", us) {
                let r = read(k, l)
                check("M6.4: \(name): «\(r)» → hello", decide(r, read(k, ua), "hello") == .en)
            }
            if let k = codes("привіт", ua) {
                let r = read(k, l), want: OtherCyrillic.Target? = r.contains(where: { "ыэъё".contains($0) }) && !detector.isRussianWord(r) ? .ua : nil
                check("M6.4: \(name): «\(r)» (клавіші слова «привіт»)", decide(r, "привіт", read(k, us)) == want && (name == "Russian-Phonetic" || want == .ua), "\(String(describing: want))")
            }
        }
        // Справжні російські слова на ЙЦУКЕН не виправляються
        if let l = src("Russian") {
            var bad: [String] = []
            let words = ["привет", "спасибо", "сегодня", "стороны", "этот", "объект", "выход", "был", "мышь", "ещё", "пожалуйста", "работа", "хорошо", "который", "человек", "время", "рыба", "сын", "цветы", "этаж", "экран", "подъезд", "столы", "годы"]
            var checked = 0
            for w in words {
                guard let k = codes(w, l) else { continue }
                checked += 1
                if decide(w, read(k, ua), read(k, us)) != nil { bad.append(w) }
            }
            check("M6.4: справжні російські слова не чіпаємо", checked >= 20 && bad.isEmpty, "перевірено \(checked), змінено: \(bad)")
        }
        check("M6.4: Polish Pro, UA й US не є російською чи білоруською", [src("PolishPro"), ua, us].allSatisfy { $0 != nil && !$0!.isOtherCyrillic })

        // Поведінка Monitor на справжній російській карті: події клавіш → пробіл → dryRun
        guard let ru = src("Russian") else { return false }
        final class Box { var cur: Layouts.Source?; var got: [(Int, String)] = []; var selected: [String] = []; var front = "com.example.allowed" }
        var n = 0
        func make(other: Bool = true, uaInRu: Bool = false) -> (Monitor, Box) {
            n += 1
            let m = Monitor(detector: detector, layouts: layouts, dataDir: data.appendingPathComponent("\(n)", isDirectory: true)), b = Box()
            b.cur = ru
            m.fixOtherCyrillic = other; m.fixUaInRu = uaInRu; m.sentenceCaps = false
            m.currentSource = { b.cur }; m.selectSource = { b.selected.append($0.id); b.cur = $0 }
            m.frontBundleID = { b.front }; m.excluded = ExcludedApps(["com.example.excluded"])
            m.hidIdle = { 1.0 }; m.hidKeyCount = { 0 }; m.dryRun = { b.got.append(($0, $1)) }
            return (m, b)
        }
        func key(_ m: Monitor, _ c: UInt16) { let e = CGEvent(keyboardEventSource: nil, virtualKey: c, keyDown: true)!; e.flags = []; m.handle(.keyDown, e) }
        func type(_ m: Monitor, _ text: String, _ l: Layouts.Source, space: Bool = true) { for c in codes(text, l) ?? [] { key(m, c) }; if space { key(m, 49) } }
        func done(_ b: Box, _ erase: Int, _ text: String) -> Bool { b.got.count == 1 && b.got[0] == (erase, text) }

        do { let (m, b) = make(); type(m, "руддщ", ru); spin(0.05)
            check("M6.4: Monitor: руддщ␠ → «hello », перемкнуто на EN", done(b, 6, "hello ") && b.selected == [us.id], "\(b.got)")
            key(m, 51); spin(0.05)
            check("M6.4: Backspace повертає «руддщ » і російську розкладку", b.got.count == 2 && b.got[1] == (5, "руддщ ") && b.selected == [us.id, ru.id], "\(b.got)")
            check("M6.4: скасоване слово потрапляє у винятки", m.exceptions.contains("руддщ"))
            key(m, 49); b.got = []; type(m, "руддщ", ru); spin(0.05)
            check("M6.4: слово-виняток більше не виправляється", b.got.isEmpty) }
        do { let (m, b) = make(); type(m, "руддщ", ru); spin(0.05); m.manualConvert()
            check("M6.4: подвійний Shift після виправлення повертає «руддщ » і RU", b.got.count == 2 && b.got[1] == (6, "руддщ ") && b.selected == [us.id, ru.id], "\(b.got)") }
        do { let (m, b) = make(); m.undoAddsException = false; type(m, "руддщ", ru); spin(0.05); key(m, 51); spin(0.05)
            check("M6.4: «Запам'ятовувати скасовані» вимкнено — без винятку", b.got.count == 2 && !m.exceptions.contains("руддщ")) }
        do { let (m, b) = make(); type(m, "привыт", ru); spin(0.05)
            check("M6.4: стандартно (FixUaInRu вимкнено) привыт не чіпаємо", b.got.isEmpty && b.selected.isEmpty) }
        do { let (m, b) = make(uaInRu: true); type(m, "привыт", ru); spin(0.05)
            check("M6.4: FixUaInRu: привыт␠ → «привіт », перемкнуто на UA", done(b, 7, "привіт ") && b.selected == [ua.id], "\(b.got)") }
        do { let (m, b) = make(uaInRu: true); type(m, "привет", ru); type(m, "спасибо", ru); spin(0.05)
            check("M6.4: Monitor: справжні російські слова лишаються", b.got.isEmpty && b.selected.isEmpty) }
        do { let (m, b) = make(); if let p = src("PolishPro") { b.cur = p; type(m, "hello", p); for c in codes("hello", us) ?? [] { key(m, c) }; key(m, 49); spin(0.05) }
            check("M6.4: Polish Pro не чіпаємо", b.got.isEmpty && b.selected.isEmpty) }
        do { let (m, b) = make(); b.cur = us; type(m, "hello", us); b.cur = ua; type(m, "привіт", ua); spin(0.05)
            check("M6.4: правильні слова в UA/EN лишаються", b.got.isEmpty && b.selected.isEmpty) }
        // RespectManual: людина сама перемкнула на російську між словами
        do { let (m, b) = make(); b.cur = us; type(m, "hello", us); b.cur = ru; type(m, "руддщ", ru); spin(0.05)
            check("M6.4: перше слово після ручної зміни не чіпаємо (RespectManual)", b.got.isEmpty)
            type(m, "руддщ", ru); spin(0.05)
            check("M6.4: друге слово вже виправляється", done(b, 6, "hello ")) }
        do { let (m, b) = make(); m.respectManual = false; b.cur = us; type(m, "hello", us); b.cur = ru; type(m, "руддщ", ru); waitFor { !b.got.isEmpty }; spin(0.05)
            check("M6.4: RespectManual вимкнено — виправляється одразу", done(b, 6, "hello ")) }
        // захисти й відкладені дії
        for (label, set) in [("ручна пауза", { (m: Monitor, _: Box) in m.paused = true }), ("програма-виняток", { _, b in b.front = "com.example.excluded" }),
                             ("автопауза", { m, _ in m.setGameActive(true) }), ("автовиправлення вимкнено", { m, _ in m.autoMode = false })] as [(String, (Monitor, Box) -> Void)] {
            let (m, b) = make(uaInRu: true); set(m, b); type(m, "руддщ", ru); type(m, "привыт", ru); spin(0.05)
            check("M6.4: \(label) — нічого не чіпаємо", b.got.isEmpty && b.selected.isEmpty)
        }
        for (label, set) in [("пауза", { (m: Monitor, _: Box) in m.paused = true }), ("програма стала винятком", { _, b in b.front = "com.example.excluded" }),
                             ("змінилась активна програма", { m, _ in m.frontAppChanged() }), ("нова клавіша", { m, _ in key(m, 0) }),
                             ("клік мишею", { m, _ in m.handle(.leftMouseDown, CGEvent(mouseEventSource: nil, mouseType: .leftMouseDown, mouseCursorPosition: .zero, mouseButton: .left)!) }),
                             ("правило вимкнено", { m, _ in m.fixOtherCyrillic = false })] as [(String, (Monitor, Box) -> Void)] {
            let (m, b) = make(); var idle = 0.0; m.hidIdle = { idle }; type(m, "руддщ", ru)
            set(m, b); idle = 1.0; spin(0.1)
            check("M6.4: відкладене виправлення скасовано: \(label)", b.got.isEmpty && b.selected.isEmpty)
        }
        do { let (m, b) = make(); m.hidIdle = { 0 }; type(m, "руддщ", ru); waitFor { m.droppedQuiet > 0 }; spin(0.1)
            check("M6.4: клавіатура не мовчить довше межі — дію відкинуто", b.got.isEmpty && m.droppedQuiet == 1) }
        // M6.5: слова з RU/BE не рахуються англійським контекстом
        do { let (m, b) = make(); m.respectManual = false; m.earlySwitch = false
            type(m, "привет", ru); type(m, "спасибо", ru); b.cur = us; type(m, "herb", us); waitFor { !b.got.isEmpty }; spin(0.05)
            check("M6.5: після російських слів «herb» → «руки» (кирилиця — український контекст, як у Windows)", done(b, 5, "руки "), "\(b.got)") }
        check("M6.5: контекст RU/BE за літерами", Monitor.cyrillicContext("привет,") == 1 && Monitor.cyrillicContext("прывітанне") == 1 && Monitor.cyrillicContext("да.") == 0 && Monitor.cyrillicContext("123") == nil && Monitor.cyrillicContext("челло") == 1 && Monitor.cyrillicContext("ok") == 2)
        check("M6.5: E2E: неочікуваний SKIP провалює прогін", e2eExitCode(fails: 0, unexpectedSkips: 0) == 0 && e2eExitCode(fails: 0, unexpectedSkips: 1) != 0 && e2eExitCode(fails: 1, unexpectedSkips: 0) != 0)
        check("M6.4: розкладка машини не змінювалась", layouts.current()?.id == realLayout)
        // налаштування
        let suite = TestDefaults.suite("selftest-m64-\(ProcessInfo.processInfo.processIdentifier)")
        let ud = UserDefaults(suiteName: suite)!
        defer { TestDefaults.remove(suite) }
        let store = SettingsStore(defaults: ud)
        let (a, _) = make(); a.fixOtherCyrillic = false; a.fixUaInRu = true
        let d = Monitor(detector: detector, layouts: layouts, dataDir: data.appendingPathComponent("defaults", isDirectory: true))
        check("M6.4: стандартні значення — FixOtherCyrillic увімкнено, FixUaInRu вимкнено", d.fixOtherCyrillic && !d.fixUaInRu)
        store.save(from: a); store.load(into: d)
        check("M6.4: налаштування зберігаються й відновлюються", !d.fixOtherCyrillic && d.fixUaInRu && ud.object(forKey: "FixOtherCyrillic") != nil && ud.object(forKey: "FixUaInRu") != nil)
        store.reset(); store.load(into: d)
        check("M6.4: reset повертає стандартні значення", d.fixOtherCyrillic && !d.fixUaInRu && ud.object(forKey: "FixOtherCyrillic") == nil && ud.object(forKey: "FixUaInRu") == nil)
    }
    selfTestSettingsController(detector: detector, layouts: layouts, tmp: tmp, check: check)
    selfTestExplain(detector: detector, layouts: layouts, tmp: tmp.appendingPathComponent("explain", isDirectory: true), check: check) // M7.6
    selfTestTransfer(detector: detector, layouts: layouts, tmp: tmp.appendingPathComponent("transfer", isDirectory: true), check: check) // M7.7
    selfTestStartup(tmp: tmp.appendingPathComponent("startup", isDirectory: true), check: check) // M9.2
    selfTestPermissions(tmp: tmp.appendingPathComponent("permissions", isDirectory: true), check: check) // M9.6 A
    selfTestLog(tmp: tmp.appendingPathComponent("log", isDirectory: true), check: check) // M9.6 E1
    selfTestAutostart(tmp: tmp.appendingPathComponent("autostart", isDirectory: true), check: check) // M9.6 D
    selfTestUpdates(detector: detector, layouts: layouts, tmp: tmp.appendingPathComponent("updates", isDirectory: true), check: check) // M9.6 C
    selfTestHelp(tmp: tmp, check: check) // M9.6 E2
    selfTestParity(detector: detector, layouts: layouts, tmp: tmp.appendingPathComponent("parity", isDirectory: true), check: check) // M9.6 G
    selfTestStats(detector: detector, layouts: layouts, tmp: tmp.appendingPathComponent("stats", isDirectory: true), check: check) // M8.4
    print("\(total - fail)/\(total) пройдено")
    return fail == 0
}

/// M9.2: замок однієї копії, чекання дозволу без мовчазного виходу, ресурси.
private func selfTestStartup(tmp: URL, check: (String, Bool, String) -> Void) {
    let url = tmp.appendingPathComponent("instance.lock")
    func busy() -> Bool { if case .busy = Startup.InstanceLock.acquire(url) { return true }; return false }
    func otherProcessSeesBusy() -> Bool {
        let child = Process()
        child.executableURL = Bundle.main.executableURL; child.arguments = ["--selftest"]
        child.environment = ProcessInfo.processInfo.environment.merging(["UASWITCH_LOCK_PROBE": url.path]) { _, new in new }
        child.standardOutput = FileHandle.nullDevice; child.standardError = FileHandle.nullDevice
        guard (try? child.run()) != nil else { return false }
        child.waitUntilExit()
        return child.terminationStatus == 0
    }
    var lock: Startup.InstanceLock?
    if case .acquired(let l) = Startup.InstanceLock.acquire(url) { lock = l }
    check("одна копія: замок взято", lock != nil, "")
    check("одна копія: другий замок і другий процес його не отримують", busy() && otherProcessSeesBusy(), "")
    lock = nil
    check("одна копія: після завершення першої замок вільний", !busy() && !otherProcessSeesBusy(), "")
    check("одна копія: замок лежить поза $UASWITCH_DATA", Startup.InstanceLock.defaultURL.path.hasSuffix("/Library/Application Support/UaSwitch/instance.lock"), Startup.InstanceLock.defaultURL.path)

    func wait(starts: [Bool], answers: [Startup.PermissionChoice]) -> (Bool, [String]) {
        var starts = starts, answers = answers, seen: [String] = []
        let ok = Startup.awaitInputMonitoring(start: { seen.append("start"); return starts.removeFirst() }, request: { seen.append("request") },
                                              ask: { seen.append("ask"); return answers.removeFirst() }, openSettings: { seen.append("open") })
        return (ok, seen)
    }
    var r = wait(starts: [true], answers: [])
    check("дозвіл є: жодних запитів і вікон", r.0 && r.1 == ["start"], "\(r.1)")
    r = wait(starts: [false, false, true], answers: [.openSettings, .retry, .retry])
    check("дозволу немає: запит, вікно, параметри, повтор; програма не виходить сама", r.0 && r.1 == ["start", "ask", "request", "open", "ask", "start", "ask", "start"], "\(r.1)")
    r = wait(starts: [false], answers: [.quit])
    check("дозволу немає: вихід лише за вибором людини", !r.0 && r.1 == ["start", "ask"], "\(r.1)")

    check("ресурси: словники, звук і значок знайдено", Dictionaries.directory() != nil && Feedback.soundURL != nil && Product.icon?.isValid == true, "")
}
