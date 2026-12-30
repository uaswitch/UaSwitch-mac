#!/bin/bash
# Збирає dist/UaSwitch.app: universal (x86_64 + arm64), macOS 12+, попередній ad-hoc підпис для локального QA.
# Потрібен Xcode (дві архітектури за один `swift build` самі Command Line Tools не збирають). Інших залежностей немає.
# Запуск з будь-якої теки: tools/package/build-app.sh
set -euo pipefail
export LC_ALL=en_US.UTF-8
cd "$(dirname "$0")/../.."

# Пакується лише production-конфігурація: з UASWITCH_QA Package.swift додав би тести
if [ -n "${UASWITCH_QA+x}" ]; then
    echo "Задано UASWITCH_QA: приберіть змінну (unset UASWITCH_QA), пакет збирається без тестів" >&2
    exit 1
fi

SRC=Sources/uaswitch-mac
APP=dist/UaSwitch.app
ID=ua.uaswitch.mac
MIN=12.0
BUILD=.build/package

# Метадані — лише з Product.swift
meta() {
    local v
    v=$(sed -nE "s/^ *static let $1 = \"([^\"]*)\".*/\1/p" "$SRC/Product.swift")
    [ -n "$v" ] || { echo "Product.swift: немає static let $1" >&2; exit 1; }
    printf '%s' "$v"
}
NAME=$(meta name)
VERSION=$(meta version)
LICENSE_LINE=$(meta license)

swift build -c release --arch x86_64 --arch arm64 --scratch-path "$BUILD"
BIN="$BUILD/apple/Products/Release/uaswitch-mac"

# Доказ за параметрами компіляції: умови UASWITCH_QA у плані збірки немає
[ -s "$BUILD/manifest.pif" ] || { echo "Немає плану збірки $BUILD/manifest.pif" >&2; exit 1; }
if grep -qF UASWITCH_QA "$BUILD/manifest.pif"; then
    echo "Production-збірка скомпільована з прапорцем UASWITCH_QA" >&2
    exit 1
fi
# Доказ за списками компіляції (по одному на архітектуру): файлів із QA/ серед них немає
LISTS=$(find "$BUILD/apple/Intermediates.noindex" -name 'uaswitch-mac.SwiftFileList' | grep -c .) || LISTS=0
[ "$LISTS" -ge 2 ] || { echo "Не знайдено списків компільованих файлів обох архітектур" >&2; exit 1; }
SOURCES_USED=$(find "$BUILD/apple/Intermediates.noindex" -name 'uaswitch-mac.SwiftFileList' -exec cat {} +)
if grep -qF "/$SRC/QA/" <<<"$SOURCES_USED"; then
    echo "У production-збірку потрапили файли з $SRC/QA" >&2
    exit 1
fi

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/$NAME"
# Символи для діагностики крешів — окремим архівом поруч із пакетом; verify-dmg.sh звіряє його з бінарником за UUID
DSYM="$BIN.dSYM"
uuids() { dwarfdump --uuid "$1" | awk '{ print $2, $3 }' | sort; }
[ -d "$DSYM" ] && [ "$(uuids "$DSYM")" = "$(uuids "$BIN")" ] || { echo "Немає dSYM цієї збірки: $DSYM" >&2; exit 1; }
rm -f "dist/$NAME-$VERSION.dSYM.zip"
ditto -c -k --keepParent "$DSYM" "dist/$NAME-$VERSION.dSYM.zip"
# Прибираються налагоджувальні (зі шляхами до .o на машині збірки), локальні й Swift-символи; лише ПЕРЕД codesign
strip -rSTx "$APP/Contents/MacOS/$NAME"
if LC_ALL=C grep -qaF "$PWD" "$APP/Contents/MacOS/$NAME"; then
    echo "У бінарнику лишився шлях репозиторію" >&2
    exit 1
fi
# Теки лежать напряму в Resources: саме там їх шукає програма
cp -R "$SRC/Dictionaries" "$SRC/Sounds" "$SRC/Icon" "$APP/Contents/Resources/"
cp LICENSE THIRD-PARTY-NOTICES.md "$APP/Contents/Resources/"

# Значок з оригіналу 256×256; більші розміри не додаються, щоб не розтягувати зображення
ICONSET="$BUILD/AppIcon.iconset"
rm -rf "$ICONSET"
mkdir -p "$ICONSET"
for spec in 16:16x16 32:16x16@2x 32:32x32 64:32x32@2x 128:128x128 256:128x128@2x 256:256x256; do
    sips -z "${spec%%:*}" "${spec%%:*}" "$SRC/Icon/app.png" --out "$ICONSET/icon_${spec#*:}.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key><string>uk</string>
    <key>CFBundleLocalizations</key><array><string>uk</string></array>
    <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleIdentifier</key><string>$ID</string>
    <key>CFBundleName</key><string>$NAME</string>
    <key>CFBundleDisplayName</key><string>$NAME</string>
    <key>CFBundleExecutable</key><string>$NAME</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundleShortVersionString</key><string>$VERSION</string>
    <key>CFBundleVersion</key><string>$VERSION</string>
    <key>LSMinimumSystemVersion</key><string>$MIN</string>
    <key>LSUIElement</key><true/>
    <key>NSHighResolutionCapable</key><true/>
    <key>NSPrincipalClass</key><string>NSApplication</string>
    <key>NSHumanReadableCopyright</key><string>$LICENSE_LINE</string>
</dict>
</plist>
PLIST
plutil -lint "$APP/Contents/Info.plist"

xattr -cr "$APP"
codesign --force --sign - "$APP"
codesign --verify --strict --deep "$APP"
echo "Готово: $APP ($NAME $VERSION, $(lipo -archs "$APP/Contents/MacOS/$NAME"))"
