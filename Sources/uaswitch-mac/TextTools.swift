import Foundation

/// Перетворення тексту: транслітерація (КМУ №55), сума прописом, регістр по колу. Чисті функції без стану й без системних викликів.
/// Порт `TextTools.cs` (Windows). Усі розбіжності між .NET і Swift у поняттях «літера», «велика», «пробіл», регістрі символів
/// усунено явно (див. `isLetter`, `isUpper`, `isWhite`, `lower`, `upper`): робота йде над UTF-16 одиницями, як у C#,
/// тож символи поза BMP (емодзі, сурогати) ніколи не вважаються літерами й проходять без змін.
enum TextTools {
    // MARK: поняття .NET (char.IsLetter, char.IsUpper, char.IsWhiteSpace, ToLower/UpperInvariant)

    /// Один UTF-16 символ. Сурогатні половини лишаються окремими одиницями, як `char` у C#.
    typealias Ch = UInt16

    private static func scalar(_ c: Ch) -> Unicode.Scalar? { Unicode.Scalar(UInt32(c)) } // nil для сурогатів

    /// `char.IsLetter`: категорії Lu, Ll, Lt, Lm, Lo.
    static func isLetter(_ c: Ch) -> Bool {
        guard let s = scalar(c) else { return false }
        switch s.properties.generalCategory {
        case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter: return true
        default: return false
        }
    }
    /// `char.IsUpper`: лише Lu (титульні літери Lt — ні).
    static func isUpper(_ c: Ch) -> Bool { scalar(c)?.properties.generalCategory == .uppercaseLetter }
    /// `char.IsWhiteSpace` / `\s` у .NET: Zs, Zl, Zp, \t\n\v\f\r, U+0085.
    static func isWhite(_ c: Ch) -> Bool {
        if (0x09...0x0D).contains(c) || c == 0x85 { return true }
        guard let s = scalar(c) else { return false }
        switch s.properties.generalCategory { case .spaceSeparator, .lineSeparator, .paragraphSeparator: return true; default: return false }
    }
    /// `\d` у .NET: Unicode Nd (лише BMP).
    static func isDigit(_ c: Ch) -> Bool { scalar(c)?.properties.generalCategory == .decimalNumber }
    static func isAsciiDigit(_ c: Ch) -> Bool { (0x30...0x39).contains(c) }

    /// Простий (1:1) регістровий відповідник, як `char.ToUpperInvariant/ToLowerInvariant`: якщо повне відображення Unicode
    /// складається не з одного символа BMP, символ лишається як є. Турецькі İ/ı інваріантна культура не чіпає.
    private static func mapped(_ c: Ch, upper: Bool) -> Ch {
        if c == 0x130 || c == 0x131 { return c }
        if upper { // простий (титульний) відповідник .NET там, де повне відображення Unicode — кілька символів; ſ (U+017F) .NET не чіпає
            if c == 0x17F { return c }
            if (0x1F80...0x1F87).contains(c) || (0x1F90...0x1F97).contains(c) || (0x1FA0...0x1FA7).contains(c) { return c + 8 }
            if c == 0x1FB3 { return 0x1FBC }; if c == 0x1FC3 { return 0x1FCC }; if c == 0x1FF3 { return 0x1FFC }
        }
        guard let s = scalar(c) else { return c }
        let m = upper ? s.properties.uppercaseMapping : s.properties.lowercaseMapping
        let u = Array(m.utf16)
        return u.count == 1 ? u[0] : c
    }
    static func lower(_ c: Ch) -> Ch { mapped(c, upper: false) }
    static func upper(_ c: Ch) -> Ch { mapped(c, upper: true) }
    /// Регістр цілого рядка (`string.ToLowerInvariant/ToUpperInvariant`): на відміну від `char`, розуміє сурогатні пари
    /// (напр. дезеретські 𐐨 → 𐐀), тож для символів поза BMP відображення береться з повного кодового пункту.
    private static func mapString(_ s: [Ch], upper up: Bool) -> [Ch] {
        var out: [Ch] = [], i = 0
        out.reserveCapacity(s.count)
        while i < s.count {
            let c = s[i]
            if UTF16.isLeadSurrogate(c), i + 1 < s.count, UTF16.isTrailSurrogate(s[i + 1]) {
                let cp = 0x10000 + ((UInt32(c) - 0xD800) << 10) + (UInt32(s[i + 1]) - 0xDC00)
                var r = [c, s[i + 1]]
                if let sc = Unicode.Scalar(cp) {
                    let m = Array((up ? sc.properties.uppercaseMapping : sc.properties.lowercaseMapping).unicodeScalars)
                    if m.count == 1 { r = Array(String(m[0]).utf16) }
                }
                out += r; i += 2
            } else { out.append(mapped(c, upper: up)); i += 1 }
        }
        return out
    }
    private static func lower(_ s: [Ch]) -> [Ch] { mapString(s, upper: false) }
    private static func upper(_ s: [Ch]) -> [Ch] { mapString(s, upper: true) }
    private static func str(_ u: [Ch]) -> String { String(decoding: u, as: UTF16.self) }
    private static func ch(_ c: Character) -> Ch { c.utf16.first! }

    // MARK: Регістр по колу

    /// Малі → ВЕЛИКІ → З Великої → малі. `nil`, якщо літер немає.
    static func cycleCase(_ s: String) -> String? {
        let u = Array(s.utf16)
        guard u.contains(where: isLetter) else { return nil }
        let lo = lower(u), up = upper(u), ti = title(u)
        if u == lo { return str(up) }
        if u == up { return str(ti != up ? ti : lo) }
        return str(lo)
    }

    /// «З Великої» після пробілу, дефіса, «, ", ( (перша літера слова велика, решта малі).
    private static func title(_ s: [Ch]) -> [Ch] {
        var out: [Ch] = [], start = true
        out.reserveCapacity(s.count)
        for c in s {
            out.append(start ? upper(c) : lower(c))
            if isLetter(c) { start = false }
            else if isWhite(c) || c == ch("-") || c == ch("«") || c == ch("\"") || c == ch("(") { start = true }
        }
        return out
    }

    // MARK: Транслітерація (постанова КМУ №55 від 27.01.2010)

    private static let tr: [Ch: String] = {
        let pairs: [(Character, String)] = [
            ("а", "a"), ("б", "b"), ("в", "v"), ("г", "h"), ("ґ", "g"), ("д", "d"), ("е", "e"), ("є", "ie"),
            ("ж", "zh"), ("з", "z"), ("и", "y"), ("і", "i"), ("ї", "i"), ("й", "i"), ("к", "k"), ("л", "l"),
            ("м", "m"), ("н", "n"), ("о", "o"), ("п", "p"), ("р", "r"), ("с", "s"), ("т", "t"), ("у", "u"),
            ("ф", "f"), ("х", "kh"), ("ц", "ts"), ("ч", "ch"), ("ш", "sh"), ("щ", "shch"), ("ь", ""), ("ю", "iu"), ("я", "ia")]
        return Dictionary(uniqueKeysWithValues: pairs.map { (ch($0.0), $0.1) })
    }()
    /// На початку слова: Є→Ye, Ї→Yi, Й→Y, Ю→Yu, Я→Ya
    private static let trStart: [Ch: String] = Dictionary(uniqueKeysWithValues: [("є", "ye"), ("ї", "yi"), ("й", "y"), ("ю", "yu"), ("я", "ya")].map { (ch($0.0), $0.1) })
    /// Апостроф усередині слова — частина слова й не передається: ' ’ ʼ `
    private static let apostrophes: Set<Ch> = [0x27, 0x2019, 0x2BC, 0x60]

    /// «Шевченко Олександр» → «Shevchenko Oleksandr», «Згурський» → «Zghurskyi».
    static func transliterate(_ text: String) -> String {
        let u = Array(text.utf16)
        var out: [Ch] = [], i = 0
        // Токени, як у регулярному виразі `[\p{L}'’ʼ`]+|[^\p{L}'’ʼ`]+`: слова (літери й апострофи) та решта (лишається без змін)
        func inWord(_ c: Ch) -> Bool { isLetter(c) || apostrophes.contains(c) }
        while i < u.count {
            let w = inWord(u[i]); var j = i
            while j < u.count, inWord(u[j]) == w { j += 1 }
            let part = Array(u[i..<j])
            out += w ? transliterateWord(part) : part
            i = j
        }
        return str(out)
    }

    private static func transliterateWord(_ word: [Ch]) -> [Ch] {
        let letters = word.filter(isLetter)
        let allUpper = letters.count > 1 && letters.allSatisfy(isUpper)
        var out: [Ch] = [], start = true
        for (i, c) in word.enumerated() {
            if apostrophes.contains(c) { continue } // апостроф не передається
            let lc = lower(c)
            var t: [Ch]
            if start, let st = trStart[lc] { t = Array(st.utf16) }
            else if lc == ch("г"), i > 0, lower(word[i - 1]) == ch("з") { t = Array("gh".utf16) } // «зг» → «zgh»
            else if let x = tr[lc] { t = Array(x.utf16) }
            else { t = [c] }
            start = false
            if t.isEmpty { continue }
            if allUpper { t = upper(t) }
            else if isUpper(c) { t = [upper(t[0])] + t.dropFirst() }
            out += t
        }
        return out
    }

    /// Чи є кирилиця: А–ї (U+0410…U+0457), Ґ ґ Є І Ї.
    static func hasCyrillic(_ s: String) -> Bool {
        s.utf16.contains { (0x0410...0x0457).contains($0) || [0x0490, 0x0491, 0x0404, 0x0454, 0x0406, 0x0456, 0x0407, 0x0457].contains($0) }
    }

    // MARK: Сума прописом (гривні й копійки)

    private static let unitsM = ["", "один", "два", "три", "чотири", "п'ять", "шість", "сім", "вісім", "дев'ять"]
    private static let unitsF = ["", "одна", "дві", "три", "чотири", "п'ять", "шість", "сім", "вісім", "дев'ять"]
    private static let teens = ["десять", "одинадцять", "дванадцять", "тринадцять", "чотирнадцять", "п'ятнадцять",
                                "шістнадцять", "сімнадцять", "вісімнадцять", "дев'ятнадцять"]
    private static let tens = ["", "", "двадцять", "тридцять", "сорок", "п'ятдесят", "шістдесят", "сімдесят", "вісімдесят", "дев'яносто"]
    private static let hundreds = ["", "сто", "двісті", "триста", "чотириста", "п'ятсот", "шістсот", "сімсот", "вісімсот", "дев'ятсот"]

    /// 1 — перша форма, 2–4 — друга, 0 і 5–20 — третя: «гривня / гривні / гривень».
    static func form(_ n: Int64, _ one: String, _ few: String, _ many: String) -> String {
        let d100 = n % 100, d10 = n % 10
        if (11...14).contains(d100) { return many }
        return d10 == 1 ? one : (2...4).contains(d10) ? few : many
    }

    private static func triad(_ n: Int, _ feminine: Bool) -> String {
        var parts: [String] = []
        if n / 100 > 0 { parts.append(hundreds[n / 100]) }
        let r = n % 100
        if r >= 10 && r < 20 { parts.append(teens[r - 10]) }
        else {
            if r / 10 > 0 { parts.append(tens[r / 10]) }
            if r % 10 > 0 { parts.append((feminine ? unitsF : unitsM)[r % 10]) }
        }
        return parts.joined(separator: " ")
    }

    /// Ціле число словами; `feminine` — для «гривня» (одна, дві). Для від'ємних значень, як і в оригіналі, результат не визначений
    /// (оригінал не падає, а дає порожні групи); викликач передає лише невід'ємні.
    static func numberToWords(_ n: Int64, feminine: Bool) -> String {
        if n == 0 { return "нуль" }
        var parts: [String] = []
        let scales: [(Int64, String, String, String, Bool)] = [
            (1_000_000_000_000, "трильйон", "трильйони", "трильйонів", false),
            (1_000_000_000, "мільярд", "мільярди", "мільярдів", false),
            (1_000_000, "мільйон", "мільйони", "мільйонів", false),
            (1_000, "тисяча", "тисячі", "тисяч", true),
        ]
        for (size, one, few, many, fem) in scales {
            let t = Int(n / size % 1000)
            if t == 0 { continue }
            parts.append(triad(t, fem))
            parts.append(form(Int64(t), one, few, many))
        }
        let rest = Int(n % 1000)
        if rest > 0 { parts.append(triad(rest, feminine)) }
        return parts.joined(separator: " ")
    }

    /// «1250,50», «1 250.5 грн», «₴1250» → «Одна тисяча двісті п'ятдесят гривень 50 копійок». Не число → `nil`.
    /// Розбіжність з оригіналом: цифри не з ASCII (напр. арабсько-індійські) у копійках оригінал зустрічає винятком `FormatException`,
    /// тут — `nil`, як і для гривень.
    static func amountInWords(_ text: String) -> String? {
        // Trim(), потім U+00A0 і U+202F → пробіл
        var s = Array(text.utf16)
        func trim(_ a: [Ch]) -> [Ch] {
            var lo = 0, hi = a.count
            while lo < hi, isWhite(a[lo]) { lo += 1 }
            while hi > lo, isWhite(a[hi - 1]) { hi -= 1 }
            return Array(a[lo..<hi])
        }
        s = trim(s).map { $0 == 0xA0 || $0 == 0x202F ? 0x20 : $0 }
        // (?i)\s*(грн\.?|гривень|гривні|гривня|uah|₴)\s* → " " (скрізь), потім Trim()
        let words: [[Ch]] = ["грн", "гривень", "гривні", "гривня", "uah", "₴"].map { Array($0.utf16) }
        func matchWord(at p: Int) -> Int? { // довжина збігу ключового слова (без урахування регістру), порядок як у регулярному виразі
            for (k, w) in words.enumerated() {
                guard p + w.count <= s.count, zip(w, s[p..<(p + w.count)]).allSatisfy({ lower($0) == lower($1) }) else { continue }
                var len = w.count
                if k == 0, p + len < s.count, s[p + len] == 0x2E { len += 1 } // «грн.»
                return len
            }
            return nil
        }
        var cleaned: [Ch] = [], i = 0
        while i < s.count {
            var j = i
            while j < s.count, isWhite(s[j]) { j += 1 }
            if let len = matchWord(at: j) {
                j += len
                while j < s.count, isWhite(s[j]) { j += 1 }
                cleaned.append(0x20); i = j
            } else { cleaned.append(s[i]); i += 1 }
        }
        s = trim(cleaned)

        // ^(\d{1,3}(?:[ '’]\d{3})+|\d+)(?:[.,](\d{1,2}))?$
        func isSep(_ c: Ch) -> Bool { c == 0x20 || c == 0x27 || c == 0x2019 }
        func digits(from p: Int) -> Int { var q = p; while q < s.count, isDigit(s[q]) { q += 1 }; return q }
        var p = digits(from: 0)
        guard p > 0 else { return nil }
        var intDigits: [Ch]
        if p < s.count, isSep(s[p]) { // з розділювачами тисяч
            guard (1...3).contains(p) else { return nil }
            intDigits = Array(s[0..<p])
            while p < s.count, isSep(s[p]) {
                let q = digits(from: p + 1)
                guard q - (p + 1) == 3 else { return nil }
                intDigits += s[(p + 1)..<q]; p = q
            }
        } else { intDigits = Array(s[0..<p]) }
        var kopDigits: [Ch]? = nil
        if p < s.count {
            guard s[p] == 0x2E || s[p] == 0x2C else { return nil }
            let q = digits(from: p + 1)
            guard (1...2).contains(q - (p + 1)), q == s.count else { return nil }
            kopDigits = Array(s[(p + 1)..<q]); p = q
        }
        guard p == s.count else { return nil }
        // long.TryParse / int.Parse: лише цифри ASCII
        guard intDigits.count <= 15, intDigits.allSatisfy(isAsciiDigit), let hrn = Int64(str(intDigits)) else { return nil }
        var kop: Int64 = 0
        if var k = kopDigits {
            guard k.allSatisfy(isAsciiDigit) else { return nil }
            while k.count < 2 { k.append(0x30) } // «1,5» — це 50 копійок
            kop = Int64(str(k))!
        }
        let kopText = (kop < 10 ? "0" : "") + String(kop)
        let words2 = numberToWords(hrn, feminine: true) + " " + form(hrn, "гривня", "гривні", "гривень")
            + " " + kopText + " " + form(kop, "копійка", "копійки", "копійок")
        let u = Array(words2.utf16)
        return str([upper(u[0])] + u.dropFirst())
    }
}
