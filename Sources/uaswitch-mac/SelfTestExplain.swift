import Cocoa

/// M7.6: «Перевірка слова» проти справжнього шляху набору. Кожне слово набирається клавішами у свіжому `Monitor` (події створюються
/// й подаються напряму, у систему нічого не надсилається), а те, що лишилось би на «екрані», порівнюється з `explain`.
func selfTestExplain(detector: Detector, layouts: Layouts, tmp: URL, check: (String, Bool, String) -> Void) {
    func ok(_ name: String, _ v: Bool, _ detail: String = "") { check("M7.6: " + name, v, detail) }
    guard let ua = layouts.ua, let en = layouts.en else { ok("немає української чи англійської розкладки", false); return }
    // швидкий набір (коротший за дебаунс 40 мс) — за годинником: таймер дебаунсу не повинен устигати між літерами
    func spin(_ t: Double = 0.03) {
        guard t < 0.02 else { settle(t); return }
        let end = Date().addingTimeInterval(t); while Date() < end { RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.003)) }
    }
    var number = 0
    func fresh(_ setup: (Monitor) -> Void) -> Monitor {
        number += 1
        let m = Monitor(detector: detector, layouts: layouts, dataDir: tmp.appendingPathComponent("m\(number)", isDirectory: true))
        m.frontBundleID = { "com.example.app" }; m.hidIdle = { 1 }
        setup(m)
        return m
    }
    /// Набрати `text` у розкладці `source` й натиснути пробіл; повертає те, що на екрані (без пробілу).
    /// Паузи між літерами — як у людини (довші за дебаунс раннього виправлення 40 мс).
    func type(_ text: String, _ source: Layouts.Source, _ m: Monitor, pause: Double = 0.1) -> String? {
        var cur = source, screen = ""
        m.currentSource = { cur }; m.selectSource = { cur = $0 }
        m.dryRun = { erase, new in screen.removeLast(min(erase, screen.count)); screen += new }
        let caps = Rules.isCapsPattern(text) || Rules.isCapsPattern(layouts.convertText(text))
        var strokes: [(UInt16, Bool, Bool)] = []
        for ch in text {
            let mods: [(Bool, Bool)] = caps && ch.isUppercase ? [(false, true), (true, true)] : [(false, false), (true, false)]
            let wanted: [Character] = "'’ʼ".contains(ch) ? ["’", "'", "ʼ"] : [ch]
            guard let found = mods.lazy.compactMap({ (sh, cp) in wanted.lazy.compactMap({ w in Layouts.charKeys.first { layouts.char(key: $0, shift: sh, caps: cp, in: source) == w }.map { ($0, sh, cp) } }).first }).first else { return nil }
            strokes.append(found)
        }
        for (code, shift, cp) in strokes + [(49, false, caps)] {
            screen += code == 49 ? " " : String(layouts.char(key: code, shift: shift, caps: cp, in: cur) ?? "?")
            let e = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: true)!
            e.flags = []; if shift { e.flags.insert(.maskShift) }; if cp { e.flags.insert(.maskAlphaShift) }
            m.handle(.keyDown, e)
            spin(code == 49 ? 0.12 : pause)
        }
        return String(screen.dropLast())
    }
    func force(_ words: String...) -> (Monitor) -> Void { { $0.force.setAll(words) } }
    func except(_ words: String...) -> (Monitor) -> Void { { $0.exceptions.setAll(words) } }

    struct Case { let name: String, text: String, source: Layouts.Source, expect: String?, setup: (Monitor) -> Void }
    func c(_ name: String, _ text: String, _ source: Layouts.Source, _ expect: String?, _ setup: @escaping (Monitor) -> Void = { _ in }) -> Case { Case(name: name, text: text, source: source, expect: expect, setup: setup) }
    var cases = [
        c("ghbdsn", "ghbdsn", en, "привіт"),
        c("ghjcnj", "ghjcnj", en, "просто"),
        c("ghbdsn без раннього виправлення", "ghbdsn", en, "привіт") { $0.earlySwitch = false },
        c("велика літера", "Ghbdsn", en, "Привіт"),
        c("кома в кінці", "ghbdsn,", en, nil),
        c("українське слово", "привіт", ua, "привіт"),
        c("англійське слово", "hello", en, "hello"),
        c("руддщ → hello", "руддщ", ua, "hello"),
        c("гудзик: ґ", "гудзик", ua, "ґудзик"),
        c("гудзик, ґ вимкнено", "гудзик", ua, "гудзик") { $0.fixG = false },
        c("компютер: апостроф", "компютер", ua, "комп'ютер"),
        c("компютер, апостроф вимкнено", "компютер", ua, "компютер") { $0.fixApostrophe = false },
        c("мясо", "мясо", ua, "м'ясо"),
        c("гудзик з англійської (uelpbr)", "uelpbr", en, nil),
        c("компютер з англійської (rjvg.nth), раннє виправлення", "rjvg.nth", en, "комп'ютер"),
        c("rjvg.nth без раннього виправлення: схоже на файл", "rjvg.nth", en, "rjvg.nth") { $0.earlySwitch = false },
        c("мясо з англійської", "vzcj", en, "м'ясо"),
        c("виняток", "ghbdsn", en, "ghbdsn") { $0.exceptions.setAll(["ghbdsn"]); $0.earlySwitch = false },
        c("виняток-ціле слово не зупиняє раннє виправлення (як у Windows)", "ghbdsn", en, "привіт", except("ghbdsn")),
        c("виняток-префікс", "ghbdsn", en, "ghbdsn", except("ghbd")),
        c("виняток для гудзика: ґ все одно", "гудзик", ua, nil, except("гудзик")),
        c("примусове: пеф → gta", "пеф", ua, "gta", force("gta")),
        c("примусове: uelpbr → ґудзик", "uelpbr", en, "ґудзик", force("гудзик")),
        c("виняток сильніший за примусове", "пеф", ua, "пеф") { $0.force.setAll(["gta"]); $0.exceptions.setAll(["пеф"]) },
        c("автозаміна", "cgc", en, "дякую") { $0.replacements.setAll([("спс", "дякую")]) },
        c("автозаміна вимкнена", "cgc", en, nil) { $0.replacements.setAll([("спс", "дякую")]); $0.autoReplace = false },
        c("автовиправлення вимкнено", "ghbdsn", en, "ghbdsn") { $0.autoMode = false },
        c("схоже на пароль", "Qwe12rty", en, "Qwe12rty"),
        c("файл", "file.txt", en, "file.txt"),
        c("пробіл після коми", "привіт,як", ua, "привіт, як"),
        c("дві великі", "ПРивіт", ua, "Привіт"),
        c("Caps Lock", "пРИВІТ", ua, "Привіт"),
        c("коротке слово", "ns", en, nil),
        c("апостроф типографський", "комп’ютер", ua, nil),
    ]
    for (layout, word, expect, uaInRu) in [("Russian", "руддщ", "hello", false), ("Russian", "привыт", "привіт", true), ("Russian", "привыт", "привыт", false)] {
        guard let l = Layouts.installed("com.apple.keylayout." + layout) else { ok("розкладка \(layout) є в системі", false); continue }
        cases.append(c("\(layout): \(word), FixUaInRu=\(uaInRu)", word, l, expect) { $0.fixUaInRu = uaInRu })
    }

    for k in cases {
        let real = fresh(k.setup), probe = fresh(k.setup)
        let e = probe.explain(k.text, source: k.source)
        let typed = type(k.text, k.source, real)
        ok("\(k.name): перевірка = справжній набір\(k.expect.map { " = «\($0)»" } ?? "")", typed != nil && e.result == typed && (k.expect == nil || e.result == k.expect) && !e.reason.isEmpty,
           "перевірка=\(e.result ?? "nil") набір=\(typed ?? "nil") | \(e.reason)")
        let quick = type(k.text, k.source, fresh(k.setup), pause: 0.005)
        ok("\(k.name): набір без пауз = другий варіант перевірки", quick == (e.fastResult ?? e.result), "перевірка=\(e.fastResult ?? e.result ?? "nil") набір=\(quick ?? "nil")")
        print("     «\(k.text)» → «\(e.result ?? "?")»\(e.fastResult.map { " / без пауз «\($0)»" } ?? ""): \(e.changes.joined(separator: ", ")) | \(e.reason)")
    }

    // пояснення називає спрацьоване правило
    func why(_ text: String, _ source: Layouts.Source, _ setup: (Monitor) -> Void = { _ in }) -> Explanation { fresh(setup).explain(text, source: source) }
    ok("пояснення: виняток, який раннє виправлення обходить", why("ghbdsn", en, except("ghbdsn")).reason.contains("Увага") && !why("ghbdsn", en, except("ghbd")).reason.contains("Увага"))
    ok("апостроф: будь-який із трьох перевіряється однаково", Set(["комп'ютер", "комп’ютер", "компʼютер"].map { why($0, ua).result ?? "nil" }).count == 1 && why("комп'ютер", ua).headline.hasPrefix("Без змін"))
    ok("пояснення: раннє виправлення не гарантоване", why("ghbdsn", en).reason.contains("може перемкнутися") && why("ghbdsn", en).details.contains { $0.contains("залежить від швидкості") } && why("ghbdsn", en).fastResult == nil)
    let speed = why("rjvg.nth", en)
    ok("темп набору: два варіанти, коли результати різні", speed.fastResult == "rjvg.nth" && speed.headline.contains("залежить від швидкості") && speed.reason.contains("Якщо між літерами є паузи: «комп'ютер»") && speed.reason.contains("Якщо набрати швидко, без пауз: без змін") && speed.changes.isEmpty, speed.reason)
    ok("виправлення: лише «ґ»", why("гудзик", ua).changes == ["«г» замінено на «ґ»"], "\(why("гудзик", ua).changes)")
    ok("виправлення: лише апостроф", why("мясо", ua).changes == ["додано апостроф"], "\(why("мясо", ua).changes)")
    ok("виправлення: розкладка й апостроф", why("vzcj", en) { $0.earlySwitch = false }.changes == ["зміна розкладки (англійська → українська)", "додано апостроф"], "\(why("vzcj", en) { $0.earlySwitch = false }.changes)")
    ok("виправлення: регістр, пробіл, автозаміна", why("ПРивіт", ua).changes == ["друга велика літера стає малою"] && why("привіт,як", ua).changes == ["додано пробіл після розділового знака"]
       && why("cgc", en) { $0.replacements.setAll([("спс", "дякую")]) }.changes == ["автозаміна скорочення"] && why("hello", en).changes.isEmpty)
    ok("пояснення: клавіша коми — літера «б»", why("ghbdsn,", en).reason.contains("це літера «б»") && why("ghbdsn,", en) { $0.earlySwitch = false }.reason.contains("це літера «б»"))
    // причина «привітб»: хвіст відкидається лише коли він розділовий знак в обох прочитаннях, далі вирішує модель літер
    ok("«ghbdsn,»: кома лишається літерою й без раннього виправлення", detector.judge("ghbdsn,", "привітб", curIsUa: false) == .lettersOther, "\(detector.judge("ghbdsn,", "привітб", curIsUa: false))")
    ok("пояснення: словник", why("ghbdsn", en) { $0.earlySwitch = false }.reason.contains("дають відоме слово") && why("ghbdsn", en).details.contains { $0.contains("«привіт» — є в українському") })
    ok("пояснення: запис винятку", why("ghbdsn", en, except("ghbd")).details.contains("Слова-винятки: є запис «ghbd»."))
    ok("пояснення: примусове виправлення", why("пеф", ua, force("gta")).reason.contains("Примусове виправлення") && why("пеф", ua, force("gta")).details.contains { $0.hasPrefix("Примусове виправлення: є запис") })
    ok("пояснення: пароль, файл, вимкнене", why("Qwe12rty", en).reason.contains("пароль") && why("file.txt", en).reason.contains("файлу") && why("ghbdsn", en) { $0.autoMode = false }.reason.contains("вимкнено"))
    ok("UaSwitch вимкнено: нічого не виправляється", why("ghbdsn", en) { $0.paused = true }.result == "ghbdsn" && why("ghbdsn", en) { $0.paused = true }.reason.contains("вимкнено"))
    ok("неможливий ввід пояснюється", ["", "  ", "два слова", String(repeating: "a", count: 65)].allSatisfy { why($0, en).result == nil } && why("привіт", en).reason.contains("немає символу «п»"))

    // перевірка нічого не змінює
    let m = fresh { $0.force.setAll(["gta"]); $0.exceptions.setAll(["ghbd"]); $0.replacements.setAll([("буф", "[{буфер}]")]) }
    var touched = 0
    m.dryRun = { _, _ in touched += 1 }; m.selectSource = { _ in touched += 1 }; m.onCorrected = { _ in touched += 1 }
    let dir = m.exceptions.url.deletingLastPathComponent()
    func snapshot() -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []).sorted().map { "\($0):" + ((try? String(contentsOf: dir.appendingPathComponent($0), encoding: .utf8)) ?? "") } }
    let before = (snapshot(), m.exceptions.version, m.force.version, m.replacements.version, m.generation, NSPasteboard.general.changeCount, layouts.current()?.id)
    let stats = "\(m.stats)"
    let pasted = m.explain("буф", source: ua)
    for w in ["ghbdsn", "гудзик", "пеф", "привіт,як", "rjvg.nth"] { _ = m.explain(w, source: w.first!.isASCII ? en : ua) }
    ok("{буфер} не читається: замість нього позначка", pasted.result == "[\(Monitor.clipboardPlaceholder)]", pasted.result ?? "nil")
    ok("без побічних дій: списки, файли, статистика, стан, буфер і розкладка незмінні", touched == 0 && snapshot() == before.0 && m.exceptions.version == before.1 && m.force.version == before.2 && m.replacements.version == before.3
       && m.generation == before.4 && NSPasteboard.general.changeCount == before.5 && layouts.current()?.id == before.6 && "\(m.stats)" == stats)
}
