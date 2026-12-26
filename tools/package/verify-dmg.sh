#!/bin/bash
# Перевіряє готовий dist/UaSwitch-<версія>.dmg (або заданий шлях; поруч має лежати .sha256): суму, образ, склад,
# Info.plist, ресурси, ліцензії, архітектури, мінімальну macOS і ad-hoc підпис. Нічого не збирає й не змінює.
# Ресурси звіряються з вихідниками репозиторію. Запуск з будь-якої теки: tools/package/verify-dmg.sh [файл.dmg]
set -euo pipefail
export LC_ALL=en_US.UTF-8
START=$PWD
cd "$(dirname "$0")/../.."

SRC=Sources/uaswitch-mac
VERSION=$(sed -nE 's/^ *static let version = "([^"]*)".*/\1/p' "$SRC/Product.swift")
DMG=${1:-dist/UaSwitch-$VERSION.dmg}
[ $# -eq 0 ] || case $DMG in /*) ;; *) DMG=$START/$DMG ;; esac

fail() { echo "НЕ ПРОЙДЕНО: $*" >&2; exit 1; }
ok() { echo "OK  $*"; }

[ -f "$DMG" ] && [ -f "$DMG.sha256" ] || fail "немає $DMG або $DMG.sha256"
(cd "$(dirname "$DMG")" && shasum -a 256 -c "$(basename "$DMG").sha256") || fail "SHA-256"
[ "$(awk '{print $2}' "$DMG.sha256")" = "$(basename "$DMG")" ] || fail "у файлі суми інше ім'я"
ok "SHA-256"
hdiutil verify -quiet "$DMG" || fail "hdiutil verify"
ok "цілісність DMG"

WORK=$(mktemp -d)
MNT=$WORK/mnt
mkdir "$MNT"
trap 'hdiutil detach -quiet "$MNT" 2>/dev/null || true; rm -rf "$WORK" 2>/dev/null || true' EXIT
hdiutil attach -quiet -readonly -nobrowse -mountpoint "$MNT" "$DMG"

APP=$MNT/UaSwitch.app
BIN=$APP/Contents/MacOS/UaSwitch
RES=$APP/Contents/Resources
PLIST=$APP/Contents/Info.plist

[ "$(ls -A "$MNT" | sort | tr '\n' ' ')" = "Applications UaSwitch.app " ] || fail "склад образу: $(ls -A "$MNT" | tr '\n' ' ')"
[ "$(readlink "$MNT/Applications")" = /Applications ] || fail "ярлик Applications"
ok "склад образу"

plutil -lint -s "$PLIST" || fail "Info.plist"
plist() { plutil -extract "$1" raw "$PLIST"; }
for pair in CFBundleIdentifier=ua.uaswitch.mac CFBundleName=UaSwitch CFBundleExecutable=UaSwitch CFBundleIconFile=AppIcon \
    "CFBundleShortVersionString=$VERSION" "CFBundleVersion=$VERSION" LSMinimumSystemVersion=12.0 LSUIElement=true; do
    [ "$(plist "${pair%%=*}")" = "${pair#*=}" ] || fail "Info.plist: ${pair%%=*} = $(plist "${pair%%=*}"), очікували ${pair#*=}"
done
ok "Info.plist, версія $VERSION"

for d in Dictionaries Sounds Icon; do diff -r "$SRC/$d" "$RES/$d" || fail "ресурси $d"; done
cmp LICENSE "$RES/LICENSE" || fail "LICENSE"
cmp THIRD-PARTY-NOTICES.md "$RES/THIRD-PARTY-NOTICES.md" || fail "THIRD-PARTY-NOTICES.md"
[ -s "$RES/AppIcon.icns" ] || fail "AppIcon.icns"
ok "ресурси й ліцензії"

ARCHS=$(lipo -archs "$BIN" | tr ' ' '\n' | sort | tr '\n' ' ')
[ "$ARCHS" = "arm64 x86_64 " ] || fail "архітектури: $ARCHS"
for a in x86_64 arm64; do
    MIN=$(otool -arch $a -l "$BIN" | awk '$1 == "minos" { print $2 }')
    [ "$MIN" = 12.0 ] || fail "$a: minos $MIN"
done
ok "x86_64 і arm64, minos 12.0"

codesign --verify --strict --deep "$APP" || fail "підпис"
SIG=$(codesign -dvv "$APP" 2>&1)
grep -qx 'Signature=adhoc' <<<"$SIG" || fail "підпис не ad-hoc"
grep -qx 'Identifier=ua.uaswitch.mac' <<<"$SIG" || fail "ідентифікатор підпису"
ok "ad-hoc підпис"

! grep -qaF "$PWD" "$BIN" || fail "у бінарнику є шлях репозиторію"
ok "без шляхів репозиторію"
