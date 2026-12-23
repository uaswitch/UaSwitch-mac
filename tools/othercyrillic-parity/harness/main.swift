import Foundation
// Драйвер Swift-порту: рядок «fixOther fixUa excepted \t ru \t ua \t en» → «ua», «en» або «-».
let det = Detector()
guard det.load() else { FileHandle.standardError.write(Data("немає словників\n".utf8)); exit(2) }
while let line = readLine() {
    let p = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
    let f = Array(p[0])
    let t = OtherCyrillic.decide(ru: p[1], ua: p[2], en: p[3], fixOther: f[0] == "1", fixUaInRu: f[1] == "1", detector: det, excepted: { _ in f[2] == "1" })
    print(t == .ua ? "ua" : t == .en ? "en" : "-")
}
