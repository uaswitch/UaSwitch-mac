import AppKit

/// Спільні помічники самоперевірки: синтетичні події (нікуди не надсилаються) та ізольований `Monitor`.
func keyEvent(_ code: CGKeyCode, _ flags: CGEventFlags = []) -> CGEvent {
    let e = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: true)!
    e.flags = flags
    return e
}

func flagsEvent(_ flags: CGEventFlags) -> CGEvent {
    let e = CGEvent(source: nil)!
    e.type = .flagsChanged; e.flags = flags
    return e
}

/// Натискання клавіші без модифікаторів, віддане прямо в `Monitor`.
func key(_ m: Monitor, _ code: CGKeyCode) { m.handle(.keyDown, keyEvent(code)) }

/// Лічильник клавіатури заглушено: справжні натискання людини під час прогону не впливають на перевірки.
func testMonitor(_ dataDir: URL) -> Monitor {
    let m = Monitor(detector: detector, layouts: layouts, dataDir: dataDir)
    m.hidKeyCount = { 0 }
    return m
}

/// `screencapture` у `path`; `area` — вікно (`-l…`) або ділянка екрана (`-R…`). `wait` — як чекати в місці виклику.
@discardableResult
func screenshot(_ path: String, _ area: [String], wait: (Process) -> Void) -> Bool {
    let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture"); p.arguments = ["-x"] + area + [path]
    do { try p.run() } catch { return false } // незапущений процес не має terminationStatus
    wait(p)
    return p.terminationStatus == 0 && FileManager.default.fileExists(atPath: path)
}
