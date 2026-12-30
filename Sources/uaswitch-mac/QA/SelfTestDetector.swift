import Foundation
import Compression

/// Захист завантаження словників і моделі (TST-11 для OPT-03): розбір gzip, n-грами, префікси й еталон рішень.
func detectorLoadingChecks(_ detector: Detector, _ check: (String, Bool, String) -> Void) {
    // Розбір рядків: пробіли обрізаються, порожні рядки випадають, CRLF — не роздільник (один графем)
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("uaswitch-dict-test-\(getpid())", isDirectory: true)
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let text = "\n  кіт \n\tdog\t\n\nа\u{301}б\n\u{A0}x\u{A0}\n \ny\r\nz\nlast"
    let src = [UInt8](text.utf8)
    var packed = [UInt8](repeating: 0, count: src.count + 64)
    let n = compression_encode_buffer(&packed, packed.count, src, src.count, nil, COMPRESSION_ZLIB)
    var gz: [UInt8] = [0x1f, 0x8b, 8, 0, 0, 0, 0, 0, 0, 3] + packed[0..<n] + [0, 0, 0, 0]
    for shift in [0, 8, 16, 24] { gz.append(UInt8(truncatingIfNeeded: src.count >> shift)) }
    try? Data(gz).write(to: dir.appendingPathComponent("t.txt.gz"))
    let got = Dictionaries.words("t.txt.gz", in: dir)
    check("словники: розбір рядків (пробіли, порожні, CRLF, без кінцевого переносу)", got == ["кіт", "dog", "а\u{301}б", "x", "", "y\r\nz", "last"], "\(got.map { $0.debugDescription })")

    // Модель мови проти прямого обчислення: чужі для алфавіту символи, комбіновані знаки, дублікати, порожні
    let words = ["кіт", "кит", "ab-c", "кіт", "", "е\u{301}ж", "їжак", "ік", "a1", "^x$", "\u{301}ки", "\u{1F600}а"]
    let alphabet = "абвгґдеєжзиіїйклмнопрстуфхцчшщьюя'"
    let lang = Detector.Lang(words: words, alphabet: alphabet)
    lang.buildPrefixIndex()
    var rank: [String: Int] = [:], tri: [String: Double] = [:], bi: [String: Double] = [:]
    for w in words where !w.isEmpty && rank[w] == nil {
        let i = rank.count
        rank[w] = i
        let s = Array("^^" + w + "$").map { String($0.unicodeScalars.first!) }
        for j in 2..<s.count {
            tri[s[j - 2] + " " + s[j - 1] + " " + s[j], default: 0] += 1 / Double(i + 10).squareRoot()
            bi[s[j - 2] + " " + s[j - 1], default: 0] += 1 / Double(i + 10).squareRoot()
        }
    }
    func reference(_ w: String) -> Double {
        let chars = Array("^^" + w + "$"), s = chars.map { String($0.unicodeScalars.first!) }, v = Double(Set(alphabet).count + 1)
        var total = 0.0
        for j in 2..<s.count {
            if chars[j] != "$" && !alphabet.contains(chars[j]) { total += -12; continue }
            let b = s[j - 2] + " " + s[j - 1]
            total += log(((tri[b + " " + s[j]] ?? 0) + 0.02) / ((bi[b] ?? 0) + 0.02 * v))
        }
        return total / Double(s.count - 2)
    }
    let probes = words + ["ки", "к-і", "-а", "а1", "1а", "жж", "е\u{301}", "\u{301}", "xxx", "😀", "ак"]
    let wrong = probes.filter { abs(lang.score($0) - reference($0)) > 1e-12 }
    check("словники: n-грами й score збігаються з прямим обчисленням", lang.rank == rank && wrong.isEmpty, "\(wrong)")
    let badPrefix = probes.flatMap { p in [p, String(p.prefix(1)), String(p.prefix(2))] }.filter { p in
        !p.isEmpty && abs(lang.prefixWeight(p) - rank.filter { Array($0.key.utf8).starts(with: Array(p.utf8)) }.values.reduce(0) { $0 + 1 / Double($1 + 10).squareRoot() }) > 1e-12
    }
    check("словники: вага префікса збігається з прямою сумою", badPrefix.isEmpty, "\(badPrefix)")

    check("словники: UA 80000, EN 60000, російський список, усе готове", detector.ready && detector.hasRussianList && detector.ua.rank.count == 80000 && detector.en.rank.count == 60000, "")
    let digest = detectorDigest(detector)
    check("детектор: рішення й оцінки на вибірці словників незмінні (еталон)", digest == 0x9aff4c176d74d0e7, String(format: "%016llx", digest))
}

/// Відбиток `judge`, `score`, `shouldSwitchEarly`, `fixSpelling` на кожному 97-му слові (набраному в обох розкладках).
private func detectorDigest(_ d: Detector) -> UInt64 {
    let en = Array("`qwertyuiop[]asdfghjkl;'zxcvbnm,."), ua = Array("'йцукенгшщзхїфівапролджєячсмитьбю")
    let toUa = Dictionary(uniqueKeysWithValues: zip(en, ua)), toEn = Dictionary(uniqueKeysWithValues: zip(ua, en))
    var hash: UInt64 = 0xcbf29ce484222325
    func mix(_ s: String) { for b in s.utf8 { hash = (hash ^ UInt64(b)) &* 0x100000001b3 } }
    for (lang, isUa) in [(d.ua!, true), (d.en!, false)] {
        for (w, rank) in lang.rank.sorted(by: { $0.value < $1.value }) where rank % 97 == 0 {
            let other = String(w.map { (isUa ? toEn : toUa)[$0] ?? $0 })
            for (cur, alt, curIsUa) in [(w, other, isUa), (other, w, !isUa)] {
                for ctx in [0, 2] { mix("\(d.judge(cur, alt, curIsUa: curIsUa, ctxUa: ctx))\(d.judge(cur, alt, curIsUa: curIsUa, ctxEn: ctx))") }
                mix("\(d.shouldSwitchEarly(String(cur.prefix(4)), String(alt.prefix(4)), curIsUa: curIsUa))")
                mix(String(format: "%.9f %.9f", (curIsUa ? d.ua! : d.en!).score(cur), (curIsUa ? d.en! : d.ua!).score(alt)))
            }
            mix(d.fixSpelling(w, apo: "’", apostrophe: true, g: true) ?? "-")
            mix(d.fixSpelling(w.filter { $0 != "'" }.replacingOccurrences(of: "ґ", with: "г"), apo: "'", apostrophe: true, g: true) ?? "-")
        }
    }
    return hash
}
