import Carbon
import Foundation

/// Розкладки через Text Input Sources (TIS) і UCKeyTranslate — штатні API, без прав понад Accessibility/Input Monitoring.
final class Layouts {
    struct Source {
        let ref: TISInputSource; let id: String; let isUa: Bool; let language: String
        /// Таблиця клавіш (`uchr`): береться один раз на джерело; нове джерело після оновлення списку читає свою.
        fileprivate let keys: CFData?
        /// Російська чи білоруська (основна мова розкладки за TIS): для них діє `TryOtherCyrillic`.
        var isOtherCyrillic: Bool { language == "ru" || language == "be" }
        /// Назва розкладки в системі («Russian – PC»): розрізняє кілька розкладок однієї мови.
        var systemName: String { Layouts.prop(ref, kTISPropertyLocalizedName) as? String ?? id }
    }
    private(set) var ua: Source?, en: Source?
    /// Увімкнені російські та білоруські розкладки (для вибору в «Перевірці слова»).
    private(set) var otherCyrillic: [Source] = []
    var ready: Bool { ua != nil && en != nil }
    /// Ключі, що дають літери/розділові знаки (ANSI-кодові клавіші + ISO «§/`»); решту (Enter, Tab…) ігноруємо.
    static let charKeys: [UInt16] = Array(0...50).filter { $0 != 36 && $0 != 48 && $0 != 49 }.map { UInt16($0) }
    private(set) var enToUa: [Character: Character] = [:], uaToEn: [Character: Character] = [:]

    private static func prop(_ s: TISInputSource, _ k: CFString) -> AnyObject? {
        guard let p = TISGetInputSourceProperty(s, k) else { return nil }
        return Unmanaged<AnyObject>.fromOpaque(p).takeUnretainedValue()
    }
    private static func make(_ s: TISInputSource) -> Source {
        let id = prop(s, kTISPropertyInputSourceID) as? String ?? ""
        let langs = prop(s, kTISPropertyInputSourceLanguages) as? [String] ?? []
        return Source(ref: s, id: id, isUa: langs.first == "uk", language: langs.first ?? "", keys: prop(s, kTISPropertyUnicodeKeyLayoutData) as! CFData?)
    }

    /// Встановлена в системі розкладка за ідентифікатором, навіть вимкнена (нічого не вмикає й не перемикає). Для selftest.
    static func installed(_ id: String) -> Source? {
        let filter = [kTISPropertyInputSourceID: id as CFString] as CFDictionary
        return (TISCreateInputSourceList(filter, true)?.takeRetainedValue() as? [TISInputSource])?.first.map(make)
    }

    /// Шукає УВІМКНЕНІ розкладки: українську й англійську (віддаємо перевагу US/ABC).
    func refresh() {
        last = nil
        let filter = [kTISPropertyInputSourceType: kTISTypeKeyboardLayout as CFString,
                      kTISPropertyInputSourceIsEnabled: kCFBooleanTrue!] as CFDictionary
        let list = (TISCreateInputSourceList(filter, false)?.takeRetainedValue() as? [TISInputSource] ?? []).map(Self.make)
        ua = list.first { $0.isUa }
        otherCyrillic = list.filter { $0.isOtherCyrillic }
        let ens = list.filter { Self.prop($0.ref, kTISPropertyInputSourceLanguages) .flatMap { $0 as? [String] }?.first == "en" }
        en = ens.first { $0.id.hasSuffix(".US") || $0.id.hasSuffix(".ABC") } ?? ens.first
        if ready { buildMaps() }
    }

    func current() -> Source? {
        guard let s = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue() else { return nil }
        if let l = last, l.ref === s { return l } // щоразу питаємо систему; кешуються лише властивості того самого джерела
        last = Self.make(s)
        return last
    }
    private var last: Source?

    /// `true`, якщо система прийняла перемикання.
    @discardableResult
    func select(_ s: Source) -> Bool { TISSelectInputSource(s.ref) == noErr }

    /// Символ, який дає клавіша в розкладці (nil — мертва клавіша чи керуючий символ).
    func char(key: UInt16, shift: Bool, caps: Bool, in s: Source) -> Character? {
        guard let data = s.keys else { return nil }
        let layout = unsafeBitCast(CFDataGetBytePtr(data), to: UnsafePointer<UCKeyboardLayout>.self)
        var dead: UInt32 = 0
        var buf = [UniChar](repeating: 0, count: 8), len = 0
        let mods: UInt32 = (shift ? UInt32(shiftKey >> 8) : 0) | (caps ? UInt32(alphaLock >> 8) : 0)
        let err = UCKeyTranslate(layout, key, UInt16(kUCKeyActionDown), mods, UInt32(LMGetKbdType()),
                                 OptionBits(kUCKeyTranslateNoDeadKeysBit), &dead, buf.count, &len, &buf)
        guard err == noErr, len == 1, let u = Unicode.Scalar(buf[0]), !u.properties.generalCategory.isControl else { return nil }
        return Character(u)
    }

    private func buildMaps() {
        enToUa = [:]; uaToEn = [:]
        for shift in [false, true] {
            for k in Self.charKeys {
                guard let e = char(key: k, shift: shift, caps: false, in: en!), let u = char(key: k, shift: shift, caps: false, in: ua!), e != u else { continue }
                if enToUa[e] == nil { enToUa[e] = u }
                if uaToEn[u] == nil { uaToEn[u] = e }
            }
        }
    }

    /// Переклад довільного тексту: напрямок за переважанням кирилиці чи латиниці (`Layouts.ConvertText` у Windows).
    /// `toUa` — єдине джерело напрямку: за ним же вибирається розкладка, на яку перемикаємось після заміни виділеного.
    func convertDirected(_ text: String) -> (text: String, toUa: Bool) {
        let cyr = text.filter { ("\u{0400}"..."\u{04FF}").contains($0) }.count
        let lat = text.filter { $0.isASCII && $0.isLetter }.count
        let toUa = lat >= cyr
        let map = toUa ? enToUa : uaToEn
        return (String(text.map { map[$0] ?? $0 }), toUa)
    }

#if UASWITCH_QA
    func convertText(_ text: String) -> String { convertDirected(text).text }
#endif
}

private extension Unicode.GeneralCategory { var isControl: Bool { self == .control } }
