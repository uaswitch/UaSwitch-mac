#!/usr/bin/env bash
# Порівняння рішення TryOtherCyrillic (Sources/uaswitch-mac/OtherCyrillic.swift) з оригіналом Windows UaSwitch.
# Оракул: оригінальний AutoDetector.cs цілком + дослівні рядки TryOtherCyrillic і LooksLikeSecret (extract.py).
# Усе збирається у тимчасовій теці; у репозиторій нічого не пишеться. Потрібні: dotnet SDK, swiftc, python3.
#   UASWITCH_WINDOWS_DIR  каталог Windows-репозиторію (за замовчуванням ~/Projects/UaSwitch)
#   SEEDS                 насіння корпусів (за замовчуванням "1 777 2024")
#   ALLOW_DIFFERENT=1     не зупинятись, якщо оригінали відрізняються від зафіксованих
set -euo pipefail

# Зафіксована версія: Windows UaSwitch, main, 5857fd9dc94f1a6dc14d17d69780c4b5f7ed9398
PINNED_Converter=cd5e0d437d0883684919cd01b9bb8f56411f60bfca5260e763fa2fea152aca0e
PINNED_AutoDetector=8a95f6ca0e46fae2b2655e6c2519cda3c514a713ee2d9cb53f8a15a7836965ac
PINNED_PasswordGuard=862a9241fd936765ffaa69a4c25c0f4172b45bb3466324c80b26d3893dc4148f

HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
WIN="${UASWITCH_WINDOWS_DIR:-$HOME/Projects/UaSwitch}"
DICT="$ROOT/Sources/uaswitch-mac/Dictionaries"
for t in dotnet swiftc python3; do command -v "$t" >/dev/null || { echo "Потрібен $t"; exit 2; }; done
for n in Converter AutoDetector PasswordGuard; do
  f="$WIN/src/$n.cs"; [ -f "$f" ] || { echo "Немає $f (вкажіть UASWITCH_WINDOWS_DIR)"; exit 2; }
  v="PINNED_$n"; sha="$(shasum -a 256 "$f" | cut -d' ' -f1)"
  [ "$sha" = "${!v}" ] || [ "${ALLOW_DIFFERENT:-0}" = 1 ] || { echo "$n.cs відрізняється від зафіксованої версії (sha256 $sha)"; exit 2; }
done
for n in uk en ru apo g; do cmp -s "$DICT/$n.txt.gz" "$WIN/src/$n.txt.gz" || { echo "Словник $n.txt.gz відрізняється від Windows"; exit 2; }; done

W="$(mktemp -d "${TMPDIR:-/tmp}/othercyrillic-parity.XXXXXX")"
trap 'rm -rf "$W"' EXIT
mkdir "$W/oracle"
major="$(dotnet --version | cut -d. -f1)"
sed "s/net10.0/net${major}.0/" "$HERE/oracle/oracle.csproj" > "$W/oracle/oracle.csproj"
cp "$HERE/oracle/Program.cs" "$WIN/src/AutoDetector.cs" "$DICT"/*.txt.gz "$W/oracle/"
python3 "$HERE/extract.py" "$WIN/src/Converter.cs" "$WIN/src/PasswordGuard.cs" > "$W/oracle/Decision.cs"
dotnet build "$W/oracle/oracle.csproj" -c Release -o "$W/oracle/out" -v q -nologo >"$W/dotnet-build.log" 2>&1 || { cat "$W/dotnet-build.log"; exit 1; }
S="$ROOT/Sources/uaswitch-mac"
swiftc -O "$S/OtherCyrillic.swift" "$S/Detector.swift" "$S/Dictionaries.swift" "$S/Rules.swift" "$HERE/harness/main.swift" -o "$W/harness"

status=0
for seed in ${SEEDS:-1 777 2024}; do
  SEED="$seed" python3 "$HERE/corpus.py" "$DICT" "$W/corpus.txt"
  dotnet "$W/oracle/out/oracle.dll" < "$W/corpus.txt" > "$W/out.cs"
  UASWITCH_DICT="$DICT" "$W/harness" < "$W/corpus.txt" > "$W/out.sw"
  echo -n "seed $seed: "
  python3 - "$W/out.cs" "$W/out.sw" "$W/corpus.txt" <<'PY' || status=1
import sys, collections
cs, sw, co = (open(p, encoding="utf-8").read().splitlines() for p in sys.argv[1:4])
diff = [i for i in range(len(co)) if i >= len(cs) or i >= len(sw) or cs[i] != sw[i]]
c = collections.Counter(cs)
print("cases", len(co), "diffs", len(diff), "| ua", c["ua"], "en", c["en"], "без дії", c["-"])
for i in diff[:8]: print("DIFF", repr(co[i]), cs[i:i+1], sw[i:i+1])
sys.exit(1 if diff or len(cs) != len(co) or len(sw) != len(co) else 0)
PY
done
[ "$status" = 0 ] && echo "OK: Swift збігається з оригіналом" || echo "ПРОВАЛ: є розбіжності"
exit "$status"
