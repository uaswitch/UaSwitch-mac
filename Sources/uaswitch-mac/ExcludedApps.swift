import Foundation

/// Список програм-виключень (`Settings.ExcludedApps` у Windows). У Windows це імена процесів без `.exe`,
/// на macOS — bundle identifier програми (`com.apple.Terminal`). У виключених програмах UaSwitch «прозорий»:
/// слово не збирається, жодних автоматичних і ручних виправлень (подвійний Shift теж), відкладена заміна не виконується.
/// Порівняння без урахування регістру; у збереженому рядку розділювачі `,` і `;`, пробіли навколо обрізаються (як `ExcludedAppList` у Windows).
struct ExcludedApps: Equatable {
    /// Стандартні виключення. Відповідники до списку Windows
    /// `mstsc,vmconnect,KeePass,KeePassXC,1Password,Bitwarden,cmd,powershell,pwsh,WindowsTerminal` (докладно в docs/development.md):
    static let standardList: [String] = [
        // mstsc (віддалений робочий стіл) → Microsoft Remote Desktop / Windows App
        "com.microsoft.rdc.macos",
        // vmconnect (консоль віртуальних машин Hyper-V) → консолі віртуальних машин
        "com.parallels.desktop.console", "com.vmware.fusion", "com.utmapp.UTM", "org.virtualbox.app.VirtualBoxVM",
        // KeePass, KeePassXC → KeePassXC, MacPass
        "org.keepassxc.keepassxc", "com.hicknhacksoftware.MacPass",
        // 1Password, Bitwarden
        "com.1password.1password", "com.agilebits.onepassword7", "com.bitwarden.desktop",
        // cmd, powershell, pwsh, WindowsTerminal → термінали
        "com.apple.Terminal", "com.googlecode.iterm2", "dev.warp.Warp-Stable", "com.mitchellh.ghostty",
        "org.alacritty", "net.kovidgoyal.kitty", "com.github.wez.wezterm",
    ]

    private(set) var list: [String]

    init(_ items: [String] = ExcludedApps.standardList) {
        var seen = Set<String>(), out: [String] = []
        for raw in items {
            let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if !t.isEmpty, seen.insert(t.lowercased()).inserted { out.append(t) }
        }
        list = out
    }

    /// Розбір збереженого рядка (`a,b;c`). Порожній рядок — порожній список (людина свідомо прибрала всі).
    static func parse(_ s: String) -> ExcludedApps { ExcludedApps(s.split(whereSeparator: { $0 == "," || $0 == ";" }).map(String.init)) }
    var joined: String { list.joined(separator: ",") }

    func contains(_ id: String?) -> Bool {
        guard let id, !id.isEmpty else { return false } // програма без bundle id (невідома) не вважається виключеною
        return list.contains { $0.caseInsensitiveCompare(id) == .orderedSame }
    }

    /// Додати або прибрати програму (як `SetExcluded` у Windows).
    mutating func set(_ id: String, excluded: Bool) {
        var l = list.filter { $0.caseInsensitiveCompare(id) != .orderedSame }
        if excluded { l.append(id) }
        self = ExcludedApps(l)
    }
}
