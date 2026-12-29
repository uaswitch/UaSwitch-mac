import Cocoa

/// M9.6, блок E2: довідка, «Повідомити про проблему…», «Відкрити журнал». Браузер і програми не запускаються.
func selfTestHelp(tmp: URL, check: (String, Bool, String) -> Void) {
    func ok(_ name: String, _ value: Bool, _ detail: String = "") { check("M9.6 E2: " + name, value, detail) }

    let url = Help.issueURL, parts = URLComponents(url: url, resolvingAgainstBaseURL: false)
    ok("Issue — лише в офіційному macOS-репозиторії", url.scheme == "https" && url.host == "github.com" && url.path == "/uaswitch/UaSwitch-mac/issues/new", url.absoluteString)
    let body = parts?.queryItems?.first?.value ?? ""
    ok("адреса несе лише тіло Issue, без журналу чи інших полів", parts?.queryItems?.map(\.name) == ["body"] && body == Help.issueBody && url.absoluteString.allSatisfy(\.isASCII) && url.absoluteString.count < 4000, "\(url.absoluteString.count)")
    // уся змінна частина — три значення; решта — сталий шаблон
    let lines = body.components(separatedBy: "\n").filter { !$0.isEmpty }
    let os = ProcessInfo.processInfo.operatingSystemVersion
    ok("діагностика — версія, macOS, архітектура і нічого більше", lines == ["Що сталося:", "Що мало статися:", "У якій програмі:", "---", "UaSwitch \(Product.version)",
        "macOS \(os.majorVersion).\(os.minorVersion).\(os.patchVersion)", "Архітектура: \(Product.architecture)", "Issue бачать усі: не вставляйте паролі та приватний текст."], "\(lines)")
    ok("архітектура відома", ["x86_64", "arm64"].contains(Product.architecture))
    ok("рядок старту в журналі бере ті самі дані", LogEvent.launchText(packaged: true) == "--- Старт UaSwitch \(Product.version), macOS \(Product.macOSVersion), \(Product.architecture) ---")
    ok("інструкція та конфіденційність — файли офіційного репозиторію", Help.guide.absoluteString == "https://github.com/uaswitch/UaSwitch-mac/blob/main/docs/install.md"
       && Help.privacy.absoluteString == "https://github.com/uaswitch/UaSwitch-mac/blob/main/PRIVACY.md")
    ok("довідка описує macOS, а не Windows", ["Backspace", "Двічі Shift", "⌃⌥L", "⌃⌥T", "Контроль вводу", "Доступність", "Повідомити про проблему…", "Secure Input"].allSatisfy(Help.text.contains)
       && ["Windows", "Ctrl+", "Alt+", "Pause", "трей"].allSatisfy { !Help.text.contains($0) })

    // журнал: файл, а якщо його немає чи не відкрився — тека й повідомлення, мовчазної відмови немає
    let dir = tmp.appendingPathComponent("help", isDirectory: true), file = dir.appendingPathComponent(FileLog.fileName)
    var asked: [URL] = [], opens = true
    func openLog() -> String? { asked = []; return Help.openLog(in: dir) { asked.append($0); return opens } }
    var said = openLog()
    ok("немає теки даних — нічого не відкривається, але є повідомлення", asked.isEmpty && said?.contains("теки даних") == true && !FileManager.default.fileExists(atPath: dir.path), said ?? "nil")
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    said = openLog()
    ok("журналу ще немає — тека й повідомлення", asked.map(\.path) == [dir.path] && said?.hasPrefix("Журналу ще немає — відкрито теку даних") == true, said ?? "nil")
    opens = false; said = openLog()
    ok("журналу немає і тека не відкрилась — повідомлення зі шляхом", said?.hasPrefix("Журналу ще немає. Він з'явиться тут: ") == true && said?.hasSuffix(FileLog.fileName) == true, said ?? "nil")
    try? Data("рядок\n".utf8).write(to: file)
    opens = true; said = openLog()
    ok("«Відкрити журнал» відкриває сам файл без повідомлень", asked.map(\.path) == [file.path] && said == nil, said ?? "nil")
    opens = false; said = openLog()
    ok("нічого не відкрилось — повідомлення зі шляхом", asked.map(\.path) == [file.path, dir.path] && said?.hasPrefix("Не вдалося відкрити журнал. Файл: ") == true, said ?? "nil")
    asked = []; said = Help.openLog(in: dir) { asked.append($0); return $0.path == dir.path }
    ok("файл нічим відкрити — тека й повідомлення", said?.hasPrefix("Не вдалося відкрити журнал — відкрито його теку") == true, said ?? "nil")

    // CHANGELOG називає поточну версію. У `.app` його немає: шлях передає tools/qa/selftest-dmg.sh, без нього — видимий SKIP
    var places: [URL] = [], parent = Bundle.main.executableURL?.resolvingSymlinksInPath()
    while let p = parent, p.path != "/" { parent = p.deletingLastPathComponent(); places.append(parent!.appendingPathComponent("CHANGELOG.md")) }
    let given = ProcessInfo.processInfo.environment["UASWITCH_CHANGELOG"].map { URL(fileURLWithPath: $0) }
    if given == nil && Bundle.main.bundleURL.pathExtension == "app" { print("SKIP CHANGELOG: у .app його немає, UASWITCH_CHANGELOG не задано") }
    else {
        let log = (given.map { [$0] } ?? places).lazy.compactMap { try? String(contentsOf: $0, encoding: .utf8) }.first
        ok("CHANGELOG має розділ поточної версії", log?.contains("## \(Product.version)") == true)
    }
}
