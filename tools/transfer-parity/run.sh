#!/usr/bin/env bash
# Сумісність файлу імпорту/експорту з Windows UaSwitch: експорт справжнім C#-кодом → імпорт на macOS → експорт → імпорт C#-кодом.
# Оригінали копіюються лише в тимчасову теку; їхню теку даних підмінено на неї ж. Потрібні: dotnet SDK, зібрана QA-конфігурація (tools/qa/build.sh).
#   UASWITCH_WINDOWS_DIR  каталог Windows-репозиторію (за замовчуванням ~/Projects/UaSwitch)
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
WIN="${UASWITCH_WINDOWS_DIR:-$HOME/Projects/UaSwitch}/src"
BIN="$ROOT/.build/qa/release/uaswitch-mac"
[ -x "$BIN" ] || { echo "Спершу: tools/qa/build.sh"; exit 2; }
W="$(mktemp -d "${TMPDIR:-/tmp}/transfer-parity.XXXXXX")"
trap 'rm -rf "$W"' EXIT
mkdir "$W/oracle" "$W/win-data" "$W/check-data"

cp "$HERE/oracle/Program.cs" "$WIN/Exceptions.cs" "$WIN/ForceList.cs" "$WIN/AutoReplace.cs" "$W/oracle/"
# Settings.cs — лише поля, читання, запис та експорт/імпорт (без реєстру й автозапуску), з підміненою текою даних
{ sed -e '/^using Microsoft.Win32;/d' -e 's|private static string Dir => .*|private static string Dir => Log.Dir;|' -e '/\/\/ ---------- Автозапуск ----------/,$d' "$WIN/Settings.cs"; echo '}'; } > "$W/oracle/Settings.cs"
grep -q 'private static string Dir => Log.Dir;' "$W/oracle/Settings.cs" || { echo "Не вдалося підмінити теку даних у Settings.cs — зупинка"; exit 2; }
if grep -q 'SpecialFolder' "$W"/oracle/{Settings,Exceptions,ForceList,AutoReplace}.cs; then echo "Код звертається до системних тек — зупинка"; exit 2; fi
cat > "$W/oracle/Stubs.cs" <<'CS'
namespace UaSwitch;
internal static class Log { public static string Dir => Environment.GetEnvironmentVariable("PARITY_DIR")!; }
internal enum Keys { None }
CS
major="$(dotnet --version | cut -d. -f1)"
sed "s/net10.0/net${major}.0/" "$HERE/oracle/oracle.csproj" > "$W/oracle/oracle.csproj"
dotnet build "$W/oracle/oracle.csproj" -c Release -o "$W/oracle/out" -v q -nologo >"$W/build.log" 2>&1 || { cat "$W/build.log"; exit 1; }
oracle() { PARITY_DIR="$1" dotnet "$W/oracle/out/oracle.dll" "$2" "$3"; }

oracle "$W/win-data" export "$W/win.uaswitch"
UASWITCH_TRANSFER_PARITY="$W" "$BIN" --selftest > "$W/selftest.log" 2>&1 || true
grep -E "Windows-паритет|^FAIL" "$W/selftest.log" || true
[ -f "$W/mac.uaswitch" ] || { echo "macOS не створив експорт"; tail -5 "$W/selftest.log"; exit 1; }
oracle "$W/check-data" check "$W/mac.uaswitch" > "$W/got.txt"
cat > "$W/expected.txt" <<'TXT'
AutoMode=False FixG=False FixUaInRu=True EarlySwitch=True Enabled=True TranslitKey=Y AmountKey=S
PauseKey=145 Theme=dark IconStyle=flags Sound=False Flash=False IndicatorMode=text IndicatorBig=True IndicatorNumLock=True IndicatorHideFullScreen=False ExcludedApps=mstsc,KeePass AppLanguages=Telegram=UA;Code=EN
exceptions=ghbd|комп'ютер|шт
force=gta|пеф
replace .дата => {дата}
replace спс => Дякую!<NL>З повагою<TAB>\o/
TXT
if diff "$W/expected.txt" "$W/got.txt"; then echo "PASS: Windows → macOS → Windows без втрат"; else echo "FAIL: дані розійшлися"; exit 1; fi
