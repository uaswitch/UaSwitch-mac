import Cocoa

/// Відомості про застосунок — єдине джерело для «Про UaSwitch» (і для пакування в `.app` на M9).
/// Версія — власна нумерація macOS-версії; ліцензія й правовласники — як у `LICENSE` (звіряє `--selftest`).
enum Product {
    static let name = "UaSwitch"
    static let version = "0.1.0"
    static let summary = "Виправляє текст, набраний не в тій розкладці."
    /// Профілі звірено з авторами комітів у репозиторіях на GitHub.
    static let developer = (name: "Valentyn Fetisov", url: URL(string: "https://github.com/valenticus")!)
    static let original = (name: "Ruslan Pichkar", url: URL(string: "https://github.com/Ruslan-Pichkar")!)
    static let license = "Ліцензія MIT · © 2026 Ruslan Pichkar, uaswitch"
    static let dictionaries = "Словники: CC BY-SA 4.0 (wordfreq), MPL 1.1 (spell-uk)"
    static let repository = URL(string: "https://github.com/uaswitch/UaSwitch-mac")!

    /// Значок з Windows-версії (`app.ico`, 256×256). Шукається там само, де й словники: пакет поруч із програмою → Resources → вихідники.
    static let icon: NSImage? = [Bundle.main.executableURL?.resolvingSymlinksInPath().deletingLastPathComponent().appendingPathComponent("uaswitch-mac_uaswitch-mac.bundle"),
                                 Bundle.main.resourceURL, URL(fileURLWithPath: #filePath).deletingLastPathComponent()]
        .compactMap { $0?.appendingPathComponent("Icon/app.png") }.lazy.compactMap { NSImage(contentsOf: $0) }.first
}
