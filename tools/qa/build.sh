#!/bin/bash
# QA-конфігурація: той самий таргет разом із тестами (Sources/uaswitch-mac/QA, прапорець UASWITCH_QA).
# Окремий каталог збірки .build/qa, щоб QA й production не ділили жодних проміжних файлів. Бінарник: .build/qa/release/uaswitch-mac.
# Запуск з будь-якої теки: tools/qa/build.sh [параметри swift build, напр. --arch x86_64 --arch arm64]
set -euo pipefail
export LC_ALL=en_US.UTF-8
cd "$(dirname "$0")/../.."
UASWITCH_QA=1 exec swift build -c release --scratch-path .build/qa "$@"
