#!/usr/bin/env bash
# E2E M6.4 (лише ці сценарії): тимчасово вмикає RU/BE, друкує синтетичними клавішами у власному вікні тесту й відновлює
# джерела введення за будь-якого результату. Перед запуском закрийте інші екземпляри UaSwitch.
# Після `kill -9` чи перезавантаження відновлення не виконається: тоді `<тека>/sources restore <тека>/snapshot <тека>/journal`.
# Для test-run.sh (без справжніх розкладок): E2E_M64_BIN, E2E_M64_SOURCES, E2E_M64_FAKE, E2E_M64_DOMAIN, E2E_M64_PGREP.
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)" || exit 2
BIN="${E2E_M64_BIN:-$ROOT/.build/release/uaswitch-mac}"
DOMAIN="${E2E_M64_DOMAIN:-ua.uaswitch.mac}"
W="" SOURCES="" child="" armed=0 before=""

settings() { defaults export "$DOMAIN" - 2>/dev/null | shasum; }

# Спершу зупиняємо тест: поки він живий, він вибирає розкладки й друкує.
stop_child() {
  [ -n "$child" ] || return 0
  if kill -0 "$child" 2>/dev/null; then
    kill -TERM "$child" 2>/dev/null
    for _ in $(seq 50); do kill -0 "$child" 2>/dev/null || break; sleep 0.1; done
    kill -KILL "$child" 2>/dev/null
  fi
  wait "$child" 2>/dev/null
  child=""
}

cleanup() {
  local status=$? bad=0 now
  trap '' HUP INT TERM PIPE # ні повторний сигнал, ні закритий pipe не мають обірвати відновлення
  trap - EXIT
  stop_child
  if [ "$armed" = 1 ]; then
    "$SOURCES" restore "$W/snapshot" "$W/journal" || bad=1
    if now="$(settings)" && [ "$now" = "$before" ]; then echo "налаштування UaSwitch: без змін"; else echo "УВАГА: налаштування UaSwitch змінились чи не читаються"; bad=1; fi
    "$SOURCES" verify "$W/snapshot" "$W/journal" || bad=1
  fi
  if [ "$bad" != 0 ]; then
    echo "Знімок лишено: $W (відновити: $SOURCES restore $W/snapshot $W/journal)"
    exit 1
  fi
  if [ -n "$W" ] && [ -d "$W" ]; then rm -rf "$W"; fi
  exit "$status"
}
trap cleanup EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

[ -x "$BIN" ] || { echo "Немає $BIN: спершу swift build -c release"; exit 2; }
# -x: за іменем процесу, з будь-якими аргументами. Чужий екземпляр не завершуємо. 0 — знайдено, 1 — немає, інше — помилка.
"${E2E_M64_PGREP:-pgrep}" -x uaswitch-mac >/dev/null
case $? in
  1) ;;
  0) echo "Працює інший екземпляр uaswitch-mac — закрийте його (він виправляв би той самий текст)"; exit 2 ;;
  *) echo "Не вдалося перевірити, чи працює UaSwitch (pgrep) — тест не запускаю"; exit 2 ;;
esac
W="$(mktemp -d "${TMPDIR:-/tmp}/e2e-m64.XXXXXX")" || { echo "Не вдалося створити тимчасову теку"; exit 2; }
if [ -n "${E2E_M64_SOURCES:-}" ]; then SOURCES="$E2E_M64_SOURCES"
else SOURCES="$W/sources"; swiftc "$ROOT/tools/e2e-m64/sources.swift" -o "$SOURCES" || exit 2; fi
"$SOURCES" snapshot "$W/snapshot" || exit 2
before="$(settings)" || { echo "Не читаються налаштування $DOMAIN"; exit 2; }

ids=(); for n in Russian RussianWin Russian-Phonetic Byelorussian PolishPro; do ids+=("com.apple.keylayout.$n"); done
armed=1
"$SOURCES" enable "$W/snapshot" "$W/journal" "${ids[@]}" || exit 2
UASWITCH_E2E_ONLY=m64 perl -e 'alarm shift; exec @ARGV' 240 "$BIN" --e2e &
child=$!
wait "$child"
status=$?
child=""
echo "код тесту: $status"
exit "$status"
