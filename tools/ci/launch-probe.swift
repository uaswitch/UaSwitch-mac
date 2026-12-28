// Для launch-dmg.sh: вікна процесу на екрані та штатний вихід.
//   launch-probe windows <pid>  — кількість звичайних вікон (рівень 0, не менше 200×100); значок у меню-барі не рахується
//   launch-probe quit <pid>     — те саме, що «Вийти» ззовні (NSRunningApplication.terminate)
import AppKit

let args = CommandLine.arguments
guard args.count == 3, let pid = pid_t(args[2]) else { exit(2) }
switch args[1] {
case "windows":
    let all = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
    print(all.filter { w in
        guard w[kCGWindowOwnerPID as String] as? pid_t == pid, w[kCGWindowLayer as String] as? Int == 0,
              let b = w[kCGWindowBounds as String] as? [String: Any] else { return false }
        return (b["Width"] as? Double ?? 0) >= 200 && (b["Height"] as? Double ?? 0) >= 100
    }.count)
case "quit":
    guard let app = NSRunningApplication(processIdentifier: pid), app.terminate() else { exit(1) }
default:
    exit(2)
}
