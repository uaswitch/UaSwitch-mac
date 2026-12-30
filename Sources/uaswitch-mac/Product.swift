import Cocoa

/// Відомості про застосунок — єдине джерело для «Про UaSwitch» (і для пакування в `.app` на M9).
/// Версія — власна нумерація macOS-версії; ліцензія й правовласники — як у `LICENSE` (звіряє `--selftest`).
enum Product {
    static let name = "UaSwitch"
    static let version = "0.1.1"
    static let summary = "Виправляє текст, набраний не в тій розкладці."
    /// Профілі звірено з авторами комітів у репозиторіях на GitHub.
    static let developer = (name: "Valentyn Fetisov", url: URL(string: "https://github.com/valenticus")!)
    static let original = (name: "Ruslan Pichkar", url: URL(string: "https://github.com/Ruslan-Pichkar")!)
    static let license = "Ліцензія MIT · © 2026 Ruslan Pichkar, uaswitch"
    static let dictionaries = "Словники: CC BY-SA 4.0 (wordfreq), MPL 1.1 (spell-uk)"
    static let repository = URL(string: "https://github.com/uaswitch/UaSwitch-mac")!

    /// Для рядка старту в журналі й тіла Issue.
    static var macOSVersion: String {
        let os = ProcessInfo.processInfo.operatingSystemVersion
        return "\(os.majorVersion).\(os.minorVersion).\(os.patchVersion)"
    }
    #if arch(arm64)
    static let architecture = "arm64"
    #else
    static let architecture = "x86_64"
    #endif

    /// Значок з Windows-версії (`app.ico`, 256×256). Шукається там само, де й словники (`Resources`).
    static let icon: NSImage? = Resources.file("Icon/app.png").flatMap { NSImage(contentsOf: $0) }
}
