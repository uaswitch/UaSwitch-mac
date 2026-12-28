#!/bin/bash
# Звичайний запуск незміненого UaSwitch.app прямо зі змонтованого DMG, без аргументів, як подвійним клацанням (open).
# Успіх — не існування процесу, а стан, який програма сама записала в журнал: запуск завершено або штатне вікно
# запиту дозволу (з вікном на екрані); далі штатний вихід із рядком «Вихід».
# Лише для одноразового runner GitHub: застосунок працює зі справжніми налаштуваннями й даними.
# Запуск: tools/qa/launch-dmg.sh <файл.dmg>
#         tools/qa/launch-dmg.sh --classify <журнал> <stderr> <кількість вікон> <архітектура>   (лише оцінка стану)
set -uo pipefail
export LC_ALL=en_US.UTF-8

# Друкує started | permission і повертає 0; інакше — причину й 1
classify() { # <журнал> <stderr> <вікна> <архітектура>
    local log=$1 err=$2 windows=$3 arch=$4
    [ -f "$log" ] || { echo "немає журналу"; return 1; }
    grep -qE -- "--- Старт UaSwitch [0-9.]+, macOS [0-9.]+, $arch ---" "$log" || { echo "немає рядка старту з .app ($arch)"; return 1; }
    grep -qE 'Словники: UA [1-9][0-9]*, EN [1-9][0-9]*' "$log" || { echo "словники не завантажені"; return 1; }
    grep -q 'Розкладки: UA є, EN є' "$log" || { echo "немає обох розкладок"; return 1; }
    ! grep -q 'ПОМИЛКА' "$log" || { echo "у журналі є ПОМИЛКА"; return 1; }
    if grep -qE 'Показано вікно: немає дозволу «(Контроль вводу|Доступність)»' "$log"; then
        [ "$windows" -ge 1 ] 2>/dev/null || { echo "вікна дозволу немає на екрані"; return 1; }
        echo permission
    elif grep -q 'Дозволи: Accessibility=' "$log" && grep -q '^UaSwitch-mac запущено' "$err"; then
        echo started
    else
        echo "запуск не завершено й вікна дозволу немає"; return 1
    fi
}
if [ "${1:-}" = --classify ]; then shift; classify "$@"; exit; fi

[ $# -eq 1 ] && [ -f "$1" ] || { echo "Запуск: $0 <файл.dmg>" >&2; exit 2; }
[ "${GITHUB_ACTIONS:-}" = true ] && [ "${RUNNER_ENVIRONMENT:-}" = github-hosted ] \
    || { echo "Лише на одноразовому runner GitHub: тут застосунок дістався б справжніх даних" >&2; exit 2; }
DATA="$HOME/Library/Application Support/UaSwitch"
! pgrep -x UaSwitch >/dev/null || { echo "FAIL UaSwitch уже запущено" >&2; exit 1; }
[ ! -e "$DATA/uaswitch.log" ] || { echo "FAIL журнал уже існує: runner не чистий" >&2; exit 1; }

W=$(cd "$(mktemp -d)" && pwd -P)
PID=
trap '[ -n "$PID" ] && kill -9 "$PID" 2>/dev/null; hdiutil detach -quiet "$W/mnt" 2>/dev/null; rm -rf "$W"' EXIT
mkdir "$W/mnt"
hdiutil attach -quiet -readonly -nobrowse -mountpoint "$W/mnt" "$1" || { echo "FAIL не змонтувався DMG" >&2; exit 1; }
swiftc -O "$(dirname "$0")/../ci/launch-probe.swift" -o "$W/probe" || { echo "FAIL не зібрався launch-probe" >&2; exit 1; }

: > "$W/stderr"
show() { echo "--- журнал"; cat "$DATA/uaswitch.log" 2>/dev/null; echo "--- stderr"; cat "$W/stderr"; }
fail() { echo "FAIL $*" >&2; show; exit 1; }

open -n --stderr "$W/stderr" "$W/mnt/UaSwitch.app" || fail "open"
state="немає процесу"
for _ in $(seq 60); do
    sleep 1
    PID=$(pgrep -x UaSwitch) || continue
    state=$(classify "$DATA/uaswitch.log" "$W/stderr" "$("$W/probe" windows "$PID")" "$(uname -m)") && break
done
case $state in started|permission) ;; *) fail "за 60 с очікуваного стану немає: $state" ;; esac
# Стан тримається, а не проскочив перед збоєм
sleep 5
kill -0 "$PID" 2>/dev/null || fail "процес завершився сам після стану $state"
state=$(classify "$DATA/uaswitch.log" "$W/stderr" "$("$W/probe" windows "$PID")" "$(uname -m)") || fail "стан не втримався: $state"
echo "OK   стан: $state ($(uname -m), PID $PID)"

"$W/probe" quit "$PID" || fail "штатний вихід не надіслано"
for _ in $(seq 10); do kill -0 "$PID" 2>/dev/null || break; sleep 1; done
! kill -0 "$PID" 2>/dev/null || fail "не завершився за 10 с після штатного виходу"
PID=
grep -qE '  Вихід$' "$DATA/uaswitch.log" || fail "у журналі немає «Вихід»"
echo "OK   штатний вихід"
show
