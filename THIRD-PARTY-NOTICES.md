# Сторонні дані

Код цього репозиторію — під ліцензією MIT (файл `LICENSE`). Словники в `Sources/uaswitch-mac/Dictionaries/` — похідні дані з відкритих проєктів і поширюються за ліцензіями їхніх джерел. Це ті самі п'ять файлів, що й у Windows-версії [UaSwitch](https://github.com/uaswitch/UaSwitch) (скрипти підготовки — `src/model` там).

## Частотні словники (`uk.txt.gz`, `en.txt.gz`, `ru.txt.gz`)

- Джерело: [wordfreq](https://github.com/rspeer/wordfreq), Robyn Speer та ін.
- Ліцензія даних: [Creative Commons Attribution-ShareAlike 4.0 (CC BY-SA 4.0)](https://creativecommons.org/licenses/by-sa/4.0/).
- Дані відфільтровано й перетворено; похідні файли поширюються за тією ж ліцензією CC BY-SA 4.0. `ru.txt.gz` — російський охоронний список, також похідний від wordfreq.

## Дані для апострофа й літери «ґ» (`apo.txt.gz`, `g.txt.gz`)

- Джерело: український словник hunspell проєкту spell-uk, у складі LibreOffice — <https://github.com/LibreOffice/dictionaries/tree/master/uk_UA>.
- Ліцензія: [Mozilla Public License 1.1 (MPL 1.1)](https://www.mozilla.org/MPL/1.1/). Вихідні дані доступні за посиланням вище.

## Значок і звук виправлення (`Icon/app.png`, `Sounds/click.wav`)

- Джерело: Windows-версія [UaSwitch](https://github.com/uaswitch/UaSwitch): значок — з `app.ico`, клацання — те, що генерує `Feedback.MakeWav()`.
- Ліцензія: MIT, © 2026 Ruslan Pichkar (файл `LICENSE`).
