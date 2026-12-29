#!/bin/bash
# Спершу --status справжнього production-бінарника прямо зі змонтованого DMG (словники, дозволи, код 0).
# Потім --selftest QA-бінарника з ресурсами готового DMG: у тимчасовій копії застосунку з образу виконуваний файл
# замінюється на QA. Копія має власний bundle id (ua.uaswitch.qa); DMG і встановлений застосунок не змінюються.
# Запуск: tools/qa/selftest-dmg.sh <файл.dmg> <QA-бінарник>
set -euo pipefail
export LC_ALL=en_US.UTF-8
source "$(dirname "$0")/status-check.sh"
[ $# -eq 2 ] || { echo "Запуск: $0 <файл.dmg> <QA-бінарник>" >&2; exit 2; }
# Production-бінарник не знає --selftest і запустився б як звичайна програма зі справжніми даними
grep -qaF UASWITCH_LOCK_PROBE "$2" || { echo "$2 — не QA-збірка (tools/qa/build.sh)" >&2; exit 2; }
W=$(mktemp -d)
trap 'hdiutil detach -quiet "$W/mnt" 2>/dev/null || true; rm -rf "$W"' EXIT
mkdir "$W/mnt"
hdiutil attach -quiet -readonly -nobrowse -mountpoint "$W/mnt" "$1"
# Без UASWITCH_DICT: словники мають знайтися в ресурсах самого застосунку
unset UASWITCH_DICT
status_check "$W/mnt/UaSwitch.app/Contents/MacOS/UaSwitch" --status && ok=1 || ok=0
printf '%s\n' "$STATUS_OUT"
[ $ok = 1 ] || { echo "FAIL production --status із DMG ($(uname -m)): код $STATUS_CODE" >&2; exit 1; }
echo "OK   production --status із DMG ($(uname -m))"
APP=$W/UaSwitch.app
ditto "$W/mnt/UaSwitch.app" "$APP"
cp "$2" "$APP/Contents/MacOS/UaSwitch"
chmod +x "$APP/Contents/MacOS/UaSwitch"
plutil -replace CFBundleIdentifier -string ua.uaswitch.qa "$APP/Contents/Info.plist"
codesign --force --sign - "$APP"
# CHANGELOG у .app не входить: перевірка версії читає його з репозиторію
UASWITCH_CHANGELOG="$(cd "$(dirname "$0")/../.." && pwd)/CHANGELOG.md" "$APP/Contents/MacOS/UaSwitch" --selftest
