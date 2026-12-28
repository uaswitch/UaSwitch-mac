import Cocoa
import Carbon

// uaswitch-mac. Режими production: (без аргументів) меню-бар | --status.
// QA-конфігурація (`tools/qa/build.sh`, прапорець UASWITCH_QA) додає: --selftest | --e2e | --uitest [тека скриншотів] | --uitest-system | --uitest-recovery
let args = CommandLine.arguments.dropFirst()

// Аргументи перевіряються першими: до словників, даних, налаштувань, замка однієї копії й клавіатури
#if UASWITCH_QA
// QA-збірка ніколи не запускається як звичайна програма: без тестового режиму вона працювала б зі справжніми даними
let modes = ["--status", "--selftest", "--e2e", "--uitest", "--uitest-system", "--uitest-recovery", "--uitest-quit-probe"]
if !args.contains(where: modes.contains) {
    fputs("QA-збірка UaSwitch запускається лише з тестовим режимом: \(modes.joined(separator: " "))\n", stderr)
    exit(2)
}
// `--uitest-recovery`: справжній порядок запуску на тимчасових даних, без слухача клавіатури, меню-бару й гарячих клавіш.
// Хибні параметри завершують запуск тут же
let recoveryTest = RecoveryTest(Array(args))
#else
// Аргументи macOS (`-psn_…`, `-AppleLanguages …`) мають один дефіс і не відхиляються
if let unknown = args.first(where: { $0.hasPrefix("--") && $0 != "--status" }) {
    fputs("UaSwitch не підтримує аргумент \(unknown). Підтримується лише --status\n", stderr)
    exit(2)
}
#endif

let detector = Detector(), layouts = Layouts()

func loadModel() -> Bool {
    let t0 = Date()
    guard detector.load() else { journal(.dictionariesMissing); log("Немає словників (UASWITCH_DICT або Sources/uaswitch-mac/Dictionaries)"); return false }
    layouts.refresh()
    journal(.dictionaries(ua: detector.ua.rank.count, en: detector.en.rank.count, milliseconds: Int(Date().timeIntervalSince(t0) * 1000)))
    journal(.layouts(ua: layouts.ua != nil, en: layouts.en != nil))
    log("Словники: UA \(detector.ua.rank.count), EN \(detector.en.rank.count), \(Int(Date().timeIntervalSince(t0) * 1000)) мс; розкладки: UA=\(layouts.ua?.id ?? "—") EN=\(layouts.en?.id ?? "—")")
    return layouts.ready
}

func permissions() -> String {
    "Accessibility=\(AXIsProcessTrusted()) InputMonitoring=\(CGPreflightListenEventAccess()) PostEvent=\(CGPreflightPostEventAccess()) SecureInput=\(IsSecureEventInputEnabled())"
}

func journalPermissions() {
    journal(.permissions(accessibility: AXIsProcessTrusted(), inputMonitoring: CGPreflightListenEventAccess(), postEvent: CGPreflightPostEventAccess(), secureInput: IsSecureEventInputEnabled()))
}

if args.contains("--status") { _ = loadModel(); print(permissions()); exit(0) }
#if UASWITCH_QA
if args.contains("--selftest") { exit(runSelfTest() ? 0 : 1) }
if args.contains("--uitest-quit-probe") {
    let logDir = args.firstIndex(of: "--log").flatMap { args.indices.contains($0 + 1) ? URL(fileURLWithPath: args[$0 + 1], isDirectory: true) : nil }
    runQuitProbe(held: args.contains("--held"), pressQuit: args.contains("--quit-button"), logDir: logDir)
}
#endif

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
// Звичайний запуск: меню-бар. Лише в ньому причини незапуску показуються вікном
#if UASWITCH_QA
let isMenuBar = !["--e2e", "--uitest", "--uitest-system", "--uitest-recovery"].contains(where: args.contains)
let needsKeyboard = isMenuBar || args.contains("--e2e")
#else
let isMenuBar = true, needsKeyboard = true
#endif

// Файл журналу — лише в звичайному запуску
if isMenuBar {
    startJournal(dir: WordList.defaultDir)
    NSSetUncaughtExceptionHandler { e in journal(.uncaughtException(e.name)); appLog?.flush() }
}

// Клавіатуру слухає лише одна копія. Замок — до відновлення імпорту й читання налаштувань
var instanceLock: Startup.InstanceLock?
if needsKeyboard {
    switch Startup.InstanceLock.acquire() {
    case .acquired(let lock): instanceLock = lock
    case .unavailable: journal(.instanceLockUnavailable); log("Не вдалося створити замок однієї копії: запуск без нього")
    case .busy:
        journal(.secondInstance)
        quitJournaled = true
#if UASWITCH_QA
        if isMenuBar { Startup.reportAlreadyRunning() } else { log("UaSwitch уже запущено: E2E не стартує") }
#else
        Startup.reportAlreadyRunning()
#endif
        exit(4)
    }
}

guard loadModel() else {
    if isMenuBar { Startup.reportModelFailure(dictionaries: detector.ready) }
    exit(2)
}

#if UASWITCH_QA
// E2E працює з тимчасовою текою списків: справжні exceptions.txt / force.txt користувача не чіпаємо
let e2eData = FileManager.default.temporaryDirectory.appendingPathComponent("uaswitch-e2e-\(ProcessInfo.processInfo.processIdentifier)", isDirectory: true)
let isTest = args.contains("--e2e") || args.contains("--uitest") || args.contains("--uitest-system")
let dataDir = recoveryTest?.dir ?? (isTest ? e2eData : WordList.defaultDir)
let store = recoveryTest.map { SettingsStore(suiteName: $0.suite) } ?? SettingsStore()
#else
let isTest = false
let dataDir = WordList.defaultDir
let store = SettingsStore()
#endif
// Перерваний імпорт повертаємо до того, як прочитано списки й налаштування
let recovery = isTest ? nil : Transfer.recover(dir: dataDir, store: store)
switch recovery {
case .restored: journal(.importRestored)
case .failed: journal(.importRecoveryFailed)
case nil: break
}
let monitor = Monitor(detector: detector, layouts: layouts, dataDir: dataDir)
monitor.verbose = true
// Налаштування зберігаються між запусками (UserDefaults); E2E працює зі стандартними значеннями й справжніх налаштувань не чіпає
#if UASWITCH_QA
let settings = recoveryTest == nil ? SettingsController(monitor: monitor, store: store)
    : SettingsController(monitor: monitor, store: store, applyHotkeys: { _ in [] }, unregisterHotkeys: {})
#else
let settings = SettingsController(monitor: monitor, store: store)
#endif
if !isTest { settings.load() }

#if UASWITCH_QA
if args.contains("--e2e") {
    runE2E(monitor)
} else if args.contains("--uitest-system") {
    runSystemUITest(monitor, dataDir: e2eData)
} else if let i = args.firstIndex(of: "--uitest") {
    runUITest(monitor, dataDir: e2eData, shots: args.indices.contains(i + 1) ? args[i + 1] : nil)
} else if let recoveryTest {
    runRecoveryUITest(recoveryTest, recovery)
} else {
    runMenuBar(settings)
    if let recovery { DispatchQueue.main.async { showRecovery(recovery, dir: dataDir) } }
}
#else
runMenuBar(settings)
if let recovery { DispatchQueue.main.async { showRecovery(recovery, dir: dataDir) } }
#endif
app.run()

/// Людина має знати, що імпорт не відбувся.
func showRecovery(_ r: Transfer.Recovery, dir: URL) {
    let alert = NSAlert()
    switch r {
    case .restored(let backup):
        alert.messageText = "Імпорт було перервано"
        alert.informativeText = "UaSwitch повернув списки й налаштування, які були перед імпортом. Копія цього стану — \(backup) у теці \(Transfer.backupsFolder(dir))."
    case .failed(let why):
        alert.alertStyle = .critical
        alert.messageText = "Не вдалося відновити дані після перерваного імпорту"
        alert.informativeText = why
    }
    log("\(alert.messageText). \(alert.informativeText)")
    NSApp.activate(ignoringOtherApps: true)
    alert.runModal()
    NSApp.hide(nil) // вікон немає, а активна UaSwitch вважала б чужий набір власним і нічого не виправляла б
}

// MARK: меню-бар (мінімум: індикатор UA/EN, пауза, авто, вихід)

func runMenuBar(_ controller: SettingsController) {
    let monitor = controller.monitor
    var asked = false, opened = false // щойно відкрили параметри: наступне вікно не забирає в них фокус
    func activate() -> Bool { defer { opened = false }; return !opened }
    let started = Startup.awaitInputMonitoring(start: { monitor.start() }, request: { _ = CGRequestListenEventAccess() },
                                               ask: { asked = true; return Startup.askInputMonitoring(activate: activate()) },
                                               openSettings: { opened = true; NSWorkspace.shared.open(SettingsEnvironment.inputMonitoringURL) })
    if !started {
        journalPermissions()
        journal(.noInputMonitoring)
        log("Немає дозволу Input Monitoring. \(permissions())")
        exit(3)
    }
    Startup.explainAccessibility(trusted: { Permission.accessibility.granted },
                                 request: { _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue(): true] as CFDictionary) },
                                 ask: { asked = true; return Startup.askAccessibility(activate: activate()) },
                                 openSettings: { opened = true; NSWorkspace.shared.open(Permission.accessibility.settingsURL) })
    if asked { NSApp.setActivationPolicy(.accessory); NSApp.hide(nil) } // вікон немає, а активна UaSwitch вважала б чужий набір власним
    let watch = PermissionWatch {
        monitor.syncTap()
        let missing = Permission.missing
        // дозвіл ніби є, а слухач не створився: теж попередження, а не мовчазна програма
        return monitor.listening || missing.contains(.inputMonitoring) ? missing : [.inputMonitoring] + missing
    }
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    let feedback = Feedback(monitor: monitor)
    let indicator = Indicator(monitor: monitor)
    indicator.base = {
        let c = layouts.current()
        return Indicator.base(isUa: c?.isUa == true, language: c?.language)
    }
    let refresh = {
        let c = layouts.current()
        let base = c?.isUa == true ? "UA" : (c?.id == layouts.en?.id ? "EN" : "··")
        if let button = item.button {
            StatusIcon.show(on: button, style: monitor.iconStyle, base: base, paused: monitor.paused, excluded: monitor.isExcludedAppNow(), autoPaused: monitor.autoPaused, flash: feedback.flashing, warning: !watch.missing.isEmpty)
            button.toolTip = watch.missing.first?.missingTitle
        }
    }
    let t = Target(controller)
    // Текстові інструменти: виділений текст, меню й глобальні гарячі клавіші ⌃⌥+літера
    let sel = SelectionTools(monitor: monitor); t.tools = sel
    sel.onNotify = { title, text in item.button?.image = nil; item.button?.title = "⚠︎ " + title; item.button?.toolTip = text; _ = after(2.5) { refresh() } }
    HotkeyCenter.shared.handler = { tool in HotkeyCenter.perform(tool, monitor: monitor, tools: sel) }
    monitor.onManualSelection = { sel.run(.fixLayout, viaMenu: false) } // подвійний Shift без свіжого слова
    let hotkeyFailed = HotkeyCenter.shared.apply(to: monitor)
    controller.noteHotkeyFailures(hotkeyFailed)
    if !hotkeyFailed.isEmpty { sel.onNotify?("Гаряча клавіша недоступна", hotkeyFailed.map { "⌃⌥\(monitor.toolKeys.label($0)) — \($0.title)" }.joined(separator: "; ")) }
    let menu = buildMenu(t)
    // M9.6 C: перевірка оновлень — лише вручну або, якщо людина ввімкнула, раз на добу
    let updates = Updates(controller: controller)
    let updateUI = UpdateUI(updates)
    var environment = SettingsEnvironment(); environment.updates = updates
    t.checkForUpdates = { updates.check(manual: true) }
    t.openAvailableUpdate = { updateUI.showAvailable() }
    updates.onChange = { t.showAvailable(updates.available?.version, in: menu) }
    _ = after(Updates.firstDelay) {
        updates.automaticTick()
        let hourly = Timer(timeInterval: Updates.interval, repeats: true) { _ in updates.automaticTick() }
        RunLoop.main.add(hourly, forMode: .common)
    }
    objc_setAssociatedObject(app, "updates", updateUI, .OBJC_ASSOCIATION_RETAIN)
    attachSettingsWindow(t, env: environment)
    menu.delegate = t
    item.menu = menu
    t.explainPermission = { p in
        guard let open = Startup.explain(p) else { return }
        if open { NSWorkspace.shared.open(p.settingsURL) }
        else if !ownWindowVisible() { NSApp.hide(nil) } // налаштування й довідку не ховаємо
    }
    watch.onChange = { missing in
        journalPermissions()
        log("Дозволи змінились. \(permissions())")
        monitor.resetAll()
        t.showWarnings(missing, in: menu)
        refresh()
    }
    // Перевірка доставки виконується всередині запису: значок і меню оновлюємо вже після нього
    Permission.onDeliveryChange = { later { watch.check() } }
    watch.start()
    t.noteActivated(NSWorkspace.shared.frontmostApplication)
    refresh()
    controller.addObserver { t.syncStates(); refresh(); indicator.apply() }
    monitor.onInput = { indicator.input($0, $1) }
    indicator.apply()
    feedback.redraw = refresh
    let stats = controller.stats // читається тут, а не на першому виправленні
    monitor.onCorrected = { _ in stats.record(); feedback.corrected() }
    NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { _ in stats.flush() }
    let exceptionNotice = ExceptionNotice(exceptions: monitor.exceptions)
    monitor.onExceptionAdded = { exceptionNotice.added($0) }
    NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { _ in exceptionNotice.hide() }
    monitor.onAutoPauseChanged = { refresh(); indicator.refresh() }
    monitor.startFullScreenWatch()
    // Негайна доставка: інакше AppKit, щойно UaSwitch побула активною (вікно налаштувань), притримує сповіщення
    // неактивній програмі, і значок перестає стежити за розкладкою
    t.onLayoutChanged = { layouts.refresh(); refresh(); indicator.layoutChanged() }
    NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { _ in indicator.spaceChanged() }
    DistributedNotificationCenter.default().addObserver(t, selector: #selector(Target.layoutChanged), name: NSNotification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String), object: nil, suspensionBehavior: .deliverImmediately)
    // Змінилась активна програма: слово й відкладені дії скидаються, щоб заміна не потрапила в чужу (зокрема виключену) програму
    NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { n in
        let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
        monitor.appActivated(bundleID: app?.bundleIdentifier)
        t.noteActivated(app)
        refresh()
        indicator.appChanged()
    }
    journalPermissions()
    Autostart.system().refresh() // лише наявний запис: вимкнений автозапуск не вмикається
    log("UaSwitch-mac запущено. \(permissions())")
    objc_setAssociatedObject(app, "watch", watch, .OBJC_ASSOCIATION_RETAIN)
    withExtendedLifetime(t) {}
    objc_setAssociatedObject(app, "t", t, .OBJC_ASSOCIATION_RETAIN)
}
