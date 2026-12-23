#!/usr/bin/env bash
# E2E M6.4 (лише ці сценарії): тимчасово вмикає RU/BE, друкує синтетичними клавішами у власному вікні тесту й відновлює
# джерела введення та розкладку за будь-якого результату (trap). Перед запуском закрийте інші екземпляри UaSwitch.
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
BIN="$ROOT/.build/release/uaswitch-mac"
[ -x "$BIN" ] || { echo "Спершу swift build -c release"; exit 2; }
if pgrep -f 'uaswitch-mac$' >/dev/null; then echo "Працює інший екземпляр uaswitch-mac — закрийте його (він виправляв би той самий текст)"; exit 2; fi
W="$(mktemp -d "${TMPDIR:-/tmp}/e2e-m64.XXXXXX")"
swiftc "$ROOT/tools/e2e-m64/sources.swift" -o "$W/sources" || exit 2
"$W/sources" snapshot "$W/snapshot" || exit 2
settings() { defaults export ua.uaswitch.mac - 2>/dev/null | shasum; }
before="$(settings)"
# Після `kill -9` чи перезавантаження trap не спрацює: тоді вручну `$W/sources restore $W/snapshot`.
restore() {
  trap '' INT TERM HUP # повторне переривання не має обірвати відновлення
  local bad=0
  "$W/sources" restore "$W/snapshot"
  sleep 1
  if [ "$(settings)" = "$before" ]; then echo "налаштування UaSwitch: без змін"; else echo "УВАГА: налаштування UaSwitch змінились"; bad=1; fi
  "$W/sources" verify "$W/snapshot" || bad=1
  if [ "$bad" = 0 ]; then rm -rf "$W"; else echo "Знімок лишено: $W/snapshot (відновити: $W/sources restore $W/snapshot)"; exit 1; fi
}
trap restore EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM
ids=(); for n in Russian RussianWin Russian-Phonetic Byelorussian PolishPro; do ids+=("com.apple.keylayout.$n"); done
"$W/sources" enable "${ids[@]}"
UASWITCH_E2E_ONLY=m64 perl -e 'alarm shift; exec @ARGV' 240 "$BIN" --e2e
status=$?
echo "код тесту: $status"
exit "$status"
