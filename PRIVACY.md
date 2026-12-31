# Конфіденційність UaSwitch для macOS

*English version below.*

UaSwitch працює на рівні клавіатури, тому бачить те, що ви набираєте. Ось що програма робить і чого не робить із цими даними.

## Набраний текст

- **Лише в пам'яті.** Щоб виправляти розкладку й ставити коми, програма тримає в пам'яті поточне слово й трохи контексту. На диск це не записується, окрім слів-винятків (нижче).
- **Поля паролів і Secure Input.** Там програма нічого не збирає й не змінює.
- **Інші програми.** Через «Доступність» UaSwitch читає поле, в якому ви набираєте: чи це поле пароля, а коли ви самі просите виправити чи перетворити текст — виділене й вміст поля, щоб знайти потрібні слова та перевірити заміну. Це не зберігається.
- **Буфер обміну.** Використовується, коли виділений текст не вдається прочитати чи замінити напряму (вміст потім повертається), і коли в тексті автозаміни є `{буфер}`.

## Що зберігається на Mac

У `~/Library/Application Support/UaSwitch/`:

| Файл | Що в ньому |
|---|---|
| `exceptions.txt` | слова-винятки. Сюди потрапляє слово, виправлення якого ви скасували; це вимикається в «Виправленні» |
| `force.txt`, `autoreplace.txt` | ваші слова для примусового виправлення та скорочення |
| `stats.txt` | дати й кількість виправлень, без тексту |
| `uaswitch.log`, `uaswitch.log.1` | журнал (див. нижче) |
| `backups/` | копії списків і налаштувань, зроблені перед імпортом і скиданням |

Налаштування (зокрема ідентифікатори програм-винятків і розкладок програм) — у `~/Library/Preferences/ua.uaswitch.mac.plist`. Щоб видалити все, вийдіть з UaSwitch і видаліть цю теку та файл (див. [інструкцію](docs/install.md)). Якщо на macOS 12 увімкнено автозапуск, є ще файл у `~/Library/LaunchAgents`.

## Журнал

- Записується лише перелік сталих технічних подій: запуск і вихід, версії, стан дозволів, помилки, автозапуск, перевірка оновлень.
- **Набраний текст, паролі, буфер обміну, вміст списків, назви ваших програм і шляхи з іменем користувача в журнал не потрапляють.**
- До 512 КіБ і один попередній файл. Читати може лише ваш обліковий запис.
- Нікуди не надсилається. Переглянути: «Налаштування → Загальні → Відкрити журнал».

## Мережа

- Немає телеметрії, аналітики, реклами й облікових записів.
- Сама програма звертається в інтернет лише для **перевірки нової версії**: коли ви натискаєте «Перевірити оновлення» та раз на добу під час щоденної перевірки (стандартно увімкнена; вимикається на сторінці «Загальні»). Це запит до `api.github.com`; він містить назву й версію UaSwitch, а GitHub, як будь-який сайт, бачить вашу IP-адресу. Програма нічого не завантажує й не встановлює.
- **Посилання** («Повідомити про проблему…», інструкція, сторінка релізу, файл DMG) відкриваються у вашому браузері, лише коли ви на них натискаєте.

## Повідомлення про проблему

«Повідомити про проблему…» відкриває сторінку нового Issue на GitHub. Програма підставляє в текст тільки версію UaSwitch, версію macOS і архітектуру процесора; ці значення передаються GitHub у адресі сторінки. Журнал не додається. Issue з'явиться, лише коли ви самі його створите, і **його бачитимуть усі**: не вставляйте паролі та приватний текст. Якщо додаєте журнал, спершу перегляньте його.

Повний вихідний код відкритий (MIT): <https://github.com/uaswitch/UaSwitch-mac>.

---

# UaSwitch for macOS privacy

UaSwitch works at the keyboard level, so it sees what you type.

- **Typed text stays in memory.** The only typed words written to disk are those whose correction you undid (`exceptions.txt`; can be turned off). Nothing is collected in password fields or under Secure Input.
- **Accessibility** is used to detect password fields and to read selected text when you ask to convert it. The clipboard is used only as a fallback for that, and for `{буфер}` in auto-replace.
- **The log** holds only fixed technical events. No typed text, passwords, clipboard, list contents, app names or paths with your user name. It is never sent anywhere.
- **Network:** no telemetry. The only request the app makes is the update check (manual, or daily if you enable it) to `api.github.com`.
- **"Report a problem"** opens a new GitHub issue in your browser, prefilled with only the UaSwitch version, macOS version and CPU architecture. Nothing is posted until you submit it, and issues are public.
