#!/bin/bash
# Пакує наявний dist/UaSwitch.app у dist/UaSwitch-<версія>.dmg (застосунок і ярлик Applications) і пише поруч SHA-256.
# Застосунок не перезбирає й не перепідписує: спершу tools/package/build-app.sh. DMG не підписується й не нотаризується.
# Повторний запуск дає той самий вміст, але іншу контрольну суму (дати й ідентифікатори тому): публікувати пару з одного запуску.
# Запуск з будь-якої теки: tools/package/build-dmg.sh
set -euo pipefail
export LC_ALL=en_US.UTF-8
cd "$(dirname "$0")/../.."

APP=dist/UaSwitch.app
[ -d "$APP" ] || { echo "Немає $APP: спершу tools/package/build-app.sh" >&2; exit 1; }
codesign --verify --strict --deep "$APP"
VERSION=$(plutil -extract CFBundleShortVersionString raw "$APP/Contents/Info.plist")
SOURCE_VERSION=$(sed -nE 's/^ *static let version = "([^"]*)".*/\1/p' Sources/uaswitch-mac/Product.swift)
[ "$VERSION" = "$SOURCE_VERSION" ] || { echo "Версія застосунку $VERSION, у Product.swift $SOURCE_VERSION: перезберіть" >&2; exit 1; }
DMG=UaSwitch-$VERSION.dmg

STAGE=$(mktemp -d)
trap 'rm -rf "$STAGE"' EXIT
ditto "$APP" "$STAGE/UaSwitch.app"
ln -s /Applications "$STAGE/Applications"

rm -f "dist/$DMG" "dist/$DMG.sha256"
hdiutil create -quiet -volname UaSwitch -srcfolder "$STAGE" -fs HFS+ -format UDZO "dist/$DMG"
hdiutil verify -quiet "dist/$DMG"
# У файлі суми — лише ім'я, щоб `shasum -c` працював у теці, куди завантажили обидва файли
(cd dist && shasum -a 256 "$DMG" > "$DMG.sha256")
echo "Готово: dist/$DMG ($(stat -f %z "dist/$DMG") байтів)"
cat "dist/$DMG.sha256"
