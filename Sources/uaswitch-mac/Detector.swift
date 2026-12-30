import Foundation

/// Порт `AutoDetector.cs` (Windows): частотні словники + триграми букв. Формули й пороги ті самі.
final class Detector {
    private static let margin = 2.0, absBad = -4.6, smooth = 0.02, outOfAlphabet = -12.0
    private static let ratio = 30
    private static let ctxMin = 2, ctxCurRank = 1500, shortCurRank = 3000

    final class Lang {
        var rank: [String: Int] = [:]
        let alpha: Set<Character>
        // Біграми й триграми символів алфавіту (плюс «^», «$») — плоскі масиви; решта (у словниках програми
        // такого немає) — у запасних словниках, тож результат не залежить від вмісту словника.
        private var slots = [UInt8](repeating: 0, count: 0x500)
        private var side = 1
        private var tri: [Double] = [], bi: [Double] = []
        private var otherTri: [UInt64: Double] = [:], otherBi: [UInt64: Double] = [:]
        private let v: Double

        init(words: [String], alphabet: String) {
            alpha = Set(alphabet)
            v = Double(alpha.count + 1)
            for u in ("^$" + alphabet).unicodeScalars where u.value < 0x500 && slots[Int(u.value)] == 0 {
                slots[Int(u.value)] = UInt8(side)
                side += 1
            }
            tri = [Double](repeating: 0, count: side * side * side)
            bi = [Double](repeating: 0, count: side * side)
            rank.reserveCapacity(words.count)
            var i = 0
            var s: [UInt32] = []
            for w in words where !w.isEmpty && rank[w] == nil {
                rank[w] = i
                let wt = 1.0 / Double(i + 10).squareRoot()
                // Символ моделі — перший скаляр графема; без комбінованих знаків і CR графеми = скаляри (швидкий шлях)
                if w.unicodeScalars.allSatisfy(Self.standsAlone) {
                    s.removeAll(keepingCapacity: true)
                    s.append(94); s.append(94) // «^^»
                    for u in w.unicodeScalars { s.append(u.value) }
                    s.append(36) // «$»
                } else {
                    s = Array("^^" + w + "$").map { $0.unicodeScalars.first!.value }
                }
                for j in 2..<s.count {
                    let x = slot(s[j - 2]), y = slot(s[j - 1]), z = slot(s[j])
                    let pair = x != 0 && y != 0
                    if pair { bi[x * side + y] += wt } else { otherBi[Self.key2(s[j - 2], s[j - 1]), default: 0] += wt }
                    if pair && z != 0 { tri[(x * side + y) * side + z] += wt }
                    else { otherTri[(Self.key2(s[j - 2], s[j - 1]) << 21) | UInt64(s[j]), default: 0] += wt }
                }
                i += 1
            }
        }

        private static func standsAlone(_ u: Unicode.Scalar) -> Bool {
            switch u.value {
            case 0x0D: return false
            case 0..<0x300, 0x400..<0x483, 0x48A..<0x530: return true
            default: return false
            }
        }

        private func slot(_ u: UInt32) -> Int { u < 0x500 ? Int(slots[Int(u)]) : 0 }

        private static func key2(_ a: UInt32, _ b: UInt32) -> UInt64 { (UInt64(a) << 21) | UInt64(b) }

        // Відсортовані слова + накопичені ваги: вага префікса = сума ваг слів, що з нього починаються (як у C#).
        private var sorted: [String] = [], cum: [Double] = [0]

        private static func before(_ a: String, _ b: String) -> Bool { a.utf8.lexicographicallyPrecedes(b.utf8) }

        func buildPrefixIndex() {
            // Перші 8 байтів слова одним числом: той самий порядок, що й `before`, але порівняння значно дешевші
            var pairs = rank.map { e -> (key: UInt64, w: String, wt: Double) in
                var key: UInt64 = 0, shift = 56
                for byte in e.key.utf8 {
                    key |= UInt64(byte) << shift
                    if shift == 0 { break }
                    shift -= 8
                }
                return (key, e.key, 1.0 / Double(e.value + 10).squareRoot())
            }
            pairs.sort { $0.key != $1.key ? $0.key < $1.key : Self.before($0.w, $1.w) }
            sorted = pairs.map { $0.w }
            cum = [0]; cum.reserveCapacity(pairs.count + 1)
            for p in pairs { cum.append(cum[cum.count - 1] + p.wt) }
        }

        private func lowerBound(_ key: String) -> Int {
            var lo = 0, hi = sorted.count
            while lo < hi { let mid = (lo + hi) >> 1; if Self.before(sorted[mid], key) { lo = mid + 1 } else { hi = mid } }
            return lo
        }

        func prefixWeight(_ p: String) -> Double { cum[lowerBound(p + "\u{FFFF}")] - cum[lowerBound(p)] }

        func known(_ w: String) -> Int? {
            guard let r = rank[w] else { return nil }
            let n = w.count
            return r < (n <= 2 ? 1500 : n == 3 ? 8000 : Int.max) ? r : nil
        }

        func score(_ w: String) -> Double {
            let s = Array("^^" + w + "$")
            var tot = 0.0
            for j in 2..<s.count {
                let c = s[j]
                if c != "$" && !alpha.contains(c) { tot += Self.outOfAlphabetValue; continue }
                let p = s[j - 2].unicodeScalars.first!.value, q = s[j - 1].unicodeScalars.first!.value, r = c.unicodeScalars.first!.value
                let x = slot(p), y = slot(q), z = slot(r)
                let pair = x != 0 && y != 0
                let bc = pair ? bi[x * side + y] : otherBi[Self.key2(p, q)] ?? 0
                let tc = pair && z != 0 ? tri[(x * side + y) * side + z] : otherTri[(Self.key2(p, q) << 21) | UInt64(r)] ?? 0
                tot += log((tc + Detector.smooth) / (bc + Detector.smooth * v))
            }
            return tot / Double(s.count - 2)
        }
        static let outOfAlphabetValue = Detector.outOfAlphabet
    }

    private(set) var ua: Lang!, en: Lang!
    private var apoKeys = Set<String>(), apoFirst = Set<Character>(), gKeys = Set<String>()
    /// Російські слова з ы/э/ъ/ё (`_ruSig` у Windows): щоб «стороны» не стало «стороні».
    private var ruSig = Set<String>()
    var hasRussianList: Bool { !ruSig.isEmpty }
    func isRussianWord(_ w: String) -> Bool { ruSig.contains(Self.normalize(w).lowercased()) }
    private(set) var ready = false

    /// Повертає false, якщо словників не знайдено.
    func load() -> Bool {
        guard let dir = Dictionaries.directory() else { return false }
        // Три незалежні частини паралельно; `concurrentPerform` повертається лише коли всі готові
        var ukrainian: Lang?, english: Lang?
        DispatchQueue.concurrentPerform(iterations: 3) { part in
            switch part {
            case 0:
                let lang = Lang(words: Dictionaries.words("uk.txt.gz", in: dir), alphabet: "абвгґдеєжзиіїйклмнопрстуфхцчшщьюя'")
                lang.buildPrefixIndex() // заздалегідь: у tap-колбеку будувати не можна
                ukrainian = lang
            case 1:
                let lang = Lang(words: Dictionaries.words("en.txt.gz", in: dir), alphabet: "abcdefghijklmnopqrstuvwxyz'")
                lang.buildPrefixIndex()
                english = lang
            default:
                for k in Dictionaries.words("apo.txt.gz", in: dir) where k.count > 2 {
                    apoKeys.insert(k)
                    if let q = k.firstIndex(of: "'") { apoFirst.insert(k[k.index(after: q)]) }
                }
                for k in Dictionaries.words("g.txt.gz", in: dir) { gKeys.insert(k) }
                for k in Dictionaries.words("ru.txt.gz", in: dir) where !k.isEmpty { ruSig.insert(k) }
            }
        }
        ua = ukrainian
        en = english
        ready = !ua.rank.isEmpty && !en.rank.isEmpty
        return ready
    }

    /// Чи є слово (без хвостових розділових знаків) у словнику мови (`IsKnownWord` у Windows).
    func isKnownWord(_ text: String, isUa: Bool) -> Bool {
        guard ready else { return false }
        let w = Rules.trimEnd(Self.normalize(text), Rules.trailingPunct).lowercased()
        return !w.isEmpty && (isUa ? ua! : en!).rank[w] != nil
    }

    private static let earlyMinLen = 4
    private static let earlyAltWeight = 0.02

    /// Раннє виправлення (порт `ShouldSwitchEarly`): у поточній мові жодне слово так не починається,
    /// а в іншій — є помітна кількість слів. Калібровано в `src/model/early.py`.
    func shouldSwitchEarly(_ curPrefix: String, _ altPrefix: String, curIsUa: Bool) -> Bool {
        guard ready, curPrefix.count >= Self.earlyMinLen, curPrefix.count == altPrefix.count else { return false }
        let cp = Self.normalize(curPrefix), ap = Self.normalize(altPrefix)
        if cp.contains(where: { $0.isNumber }) { return false }
        if Self.isAllUpper(cp) || cp.dropFirst().contains(where: { $0.isUppercase }) { return false }
        let cur = curIsUa ? ua! : en!, alt = curIsUa ? en! : ua!
        let c = cp.lowercased(), a = ap.lowercased()
        if !a.allSatisfy({ alt.alpha.contains($0) }) { return false }
        return cur.prefixWeight(c) == 0 && alt.prefixWeight(a) > Self.earlyAltWeight
    }

    static func normalize(_ s: String) -> String { s.replacingOccurrences(of: "’", with: "'").replacingOccurrences(of: "ʼ", with: "'") }
    private static let punct = Array(Rules.trailingPunct), curPunctExtra = Array("/?&^$#*")

    /// Чим закінчилось порівняння двох прочитань (порядок перевірок — як у `ShouldConvert`).
    enum Judgement: Equatable {
        case notComparable, digits, tooShort, camelCase, shortCurrent, shortOther, moreFrequentOther, context, knownCurrent, knownOther
        case unknownShortOrCaps, contextCurrent, lettersOther, noEvidence
        var converts: Bool { [.shortOther, .moreFrequentOther, .context, .knownOther, .lettersOther].contains(self) }
    }

    /// Чи набрано слово не в тій розкладці. `cur` — текст у поточній розкладці, `alt` — ті ж клавіші в іншій.
    func shouldConvert(_ curText: String, _ altText: String, curIsUa: Bool, ctxUa: Int = 0, ctxEn: Int = 0) -> Bool {
        judge(curText, altText, curIsUa: curIsUa, ctxUa: ctxUa, ctxEn: ctxEn).converts
    }

    /// Те саме рішення разом із причиною: її показує «Перевірка слова».
    func judge(_ curText: String, _ altText: String, curIsUa: Bool, ctxUa: Int = 0, ctxEn: Int = 0) -> Judgement {
        guard ready, curText.count == altText.count else { return .notComparable }
        let ct = Array(Self.normalize(curText)), at = Array(Self.normalize(altText))
        if ct.contains(where: { $0.isNumber }) || ct.contains("@") { return .digits }
        var n = ct.count
        while n > 0, Self.punct.contains(at[n - 1]), Self.punct.contains(ct[n - 1]) || Self.curPunctExtra.contains(ct[n - 1]) { n -= 1 }
        let craw = String(ct[0..<n]), araw = String(at[0..<n])
        let c = craw.lowercased(), a = araw.lowercased()
        if c.count < 2 || a.count < 2 { return .tooShort }
        if Self.isCamelCase(craw) { return .camelCase }

        let cur = curIsUa ? ua! : en!, alt = curIsUa ? en! : ua!
        let curShort = curIsUa ? Self.shortUa : Self.shortEn, altShort = curIsUa ? Self.shortEn : Self.shortUa
        let nAlt = curIsUa ? ctxEn : ctxUa, nCur = curIsUa ? ctxUa : ctxEn
        let favorsAlt = nAlt >= Self.ctxMin && nAlt > nCur
        let favorsCur = nCur >= Self.ctxMin && nCur > nAlt

        var altRank = alt.known(a)
        // «vzx» → «мяч»: апостроф на EN-розкладці набрати нічим — пробуємо з апострофом/ґ
        if altRank == nil, !curIsUa, let sp = fixSpelling(a, apo: "'", apostrophe: true, g: true) { altRank = alt.known(sp) }
        let curRank = cur.rank[c]

        if c.count <= 3 {
            if curShort.contains(c) { return .shortCurrent }
            if altShort.contains(a), curRank == nil || curRank! > Self.shortCurRank { return .shortOther }
        }
        if let cr = curRank {
            if c.count <= 3, let ar = altRank, ar * Self.ratio < cr { return .moreFrequentOther }
            return favorsAlt && altRank != nil && cr > Self.ctxCurRank && c.count >= 3 ? .context : .knownCurrent
        }
        if altRank != nil { return .knownOther }
        if c.count < 4 || Self.isAllUpper(craw) { return .unknownShortOrCaps }
        if favorsCur { return .contextCurrent }
        let sc = cur.score(c), sa = alt.score(a)
        return sc < Self.absBad && sa - sc > Self.margin ? .lettersOther : .noEvidence
    }

    static func isAllUpper(_ s: String) -> Bool { let l = s.filter { $0.isLetter }; return !l.isEmpty && l.allSatisfy { $0.isUppercase } }
    static func isCamelCase(_ s: String) -> Bool { !isAllUpper(s) && s.dropFirst().contains { $0.isUppercase } }

    private static let shortUa = Set("в на не і у з що та до це за а я як про для від так але він все то є ви по ми й ще які під вже або із щоб ж тут чи час ти був нас ну її їх хто де там б всі ні те при без яка має цей зі бо вас вам них ось рік нам же між ці два би той ніж раз теж над тим три ця їм мій сам цю яку ті неї тих яке цих цим наш ним моя усі дві чим хоч мав мої дії маю усе їй аби всю син хай цій ато".split(separator: " ").map(String.init))
    private static let shortEn = Set("the to and of a in i is for you it on was be as are at he not by but my or we an all so his me if one can up out has do no who had her get she new how now its our him see two any us go way may did day too off why got say man use am old own end big put lot few let set god top yet bad men far job try yes run law war car per oh ago guy pay win air bit hit i'd due ask saw low age buy red act fun art".split(separator: " ").map(String.init))

    // MARK: апостроф і ґ (повний словник української — ключі apo/g)

    private func apostrophePos(_ w: [Character]) -> Int {
        for i in 1..<max(w.count, 1) where apoFirst.contains(w[i]) {
            let left = String(w[0..<i]) + "'"
            for k in 1...(w.count - i) where apoKeys.contains(left + String(w[i..<(i + k)])) { return i }
            if apoKeys.contains(left + String(w[i...]) + "$") { return i }
        }
        return -1
    }

    func fixApostrophe(_ word: String, apo: Character) -> String? {
        guard ready, word.count >= 2 else { return nil }
        let low = Array(Self.normalize(word).lowercased())
        guard low.allSatisfy({ $0.isLetter || $0 == "'" || $0 == "-" }) else { return nil }
        var best: [Character]? = nil
        if let q = low.firstIndex(of: "'") {
            var w = low; w.remove(at: q)
            if q == low.lastIndex(of: "'"), apostrophePos(w) != q, ua.rank[String(w)] != nil { best = w }
        } else {
            var i = 1
            while i + 1 < low.count, best == nil {
                if low[i] == "є", "яюєї".contains(low[i + 1]) {
                    var w = low; w.remove(at: i)
                    if apostrophePos(w) == i { w.insert("'", at: i); best = w }
                }
                i += 1
            }
            let p = apostrophePos(low)
            if p > 0 {
                var w = low; w.insert("'", at: p)
                if best == nil || ua.rank[String(w)] != nil { best = w }
            }
        }
        guard let b = best else { return nil }
        let res = String(b).replacingOccurrences(of: "'", with: String(apo))
        let letters = word.filter { $0.isLetter }
        if letters.count > 1 && letters.allSatisfy({ $0.isUppercase }) { return res.uppercased() }
        if word.first!.isUppercase { return res.prefix(1).uppercased() + res.dropFirst() }
        return res
    }

    func fixG(_ word: String) -> String? {
        guard ready, word.count >= 2, word.first!.isLowercase, word.contains("г") else { return nil }
        let low = Array(Self.normalize(word))
        guard low.allSatisfy({ $0.isLetter || $0 == "'" || $0 == "-" }) else { return nil }
        for i in 0..<low.count where low[i] == "г" {
            let left = String(low[0..<i]) + "ґ"
            var hit = false
            var k = 0
            while k <= low.count - i - 1, !hit { hit = gKeys.contains(left + String(low[(i + 1)..<(i + 1 + k)])); k += 1 }
            if hit || gKeys.contains(left + String(low[(i + 1)...]) + "$") {
                return String(low[0..<i]) + "ґ" + String(low[(i + 1)...])
            }
        }
        return nil
    }

    /// Однолітерне слово, яке варто виправити разом із наступним («z ljvf» → «я вдома»; `SingleLetterWord` у Windows).
    static func singleLetterWord(_ s: String, isUa: Bool) -> Bool {
        guard s.count == 1 else { return false }
        let l = s.lowercased()
        return isUa ? "візуаяйоє".contains(l) : l == "a" || l == "i"
    }

    func fixSpelling(_ word: String, apo: Character, apostrophe: Bool, g: Bool) -> String? {
        var cur = word
        if apostrophe, let a = fixApostrophe(cur, apo: apo) { cur = a }
        if g, let b = fixG(cur) { cur = b }
        return cur == word ? nil : cur
    }
}
