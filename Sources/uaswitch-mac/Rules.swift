import Foundation

/// Порт правил ком і регістру з Windows: `CommaRules.cs` та відповідні функції `Converter.cs`
/// (IsCapsPattern, IsTwoCapsPattern, SentenceEnded, WantsSentenceCap, HasInnerPunct, LooksLikeFileOrDomain)
/// і `PasswordGuard.LooksLikeSecret`. Чиста логіка без доступу до системи — перевіряється в `--selftest`.
enum Rules {
    // MARK: коми (CommaRules.cs)

    private static func set(_ s: String) -> Set<String> { Set(s.split(separator: " ").map(String.init)) }

    /// Сполучники, перед якими кома ставиться завжди: «знаю, що», «прийшов, бо».
    private static let conjunctions = set("що щоб але проте однак зате тобто а бо якщо хоча оскільки ніби наче неначе немов немовби нібито доки")
    /// «Який», «котрий», «чий» в усіх формах.
    private static let relatives = set("який яка яке які якого якої якому якій яким якими яких яку якім котрий котра котре котрі котрого котрої котрому котрій котрим котрими котрих котру чий чия чиє чиї чийого чиєї чийому чиїй чиїм чиїх чию")
    /// Питальні слова починають підрядне, лише коли за ними займенник.
    private static let questionWords = set("як де куди звідки коли чому навіщо скільки")
    private static let pronouns = set("я ти він вона воно ми ви вони його її їх мене тебе нас вас мені тобі нам вам їм йому їй")
    private static let prepositions = set("в у на за про до з із зі від над під по без при через між перед після біля для серед крізь щодо завдяки")
    /// Після цих слів кома не ставиться: «тому що», «так як», «поки що», «для того щоб».
    private static let noCommaAfter = set("і й та а але або чи ні не то бо ніж аніж тому того так тоді будь казна бозна хтозна невідомо незнамо лише тільки хоч хоча якщо коли де куди проте однак щоб що аби ж же б би це все усе вже уже ще саме навіть аж от ось ото ну мов мовби наче неначе ніби нібито начебто мабуть адже тож отже також теж поки доки мало дещо хто дехто ніхто хтось кожен кожний чого такий така таке такі таким там тут більше менше більш менш ледве мовляв незважаючи попри тобто зате який яка яке які котрий котра котре котрі як")

    static func isWordChar(_ c: Character) -> Bool { c.isLetter || c == "'" || c == "’" }
    private static func isPlainWord(_ s: String) -> Bool { !s.isEmpty && s.allSatisfy(isWordChar) }
    private static func isUkrainian(_ s: String) -> Bool { s.unicodeScalars.contains { (0x0400...0x04FF).contains($0.value) } }

    private static func canPrecede(_ prev: String) -> Bool {
        guard let last = prev.last, last.isLetter else { return false } // уже є кома чи інший знак
        if !isUkrainian(prev) || prev.contains(where: { $0.isNumber }) { return false }
        return !noCommaAfter.contains(prev.lowercased())
    }

    /// recent — попередні слова (як на екрані), word — щойно набране. Де ставити кому: 0 — перед word,
    /// 1 — перед останнім з recent, -1 — не ставити.
    static func commaWhere(_ recent: [String], _ word: String) -> Int {
        let w = word.lowercased(), n = recent.count
        if w.isEmpty || !isUkrainian(word) { return -1 }
        // «знаю де він» → «знаю, де він»
        if pronouns.contains(w), n >= 2, questionWords.contains(recent[n - 1].lowercased()), isPlainWord(recent[n - 1]), canPrecede(recent[n - 2]) { return 1 }
        if !conjunctions.contains(w) && !relatives.contains(w) { return -1 }
        if n == 0 { return -1 }
        // «місто в якому» → «місто, в якому»
        if relatives.contains(w), prepositions.contains(recent[n - 1].lowercased()), isPlainWord(recent[n - 1]) {
            return n >= 2 && canPrecede(recent[n - 2]) ? 1 : -1
        }
        return canPrecede(recent[n - 1]) ? 0 : -1
    }

    // MARK: розділові знаки в слові

    static func trimEnd(_ s: String, _ chars: String) -> String {
        var t = Substring(s)
        while let l = t.last, chars.contains(l) { t = t.dropLast() }
        return String(t)
    }
    static let trailingPunct = ".,!?;:\")»"

    /// Розділовий знак усередині слова між літерами: «Привіт,як», «file.txt».
    static func hasInnerPunct(_ s: String) -> Bool {
        let c = Array(s)
        guard c.count > 2 else { return false }
        return (1..<(c.count - 1)).contains { !isWordChar(c[$0]) && c[$0 - 1].isLetter && c[$0 + 1].isLetter && c[$0] != "-" }
    }

    /// «file.txt», «google.com», «e.g» — латиниця з крапкою, після якої 1–4 літери.
    static func looksLikeFileOrDomain(_ s: String) -> Bool {
        let c = Array(s)
        guard let dot = c.lastIndex(of: "."), dot > 0, dot < c.count - 1 else { return false }
        let ext = c[(dot + 1)...]
        func latin(_ ch: Character) -> Bool { ch.isASCII && ch.isLetter }
        return ext.count <= 4 && ext.allSatisfy(latin) && c[dot - 1].isLetter && c.contains(where: latin)
    }

    /// Літери впереміш з цифрами або символами всередині («Qwe12rty», «a1b2», «p@ss»): схоже на пароль чи код.
    static func looksLikeSecret(_ s: String) -> Bool {
        let core = Array(trimEnd(s, trailingPunct))
        if core.contains(where: { $0.isLetter }) && core.contains(where: { $0.isNumber }) { return true }
        return core.count > 2 && (1..<(core.count - 1)).contains { "@#$%^&*_=+~".contains(core[$0]) }
    }

    // MARK: регістр

    /// пРИВІТ: перша літера мала, решта великі (наслідок увімкненого Caps Lock).
    static func isCapsPattern(_ s: String) -> Bool {
        let l = s.filter { $0.isLetter }
        return l.count >= 2 && l.first!.isLowercase && l.dropFirst().allSatisfy { $0.isUppercase }
    }

    /// ПРивіт: дві перші великі, далі щонайменше дві малі.
    static func isTwoCapsPattern(_ s: String) -> Bool {
        let c = Array(s)
        guard c.count >= 4, c[0].isLetter, c[1].isLetter else { return false }
        let rest = c.dropFirst(2).filter { $0.isLetter }
        return c[0].isUppercase && c[1].isUppercase && rest.count >= 2 && rest.allSatisfy { $0.isLowercase }
    }

    // Скорочення з крапкою, після яких речення не закінчується
    private static let abbr = set("вул просп пров бул пл буд кв обл смт ім тис млн млрд грн коп див напр рис табл ст рр пп ін інш тел проф доц акад гр зам кг км см мм хв сек год розд абз арк вип стор прим порівн etc vs mr mrs ms dr st no jr sr inc ltd approx dept fig vol")

    /// Чи закінчилося речення на попередньому слові: «справи.», «Так!», «чому?»
    static func sentenceEnded(_ recent: [String]) -> Bool {
        guard let last = recent.last else { return false }
        let p = trimEnd(last, "»\")'")
        guard p.count >= 3, let e = p.last, ".!?".contains(e) else { return false }
        if p.hasSuffix("..") || p.hasSuffix("…") { return false } // три крапки — часто посеред думки
        var core = Substring(trimEnd(p, ".!?"))
        while let f = core.first, "«\"(".contains(f) { core = core.dropFirst() }
        if core.count < 2 || core.contains(where: { $0.isNumber }) || core.contains(".") { return false } // ініціали, «т.д.», «5.»
        if !core.allSatisfy({ $0.isLetter || $0 == "'" || $0 == "’" || $0 == "-" }) { return false }
        return e != "." || !abbr.contains(core.lowercased())
    }

    /// Умови великої літери на початку речення (без налаштувань і програми): слово мале, без цифр і знаків усередині, а попереднє слово закінчило речення.
    static func wantsSentenceCap(_ finalText: String, recent: [String]) -> Bool {
        guard let f = finalText.first, f.isLowercase else { return false }
        guard trimEnd(finalText, trailingPunct).allSatisfy({ $0.isLetter || $0 == "'" || $0 == "’" || $0 == "-" }) else { return false }
        return sentenceEnded(recent)
    }

    // MARK: примусовий переклад (TypedForced у Converter.cs)

    /// У списку записано саме набране кирилицею («пеф», а не «gta»): рахуємо лише кирилицю, яка не є українським словом,
    /// і лише коли переклад — латинські літери. Так «gta», набране правильно, не стане «пеф».
    static func typedForced(cur: String, alt: String, curIsUa: Bool, curListed: Bool, curKnownUa: Bool) -> Bool {
        curIsUa && curListed && !curKnownUa && trimEnd(alt, trailingPunct).allSatisfy { $0.isASCII && $0.isLetter }
    }

    // MARK: пробіл після розділового знака (TrySpaceAfterPunct)

    /// «Привіт,як» → («Привіт», «,», «як»), якщо знак один, стоїть усередині, а обидві частини — слова. Перевірку словника робить виклик.
    static func splitAtPunct(_ text: String) -> (left: String, punct: Character, right: String)? {
        let c = Array(text)
        guard c.count >= 3 else { return nil }
        var p = -1
        for i in 1..<(c.count - 1) where ",;!?".contains(c[i]) { if p >= 0 { return nil }; p = i }
        guard p >= 0 else { return nil }
        let l = String(c[0..<p]), r = String(c[(p + 1)...])
        guard l.allSatisfy(isWordChar), r.allSatisfy(isWordChar) else { return nil }
        return (l, c[p], r)
    }
}
