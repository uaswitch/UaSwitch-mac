// swift-tools-version:5.9
// Мінімальний macOS-прототип UaSwitch: без зовнішніх залежностей, лише системні фреймворки.
import PackageDescription

let package = Package(
    name: "uaswitch-mac",
    platforms: [.macOS(.v12)],
    targets: [
        .executableTarget(name: "uaswitch-mac", path: "Sources/uaswitch-mac", resources: [.copy("Dictionaries"), .copy("Sounds"), .copy("Icon")])
    ]
)
