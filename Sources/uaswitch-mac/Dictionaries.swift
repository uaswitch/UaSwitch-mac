import Foundation
import Compression

/// Де лежать `Dictionaries`, `Sounds`, `Icon`.
enum Resources {
    /// Пакет SwiftPM поруч із програмою → Resources застосунку → (лише debug) вихідники.
    /// У release шляхів машини, на якій збирали, у бінарнику немає.
    static let roots: [URL] = {
        var roots: [URL] = []
        if let exe = Bundle.main.executableURL?.resolvingSymlinksInPath().deletingLastPathComponent() {
            roots.append(exe.appendingPathComponent("uaswitch-mac_uaswitch-mac.bundle"))
        }
        if let resources = Bundle.main.resourceURL { roots.append(resources) }
        #if DEBUG
        roots.append(URL(fileURLWithPath: #filePath).deletingLastPathComponent())
        #endif
        return roots
    }()

    static func file(_ path: String) -> URL? {
        roots.map { $0.appendingPathComponent(path) }.first { FileManager.default.fileExists(atPath: $0.path) }
    }
}

/// Читає п'ять спільних словників `*.txt.gz` (ті самі файли, що й у Windows-версії, без змін; один рядок = одне слово/ключ).
enum Dictionaries {
    /// Шукає каталог зі словниками: $UASWITCH_DICT → ресурси програми (`Resources.roots`). Від зовнішніх репозиторіїв не залежить.
    static func directory() -> URL? {
        var candidates: [URL] = []
        if let env = ProcessInfo.processInfo.environment["UASWITCH_DICT"] { candidates.append(URL(fileURLWithPath: env)) }
        candidates += Resources.roots.map { $0.appendingPathComponent("Dictionaries") }
        candidates += Bundle.main.resourceURL.map { [$0] } ?? []
        return candidates.first { FileManager.default.fileExists(atPath: $0.appendingPathComponent("uk.txt.gz").path) }
    }

    static func words(_ name: String, in dir: URL) -> [String] {
        guard let gz = try? Data(contentsOf: dir.appendingPathComponent(name)), gz.count > 18,
              let bytes = gunzip(gz) else { return [] }
        return lines(bytes)
    }

    /// Розбір по байтах UTF-8 (у кілька разів швидший за поділ `String`) з тими самими межами: порожні рядки
    /// випадають, `\r\n` — не роздільник (для `String` це один графем), пробіли по краях обрізаються.
    private static func lines(_ bytes: [UInt8]) -> [String] {
        bytes.withUnsafeBufferPointer { b in
            var out: [String] = []
            var start = 0, mayTrim = false
            for i in 0...b.count {
                if i == b.count || (b[i] == 0x0A && (i == 0 || b[i - 1] != 0x0D)) {
                    if i > start {
                        let line = String(decoding: UnsafeBufferPointer(rebasing: b[start..<i]), as: UTF8.self)
                        out.append(mayTrim ? line.trimmingCharacters(in: .whitespaces) : line)
                    }
                    start = i + 1
                    mayTrim = false
                } else {
                    // ASCII-пробіли й перші байти всіх не-ASCII пробілів; у словах словників їх немає
                    let c = b[i]
                    if c <= 0x20 || c == 0xC2 || (c >= 0xE1 && c <= 0xE3) { mayTrim = true }
                }
            }
            return out
        }
    }

    /// gzip = 10-байтний заголовок + raw deflate + 8 байт (CRC32, розмір). Розпаковує системний Compression.framework.
    private static func gunzip(_ d: Data) -> [UInt8]? {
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
        return n == isize ? out : nil
    }
}
