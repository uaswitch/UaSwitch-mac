# State: feat/text-tools

## Goal and constraints
Перенести `TextTools.cs` (транслітерація КМУ №55, сума гривень прописом, регістр по колу) на Swift як чисті функції. Інтеграція з виділеним текстом, меню й гарячими клавішами — наступне завдання. Гілка від feat/excluded-apps (c782b0f). Push не робити; Windows-код і сторонні untracked-файли не чіпати.

## Done
- `Sources/uaswitch-mac/TextTools.swift`: `transliterate`, `cycleCase`, `hasCyrillic`, `amountInWords`, `numberToWords`, `form`; поняття .NET (літера, велика, пробіл, цифра, регістр символа) відтворено явно.
- Selftest секція 16 (90 прикладів з оригіналу + окремі правила): 320/320.
- `tools/texttools-parity/`: harness порівняння Swift ↔ оригінальний C# (dotnet), `run.sh`; версія оригіналу зафіксована (Windows UaSwitch main `5857fd9dc94f1a6dc14d17d69780c4b5f7ed9398`, blob `49983e95…`, sha256 `b84f6da3…`).
- Результат harness: властивості 65536/65536 BMP-символів ідентичні; 3 корпуси по 60138 рядків (≈ 180 тис.): непередбачених розбіжностей 0.
- Доки: README, docs/development.md (розділ «Текстові інструменти»).

## Decisions
- Оригінальний `TextTools.cs` не копіюється в репозиторій: `run.sh` бере його з локальної копії Windows-репозиторію й перевіряє sha256.
- Очікувана розбіжність: цифри не з ASCII в копійках (оригінал — `FormatException`, порт — `nil`).
- Збережено особливості оригіналу, зокрема `ʼ` (U+02BC) як літера, «Зг» → «Zgh».

## Next actions
- Інтеграція: виділений текст (Cmd+C/V або AX `kAXSelectedText`), пункти меню, гарячі клавіші; E2E для них.
- Перезапускати `tools/texttools-parity/run.sh` після змін у `TextTools.swift` або в оригіналі.
- Push і PR — лише за запитом користувача.

## Not run
- E2E (змін у поведінці Monitor немає); останній повний E2E: 202/202 на feat/excluded-apps.

## Update: інтеграція з виділеним текстом (E2E пройдено)
- `Selection.swift`: `TextTool`, `TextToolKeys`, `SelectionTools` (захисти: пауза, виняток, пароль/Secure Input, фокус до й після читання, ліміт довжини, busy), `SystemSelectionIO` (AX із перевіркою, резервно буфер обміну з повною резервною копією), `HotkeyCenter` (Carbon ⌃⌥+літера).
- `Monitor`: `cycleWordCase()` (регістр слова одразу після набору), `hotkeyTranslit/Amount/Case`, `toolKeys`, `ownHotkeyCodes` (⌃⌥+наша клавіша не скидає слово).
- `SettingsStore`: `HotkeyTranslit`, `HotkeyAmount`, `HotkeyCase`, `TranslitKey`, `AmountKey`, `CaseKey`; меню «Текстові інструменти».
- Selftest 362/362 (секція 17). Повний E2E (full5): 228/228, секція 21: AX-шлях (`ax/ax`, перевірка AXValue, буфер не чіпали), шлях через буфер справді виконався (`pasteboard/pasteboard`, буфер людини відновлено, `noSelection` без виділення), захисти (пароль, виняток, пауза, зміна фокуса), цикл регістру слова, Carbon ⌃⌥7/8/9 (0 збоїв реєстрації). Прапорці модифікаторів сесії до й після секції 21: `0x20000000` (нічого не залишилось затиснутим).
- Історія: у full3/full4 шлях через буфер блокувався в `waitModifiersReleased` (⌘ у прапорцях сесії, `0x20100000`). Виправлено `postChord`: ⌘ тепер натискається й відпускається окремими `flagsChanged`-подіями. `waitModifiersReleased` не змінювався. Причину підтверджено прогоном full5 (прапорці чисті, блокування зникло). Також `chord()` у тесті гарячих клавіш відпускає Ctrl/Option.
- Push не робити.

## Update: M5.2 ручне виправлення виділеного (E2E пройдено)
- `TextTool.fixLayout`, `Layouts.convertDirected` (єдине джерело напрямку), `Monitor.switchLayout(toUa:)`, `Monitor.onManualSelection` (колбек; `manualConvert` без слова), `Outcome.switchFailed`, пункт меню «Виправити виділене».
- Selftest 394/394; release build і `git diff --check` чисті. Повний E2E (full6) 250/250, секція 22 пройдена повністю (`ax/ax`, `pasteboard/pasteboard`, буфер відновлено, прапорці модифікаторів після секції `0x20000000`).
- Не робити: M5.3–M5.8, коміт і push без прохання.

## Update: M5.3 налаштування ручних тригерів (E2E пройдено)
- `Monitor.doubleShift/doubleCtrl`, ключі `DoubleShift`/`DoubleCtrl` у `SettingsStore`, пункт меню «Подвійний Shift виправляє слово чи виділене» (DoubleCtrl у меню не показується до M5.4).
- Selftest 412/412; Повний E2E (full7) 260/260, секція 23 пройдена (вмик/вимк без перезапуску, збереження між запусками). M5.4–M5.8 не починати; push не робити.

## Update: M5.4 подвійний Ctrl (selftest 469/469, E2E 274/274)
- `struct DoubleTap` (Monitor.swift) — спільна логіка для Shift і Ctrl (350/450 мс, перевірка сторонніх клавіш/модифікаторів при натисканні, утримуванні й відпусканні, скидання пари при появі іншого модифікатора); `Monitor.clock` для тестів; пункт меню «Подвійний Ctrl виправляє слово чи виділене».
- Selftest 469/469; два повні E2E 274/274; ручний QA у TextEdit PASS. Обмеження: періодична втрата key-статусу тестового вікна E2E, причину не встановлено. M10: Secure Input і повторна перевірка фокуса. Release build і `git diff --check` чисті. Межі 350/450 мс — нестрого `<=`, як у Windows (виправлено). E2E: один збій (фокус), два чисті прогони 274/274. Secure Input не перевірено. Закомічено локально як M5.4 (push не робити). Коміт і push не робити; M5.5–M5.8 не починати.

## Update: M5.5 гаряча клавіша ⌃⌥L (selftest 502/502, секція 25 окремо 18/18, ручний QA PASS)
- `HotkeyConvert`/`ConvertKey` (L), `TextTool.hotkeyTools` має 4 інструменти, `selectionTools` — 3; `HotkeyCenter.perform(.fixLayout)` → `Monitor.manualConvert` після `waitModifiersReleased`; `HotkeyCenter.set` не втрачає робочу комбінацію при невдалій зміні, відхиляє дублікати й системні комбінації; `shownLabel` — меню показує фактично зареєстровану літеру. Пункт меню «Гаряча клавіша: виправити слово чи виділене».
- E2E: секція 25 окремо 18/18; повний E2E 1–25 на M5.5 НЕ пройшов (три прогони з FAIL), секція 24 нестабільна («мертві вікна» доставки синтетичних клавіш), `section24` виконує ще й 25 (помилка ізоляції). Відкрито до M10; не вважати повний E2E PASS.
- Push не робити; M5.6–M5.8 не починати.

## Update: M5.6 послідовне розширення виправлення ліворуч (selftest 540/540; E2E секція 26 окремо: 20/21, подвійний Ctrl ×3 нестабільний)
- `ExtendState` у `SelectionTools`; `SelectionIO.caretPosition/extendLeft/collapseSelection` (AX-діапазон, резервно Option+Shift+Left із перевіркою копіюванням); `Outcome.extended`; `Monitor.inputs`; 1500 мс нестрого; нова частина конвертується окремо, хвіст не чіпаємо; напрямок має збігатися з першим виправленням. Windows `ExtendBackward` порівняно, розбіжність/сумнів описані в docs/development.md.
- Старий selftest «після заміни виділеного… знову виділене» тепер викликає другий раз поза 1500 мс.
- E2E: `UASWITCH_E2E_ONLY=section26` запускає лише секцію 26 (без 24/25). Без «можна» не запускати. Стара нестабільність E2E (секція 24, ізоляція section24→25) не виправлялась — M10.
- E2E секція 26 (7 прогонів, логи поза репозиторієм): AX, резервний шлях, межі, захисти, Shift, ⌃⌥L — OK; подвійний Ctrl, три виправлення поспіль, падає без діагностики, проходить із UASWITCH_E2E_DIAG=1; причина не встановлена (ймовірно харнес, як секція 24) → M10. Виправлено `postKey` (модифікатори окремими flagsChanged). Загублене відпускання Ctrl лишало його затиснутим у сесії — секція 26 тепер прибирає залишок.
- Ручний QA у TextEdit PASS (подвійний Ctrl, Shift, ⌃⌥L: три слова поспіль). Закомічено локально як M5.6; push не робити; M5.7–M5.8 не починати.

## Update: M5.7 Caps Lock — нативне системне налаштування (лише документація)
- Рішення: використовуємо налаштування macOS «Use the Caps Lock key to switch to and from ABC/U.S.»; власного перехоплювача немає. Наявність підтверджено на macOS 15.8.1 за рядками `KeyboardSettings.appex` (read-only); системні налаштування не змінювались.
- Задокументовано (README «Caps Lock як перемикач розкладки», docs/development.md): увімкнення, відмінності від Windows (`CapsSwitch` поглинає клавішу, довгого натиску немає), короткий/довгий натиск, взаємодія з FixCaps (змін немає).
- Production-код і тести не змінювались; E2E, selftest не запускались; коміт і push не робити; M5.8 не починати.
- Не перевірено (повний список із 8 сценаріїв — docs/development.md, «Caps Lock як перемикач розкладки»): відкрито до M10, потрібна фізична клавіатура.
- Закомічено локально як M5.7 (лише документація); push не робити; M5.8 не починати.

## Update: M5.8 підсумок блоку M5 (лише документація)
- Підписи: `.git/info/allowed_signers` (ключ id_ed25519.pub) і `gpg.ssh.allowedSignersFile` лише в локальному конфігу репозиторію; `git log` показує `G` для 7215943 і попередніх комітів.
- Підсумок M5.1–M5.7, таблиця звірки з Windows і єдиний список M10 — docs/development.md. Повний E2E на M5.5–M5.6 НЕ PASS (відкрито до M10); у M5.8 тести не запускались, production-код не змінювався.
- Next actions: M6 не починати без прохання; M10 — список із 7 пунктів. Коміт M5.8 і push — лише за прохання.

## Update: M6.1 SkipPasswords (selftest 556/556 після прибирання порожньої перевірки; E2E не запускався)
- Варіант Б: ключ `SkipPasswords` (`Monitor.skipPasswords`, стандартно true, пункт меню «Не виправляти слова, схожі на паролі», `SettingsStore`) керує лише евристикою `looksLikeSecret` в автоматиці (`wordEnded` через `Monitor.looksSecret`). Secure Input і AXSecureTextField блокують завжди. Ручне виправлення й інструменти виділеного евристики не застосовують (як `ConvertSmart` у Windows). Звірку й відмінності див. docs/development.md, «SkipPasswords (M6.1)».
- Реальний Secure Input і справжнє поле пароля не відтворено (selftest підміняє `isSecure`) — на M10.
- Не закомічено; push не робити; M6.2 не починати.

## Update: M6.2 PauseInGames (build і selftest — див. нижче; E2E і ручний QA не запускались)
- `FullScreen.swift` (`FullScreen`, `FullScreenGate`), `Monitor.pauseInGames/gameActive/autoPaused/setGameActive/startFullScreenWatch`, `isExcludedNow()` = автопауза або виключення, `isExcludedAppNow()`; ключ `PauseInGames`, пункт меню «Пауза у повноекранних програмах», позначка «⏸» в меню. Гістерезис 4×150 мс, незалежність від ручної паузи, скидання стану при зміні.
- Обмеження й ручний QA: docs/development.md, «PauseInGames (M6.2)»; у список M10 додано пункти 8 (isNumber/IsDigit, UTF-16/Character) і 9 (fullscreen).
- Закомічено локально як M6.2; push не робити; M6.3 не починати.
- M6.2: selftest першого прогону 573/588 (15 таймінгових FAIL), повторний 588/588 тієї ж збірки; причину (навантаження чи ні) не встановлено — пункт 10 списку M10. Ручний QA M6.2 (користувач): PASS основних сценаріїв (звичайне вікно, автопауза у fullscreen, відновлення, ручна пауза зберігається, вимкнений PauseInGames); решта не підтверджена (список у docs/development.md). Спостереження: «ghbdsn» не виправляється автоматично, ручне працює; причину не встановлено — пункт 11 списку M10.

## Update: M6.3 AppLanguages (збірка й selftest — див. звіт; E2E не запускався; ручний QA PASS)
- `AppLanguages.swift`, ключ `AppLanguages` у `SettingsStore`, `Monitor.appActivated/applyAppLanguage` (через `afterQuiet`, `switchLayout(toUa:)`, `secureNow`), підменю «Мова для «програма»», сповіщення `didActivateApplication` викликає `appActivated`.
- Відмінності від Windows (глобальна розкладка macOS) і ручний QA — docs/development.md, «AppLanguages (M6.3)»; M10: пункт 12.
- Ручний QA M6.3 (користувач): PASS — ChatGPT EN, TextEdit UA, перемикання при активації, ручна зміна не перезаписується, відновлення при повторній активації. Кроки 4–10 не перевірені — M10, пункт 12.
- M6.3 прийнято й закомічено локально; push не робити; M6.4 не починати.

## Update: M6.4 FixOtherCyrillic + FixUaInRu (selftest 673/673; E2E m64 29/29; ручний QA користувача не проводився)
- `OtherCyrillic.swift` (чисте рішення), `Detector.ruSig`, `Layouts.Source.language`, `Monitor.tryOtherCyrillic`, ключі `FixOtherCyrillic` (true) і `FixUaInRu` (false), два пункти меню; `tools/othercyrillic-parity/` (0 розбіжностей).
- Рішення: скасування (Backspace, подвійний Shift) повертає RU/BE, хоча у Windows воно через відсутній `AutoConverted` не працює; евристика пароля тут незалежна від `SkipPasswords`, як у Windows.
- Відмінності, обмеження, ручний QA — docs/development.md, «FixOtherCyrillic і FixUaInRu (M6.4)»; M10: пункт 13.
- `tools/e2e-m64/run.sh` + `UASWITCH_E2E_ONLY=m64`: 29 PASS; розкладки відновлено. Процес restore бачив у списку японські методи й Ainu, яких не було ні в знімку, ні в наступному процесі (причину не встановлено) — звіряти окремим процесом.
- Порівняння з C#: 111 066, 0 розбіжностей. Остаточну версію обгортки повністю не проганяли.
- M6.4 прийнято й закомічено локально; push не робити; M6.5 не починати.

## Update: M6.5 зауваження аудиту Antigravity (HEAD 6efcea0; selftest 697/697)
- `tools/e2e-m64/`: журнал увімкнених тестом джерел, перевірка кодів TIS, підтвердження перемикання перед вимкненням, обробка HUP/INT/TERM із завершенням дочірнього; `test-run.sh` 31/31 (підставні процес і джерела); `pgrep -x`, помилка перевірки забороняє запуск.
- E2E m64: неочікуваний SKIP → ненульовий код.
- `Monitor`: мова програми чекає вердикту fullscreen-гейта (`fullScreenTick`); контекст слів RU/BE — за літерами, як у Windows.
- `.gitignore`: `tools/*/oracle/{bin,obj}/`.
- Мова програми — після першого негативного fullscreen-пробника (не після 4 тактів); гістерезис автопаузи без змін.
- Low-зауваження аудиту — M10, пункти 15–19 (код не змінювався; `pgrep` виправлено).
- Фінальний QA: E2E m64 29/0/0; переривання SIGINT — стан відновлено (rc 130); новий `UASWITCH_E2E_ONLY=m65` (fullscreen × мова програми) 6 PASS, 0 FAIL. Повний E2E не запускався.
- Незалежний аудит Antigravity: **PASS**, M6.5 прийнято (High 2/2, Medium 3/3 закрито). Залишковий ризик синтетичного Shift — M10, пункт 20.
- M6.5 закомічено локально; push не робити; M7 не починати.
