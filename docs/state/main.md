# State: main

_Handoff file for this branch. Only this branch's agent edits it._

## Goal and constraints
UaSwitch для macOS після релізу v0.1.0. Релізний тег не переміщувати, DMG релізу не перезбирати, force push не використовувати; `feat/text-tools` зберегти.

## Done
- v0.1.0 опубліковано 28.12: тег (підписаний) на 3cbd97b, DMG і `.sha256` з CI 52283419753; SHA-256 `da11388a81d18c5acea489cc48dce669f0ce70643c84af72505804919a69f586`. Перевірки — docs/development.md, «Реліз v0.1.0».
- README: кнопки «Завантажити UaSwitch» (releases/latest) та «Інструкція встановлення» (`docs/readme/button-*.svg`).
- GitHub Topics додано.
- Післярелізна перевірка офіційного DMG — PASS (запуск, «Перевірити оновлення…» → «остання версія — 0.1.0»); дані й дозволи відновлено. M10 №45 — частково.
- M10: 4 закрито (21, 35, 50, 51), 23 частково, 19 відкладено, 8 не перевірено.

## Git state
HEAD before commit: 6bbda43 (branch main). CI 52288229339 на 6bbda43 — PASS (друга спроба; перша не отримала runner). Коміт із підсумками перевірки — з `[skip ci]`.

## Decisions (and why)
- Кнопки — власні SVG, а не Shields.io: badge без масштабування лишається заввишки 28 px.
- Тема `uaswitch` замість надісланої `uswitch` (описка).

## Blockers
- Опис About і Social Preview потребують ролі Admin (у поточного облікового запису Maintain).

## Next actions
1. Адміністратор репозиторію: опис About і Social Preview (`dist/github/social-preview.jpg`, не в git).
2. За запитом: Apple Silicon наживо; решта M10.
