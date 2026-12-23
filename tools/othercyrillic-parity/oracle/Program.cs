using System.Text;
using UaSwitch;
// Драйвер оригіналу: той самий формат, що й у harness/main.swift. Decision.cs генерує run.sh з оригінального Converter.cs.
Console.InputEncoding = Encoding.UTF8;
var detector = new AutoDetector();
detector.Load();
string? line;
while ((line = Console.ReadLine()) != null)
{
    var p = line.Split('\t');
    Console.WriteLine(Decision.Decide(p[1], p[2], p[3], p[0][0] == '1', p[0][1] == '1', p[0][2] == '1', detector));
}
namespace UaSwitch { internal static class Log { public static void Write(string s) { } } }
