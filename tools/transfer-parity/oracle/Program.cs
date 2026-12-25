// Обмін файлом експорту зі справжнім кодом Windows-версії (Settings, Exceptions, ForceList, AutoReplace).
// Дані — лише в PARITY_DIR. Команди: export <файл> — створити експорт Windows; check <файл> — імпортувати файл macOS і вивести прочитане.
using UaSwitch;

var file = args[1];
if (args[0] == "export")
{
    var s = new Settings { AutoMode = false, FixG = false, FixUaInRu = true, TranslitKey = 'Y', PauseKey = 0x91, Theme = "dark", IconStyle = "flags", Sound = false, Flash = false, IndicatorMode = "text", IndicatorBig = true, IndicatorNumLock = true, IndicatorHideFullScreen = false, ExcludedApps = "mstsc,KeePass", AppLanguages = "Telegram=UA;Code=EN" };
    s.Save();
    var ex = new Exceptions(); ex.SetAll(new[] { "ghbd", "Шт,", "комп'ютер" });
    var force = new ForceList(); force.SetAll(new[] { "gta", "пеф" });
    var rep = new AutoReplace(); rep.SetAll(new[] { new KeyValuePair<string, string>("спс", "Дякую!\nЗ повагою\t\\o/"), new KeyValuePair<string, string>(".дата", "{дата}") });
    Settings.Export(file);
    return;
}

Settings.Import(file);
var t = Settings.Load();
var e = new Exceptions(); var f = new ForceList(); var a = new AutoReplace(); a.Load();
Console.WriteLine($"AutoMode={t.AutoMode} FixG={t.FixG} FixUaInRu={t.FixUaInRu} EarlySwitch={t.EarlySwitch} Enabled={t.Enabled} TranslitKey={(char)t.TranslitKey} AmountKey={(char)t.AmountKey}");
Console.WriteLine($"PauseKey={t.PauseKey} Theme={t.Theme} IconStyle={t.IconStyle} Sound={t.Sound} Flash={t.Flash} IndicatorMode={t.IndicatorMode} IndicatorBig={t.IndicatorBig} IndicatorNumLock={t.IndicatorNumLock} IndicatorHideFullScreen={t.IndicatorHideFullScreen} ExcludedApps={t.ExcludedApps} AppLanguages={t.AppLanguages}");
e.Load(); f.Load();
Console.WriteLine("exceptions=" + string.Join("|", e.GetAll().OrderBy(x => x, StringComparer.Ordinal)));
Console.WriteLine("force=" + string.Join("|", f.GetAll().OrderBy(x => x, StringComparer.Ordinal)));
foreach (var kv in a.GetAll().OrderBy(x => x.Key, StringComparer.Ordinal)) Console.WriteLine("replace " + kv.Key + " => " + kv.Value.Replace("\n", "<NL>").Replace("\t", "<TAB>"));
