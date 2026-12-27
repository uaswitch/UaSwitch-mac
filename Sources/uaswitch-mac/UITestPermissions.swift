import Cocoa

/// `--uitest-quit-probe`: окрема копія показує справжнє вікно дозволу й чекає, чи закриє її запит на вихід (так робить «Quit & Reopen»).
/// `held` — поведінка без виправлення (AppKit за замовчуванням), контроль: без неї перевірка нічого не доводила б.
func runQuitProbe(held: Bool, pressQuit: Bool, logDir: URL?) -> Never {
    if let logDir { startJournal(dir: logDir) } // той самий журнал, що й у звичайному запуску, але в тестовій теці
    Startup.holdsTermination = held
    Startup.onAlertShown = { window in
        _ = after(0.5) {
            print("SHOWN level=\(window.level.rawValue) active=\(NSApp.isActive) key=\(window.isKeyWindow)"); fflush(stdout)
            func all(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(all) }
            if pressQuit { window.contentView.map(all)?.compactMap { $0 as? NSButton }.first { $0.title == "Вийти" }?.performClick(nil) }
        }
    }
    _ = after(12) { exit(7) } // вікно не лишається на екрані, навіть якщо тест обірвався
    exit(Startup.askInputMonitoring() == .quit ? 3 : 8) // «Вийти» під час запуску — як у `runMenuBar`
}

private func quitRequest(held: Bool, log: URL? = nil) -> (shown: String, exited: Bool) {
    let p = Process(), pipe = Pipe()
    p.executableURL = Bundle.main.executableURL
    p.arguments = ["--uitest-quit-probe"] + (held ? ["--held"] : []) + (log.map { ["--log", $0.path] } ?? [])
    p.standardOutput = pipe; p.standardError = FileHandle.nullDevice
    let ended = DispatchSemaphore(value: 0)
    p.terminationHandler = { _ in ended.signal() }
    guard (try? p.run()) != nil else { return ("", false) }
    defer { if p.isRunning { p.terminate(); p.waitUntilExit() } }
    let shown = String(decoding: pipe.fileHandleForReading.availableData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    guard shown.hasPrefix("SHOWN"), let app = NSRunningApplication(processIdentifier: p.processIdentifier) else { return (shown, false) }
    guard app.terminate() else { return (shown + " (запит не надіслано)", false) }
    let end = Date().addingTimeInterval(4)
    var exited = false
    while !exited && Date() < end { // запит на вихід іде через run loop цього процесу
        RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        exited = ended.wait(timeout: .now()) == .success
    }
    return (shown, exited && p.terminationStatus == 0)
}

/// M9.6, блок A, частина `--uitest`: справжні вікна дозволів (закриваються таймером), справжні меню й пункт меню-бару з
/// попередженням, сторінка «Загальні» без дозволів. Дозволів не читає й не змінює, системних запитів не викликає.
/// Знімаються лише власні вікна процесу.
func permissionUIChecks(controller: SettingsController, settings: SettingsWindowController, shots: String?, deny: @escaping (Bool) -> Void,
                        problems: @escaping () -> [String], check: @escaping (String, Bool, String) -> Void, pump: @escaping (Double) -> Void) {
    func ok(_ name: String, _ value: Bool, _ detail: String = "") { check("M9.6 A: " + name, value, detail) }
    func all(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(all) }
    func shoot(_ window: Int, _ file: String) {
        guard let shots else { return }
        let path = URL(fileURLWithPath: shots, isDirectory: true).appendingPathComponent(file + ".png").path
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture"); p.arguments = ["-x", "-o", "-l\(window)", path]
        try? p.run()
        while p.isRunning { usleep(20_000) } // без обертання run loop: знімок робиться й усередині відстеження меню
        ok("знімок \(file)", p.terminationStatus == 0 && FileManager.default.fileExists(atPath: path), path)
    }
    /// Вікна повідомлень, які зараз видно. Вікно значка меню-бару (`NSStatusBarWindow`) теж має кнопку з назвою, але це не
    /// повідомлення; виключається лише цей клас.
    func alerts() -> [NSWindow] {
        NSApp.windows.filter { w in w.isVisible && w !== settings.window && w.className != "NSStatusBarWindow"
            && w.contentView.map { all($0).contains { ($0 as? NSButton)?.title.isEmpty == false } } == true }
    }

    /// Показати вікно, перевірити й натиснути першу кнопку.
    func modal(_ file: String, buttons expected: [String], title: String, extra: () -> Void = {}, _ show: () -> Void) {
        var seen = false
        withoutActuallyEscaping(extra) { extra in
            let timer = Timer(timeInterval: 1.2, repeats: false) { _ in
                guard let window = NSApp.modalWindow, let content = window.contentView else { return }
                seen = true
                content.layoutSubtreeIfNeeded()
                let texts = all(content).compactMap { ($0 as? NSTextField)?.stringValue }.filter { !$0.isEmpty }
                let buttons = all(content).compactMap { $0 as? NSButton }.filter { !$0.isHidden && !$0.title.isEmpty }
                ok("\(file): заголовок і порядок «−»/«+»", texts.contains(title) && texts.contains { $0.contains("«−»") && $0.contains("«+»") }, "\(texts)")
                ok("\(file): кнопки", Set(buttons.map { $0.title }) == Set(expected), "\(buttons.map { $0.title })")
                let clipped = all(content).compactMap { $0 as? NSTextField }.filter { !$0.isHidden && !$0.stringValue.isEmpty && $0.frame.height + 0.5 < $0.sizeThatFits(NSSize(width: $0.frame.width, height: 10_000)).height }
                ok("\(file): текст не обрізаний і вікно на екрані", clipped.isEmpty && NSScreen.screens.contains { $0.frame.contains(window.frame) }, "\(window.frame.size)")
                ok("\(file): одне вікно повідомлення", alerts().count == 1, "\(alerts().count)")
                ok("\(file): не поверх інших вікон і не тримає вихід", window.level == .normal && !window.preventsApplicationTerminationWhenModal
                   && NSApp.activationPolicy() == .regular, "level=\(window.level.rawValue)")
                extra()
                shoot(window.windowNumber, file)
                buttons.first { $0.title == expected.last }?.performClick(nil)
            }
            RunLoop.main.add(timer, forMode: .common)
            show()
            timer.invalidate()
        }
        pump(0.3)
        ok("\(file): показано й закрито", seen && NSApp.modalWindow == nil && alerts().isEmpty, "seen=\(seen) alerts=\(alerts().count)")
    }

    // сторож: вікно чи меню, що не закрилось, не має лишитися на екрані людини
    let watchdog = DispatchWorkItem { print("FAIL M9.6 A: вікно чи меню не закрилось, тест зупинено"); fflush(stdout); _exit(1) }
    DispatchQueue.global().asyncAfter(deadline: .now() + 90, execute: watchdog)
    defer { watchdog.cancel() }
    let policy = NSApp.activationPolicy()
    defer { NSApp.setActivationPolicy(policy) }
    let free = quitRequest(held: false), held = quitRequest(held: true)
    ok("запит на вихід закриває програму з відкритим вікном дозволу", free.exited, free.shown)
    ok("вікно під час запуску не тримається поверх інших", free.shown.contains("level=0"), free.shown)
    ok("контроль: з поведінкою AppKit за замовчуванням не закриває", !held.exited && held.shown.hasPrefix("SHOWN"), held.shown)
    print("вікно окремої копії: \(free.shown)")
    // M9.6 E1: «Вихід» і тоді, коли програму завершують із відкритим стартовим вікном, — і рівно один раз
    let logs = FileManager.default.temporaryDirectory.appendingPathComponent("uaswitch-quit-\(ProcessInfo.processInfo.processIdentifier)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: logs) }
    func journalLines(_ name: String) -> [String] {
        ((try? String(contentsOf: logs.appendingPathComponent(name).appendingPathComponent(FileLog.fileName), encoding: .utf8)) ?? "")
            .split(separator: "\n").map { String($0.dropFirst(25)) }
    }
    let asked = LogEvent.permissionWindow(.inputMonitoring).text
    let request = quitRequest(held: false, log: logs.appendingPathComponent("request"))
    let requested = journalLines("request")
    ok("запит на вихід зі стартовим вікном: один «Вихід» у журналі", request.exited && requested.count == 3 && Array(requested.suffix(2)) == [asked, LogEvent.quit.text], "\(requested)")
    let button = Process()
    button.executableURL = Bundle.main.executableURL
    button.arguments = ["--uitest-quit-probe", "--quit-button", "--log", logs.appendingPathComponent("button").path]
    button.standardOutput = FileHandle.nullDevice; button.standardError = FileHandle.nullDevice
    let ran = (try? button.run()) != nil
    if ran { button.waitUntilExit() }
    let pressed = journalLines("button")
    ok("«Вийти» у стартовому вікні: один «Вихід» у журналі", ran && button.terminationStatus == 3 && pressed.count == 3 && Array(pressed.suffix(2)) == [asked, LogEvent.quit.text],
       "\(ran ? button.terminationStatus : -1) \(pressed)")
    do { // регресія: значок меню-бару з назвою не лічиться як вікно повідомлення, а прибраний зникає
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button!.title = "UA"; pump(0.5)
        let window = item.button!.window
        ok("значок меню-бару з назвою видно, але він не вікно повідомлення", window?.isVisible == true && NSApp.windows.contains { $0 === window } && alerts().isEmpty,
           "\(window?.className ?? "nil") \(alerts().map { $0.className })")
        NSStatusBar.system.removeStatusItem(item); pump(0.5)
        ok("прибраний значок не лишає видимого вікна", window?.isVisible != true)
    }
    for (theme, name) in [(NSAppearance.Name.aqua, "light"), (.darkAqua, "dark")] {
        NSApp.appearance = NSAppearance(named: theme)

        var choice: Startup.PermissionChoice?
        modal("permission-input-\(name)", buttons: ["Відкрити системні параметри", "Перевірити знову", "Вийти"],
              title: "UaSwitch потрібен дозвіл «Контроль вводу»") { choice = Startup.askInputMonitoring() }
        ok("«Вийти» означає вихід (\(name))", choice == .quit)
        var access: Startup.AccessChoice?
        modal("permission-access-\(name)", buttons: ["Відкрити системні параметри", "Перевірити знову", "Продовжити без виправлень"],
              title: "UaSwitch потрібен дозвіл «Доступність»") { access = Startup.askAccessibility() }
        ok("«Продовжити без виправлень» (\(name))", access == .proceed)
        var explained: Bool?, second: Bool? = true
        modal("permission-explain-\(name)", buttons: ["Відкрити системні параметри", "Закрити"], title: Permission.accessibility.missingTitle,
              extra: {
                  second = Startup.explain(.inputMonitoring)
                  ok("повторний виклик пояснення не створює другого вікна (\(name))", second == nil && alerts().count == 1, "\(alerts().count)")
              }) { explained = Startup.explain(.accessibility) }
        ok("«Закрити» не відкриває системні параметри (\(name))", explained == false)

        // сторінка «Загальні» без дозволів
        settings.show(); settings.sidebar.select(.general); deny(true)
        let window = settings.window!
        NSApp.activate(ignoringOtherApps: true); window.makeKeyAndOrderFront(nil); window.makeFirstResponder(settings.sidebar.outline); pump(1.5)
        ok("«Загальні» без дозволів: обидва «Не дозволено», пояснення видно, нічого не обрізано (\(name))",
           settings.pane?.labels["inputMonitoring"]?.stringValue == "Не дозволено" && settings.pane?.labels["accessibility"]?.stringValue == "Не дозволено"
           && settings.pane?.labels["updateHint"]?.isHidden == false && problems().isEmpty, "\(problems())")
        shoot(window.windowNumber, "general-denied-\(name)")
        deny(false); pump(0.3)
        ok("«Загальні» з дозволами: пояснення сховане (\(name))", settings.pane?.labels["updateHint"]?.isHidden == true && problems().isEmpty)

        // значок і меню з попередженням — справжній пункт меню-бару на час перевірки
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        StatusIcon.show(on: item.button!, style: StatusIcon.flags, base: "UA", paused: false, excluded: false, autoPaused: false, warning: true)
        item.button!.appearance = NSAppearance(named: theme)
        pump(0.8)
        ok("значок у меню-барі «⚠︎ UA», видимий (\(name))", item.button!.title == "⚠︎ UA" && item.button!.image == nil && (item.button!.window?.frame.width ?? 0) > 0)
        if let w = item.button!.window?.windowNumber { shoot(w, "status-warning-\(name)") }
        let t = Target(controller) // окремий на тему: пункт винятку не може належати двом меню
        let menu = buildMenu(t)
        t.showWarnings([.inputMonitoring, .accessibility], in: menu)
        menu.appearance = NSAppearance(named: theme)
        var shown: [Int] = [], ticks = 0
        // Повторюваний таймер: знімок один раз, а закриття — доки меню справді не закриється
        let timer = Timer(timeInterval: 0.5, repeats: true) { _ in
            ticks += 1
            if ticks > 2 { menu.cancelTracking() }
            guard ticks == 2 else { return }
            let list = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] ?? []
            shown = list.filter { $0[kCGWindowOwnerPID as String] as? Int32 == ProcessInfo.processInfo.processIdentifier && ($0[kCGWindowLayer as String] as? Int ?? 0) >= 101 }
                .compactMap { $0[kCGWindowNumber as String] as? Int }
            if let w = shown.first { shoot(w, "menu-warning-\(name)") }
        }
        RunLoop.main.add(timer, forMode: .common)
        if let screen = NSScreen.main { menu.popUp(positioning: nil, at: NSPoint(x: screen.visibleFrame.midX, y: screen.visibleFrame.maxY - 40), in: nil) }
        timer.invalidate()
        ok("меню з попередженнями відкрилось один раз (\(name))", shown.count == 1, "\(shown.count)")
        ok("меню: два попередження вгорі (\(name))", menu.items.prefix(3).map { $0.title } == ["⚠︎ Немає дозволу «Контроль вводу»…", "⚠︎ Немає дозволу «Доступність»…", ""])
        let statusWindow = item.button!.window
        NSStatusBar.system.removeStatusItem(item); pump(0.5)
        ok("значок із попередженням прибрано з меню-бару (\(name))", statusWindow?.isVisible != true)
    }
    NSApp.appearance = nil
}
