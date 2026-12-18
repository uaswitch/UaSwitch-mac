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
