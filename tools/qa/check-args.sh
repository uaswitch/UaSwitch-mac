#!/bin/bash
# Регресія захисту запуску: production відхиляє непідтримувані «--»-аргументи, QA не запускається без тестового режиму.
# Відхилені запуски йдуть у пісочниці без запису, без даних і налаштувань UaSwitch та без системних служб: якщо захист
# зламається, програма не дістанеться ні до чого справжнього, а перевірка не пройде.
# Запуск: tools/qa/check-args.sh <production-бінарник> <QA-бінарник>
set -uo pipefail
export LC_ALL=en_US.UTF-8
[ $# -eq 2 ] && [ -x "$1" ] && [ -x "$2" ] || { echo "Запуск: $0 <production-бінарник> <QA-бінарник>" >&2; exit 2; }
PROD=$1 QA=$2
TOOLS=$(cd "$(dirname "$0")" && pwd)
source "$TOOLS/status-check.sh"
# Окремий QA-бінарник universal-збірки не бачить своїх ресурсів, тому словники йому задаються явно
DICT=$TOOLS/../../Sources/uaswitch-mac/Dictionaries
BOX="(version 1)(allow default)(deny mach-lookup)(deny file-write*)(allow file-write* (literal \"/dev/null\"))
(deny file-read* (subpath \"$HOME/Library/Preferences\") (subpath \"$HOME/Library/Application Support/UaSwitch\"))"
# Без пісочниці, яка справді забороняє запис, нічого не запускаємо
probe=$(mktemp)
if ! sandbox-exec -p "$BOX" /usr/bin/true || sandbox-exec -p "$BOX" /bin/sh -c "echo x > '$probe'" 2>/dev/null; then
    echo "Пісочниця не діє: перевірку не запускаю" >&2; rm -f "$probe"; exit 2
fi
rm -f "$probe"

fails=0
report() { if [ "$1" = 0 ]; then echo "OK   $2"; else echo "FAIL $2: код $3, $4"; fails=$((fails + 1)); fi; }
rejected() { # <мітка> <бінарник> [аргументи]
    local label=$1 bin=$2; shift 2
    local out code
    out=$(sandbox-exec -p "$BOX" perl -e 'alarm shift; exec @ARGV' 15 "$bin" "$@" 2>&1); code=$?
    [ $code = 2 ] && grep -qE 'не підтримує аргумент|лише з тестовим режимом|потрібні тимчасова тека й тестовий домен' <<<"$out"
    report $? "$label відхиляє: ${*:-(без аргументів)}" $code "${out:0:160}"
}
status() { # <мітка> <бінарник> [аргументи]: --status лише читає словники й стан дозволів
    local label=$1 bin=$2; shift 2
    status_check "$bin" "$@"
    report $? "$label приймає: $*" "$STATUS_CODE" "${STATUS_OUT:0:160}"
}

for a in --selftest --e2e --uitest --uitest-system --uitest-recovery --uitest-quit-probe --unknown --Status --; do rejected production "$PROD" "$a"; done
rejected production "$PROD" --status --selftest
rejected production "$PROD" -AppleLanguages '(uk)' --selftest
unset UASWITCH_DICT # production має знайти словники сам
status production "$PROD" --status
status production "$PROD" -psn_0_12345 --status
status production "$PROD" -NSDocumentRevisionsDebugMode YES --status
status production "$PROD" -AppleLanguages '(uk)' --status

# Негативна перевірка: копія без ресурсів виходить із кодом 0, але перевірка --status мусить її не прийняти
LONE=$(mktemp -d)
cp "$PROD" "$LONE/UaSwitch"
! status_check "$LONE/UaSwitch" --status && [ "$STATUS_CODE" = 0 ] && grep -q 'Немає словників' <<<"$STATUS_OUT"
report $? "--status без словників не дає PASS" "$STATUS_CODE" "${STATUS_OUT:0:160}"
rm -rf "$LONE"

rejected QA "$QA"
for a in --selftset --unknown -selftest -psn_0_12345 --held --quit-button; do rejected QA "$QA" "$a"; done
rejected QA "$QA" --log /nonexistent
# Без обов'язкових параметрів і з параметрами поза тимчасовою текою
rejected QA "$QA" --uitest-recovery
rejected QA "$QA" --uitest-recovery /nonexistent
rejected QA "$QA" --uitest-recovery /nonexistent nonexistent
UASWITCH_DICT=$DICT status QA "$QA" --status

echo "check-args: провалів $fails"
[ "$fails" = 0 ]
