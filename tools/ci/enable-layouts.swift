// Лише для CI: вмикає на тимчасовій машині GitHub розкладки, без яких `--selftest` не стартує, і вибирає US.
// Поза CI відмовляється працювати, щоб не міняти налаштування людини.
import Carbon
import Foundation

guard ProcessInfo.processInfo.environment["CI"] == "true" else { print("Лише для CI (змінює системні розкладки)"); exit(1) }

func source(_ id: String) -> TISInputSource {
    let filter = [kTISPropertyInputSourceID: id as CFString] as CFDictionary
    guard let s = (TISCreateInputSourceList(filter, true)?.takeRetainedValue() as? [TISInputSource])?.first else {
        print("У системі немає розкладки \(id)"); exit(1)
    }
    return s
}
for id in ["com.apple.keylayout.US", "com.apple.keylayout.Ukrainian-PC"] {
    let status = TISEnableInputSource(source(id))
    print("\(id): TISEnableInputSource = \(status)")
    if status != noErr { exit(1) }
}
print("вибрано US: \(TISSelectInputSource(source("com.apple.keylayout.US")))")
