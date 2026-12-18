# State: feat/autoreplace

## Goal and constraints
Порт автозаміни з Windows (`AutoReplace.cs`, `Converter.cs`, `KeyboardMonitor.cs`) у macOS-проєкт. Без commit/push, Windows-код не чіпати.

## Done
- `AutoReplace.swift` (список, формат файлу, пошук, змінні, стандартні `.дата`/`.час`), інтеграція в `Monitor.swift` (перше правило в `wordEnded`, guard у раннього виправлення, Shift+Return для переносу рядка, Backspace-скасування), меню в `main.swift`.
- Selftest: 217/217. E2E: тести написані (розділ 18 в `E2E.swift`), **не запускались** — чекаємо «можна» від користувача.
- Документація: `docs/development.md`, `README.md`.

## Git state
Гілка feat/autoreplace, нічого не закомічено.

## Decisions
- Enter не затримуємо (tap listenOnly): заміна лише після пробілу — інакше в чаті повідомлення вже надіслано.
- Мітка «стандартні додано» — файл `.autoreplace-defaults` у теці даних (на macOS немає settings.ini).

## Next actions
- Після «можна» запустити `--e2e`, виправити невдалі перевірки.
- Рішення щодо Enter і програм-виключень.
