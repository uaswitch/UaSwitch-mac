using System.Text;
using System.Text.RegularExpressions;
using UaSwitch;
static string Hex(string s) { var sb = new StringBuilder(); foreach (char c in s) sb.Append(((int)c).ToString("x4")); return sb.ToString(); }
static string Unhex(string h) { var sb = new StringBuilder(); for (int i = 0; i + 4 <= h.Length; i += 4) sb.Append((char)Convert.ToInt32(h.Substring(i, 4), 16)); return sb.ToString(); }
if (args.Length > 0 && args[0] == "props")
{
    for (int i = 0; i < 65536; i++)
    {
        char c = (char)i; string s = c.ToString();
        int f = (char.IsLetter(c) ? 1 : 0) | (char.IsUpper(c) ? 2 : 0) | (char.IsWhiteSpace(c) ? 4 : 0) | (Regex.IsMatch(s, @"\A\s\z") ? 8 : 0) | (Regex.IsMatch(s, @"\A\d\z") ? 16 : 0);
        Console.WriteLine($"{i:x4} {f} {(int)char.ToLowerInvariant(c):x4} {(int)char.ToUpperInvariant(c):x4}");
    }
    return;
}
string? line;
while ((line = Console.ReadLine()) != null)
{
    string t = Unhex(line);
    string a, b, d;
    try { a = Hex(TextTools.Transliterate(t)); } catch (Exception e) { a = "EXC:" + e.GetType().Name; }
    try { var x = TextTools.CycleCase(t); b = x == null ? "-" : Hex(x); } catch (Exception e) { b = "EXC:" + e.GetType().Name; }
    string c = TextTools.HasCyrillic(t) ? "1" : "0";
    try { var x = TextTools.AmountInWords(t); d = x == null ? "-" : Hex(x); } catch (Exception e) { d = "EXC:" + e.GetType().Name; }
    Console.WriteLine($"{a} {b} {c} {d}");
}
