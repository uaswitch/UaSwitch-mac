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
