# Спільне для build-dmg.sh і verify-dmg.sh (підключається через source з кореня репозиторію).
# Оформлення вікна Finder у пунктах: підхід і значення з agent-usage-monitor/packaging/macos.
VOLUME=UaSwitch
# WIN_H включає заголовок (28 pt): ICON_Y=115 центрує значок разом із підписом у видимій площі
WIN_W=520; WIN_H=280; ICON_SIZE=96; ICON_Y=115
APP_X=140; APPS_X=$((WIN_W - APP_X)); ARROW_W=76; ARROW_X=$((WIN_W / 2))
# Полотно фону більше за вікно: якщо вікно збільшити, лишається білим, а не темним у темній темі
CANVAS_W=1200; CANVAS_H=800
BG_SCALE=2
VENV=.build/dmgbuild-venv

# Зафіксовані інструменти пакування в окремому venv; мережа потрібна лише першого разу
dmg_venv() {
    local req=tools/package/dmg-requirements.txt
    cmp -s "$req" "$VENV/requirements.stamp" && return 0
    rm -rf "$VENV"
    /usr/bin/python3 -m venv "$VENV"
    "$VENV/bin/python" -m pip install --quiet --disable-pip-version-check \
        --require-hashes --only-binary=:all: -r "$req"
    cp "$req" "$VENV/requirements.stamp"
}

# Суворий склад змонтованого образу $1: будь-який інший файл — помилка
dmg_check_contents() {
    local list
    list=$(ls -A "$1" | LC_ALL=C sort | tr '\n' ' ')
    [ "$list" = ".DS_Store .background.png Applications UaSwitch.app " ] || { echo "склад образу: $list" >&2; return 1; }
    [ "$(readlink "$1/Applications")" = /Applications ] || { echo "ярлик Applications" >&2; return 1; }
}

# Фон і збережене в .DS_Store оформлення змонтованого образу $1
dmg_check_layout() {
    /usr/bin/python3 -I tools/package/test_dmg_background.py "$1/.background.png" \
        "$BG_SCALE" "$CANVAS_W" "$CANVAS_H" "$ARROW_X" "$ICON_Y" "$ARROW_W" \
        "$APP_X" "$APPS_X" "$ICON_SIZE" "$WIN_H"
    "$VENV/bin/python" -I tools/package/verify-dmg-layout.py "$1" UaSwitch.app "$VOLUME" \
        "$WIN_W" "$WIN_H" "$ICON_SIZE" "$APP_X" "$APPS_X" "$ICON_Y"
}
