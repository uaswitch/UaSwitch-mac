# State: main

_Handoff file for this branch. Only this branch's agent edits it._

## Goal and constraints
Підготовка релізу v0.1.0 UaSwitch для macOS. Код, тести й затверджені зображення не змінювати; повний живий QA не повторювати без зміни бінарника; тег і GitHub Release — лише за окремим запитом користувача.

## Done
- `feat/text-tools` інтегровано в `main` (28.12, fast-forward до 4ad87f6); CI 52277114560 PASS; затверджено користувачем. Подробиці — docs/development.md, «Інтеграція в main».
- README і CHANGELOG: передрелізні формулювання прибрано, додано посилання на GitHub Releases.
- M10: звірено всі 54 пункти (4 закрито, 23 частково, 19 відкладено, 8 не перевірено) — docs/development.md, «Звірка перед v0.1.0».

## Git state
HEAD before commit: 4ad87f6 (branch main).

## Decisions (and why)
- Текст README/CHANGELOG — постійний, без «готується»: тег ставиться на коміт, у якому документація вже відповідає опублікованому релізу.

## Blockers
- Відомих релізних блокерів немає; неперевірене — див. звірку M10.

## Next actions
1. Після зеленого CI: перевірити DMG і порівняти `UaSwitch.app` із CDHash `6fbe6b9a746656befc22d64418097393159171b1`.
2. За затвердженням користувача: тег v0.1.0, GitHub Release (DMG і `.sha256` з CI, нотатки — `dist/github/release-notes-v0.1.0.md`, не в git); Social Preview у налаштуваннях репозиторію.
