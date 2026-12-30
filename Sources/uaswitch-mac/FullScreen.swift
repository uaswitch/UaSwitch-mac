import AppKit
import CoreGraphics

/// Визначення «активна програма на весь екран» (аналог `Native.FullScreenAppRunning` у Windows).
/// Лише штатні засоби: список вікон `CGWindowListCopyWindowInfo` БЕЗ назв вікон (позиція, шар, власник, прозорість
/// доступні без Screen Recording) і межі дисплеїв `CGGetActiveDisplayList`. Жодних нових дозволів, жодних запитів до чужих програм.
struct WindowInfo { let pid: pid_t; let layer: Int; let alpha: Double; let bounds: CGRect }

enum FullScreen {
    /// Допуск у точках: межі вікна можуть відрізнятись від дисплея на піксель-два (масштабування, округлення).
    static let tolerance: CGFloat = 2

    static func covers(_ w: CGRect, display d: CGRect) -> Bool {
        w.minX <= d.minX + tolerance && w.minY <= d.minY + tolerance && w.maxX >= d.maxX - tolerance && w.maxY >= d.maxY - tolerance
    }

    /// Чиста логіка (тестується без системи): вікно активної програми, звичайне (шар 0), видиме, повністю накриває будь-який дисплей.
    /// Розгорнуте вікно (зелена кнопка / Zoom) лишає рядок меню й Dock, тож дисплей не накриває; рідний повноекранний режим
    /// і безрамкові ігри — накривають. Кілька моніторів: достатньо накрити один дисплей.
    static func isFullScreen(frontPID: pid_t, windows: [WindowInfo], displays: [CGRect]) -> Bool {
        windows.contains { w in
            w.pid == frontPID && w.layer == 0 && w.alpha > 0 && displays.contains { d in covers(w.bounds, display: d) }
        }
    }

    static func systemDisplays() -> [CGRect] {
        var n: UInt32 = 0
        guard CGGetActiveDisplayList(0, nil, &n) == .success, n > 0 else { return [] }
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(n))
        guard CGGetActiveDisplayList(n, &ids, &n) == .success else { return [] }
        return ids.prefix(Int(n)).map { CGDisplayBounds($0) }
    }

    /// Вікна поточного Space (лише «на екрані», без стільниці). Назви вікон не читаємо.
    /// `owner` — лише вікна цієї програми: решта відсіюється за PID до розбору словника.
    static func systemWindows(of owner: pid_t? = nil) -> [WindowInfo] {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [NSDictionary] else { return [] }
        return list.compactMap { d in
            guard let pid = d[kCGWindowOwnerPID as String] as? Int32, owner == nil || pid == owner, let layer = d[kCGWindowLayer as String] as? Int,
                  let bd = d[kCGWindowBounds as String] as? NSDictionary, let b = CGRect(dictionaryRepresentation: bd) else { return nil }
            return WindowInfo(pid: pid, layer: layer, alpha: (d[kCGWindowAlpha as String] as? Double) ?? 1, bounds: b)
        }
    }

    /// Одна перевірка для таймера (головний потік, не слухач подій). Власні вікна UaSwitch не враховуються.
    static func systemProbe(frontPID: pid_t?) -> Bool {
        guard let pid = frontPID, pid != getpid() else { return false }
        return isFullScreen(frontPID: pid, windows: systemWindows(of: pid), displays: systemDisplays())
    }
}

/// Гістерезис Windows (`TrayApp`: такти по 150 мс, знімаємо лише коли умова тримається 4 такти поспіль; повертаємо одразу).
final class FullScreenGate {
    static let interval = 0.15
    static let activateTicks = 4
    /// Похибка таймера (10 %): дозволяє системі об'єднувати пробудження.
    static let timerTolerance = 0.015
    var probe: () -> Bool = { false }
    var onChange: ((Bool) -> Void)?
    private(set) var streak = 0
    private(set) var active = false

    /// Один такт. `enabled == false` (PauseInGames вимкнено): нічого не опитуємо, стан скидається.
    func tick(enabled: Bool) {
        guard enabled else { clear(); return }
        if probe() {
            streak += 1
            if streak >= Self.activateTicks && !active { active = true; onChange?(true) }
        } else {
            streak = 0
            if active { active = false; onChange?(false) }
        }
    }

    /// Після перерви в тактах (ручна пауза): стан такий, ніби таймер не зупинявся, — якщо умова є, автопауза одразу.
    func resync() {
        guard probe() else { clear(); return }
        streak = Self.activateTicks
        if !active { active = true; onChange?(true) }
    }

    func clear() { streak = 0; if active { active = false; onChange?(false) } }
}
