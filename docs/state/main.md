# State: main

_Handoff file for this branch. Only this branch's agent edits it._

## Goal and constraints
Роботи над релізом v0.1.0 UaSwitch для macOS **завершено** (2026-12-28). Релізний тег не переміщувати, DMG релізу не перезбирати, force push не використовувати; `feat/text-tools` зберегти.

## Done
- v0.1.0 опубліковано: тег (підписаний) на 3cbd97b, DMG і `.sha256` з CI 52283419753; SHA-256 `da11388a81d18c5acea489cc48dce669f0ce70643c84af72505804919a69f586`. Перевірки — docs/development.md, «Реліз v0.1.0».
- README: кнопки «Завантажити UaSwitch» (releases/latest) та «Інструкція встановлення» (`docs/readme/button-*.svg`).
- Післярелізна перевірка офіційного DMG — PASS (запуск, «Перевірити оновлення…» → «остання версія — 0.1.0»); дані й дозволи відновлено.
- GitHub (перевірено через API 28.12): Topics додано; About оновив користувач, без «бета»; Social Preview встановив користувач вручну.

## Git state
HEAD before commit: 749802e (branch main). CI на 6bbda43 (52288229339) — PASS; коміти лише з документацією після нього — з `[skip ci]`.

## Decisions (and why)
- Кнопки — власні SVG, а не Shields.io: badge без масштабування лишається заввишки 28 px.
- Тема `uaswitch` замість надісланої `uswitch` (описка).

## Blockers
- Немає.

## Notes
- Social Preview на GitHub — 1280×640, 126652 байти (SHA-256 `b6da09ae…`), а не `dist/github/social-preview.jpg` з фінального архіву (120881 байт, `d719d277…`); на око дизайн той самий. Замінювати — на розсуд користувача.

## Next actions
1. Лише за запитом, для наступних версій: залишкові пункти M10 (23 частково, 19 відкладено, 8 не перевірено), насамперед Apple Silicon наживо, macOS 12–14; №45 (вікно «Що нового») — з наступним релізом.
