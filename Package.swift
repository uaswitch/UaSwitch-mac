// swift-tools-version:5.9
// Мінімальний macOS-прототип UaSwitch: без зовнішніх залежностей, лише системні фреймворки.
import PackageDescription

// Один таргет, дві конфігурації: production (типово) не містить теки `QA/`; QA вмикається лише `UASWITCH_QA=1`
// (див. `tools/qa/build.sh`) і додає тести та їхні точки входу.
let qa = Context.environment["UASWITCH_QA"] == "1"

let package = Package(
    name: "uaswitch-mac",
    platforms: [.macOS(.v12)],
    targets: [
        .executableTarget(name: "uaswitch-mac", path: "Sources/uaswitch-mac", exclude: qa ? [] : ["QA"],
                          resources: [.copy("Dictionaries"), .copy("Sounds"), .copy("Icon")], // -Osize: бінарник менший, а гарячі шляхи не повільніші понад кілька відсотків (виміряно, docs/development.md)
                          swiftSettings: (qa ? [.define("UASWITCH_QA")] : []) + [.unsafeFlags(["-Osize"], .when(configuration: .release))])
    ]
)
