#!/usr/bin/env bash
# Порівняння Swift-порту TextTools.swift з оригінальним TextTools.cs (Windows UaSwitch).
# Усе збирається у тимчасовій теці, яка видаляється наприкінці; у репозиторій нічого не пишеться.
# Потрібні: dotnet SDK, swiftc, python3. Використання: tools/texttools-parity/run.sh
#   UASWITCH_WINDOWS_DIR  каталог Windows-репозиторію (за замовчуванням ~/Projects/UaSwitch)
#   SEEDS                 насіння випадкових корпусів (за замовчуванням "1 777 2024"), кожен ≈ 60 тис. рядків
#   ALLOW_DIFFERENT=1     не зупинятись, якщо TextTools.cs відрізняється від зафіксованої версії
set -euo pipefail

# Зафіксована версія оригіналу (Windows UaSwitch, гілка main, 0.11.0)
PINNED_COMMIT=5857fd9dc94f1a6dc14d17d69780c4b5f7ed9398
PINNED_BLOB=49983e9582e9df29b448f406677a89101a605d87            # git hash-object src/TextTools.cs
PINNED_SHA256=b84f6da30adfba0b90d5af748b2967661d6ae2fcc83b1d888691aeef8b40f38f

HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
WIN="${UASWITCH_WINDOWS_DIR:-$HOME/Projects/UaSwitch}"
SRC="$WIN/src/TextTools.cs"
[ -f "$SRC" ] || { echo "Немає $SRC (вкажіть UASWITCH_WINDOWS_DIR)"; exit 2; }
for t in dotnet swiftc python3; do command -v "$t" >/dev/null || { echo "Потрібен $t"; exit 2; }; done

sha="$(shasum -a 256 "$SRC" | cut -d' ' -f1)"
if [ "$sha" != "$PINNED_SHA256" ]; then
  echo "TextTools.cs відрізняється від зафіксованої версії ($PINNED_COMMIT):"
  echo "  очікувалось sha256 $PINNED_SHA256"; echo "  отримано     sha256 $sha"
  [ "${ALLOW_DIFFERENT:-0}" = 1 ] || { echo "Оновіть PINNED_* у run.sh після перегляду змін, або ALLOW_DIFFERENT=1"; exit 2; }
fi

W="$(mktemp -d "${TMPDIR:-/tmp}/texttools-parity.XXXXXX")"
trap 'rm -rf "$W"' EXIT

# 1. Оракул: оригінальний TextTools.cs (копія в тимчасову теку) + драйвер
mkdir "$W/oracle"
major="$(dotnet --version | cut -d. -f1)"
sed "s/net10.0/net${major}.0/" "$HERE/oracle/oracle.csproj" > "$W/oracle/oracle.csproj"
cp "$HERE/oracle/Program.cs" "$SRC" "$W/oracle/"
dotnet build "$W/oracle/oracle.csproj" -c Release -o "$W/oracle/out" -v q -nologo >"$W/dotnet-build.log" 2>&1 || { cat "$W/dotnet-build.log"; exit 1; }

# 2. Swift: порт + драйвер
swiftc -O "$ROOT/Sources/uaswitch-mac/TextTools.swift" "$HERE/harness/main.swift" -o "$W/harness"

# 3. Властивості всіх 65536 символів BMP (IsLetter, IsUpper, IsWhiteSpace, \s, \d, регістр)
dotnet "$W/oracle/out/oracle.dll" props > "$W/props.cs"
"$W/harness" props > "$W/props.sw"
if cmp -s "$W/props.cs" "$W/props.sw"; then echo "властивості символів: ідентичні (65536)"; else echo "властивості символів: РОЗБІЖНОСТІ"; diff "$W/props.cs" "$W/props.sw" | head -20; exit 1; fi

# 4. Випадкові корпуси + ручні приклади: транслітерація, регістр по колу, hasCyrillic, сума прописом
status=0
for seed in ${SEEDS:-1 777 2024}; do
  SEED="$seed" python3 "$HERE/fuzz.py" "$W/corpus.txt" >/dev/null
  dotnet "$W/oracle/out/oracle.dll" < "$W/corpus.txt" > "$W/out.cs"
  "$W/harness" < "$W/corpus.txt" > "$W/out.sw"
  echo -n "seed $seed: "
  python3 "$HERE/compare.py" "$W/out.cs" "$W/out.sw" "$W/corpus.txt" || status=1
done
[ "$status" = 0 ] && echo "OK: Swift збігається з оригіналом (крім відомої розбіжності FormatException)" || echo "ПРОВАЛ: є непередбачені розбіжності"
exit "$status"
