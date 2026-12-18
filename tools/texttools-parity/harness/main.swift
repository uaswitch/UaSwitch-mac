import Foundation
func hex(_ s: String) -> String { s.utf16.map { String(format: "%04x", $0) }.joined() }
if CommandLine.arguments.count > 1 && CommandLine.arguments[1] == "props" {
    for i in 0..<65536 {
        let c = UInt16(i)
        var f = 0
        if TextTools.isLetter(c) { f |= 1 }; if TextTools.isUpper(c) { f |= 2 }; if TextTools.isWhite(c) { f |= 4 }
        if TextTools.isWhite(c) { f |= 8 }; if TextTools.isDigit(c) { f |= 16 }
        print(String(format: "%04x %d %04x %04x", i, f, TextTools.lower(c), TextTools.upper(c)))
    }
    exit(0)
}
while let line = readLine() {
    // рядок може містити неповні (сурогатні) одиниці: працюємо з UTF-16 напряму
    var u: [UInt16] = []; var i = line.startIndex
    while line.distance(from: i, to: line.endIndex) >= 4 { let j = line.index(i, offsetBy: 4); u.append(UInt16(line[i..<j], radix: 16)!); i = j }
    let t = String(decoding: u, as: UTF16.self)
    print("\(hex(TextTools.transliterate(t))) \(TextTools.cycleCase(t).map(hex) ?? "-") \(TextTools.hasCyrillic(t) ? "1" : "0") \(TextTools.amountInWords(t).map(hex) ?? "-")")
}
