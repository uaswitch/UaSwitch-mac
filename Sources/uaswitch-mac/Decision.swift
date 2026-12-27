import Foundation

/// Слово так, як його бачить автоматика в момент пробілу. `Monitor` заповнює його з набраних клавіш, «Перевірка слова» — з введеного тексту.
struct WordInput {
    let cur: Layouts.Source
    /// Прочитання тих самих клавіш у розкладці з виправленим регістром; `nil` — клавіша не дає символу.
    let read: (Layouts.Source, Monitor.Fix) -> String?
    var canReplace = true
    var earlyDone = false, manualLayout = false, capsOn = false
    var context: (ua: Int, en: Int) = (0, 0)
    var wantsSentenceCap: (String) -> Bool = { _ in false }
    init(cur: Layouts.Source, read: @escaping (Layouts.Source, Monitor.Fix) -> String?) { self.cur = cur; self.read = read }
}

/// Що зробити зі словом і чому.
struct WordDecision {
    enum Action: Equatable {
        case none
        case autoReplace(repl: String, suffix: String)
        case otherCyrillic(toUa: Bool)
        case spell(String)
        case split(String)
        /// Саме слово не міняється; кому перед ним може додати контекст речення.
        case comma
        case apply(Monitor.Fix, toAlt: Bool)
    }
    /// Правило, яке зупинило перевірку раніше, ніж порівнювались мови.
    enum Stop: Equatable { case autoOff, unreadable, unsupportedLayout, cyrillicOff, cyrillicManual, secret, fileOrDomain, earlyDone }

    var action = Action.none
    var stop: Stop?
    var judgement: Detector.Judgement?
    var excepted = false, forced = false, manualSkip = false
}

extension Monitor {
    /// Спільні правила після пробілу (порядок `AutoCheckCore` у Windows). Нічого не змінює: ні списків, ні стану, ні розкладки.
    func decide(_ w: WordInput) -> WordDecision {
        var d = WordDecision()
        let cur = w.cur
        // Автозаміна — перше правило: працює й коли автовиправлення вимкнено, сильніша за винятки й решту правил
        if autoReplace, w.canReplace, let typed = w.read(cur, .none) {
            var alt: String?
            if let ua = lay.ua, let en = lay.en, cur.id == ua.id || cur.id == en.id { alt = w.read(cur.id == ua.id ? en : ua, .none) }
            if let m = replacements.resolve(typed: typed, alt: alt) { d.action = .autoReplace(repl: m.repl, suffix: m.suffix); return d }
        }
        guard autoMode else { d.stop = .autoOff; return d }
        guard lay.ready, let ua = lay.ua, let en = lay.en else { d.stop = .unreadable; return d }
        if cur.id != ua.id, cur.id != en.id { // інші розкладки: лише російська й білоруська, решту (Polish Pro тощо) не чіпаємо
            guard cur.isOtherCyrillic else { d.stop = .unsupportedLayout; return d }
            guard fixOtherCyrillic || fixUaInRu else { d.stop = .cyrillicOff; return d }
            // Перше слово після ручної зміни розкладки (`RespectManual`) не чіпаємо
            if w.manualLayout && respectManual { d.stop = .cyrillicManual; return d }
            guard let ru = w.read(cur, .none), let u = w.read(ua, .none), let e = w.read(en, .none) else { d.stop = .unreadable; return d }
            d.excepted = exceptions.blocks(ru)
            if let target = OtherCyrillic.decide(ru: ru, ua: u, en: e, fixOther: fixOtherCyrillic, fixUaInRu: fixUaInRu, detector: det, excepted: exceptions.blocks) {
                d.action = .otherCyrillic(toUa: target == .ua)
            }
            return d
        }
        let alt = cur.id == ua.id ? en : ua
        guard let ct = w.read(cur, .none), let at = w.read(alt, .none) else { d.stop = .unreadable; return d }
        func spelling() -> String? { cur.isUa ? det.fixSpelling(ct, apo: "'", apostrophe: fixApostrophe, g: fixG) : nil }

        if w.earlyDone { // уже виправлено на льоту: лишаються апостроф/ґ, велика літера на початку речення і кома
            d.stop = .earlyDone
            if let f = spelling() { d.action = .spell(f) }
            else if w.wantsSentenceCap(ct) { d.action = .apply(.sentence, toAlt: false) }
            else { d.action = .comma }
            return d
        }
        d.excepted = exceptions.blocks(ct) // слово-виняток: розкладку й регістр не чіпаємо, але велику літеру, апостроф і кому — так
        if looksSecret(ct) { d.stop = .secret; return d } // «Qwe12rty», «p@ss»
        let (cu, ce) = w.context
        let isUa = cur.isUa
        // «D;t» — це «Вже» в іншій розкладці, а не два слова через крапку з комою
        let wholeAlt = !d.excepted && at.allSatisfy(Rules.isWordChar) && det.shouldConvert(ct, at, curIsUa: isUa, ctxUa: cu, ctxEn: ce)
        if !wholeAlt, spaceAfterPunct, let sp = Rules.splitAtPunct(ct), det.isKnownWord(sp.left, isUa: isUa), det.isKnownWord(sp.right, isUa: isUa) {
            d.action = .split(sp.left + String(sp.punct) + " " + sp.right) // «Привіт,як» → «Привіт, як»
            return d
        }
        if Rules.hasInnerPunct(ct) && !at.allSatisfy(Rules.isWordChar) || Rules.looksLikeFileOrDomain(ct) { d.stop = .fileOrDomain; d.action = .comma; return d }
        // На відміну від Windows, тут немає перевірки «стан Caps Lock розійшовся з тим, що було при наборі»: кожна подія macOS несе
        // власний прапор Caps, тож регістр літер відомий точно (reading враховує його по кожній клавіші). Це потрібно для Caps Lock,
        // увімкненого посеред слова («п» без Caps, «РИВІТ» з Caps): на macOS Shift+Caps дає ВЕЛИКУ літеру, тож пРИВІТ виникає саме так.
        var fix = Fix.none
        if d.excepted { }
        else if fixCaps && w.capsOn && (Rules.isCapsPattern(ct) || Rules.isCapsPattern(at)) { fix = .caps }
        else if fixTwoCaps && (Rules.isTwoCapsPattern(ct) || Rules.isTwoCapsPattern(at)) { fix = .twoCaps }
        let ctF = w.read(cur, fix) ?? ct, atF = w.read(alt, fix) ?? at
        // Примусовий переклад: у списку є те, що вийде («gta»), або те, що набрано кирилицею («пеф»); виняток сильніший
        d.forced = !d.excepted && (force.contains(atF) || Rules.typedForced(cur: ctF, alt: atF, curIsUa: isUa, curListed: force.contains(ctF), curKnownUa: det.isKnownWord(ctF, isUa: true)))
        let manual = w.manualLayout && respectManual // людина щойно сама перемкнула мову: перше слово не перекладаємо (регістр, апостроф, кому — так)
        d.judgement = det.judge(ctF, atF, curIsUa: isUa, ctxUa: cu, ctxEn: ce)
        d.manualSkip = manual && d.judgement!.converts && !d.forced && !d.excepted
        let layout = !d.excepted && (d.forced || !manual && d.judgement!.converts)
        if !layout && fix == .twoCaps && !det.isKnownWord(ctF, isUa: isUa) { fix = .none }
        if fix == .none && w.wantsSentenceCap(layout ? at : ct) { fix = .sentence }
        if !layout && fix == .none {
            if let f = spelling() { d.action = .spell(f) } else { d.action = .comma }
            return d
        }
        d.action = .apply(fix, toAlt: layout)
        return d
    }

    /// Умова раннього виправлення (під час введення) для вже набраного початку слова.
    func earlyWants(_ ct: String, _ at: String, curIsUa: Bool) -> Bool {
        !exceptions.holdsEarly(ct)
            && !(autoReplace && replacements.isTypingAbbreviation(cur: ct, alt: at)) // набирається скорочення автозаміни — розкладку не міняємо
            && det.shouldSwitchEarly(ct, at, curIsUa: curIsUa)
    }
}
