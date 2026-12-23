import Foundation

/// M7.5: списки слів і автозаміна не втрачають дані — помилки запису, нечитабельні файли, зовнішні зміни, перевірка введеного.
func selfTestListStorage(tmp: URL, check: (String, Bool, String) -> Void) {
    func ok(_ name: String, _ value: Bool, _ detail: String = "") { check("M7.5: " + name, value, detail) }
    let fm = FileManager.default
    func dir(_ name: String) -> URL { let d = tmp.appendingPathComponent(name, isDirectory: true); try? fm.createDirectory(at: d, withIntermediateDirectories: true); return d }
    func bytes(_ u: URL) -> Data { (try? Data(contentsOf: u)) ?? Data() }
    func put(_ s: String, _ u: URL) { try? s.write(to: u, atomically: true, encoding: .utf8) }
    func lock(_ d: URL, _ on: Bool) { try? fm.setAttributes([.posixPermissions: on ? 0o555 : 0o755], ofItemAtPath: d.path) }
    func words(_ d: URL) -> WordList { WordList(dir: d, file: "w.txt", header: WordList.exceptionsHeader) }

    // тека лише для читання — записати не вдається
    let ro = dir("readonly"), list = words(ro), auto = AutoReplace(dir: ro)
    list.add("перше"); auto.set("сп", "спасибі")
    let was = (bytes(list.url), bytes(auto.url), list.version, auto.version)
    lock(ro, true)
    ok("помилка запису: додавання, зміна, видалення й заміна списку повертають false", !list.add("друге") && !list.replace("перше", with: "інше") && !list.remove("перше") && !list.setAll(["x"]))
    ok("помилка запису: пам'ять і файл слів лишаються як були", list.all == ["перше"] && bytes(list.url) == was.0 && list.version == was.2, "\(list.all)")
    ok("помилка запису: автозаміна так само", !auto.set("дд", "добрий день") && !auto.set("сп2", "x", replacing: "сп") && !auto.remove(["сп"]) && !auto.setAll([]))
    ok("помилка запису: записи й файл автозаміни лишаються як були", auto.all().map { $0.key } == ["сп"] && bytes(auto.url) == was.1 && auto.version == was.3)
    lock(ro, false)
    ok("після відновлення прав запис знову працює", list.add("друге") && auto.set("дд", "добрий день") && words(ro).all == ["друге", "перше"] && AutoReplace(dir: ro).contains("дд"))

    // не UTF-8: файл не затирається
    let bad = dir("unreadable"), bytes1251 = Data([0xF1, 0xEB, 0xEE, 0xE2, 0xEE, 0x0A])
    for f in ["w.txt", "autoreplace.txt"] { fm.createFile(atPath: bad.appendingPathComponent(f).path, contents: bytes1251) }
    let badList = words(bad), badAuto = AutoReplace(dir: bad)
    badAuto.addDefaultsOnce()
    ok("нечитабельний файл: позначений і зміни відхиляються", badList.unreadable && badAuto.unreadable && !badList.add("x") && !badList.setAll([]) && !badAuto.set("a", "b") && !badAuto.setAll([]))
    ok("нечитабельний файл: вміст незмінний", bytes(badList.url) == bytes1251 && bytes(badAuto.url) == bytes1251)
    ok("нечитабельний файл: мітку стандартних скорочень не створено", !fm.fileExists(atPath: bad.appendingPathComponent(".autoreplace-defaults").path))
    put("# x\nслово\n", badList.url)
    ok("виправлений файл читається без перезапуску", badList.all == ["слово"] && !badList.unreadable)
    put("# x\nk\tv\n", badAuto.url); _ = badAuto.all()
    put("", badAuto.url); try? bytes1251.write(to: badAuto.url)
    ok("файл зіпсували під час роботи: попередні записи лишаються, запис заборонено", badAuto.all().map { $0.key } == ["k"] && badAuto.unreadable && !badAuto.set("z", "z") && bytes(badAuto.url) == bytes1251)

    // Windows: BOM і CRLF
    let win = dir("windows")
    put("\u{FEFF}# Заголовок\r\nШт\r\nгта\r\n", win.appendingPathComponent("w.txt"))
    ok("файл зі списком із Windows (BOM, CRLF): заголовок не стає словом", words(win).all == ["гта", "шт"], "\(words(win).all)")

    // зовнішні зміни й видалення
    let ext = dir("external"), seen = words(ext)
    seen.add("а1"); let v = seen.version
    put("# x\nб2\n", seen.url)
    ok("зовнішня зміна: новий номер стану й новий список", seen.version != v && seen.all == ["б2"])
    let v2 = seen.version
    ok("без змін номер стану той самий", seen.version == v2)
    try? fm.removeItem(at: seen.url)
    ok("видалений файл: список порожній", seen.all.isEmpty && seen.version != v2)
    ok("«Показати файл»: ensureFile створює заголовок і не чіпає наявний", seen.ensureFile() && bytes(seen.url) == Data((WordList.exceptionsHeader + "\n").utf8) && { put("# мій коментар\nслово\n", seen.url); return seen.ensureFile() && String(data: bytes(seen.url), encoding: .utf8) == "# мій коментар\nслово\n" }())

    // символічне посилання не замінюється звичайним файлом
    let link = dir("link"), real = dir("target").appendingPathComponent("real.txt")
    put("# x\nа\n", real)
    try? fm.createSymbolicLink(at: link.appendingPathComponent("w.txt"), withDestinationURL: real)
    let linked = words(link)
    ok("запис через символічне посилання: посилання лишається, змінюється ціль", linked.add("б") && (try? fm.destinationOfSymbolicLink(atPath: linked.url.path)) != nil && String(data: bytes(real), encoding: .utf8)?.contains("б") == true)

    // власні коментарі та інші рядки зберігаються
    let com = dir("comments"), cl = com.appendingPathComponent("w.txt"), al = com.appendingPathComponent("autoreplace.txt")
    put("# мій заголовок\nбета\n\n# група\nальфа\n", cl)
    let commented = words(com)
    ok("слова: коментарі й порожні рядки на місцях, нове в кінці, видалене прибрано", commented.add("гама") && commented.remove("бета") && String(data: bytes(cl), encoding: .utf8) == "# мій заголовок\n\n# група\nальфа\nгама\n", String(data: bytes(cl), encoding: .utf8) ?? "")
    ok("слова: заміна й повна заміна списку коментарів не чіпають", commented.replace("альфа", with: "дельта") && commented.setAll([]) && String(data: bytes(cl), encoding: .utf8) == "# мій заголовок\n\n# група\n")
    put("\u{FEFF}# заголовок\r\n# підписи\r\nзп\tстаре\r\nбез табуляції\r\n# адреси\r\nадр\tвул.\r\nЗП\tдругий\r\n", al)
    let ca = AutoReplace(dir: com)
    ok("автозаміна: зміна на своєму місці, коментарі лишаються, повтор ключа зникає", ca.set("зп", "нове", replacing: "зп") && ca.set("дд", "день") && String(data: bytes(al), encoding: .utf8) == "# заголовок\n# підписи\nзп\tнове\nбез табуляції\n# адреси\nадр\tвул.\nдд\tдень\n", String(data: bytes(al), encoding: .utf8) ?? "")
    ok("автозаміна: видалення лишає коментарі; файл читається тим самим розбором", ca.remove(["зп", "дд"]) && AutoReplace.parse(String(data: bytes(al), encoding: .utf8) ?? "").map { $0.key } == ["адр"] && String(data: bytes(al), encoding: .utf8)?.contains("# підписи") == true)

    // немає права читати
    let noread = dir("noread"), nl = words(noread)
    nl.add("таємне")
    try? fm.setAttributes([.posixPermissions: 0o000], ofItemAtPath: nl.url.path)
    let blocked = words(noread)
    ok("немає права читати: позначено й не перезаписується", blocked.unreadable && !blocked.add("x") && !blocked.setAll([]))
    try? fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: nl.url.path)
    ok("право повернули: список на місці без перезапуску", blocked.all == ["таємне"] && !blocked.unreadable)

    // перевірка введеного в редакторі
    let w = ["шт", "гта"]
    ok("слово: порожнє, лише розділові, пробіл, «#», дублікат відхиляються", ["", "  ", "...", "два слова", "#так", "ШТ", "шт,"].allSatisfy { EntryRules.wordProblem($0, existing: w, editing: nil) != nil })
    ok("слово: нове приймається; зміна регістру редагованого — не дублікат", EntryRules.wordProblem(" нове ", existing: w, editing: nil) == nil && EntryRules.wordProblem("ШТ", existing: w, editing: "шт") == nil && EntryRules.wordProblem("гта", existing: w, editing: "шт") != nil)
    func ab(_ k: String, _ t: String = "текст", editing: String? = nil) -> String? { EntryRules.abbreviationProblem(k, text: t, existing: [".зп", "Спс"], editing: editing) }
    ok("скорочення: порожнє, з пробілом, «#», з кінцевим знаком, дублікат відхиляються", ["", " ", "а б", "#а", "зп.", "спс", ".ЗП"].allSatisfy { ab($0) != nil })
    ok("скорочення: порожній текст відхиляється", ab("нов", "") != nil && ab("нов", " \n ") != nil)
    ok("скорочення: нове приймається; редагування свого — не дублікат; чужого — дублікат", ab("нов") == nil && ab("Спс", editing: "Спс") == nil && ab("СПС", editing: "Спс") == nil && ab(".зп", editing: "Спс") != nil)
    ok("скорочення: незмінене незвичне з Windows можна зберегти з новим текстом", ab("т.д.", editing: "т.д.") == nil)
}
