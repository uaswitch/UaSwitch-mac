import Carbon
import Foundation

// Знімок і відновлення джерел введення для E2E M6.4.
//   sources snapshot <файл>  — поточна розкладка й увімкнені джерела
//   sources enable <id>…     — тимчасово увімкнути
//   sources restore <файл>   — вимкнути все, чого не було у знімку, і повернути розкладку
//   sources verify <файл>    — звірити зі знімком; код 1, якщо стан не збігся. Окремим свіжим процесом: процес restore
//                              бачив у списку джерела, яких не було ні в знімку, ні в наступному процесі (причину не встановлено).
func prop(_ s: TISInputSource, _ k: CFString) -> AnyObject? {
    TISGetInputSourceProperty(s, k).map { Unmanaged<AnyObject>.fromOpaque($0).takeUnretainedValue() }
}
func id(_ s: TISInputSource) -> String { prop(s, kTISPropertyInputSourceID) as? String ?? "" }
func list(all: Bool) -> [TISInputSource] { TISCreateInputSourceList(nil, all)?.takeRetainedValue() as? [TISInputSource] ?? [] }
func enabled() -> [String] { list(all: false).map(id).sorted() }
func current() -> String { id(TISCopyCurrentKeyboardInputSource().takeRetainedValue()) }
func find(_ i: String) -> TISInputSource? { list(all: true).first { id($0) == i } }

let a = Array(CommandLine.arguments.dropFirst())
switch a.first {
case "snapshot":
    try! ([current()] + enabled()).joined(separator: "\n").write(toFile: a[1], atomically: true, encoding: .utf8)
    print("поточна: \(current())\nувімкнені: \(enabled().joined(separator: ", "))")
case "enable":
    for i in a.dropFirst() {
        guard let s = find(i) else { print("немає джерела \(i)"); continue }
        print("увімкнути \(i): \(TISEnableInputSource(s))")
    }
case "restore":
    let lines = try! String(contentsOfFile: a[1], encoding: .utf8).split(separator: "\n").map(String.init)
    let cur = lines[0], want = Set(lines.dropFirst())
    if let s = find(cur) { TISSelectInputSource(s) }
    for i in enabled() where !want.contains(i) { if let s = find(i) { print("вимкнути \(i): \(TISDisableInputSource(s))") } }
case "verify":
    let lines = try! String(contentsOfFile: a[1], encoding: .utf8).split(separator: "\n").map(String.init)
    let ok = enabled() == lines.dropFirst().sorted() && current() == lines[0]
    print("після відновлення: поточна \(current()); увімкнені: \(enabled().joined(separator: ", "))")
    print(ok ? "ВІДНОВЛЕНО: збігається зі знімком" : "УВАГА: стан не збігається зі знімком (\(a[1]))")
    exit(ok ? 0 : 1)
default:
    print("snapshot|enable|restore|verify"); exit(2)
}
