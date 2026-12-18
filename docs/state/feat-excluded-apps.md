# State: feat/excluded-apps

## Goal and constraints
Перенести механізм програм-виключень з Windows (IsExcludedApp) на macOS через bundle id. Гілка від feat/settings-persistence (37be9a4). Push не робити; Windows-код і сторонні untracked-файли не чіпати.

## Done
- `ExcludedApps.swift`: список, стандартні виключення (відповідники Windows), розбір `,`/`;`, регістронезалежне порівняння.
- `Monitor`: `excluded`, `frontBundleID` (підміна в тестах), `isExcludedNow()`, `frontAppChanged()`; блокування у `handle`, `handleFlags`, `manualConvert`, `canWrite`, `afterQuiet`; `stats.skippedExcluded`.
- `SettingsStore`: ключ `ExcludedApps` (рядок; масив теж приймається; пошкоджений → стандартний; порожній рядок → порожній список).
- Меню: «Не виправляти в «програма»», «Програми-винятки (N)» зі скиданням; «×» на значку.
- Перевірки: release build OK, selftest 286/286, повний E2E 202/202 (секція 20 пройшла повністю).
- Доки: README, docs/development.md (розділ «Програми-виключення»).

## Decisions
- Перевірка активної програми на кожній клавіші й перед записом, а не лише за сповіщенням; відкладена дія скасовується, якщо програма стала виключеною між перевірками.
- Стандартний список терміналів залишено повним (7 програм), за рішенням власника.

## Not verified manually
- Поведінка меню виключень при відкритті з різних Spaces і в повноекранних програмах.
- Bundle id стандартних виключень (за відомими значеннями; встановлених програм не перевірялось).

## Next actions
- Push і PR — лише за запитом користувача.
