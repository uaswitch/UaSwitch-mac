import Foundation

/// «Перевірка слова»: що UaSwitch зробить зі словом, набраним у вибраній розкладці, і чому. Текст перекладається назад у клавіші,
/// а далі працюють ті самі `earlyWants` і `decide`, що й під час набору. Нічого не друкує, не перемикає, не зберігає
/// й не читає буфер обміну. Контексту речення немає: попередні слова, велика літера на його початку, ручна зміна розкладки.
struct Explanation: Equatable {
    /// Введене слово й те, що лишиться на екрані після пробілу (`nil` — перевірити не вдалось).
    let input: String, result: String?
    /// Інший результат, якщо набрати без пауз (раннє виправлення не встигає); `nil` — темп набору не впливає.
    var fastResult: String? = nil
    let headline: String
    /// Що саме буде виправлено (порожньо, якщо змін немає чи варіантів два — тоді вони в `reason`).
    var changes: [String] = []
    let reason: String
    var details: [String] = []
}

extension Monitor {
    static let clipboardPlaceholder = "‹вміст буфера обміну›"

    private struct Stroke { let code: UInt16; let shift: Bool; var caps: Bool }

    /// Клавіші, які дають цей текст у розкладці; `nil` і перший символ, якого в ній немає.
    private func strokes(_ text: String, in s: Layouts.Source, capsOn: Bool) -> (keys: [Stroke]?, missing: Character?) {
        var out: [Stroke] = []
        for ch in text {
            var mods = [(false, false), (true, false), (false, true), (true, true)] // (Shift, Caps)
            if capsOn && ch.isUppercase { mods.swapAt(1, 2) } // з увімкненим Caps Lock великі літери набрані без Shift
            let wanted: [Character] = "'’ʼ".contains(ch) ? [ch, "’", "'", "ʼ"] : [ch] // апостроф на клавіші розкладки може бути будь-яким із них
            var found: Stroke?
            search: for (sh, cp) in mods { // спершу без модифікаторів: так людина й набирає
                for c in wanted { for k in Layouts.charKeys where lay.char(key: k, shift: sh, caps: cp, in: s) == c { found = Stroke(code: k, shift: sh, caps: cp); break search } }
            }
            guard let f = found else { return (nil, ch) }
            out.append(f)
        }
        return (out, nil)
    }

    private func read(_ keys: [Stroke], _ s: Layouts.Source, _ fix: Fix = .none) -> String? {
        var out = ""
        for (i, k) in keys.enumerated() {
            let shift = fix == .twoCaps && i == 1 || fix == .sentence && i == 0 ? !k.shift : k.shift
            guard let c = lay.char(key: k.code, shift: shift, caps: fix == .caps ? !k.caps : k.caps, in: s) else { return nil }
            out.append(c)
        }
        return out
    }

    static func layoutName(_ s: Layouts.Source) -> String {
        if s.isUa { return "Українська" }
        if s.language == "en" { return "Англійська" }
        return s.language == "ru" ? "Російська" : s.language == "be" ? "Білоруська" : s.id
    }

    func explain(_ raw: String, source: Layouts.Source) -> Explanation {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        func refuse(_ why: String) -> Explanation { Explanation(input: text, result: nil, headline: "Не вдалося перевірити", reason: why) }
        if text.isEmpty { return refuse("Введіть слово.") }
        if text.contains(where: \.isWhitespace) { return refuse("Перевіряється одне слово: приберіть пробіли.") }
        if text.count > 64 { return refuse("Слово довше за 64 символи: такі UaSwitch не відстежує.") }
        guard lay.ready, det.ready, let ua = lay.ua, let en = lay.en else { return refuse("Потрібні ввімкнені українська та англійська розкладки й словники.") }
        let pair = source.id == ua.id || source.id == en.id
        let other = source.id == ua.id ? en : ua

        let (found, missing) = strokes(text, in: source, capsOn: false)
        guard var keys = found else { return refuse("У розкладці «\(Self.layoutName(source))» немає символу «\(missing!)». Виберіть розкладку, в якій слово набирали.") }
        // Шаблон «пРИВІТ» виникає лише з увімкненим Caps Lock — вважаємо, що він був увімкнений
        let capsOn = Rules.isCapsPattern(text) || (pair && read(keys, other).map(Rules.isCapsPattern) == true)
        if capsOn, let again = strokes(text, in: source, capsOn: true).keys { keys = again }
        text = read(keys, source) ?? text // те, що справді було б на екрані (зокрема апостроф саме цієї розкладки)

        // Раннє виправлення: з 4-ї літери, за тими самими умовами, що й під час набору
        var earlyAt: Int?
        if pair, autoMode, earlySwitch, keys.count >= 4, !keys.contains(where: { $0.caps != capsOn }) {
            for n in 4...keys.count {
                let head = Array(keys[0..<n])
                if let ct = read(head, source), let at = read(head, other), earlyWants(ct, at, curIsUa: source.isUa) { earlyAt = n; break }
            }
        }

        /// Що лишиться після пробілу: з раннім виправленням (`early`) чи без нього (набрано без пауз або воно не спрацьовує).
        func outcome(early: Int?) -> (result: String, decision: WordDecision, changes: [String]) {
            var input = WordInput(cur: early == nil ? source : other) { [unowned self] s, fix in read(keys, s, fix) }
            input.capsOn = capsOn; input.earlyDone = early != nil
            let cur = input.cur
            var result = early == nil ? text : read(keys, other) ?? text
            var changes: [String] = []
            func layoutChange(_ to: Layouts.Source) { changes.append("зміна розкладки (\(Self.layoutName(source).lowercased()) → \(Self.layoutName(to).lowercased()))") }
            if early != nil { layoutChange(other) }
            let d = decide(input)
            let alt = cur.id == ua.id ? en : ua
            switch d.action {
            case .autoReplace(let repl, let suffix):
                result = AutoReplace.expand(repl, clipboard: { Self.clipboardPlaceholder }) + suffix
                changes.append("автозаміна скорочення")
            case .otherCyrillic(let toUa): result = read(keys, toUa ? ua : en) ?? result; layoutChange(toUa ? ua : en)
            case .spell(let f): changes += Self.spellingChanges(result, f); result = f
            case .split(let f): result = f; changes.append("додано пробіл після розділового знака")
            case .comma, .none: break
            case .apply(let fix, let toAlt):
                let l = toAlt ? alt : cur
                guard var t = read(keys, l, fix) else { break }
                if toAlt { layoutChange(l) }
                switch fix {
                case .caps: changes.append("регістр після випадкового Caps Lock (Caps Lock вимкнеться)")
                case .twoCaps: changes.append("друга велика літера стає малою")
                case .sentence: changes.append("перша літера стає великою")
                case .none: break
                }
                if toAlt, l.isUa, let spelled = spelledUa(t) { changes += Self.spellingChanges(t, spelled); t = spelled }
                result = t
            }
            return (result, d, result == text ? [] : changes)
        }

        /// Чому саме так.
        func reasons(early: Int?, _ o: (result: String, decision: WordDecision, changes: [String])) -> String {
            let d = o.decision
            var out: [String] = []
            if let n = early {
                out.append("Початок слова «\(String(text.prefix(n)))» не трапляється в поточній мові, тому розкладка може перемкнутися вже під час набору, після \(n)-ї літери\(n < keys.count ? ": решта набереться вже в новій" : "").")
            }
            switch d.action {
            case .autoReplace: out.append(early == nil ? "Це скорочення з «Автозаміни». Вона діє першою, раніше за інші правила." : "Після пробілу спрацює скорочення з «Автозаміни».")
            case .otherCyrillic(let toUa): out.append(toUa ? "У слові є літери, яких немає в українській абетці, а в українській розкладці ці клавіші дають відоме слово." : "В англійській розкладці ці клавіші дають відоме слово, а російське чи білоруське прочитання — не схоже на задумане.")
            case .split: out.append("Обидві частини є у словнику.")
            case .spell: out.append("За словником це слово пишеться інакше.")
            case .apply(let fix, let toAlt):
                if toAlt {
                    if d.forced { out.append("Слово є в списку «Примусове виправлення розкладки», тому словники не враховуються.") }
                    else if let j = d.judgement { out.append(Self.describe(j)) }
                }
                switch fix {
                case .caps: out.append("Схоже на випадково ввімкнений Caps Lock.")
                case .twoCaps: out.append("Слово починається з двох великих літер.")
                case .sentence: out.append("Це початок речення.")
                case .none: break
                }
            case .comma, .none:
                if early != nil { break }
                switch d.stop {
                case .autoOff: out.append("«Виправляти слова після пробілу» вимкнено.")
                case .unreadable: out.append("Ці клавіші не дають тексту в іншій розкладці.")
                case .unsupportedLayout: out.append("Ця розкладка не виправляється.")
                case .cyrillicOff: out.append("Виправлення з російської та білоруської розкладок вимкнено.")
                case .cyrillicManual: out.append("Перше слово після ручної зміни розкладки не виправляється.")
                case .secret: out.append("Слово схоже на пароль (літери, цифри чи знаки впереміш), тому не чіпається.")
                case .fileOrDomain: out.append("Схоже на назву файлу, адресу сайту або слово з розділовим знаком усередині.")
                case .earlyDone, nil:
                    if d.excepted { out.append("Слово є у «Словах-винятках»: розкладка й регістр не змінюються.") }
                    else if !pair { out.append("Жодне прочитання цих клавіш не є підстав вважати кращим за набране.") }
                    else if let j = d.judgement { out.append(Self.describe(j)) }
                }
            }
            if d.action != .none, d.excepted, o.result != text { out.append("Слово є у «Словах-винятках», тому розкладка не змінюється.") }
            // Як і у Windows, раннє виправлення бачить лише початок слова, тож виняток із довшим словом його не зупиняє
            if early != nil, exceptions.blocks(text) {
                out.append("Увага: це слово є у «Словах-винятках», але раннє виправлення бачить лише його початок. Щоб виняток діяв, додайте початок слова (щонайменше 4 літери).")
            }
            // «ghbdsn,» → «привітб»: клавіша коми чи крапки в українській розкладці — літера, і знаком її не вважають
            if o.result != text, pair, let last = text.last, ",.".contains(last), let now = o.result.last, now.isLetter {
                out.append("Клавіша «\(last)» в іншій розкладці — це літера «\(now)», тому вона не лишається розділовим знаком.")
            }
            return out.joined(separator: " ")
        }

        let slow = outcome(early: earlyAt)
        let fast = earlyAt == nil ? slow : outcome(early: nil)
        var result = slow.result, changes = slow.changes
        var fastResult = fast.result == slow.result ? nil : fast.result
        let d = slow.decision
        var details: [String] = []

        // відповідність словникам і спискам
        func dictionary(_ w: String, _ l: Layouts.Source) -> String {
            "«\(w)» — \(det.isKnownWord(w, isUa: l.isUa) ? "є" : "немає") в \(l.isUa ? "українському" : "англійському") словнику"
        }
        if pair, let at = read(keys, other) {
            details.append("Набрано: \(dictionary(text, source)).")
            details.append("Ті самі клавіші (\(Self.layoutName(other).lowercased()) розкладка): \(dictionary(at, other)).")
        } else if let u = read(keys, ua), let e = read(keys, en) {
            details.append("Українською: \(dictionary(u, ua)).")
            details.append("Англійською: \(dictionary(e, en)).")
        }
        if result != text, result.allSatisfy(Rules.isWordChar) {
            let l = result.contains(where: { $0.isASCII && $0.isLetter }) ? en : ua
            if det.isKnownWord(result, isUa: l.isUa) { details.append("Результат: \(dictionary(result, l)).") }
        }
        let readings = [text, pair ? read(keys, other) : nil].compactMap { $0 }
        if let entry = readings.lazy.compactMap({ self.exceptions.blockingEntry($0) }).first { details.append("Слова-винятки: є запис «\(entry)».") }
        else { details.append("Слова-винятки: немає.") }
        if let entry = readings.first(where: { force.contains($0) }) { details.append("Примусове виправлення: є запис «\(WordList.norm(entry))»\(d.forced ? "" : ", але зараз він не діє").") }
        else { details.append("Примусове виправлення: немає.") }
        if !autoReplace { details.append("Автозаміна: вимкнена.") }
        else if case .autoReplace = d.action { details.append("Автозаміна: є скорочення.") }
        else { details.append("Автозаміна: такого скорочення немає.") }
        if Rules.looksLikeSecret(text) { details.append(skipPasswords ? "Схоже на пароль: так." : "Схоже на пароль, але «Не виправляти слова, схожі на паролі» вимкнено.") }
        if !earlySwitch || !autoMode { details.append("Виправлення під час введення: вимкнено.") }
        else if earlyAt == nil { details.append("Під час введення (до пробілу) розкладка не змінюється.") }
        else if fastResult == nil { details.append("Раннє виправлення залежить від швидкості набору; після пробілу результат той самий.") }

        func shown(_ r: String) -> String { r == text ? "без змін" : "«\(r)»" }
        func block(_ title: String, early: Int?, _ o: (result: String, decision: WordDecision, changes: [String])) -> String {
            "\(title): \(shown(o.result)). " + (o.changes.isEmpty ? "" : "Виправлення: \(o.changes.joined(separator: ", ")). ") + reasons(early: early, o)
        }
        var reason = reasons(early: earlyAt, slow)
        var headline = result == text ? "Без змін: «\(text)»" : "«\(text)» → «\(result)»"
        if fastResult != nil {
            headline = "«\(text)»: результат залежить від швидкості набору"
            reason = block("Якщо між літерами є паузи", early: earlyAt, slow) + "\n\n" + block("Якщо набрати швидко, без пауз", early: nil, fast)
            changes = []
        }
        if paused { // вимкнений UaSwitch нічого не виправляє
            result = text; fastResult = nil; changes = []; headline = "Без змін: «\(text)»"
            reason = "UaSwitch зараз вимкнено, тому нічого не виправляється. Увімкніть його в «Загальних»."
        }
        return Explanation(input: text, result: result, fastResult: fastResult, headline: headline, changes: changes, reason: reason, details: details)
    }

    /// Що саме дав словник правопису.
    static func spellingChanges(_ before: String, _ after: String) -> [String] {
        func count(_ s: String, _ set: String) -> Int { s.filter { set.contains($0) }.count }
        var out: [String] = []
        if count(after, "'’ʼ") > count(before, "'’ʼ") { out.append("додано апостроф") }
        if count(after, "ґҐ") > count(before, "ґҐ") { out.append("«г» замінено на «ґ»") }
        return out
    }

    static func describe(_ j: Detector.Judgement) -> String {
        switch j {
        case .notComparable: return "Два прочитання неможливо порівняти."
        case .digits: return "Слова з цифрами чи «@» не переводяться в іншу розкладку."
        case .tooShort: return "Замало літер: одну літеру UaSwitch не виправляє."
        case .camelCase: return "Велика літера всередині слова (як у назвах «iPhone»): розкладка не змінюється."
        case .shortCurrent: return "Це поширене коротке слово в мові набраної розкладки."
        case .shortOther: return "Коротке слово, яке часто вживається в іншій мові, а в набраній — ні."
        case .moreFrequentOther: return "Слово є в обох мовах, але в іншій воно набагато частіше."
        case .context: return "Слово є в обох мовах, а попередні слова — іншою мовою."
        case .knownCurrent: return "Слово є в словнику набраної розкладки."
        case .knownOther: return "Набраного слова немає в словнику, а ті самі клавіші в іншій розкладці дають відоме слово."
        case .unknownShortOrCaps: return "Жодне прочитання не знайдене в словнику, а коротке чи написане великими літерами слово за буквосполученнями не оцінюється."
        case .contextCurrent: return "Жодне прочитання не знайдене в словнику, а попередні слова — мовою набраної розкладки."
        case .lettersOther: return "Слова немає в словниках, але такі буквосполучення нехарактерні для мови набраної розкладки й характерні для іншої."
        case .noEvidence: return "Немає достатніх підстав: слово не знайдене в іншому словнику, а його буквосполучення не вказують однозначно на іншу мову."
        }
    }
}
