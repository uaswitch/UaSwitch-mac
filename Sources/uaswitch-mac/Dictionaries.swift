import Foundation
import Compression

/// Читає п'ять спільних словників `*.txt.gz` (ті самі файли, що й у Windows-версії, без змін; один рядок = одне слово/ключ).
enum Dictionaries {
    /// Шукає каталог зі словниками: $UASWITCH_DICT → ресурси пакета поруч із програмою → Resources застосунку → каталог у вихідниках.
    /// Від жодного зовнішнього репозиторію чи старого каталогу не залежить.
    static func directory() -> URL? {
        let fm = FileManager.default
        var candidates: [URL] = []
        if let env = ProcessInfo.processInfo.environment["UASWITCH_DICT"] { candidates.append(URL(fileURLWithPath: env)) }
        // SwiftPM кладе ресурси в «<пакет>_<ціль>.bundle» поруч зі зібраною програмою
        if let exe = Bundle.main.executableURL?.resolvingSymlinksInPath().deletingLastPathComponent() {
            candidates.append(exe.appendingPathComponent("uaswitch-mac_uaswitch-mac.bundle/Dictionaries"))
        }
        candidates.append(Bundle.main.resourceURL?.appendingPathComponent("Dictionaries") ?? URL(fileURLWithPath: "/nonexistent"))
        candidates.append(Bundle.main.resourceURL ?? URL(fileURLWithPath: "/nonexistent"))
        // .../Sources/uaswitch-mac/Dictionaries.swift → .../Sources/uaswitch-mac/Dictionaries (запуск з вихідників)
        candidates.append(URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Dictionaries"))
        return candidates.first { fm.fileExists(atPath: $0.appendingPathComponent("uk.txt.gz").path) }
    }

    static func words(_ name: String, in dir: URL) -> [String] {
        guard let gz = try? Data(contentsOf: dir.appendingPathComponent(name)), gz.count > 18,
              let text = gunzip(gz) else { return [] }
        return text.split(separator: "\n", omittingEmptySubsequences: true)
            .map { $0.trimmingCharacters(in: .whitespaces) }
    }

    /// gzip = 10-байтний заголовок + raw deflate + 8 байт (CRC32, розмір). Розпаковує системний Compression.framework.
    private static func gunzip(_ d: Data) -> String? {
        let b = [UInt8](d)
        guard b[0] == 0x1f, b[1] == 0x8b, b[2] == 8 else { return nil }
        var p = 10
        let flags = b[3]
        if flags & 4 != 0 { p += 2 + Int(b[p]) + Int(b[p + 1]) << 8 }
        if flags & 8 != 0 { while b[p] != 0 { p += 1 }; p += 1 }
        if flags & 16 != 0 { while b[p] != 0 { p += 1 }; p += 1 }
        if flags & 2 != 0 { p += 2 }
        let isize = Int(b[b.count - 4]) | Int(b[b.count - 3]) << 8 | Int(b[b.count - 2]) << 16 | Int(b[b.count - 1]) << 24
        var out = [UInt8](repeating: 0, count: isize)
        let n = b.withUnsafeBufferPointer { src in
            out.withUnsafeMutableBufferPointer { dst in
                compression_decode_buffer(dst.baseAddress!, isize, src.baseAddress! + p, b.count - p - 8, nil, COMPRESSION_ZLIB)
            }
        }
        return n == isize ? String(decoding: out, as: UTF8.self) : nil
    }
}
