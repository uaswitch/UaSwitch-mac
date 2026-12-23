#!/usr/bin/env python3
"""Складає Decision.cs з дослівних рядків оригіналу: тіло рішення TryOtherCyrillic і PasswordGuard.LooksLikeSecret."""
import sys
conv = open(sys.argv[1], encoding="utf-8-sig").read().splitlines()
guard = open(sys.argv[2], encoding="utf-8-sig").read().splitlines()

def block(lines, first, last, after=0):
    i = next(n for n in range(after, len(lines)) if first in lines[n])
    j = next(n for n in range(i, len(lines)) if last in lines[n])
    return lines[i:j + 1]

start = next(n for n, l in enumerate(conv) if "private bool TryOtherCyrillic(" in l)
body = block(conv, "if (ru == null || ua == null", "else return false;", start)
g = next(n for n, l in enumerate(guard) if "public static bool LooksLikeSecret" in l)
end = next(n for n in range(g, len(guard)) if guard[n] == "    }")
secret = guard[g:end + 1]

print("""using System.Linq;
namespace UaSwitch;
internal static class PasswordGuard
{
%s
}
internal static class Decision
{
    private sealed record S(bool FixOtherCyrillic, bool FixUaInRu);
    private sealed record E(bool Excepted) { public bool Blocks(string w) => Excepted; }
    private sealed record L(IntPtr Ua, IntPtr En);

    public static string Decide(string ru, string ua, string en, bool fixOther, bool fixUa, bool excepted, AutoDetector _detector)
    {
        var _settings = new S(fixOther, fixUa);
        var _exceptions = new E(excepted);
        var _layouts = new L((IntPtr)1, (IntPtr)2);
        // умова виклику з AutoCheckCore
        if (!(_settings.FixOtherCyrillic || _settings.FixUaInRu)) return "-";
        bool Run(out IntPtr target)
        {
            target = IntPtr.Zero;
%s
            return true;
        }
        return Run(out var t) ? (t == _layouts.Ua ? "ua" : "en") : "-";
    }
}""" % ("\n".join(secret), "\n".join(l for l in body if l.strip() != "IntPtr target;")))
