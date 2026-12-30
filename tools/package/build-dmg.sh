#!/bin/bash
# Пакує готовий UaSwitch.app у UaSwitch-<версія>.dmg з оформленим вікном (застосунок, стрілка, Applications) і пише поруч SHA-256.
# Образ і суму створює в тимчасовій теці й переносить у теку результату лише після всіх перевірок; після невдачі там
# не лишається ні пакета, ні суми. Universal .app проходить ще й verify-dmg.sh; іншу архітектуру можна запакувати
# лише поза dist/ (оглядовий образ). Застосунок не перезбирає й не перепідписує: спершу tools/package/build-app.sh. DMG не підписується й не нотаризується.
# Finder не автоматизується й його налаштування не змінюються: .DS_Store пише dmgbuild (версії — dmg-requirements.txt).
# Повторний запуск дає той самий вміст, але іншу контрольну суму (дати й ідентифікатори тому): публікувати пару з одного запуску.
# Для universal потрібен і dist/UaSwitch-<версія>.dSYM.zip тієї самої збірки (його створює build-app.sh): verify-dmg.sh звіряє UUID.
# Запуск з будь-якої теки: tools/package/build-dmg.sh [UaSwitch.app [тека результату]]; типово dist/UaSwitch.app → dist/
set -euo pipefail
export LC_ALL=en_US.UTF-8
START=$PWD
cd "$(dirname "$0")/../.."
source tools/package/dmg-common.sh

abs() { case $1 in /*) printf '%s' "$1" ;; *) printf '%s' "$START/$1" ;; esac; }
APP=dist/UaSwitch.app
OUT=dist
[ $# -lt 1 ] || APP=$(abs "$1")
[ $# -lt 2 ] || OUT=$(abs "$2")

VERSION=$(sed -nE 's/^ *static let version = "([^"]*)".*/\1/p' Sources/uaswitch-mac/Product.swift)
[ -n "$VERSION" ] || { echo "Product.swift: немає static let version" >&2; exit 1; }
DMG=UaSwitch-$VERSION.dmg

# Попередня пара прибирається одразу: після будь-якої невдачі в теці результату не лишається старого пакета чи суми
mkdir -p "$OUT"
OUT=$(cd "$OUT" && pwd -P)
rm -f "$OUT/$DMG" "$OUT/$DMG.sha256"

[ -d "$APP" ] || { echo "Немає $APP: спершу tools/package/build-app.sh" >&2; exit 1; }
codesign --verify --strict --deep "$APP"
APP_VERSION=$(plutil -extract CFBundleShortVersionString raw "$APP/Contents/Info.plist")
[ "$APP_VERSION" = "$VERSION" ] || { echo "Версія застосунку $APP_VERSION, у Product.swift $VERSION: перезберіть" >&2; exit 1; }
UNIVERSAL=
ARCHS=" $(lipo -archs "$APP/Contents/MacOS/UaSwitch") "
if [[ $ARCHS == *" arm64 "* && $ARCHS == *" x86_64 "* ]]; then UNIVERSAL=1; fi
[ -n "$UNIVERSAL" ] || [ "$OUT" != "$(pwd -P)/dist" ] || { echo "Не universal .app у dist/ не пакується: вкажіть іншу теку результату" >&2; exit 1; }
# Інакше образ під час збирання змонтується під іншим ім'ям і Finder не знайде фон
[ ! -e "/Volumes/$VOLUME" ] || { echo "Уже змонтовано /Volumes/$VOLUME: спершу витягніть цей диск" >&2; exit 1; }

dmg_venv
WORK=$(mktemp -d)
MNT=$WORK/mnt
DONE=
cleanup() {
    hdiutil detach -quiet "$MNT" 2>/dev/null || true
    rm -rf "$WORK"
    [ -n "$DONE" ] || rm -f "$OUT/$DMG" "$OUT/$DMG.sha256"
}
trap cleanup EXIT
mkdir "$MNT"
swift tools/package/dmg-arrow.swift "$WORK/background.png" "$CANVAS_W" "$CANVAS_H" "$ARROW_X" "$ICON_Y" "$ARROW_W" "$BG_SCALE"

"$VENV/bin/dmgbuild" -s tools/package/dmg-settings.py \
    -D "app=$APP" -D "background=$WORK/background.png" \
    -D "win_w=$WIN_W" -D "win_h=$WIN_H" -D "icon_size=$ICON_SIZE" -D "icon_y=$ICON_Y" \
    -D "app_x=$APP_X" -D "apps_x=$APPS_X" "$VOLUME" "$WORK/$DMG"
hdiutil verify -quiet "$WORK/$DMG"

# Готовий образ: склад, оформлення збереглося, застосунок у ньому той самий
hdiutil attach -quiet -readonly -nobrowse -mountpoint "$MNT" "$WORK/$DMG"
dmg_check_contents "$MNT"
dmg_check_layout "$MNT"
diff -r "$APP" "$MNT/UaSwitch.app"
codesign --verify --strict --deep "$MNT/UaSwitch.app"
hdiutil detach -quiet "$MNT"

# У файлі суми — лише ім'я, щоб `shasum -c` працював у теці, куди завантажили обидва файли
(cd "$WORK" && shasum -a 256 "$DMG" > "$DMG.sha256")
[ -z "$UNIVERSAL" ] || tools/package/verify-dmg.sh "$WORK/$DMG"

mv "$WORK/$DMG" "$WORK/$DMG.sha256" "$OUT/"
(cd "$OUT" && shasum -a 256 -c "$DMG.sha256" >/dev/null)
DONE=1
echo "Готово: $OUT/$DMG ($(stat -f %z "$OUT/$DMG") байтів)"
cat "$OUT/$DMG.sha256"
