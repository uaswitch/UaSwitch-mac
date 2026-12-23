import Carbon
import Foundation

// Тимчасові джерела введення для E2E M6.4. Вимикається лише те, що увімкнув сам тест (журнал); решту не чіпаємо.
//   sources snapshot <знімок>                  — поточна розкладка й увімкнені джерела
//   sources enable <знімок> <журнал> <id>…     — увімкнути те, чого немає; id пишеться в журнал ДО виклику TIS
//   sources restore <знімок> <журнал>          — повернути розкладку, переконатись, і лише тоді вимкнути увімкнене тестом
//   sources verify <знімок> <журнал>           — звірити (окремим свіжим процесом)
// Код 1 — будь-яка помилка TIS або непідтверджений стан.
// E2E_M64_FAKE=<файл стану> замінює TIS файлом (для test-run.sh): справжні джерела введення не чіпаються.

protocol Backend {
    func enabled() -> [String]
    func current() -> String
    func enable(_ id: String) -> OSStatus
    func disable(_ id: String) -> OSStatus
    func select(_ id: String) -> OSStatus
}

struct TIS: Backend {
    private func id(_ s: TISInputSource) -> String {
        TISGetInputSourceProperty(s, kTISPropertyInputSourceID).map { Unmanaged<CFString>.fromOpaque($0).takeUnretainedValue() as String } ?? ""
    }
    private func list(all: Bool) -> [TISInputSource] { TISCreateInputSourceList(nil, all)?.takeRetainedValue() as? [TISInputSource] ?? [] }
    private func apply(_ i: String, _ f: (TISInputSource) -> OSStatus) -> OSStatus { list(all: true).first { id($0) == i }.map(f) ?? OSStatus(paramErr) }
    func enabled() -> [String] { list(all: false).map(id) }
    func current() -> String { id(TISCopyCurrentKeyboardInputSource().takeRetainedValue()) }
    func enable(_ i: String) -> OSStatus { apply(i, TISEnableInputSource) }
    func disable(_ i: String) -> OSStatus { apply(i, TISDisableInputSource) }
    func select(_ i: String) -> OSStatus { apply(i, TISSelectInputSource) }
}

/// Файл: рядки `current <id>` та `enabled <id>`. `E2E_M64_FAKE_FAIL` = enable|disable|select|noswitch; `E2E_M64_LOG` — журнал викликів.
struct Fake: Backend {
    let path: String
    private let env = ProcessInfo.processInfo.environment
    private func lines() -> [String] { ((try? String(contentsOfFile: path, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init) }
    private func write(_ l: [String]) { try! l.joined(separator: "\n").write(toFile: path, atomically: true, encoding: .utf8) }
    private func log(_ s: String) {
        guard let p = env["E2E_M64_LOG"] else { return }
        let old = (try? String(contentsOfFile: p, encoding: .utf8)) ?? ""
        try! (old + s + "\n").write(toFile: p, atomically: true, encoding: .utf8)
    }
    private func fails(_ op: String) -> Bool { env["E2E_M64_FAKE_FAIL"] == op }
    func enabled() -> [String] { lines().filter { $0.hasPrefix("enabled ") }.map { String($0.dropFirst(8)) } }
    func current() -> String { lines().first { $0.hasPrefix("current ") }.map { String($0.dropFirst(8)) } ?? "" }
    func enable(_ i: String) -> OSStatus { log("enable \(i)"); if fails("enable") { return -1 }; write(lines() + ["enabled \(i)"]); return noErr }
    func disable(_ i: String) -> OSStatus { log("disable \(i)"); if fails("disable") { return -1 }; write(lines().filter { $0 != "enabled \(i)" }); return noErr }
    func select(_ i: String) -> OSStatus {
        log("select \(i)"); if fails("select") { return -1 }
        if !fails("noswitch") { write(["current \(i)"] + lines().filter { !$0.hasPrefix("current ") }) }
        return noErr
    }
}

let tis: Backend = ProcessInfo.processInfo.environment["E2E_M64_FAKE"].map { Fake(path: $0) as Backend } ?? TIS()

func die(_ s: String) -> Never { print("ПОМИЛКА: \(s)"); exit(1) }
func read(_ path: String) -> [String] {
    guard let s = try? String(contentsOfFile: path, encoding: .utf8) else { die("не читається \(path)") }
    return s.split(separator: "\n").map(String.init)
}
func write(_ l: [String], _ path: String) {
    do { try l.joined(separator: "\n").write(toFile: path, atomically: true, encoding: .utf8) } catch { die("не записується \(path)") }
}
/// Стан TIS оновлюється не миттєво: чекаємо до 2 с.
func confirm(_ ok: () -> Bool) -> Bool {
    let end = Date().addingTimeInterval(2)
    while !ok() { if Date() > end { return false }; RunLoop.current.run(until: Date().addingTimeInterval(0.05)) }
    return true
}
/// Знімок: перший рядок — поточне джерело, далі увімкнені.
func snapshot(_ path: String) -> (current: String, enabled: Set<String>) {
    let l = read(path)
    guard l.count >= 2 else { die("знімок порожній чи пошкоджений") }
    return (l[0], Set(l.dropFirst()))
}

let a = Array(CommandLine.arguments.dropFirst())
switch (a.first, a.count) {
case ("snapshot", 2):
    let cur = tis.current(), on = tis.enabled().sorted()
    guard !cur.isEmpty, !on.isEmpty else { die("TIS не повернув поточне чи увімкнені джерела") }
    write([cur] + on, a[1])
    print("поточна: \(cur)\nувімкнені: \(on.joined(separator: ", "))")
case ("enable", 4...):
    _ = snapshot(a[1])
    var ours: [String] = []
    write(ours, a[2])
    for i in a.dropFirst(3) where !tis.enabled().contains(i) {
        ours.append(i); write(ours, a[2])
        let e = tis.enable(i)
        guard e == noErr, confirm({ tis.enabled().contains(i) }) else { die("не вдалося увімкнути \(i) (код \(e))") }
        print("увімкнено \(i)")
    }
case ("restore", 3):
    let s = snapshot(a[1])
    let ours = FileManager.default.fileExists(atPath: a[2]) ? read(a[2]) : []
    if tis.current() != s.current {
        let e = tis.select(s.current)
        guard e == noErr, confirm({ tis.current() == s.current }) else { die("не вдалося повернути \(s.current) (код \(e), зараз \(tis.current())); нічого не вимикаю") }
    }
    var bad: [String] = []
    for i in ours where !s.enabled.contains(i) && tis.enabled().contains(i) {
        let e = tis.disable(i)
        if e == noErr && confirm({ !tis.enabled().contains(i) }) { print("вимкнено \(i)") } else { bad.append("\(i) (код \(e))") }
    }
    if !bad.isEmpty { die("не вимкнено: \(bad.joined(separator: ", "))") }
case ("verify", 3):
    let s = snapshot(a[1])
    let ours = FileManager.default.fileExists(atPath: a[2]) ? read(a[2]) : []
    let on = Set(tis.enabled())
    var bad: [String] = []
    if tis.current() != s.current { bad.append("поточна \(tis.current()) замість \(s.current)") }
    let lost = s.enabled.subtracting(on); if !lost.isEmpty { bad.append("зникли: \(lost.sorted().joined(separator: ", "))") }
    let left = on.intersection(ours).subtracting(s.enabled); if !left.isEmpty { bad.append("лишились увімкнені тестом: \(left.sorted().joined(separator: ", "))") }
    let foreign = on.subtracting(s.enabled).subtracting(ours)
    if !foreign.isEmpty { print("УВАГА: з'явились сторонні джерела (не чіпаю): \(foreign.sorted().joined(separator: ", "))") }
    if !bad.isEmpty { die(bad.joined(separator: "; ")) }
    print("ВІДНОВЛЕНО: поточна \(s.current), увімкнене тестом вимкнено")
default:
    die("використання: snapshot|enable|restore|verify (див. коментар на початку файлу)")
}
