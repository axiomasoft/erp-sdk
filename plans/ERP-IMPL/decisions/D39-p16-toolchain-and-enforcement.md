---
id: D39
date: 2026-09-24
status: accepted
item: P1.6
items: [P1.6, P5.2]
supersedes: []
superseded_by: null
---
## Решение

В P1.6 выбрать native `analysis_server_plugin` после P-1/P-3 solver failure и наблюдаемых CLI-диагностик всех пяти правил. Классический `custom_lint` с melos 7.8.2 несовместим по `cli_util`.

Владелец в этой сессии разрешил подключить `packages/axioma_mcp/analysis_options.yaml` и `packages/axioma_assistant/analysis_options.yaml` к корневым настройкам, сохранив их локальные исключения. На предложение отложить найденный конфликт P-2 ответил: «фикси все сразу, хвостов быть не должно, надо сразу все делать качественно».

Расширить Files P1.6 на эти два файла, `contracts/axioma_contracts/pubspec.yaml`, весь `.github/workflows/ci.yaml` для согласования тулчейна, ADR-097 и примечание §6 дизайн-мастера. Принять ADR-097: dev-генератор `freezed ^4.0.2`, root Dart `^3.13.0`, CI Flutter `3.47.0`. Не менять диапазоны drift_dev/melos, не применять dependency_overrides. Это адресная поправка версий, а не пересмотр архитектурных инвариантов.

Существующие `melos` scripts должны вызывать локальный `dart run melos`; alias `bootstrap`, затеняющий встроенную команду и вызывающий рекурсию, удалить. Зафиксировать результаты повторных P-1/P-2/P-3 и полного validation. Совместимость Freezed/drift_dev не переносить в открытый вопрос P5.2.

## Доказательства

`artifacts/P1.6/P-2-before-repair.log` фиксирует исходный конфликт Freezed 3.2.5 (analyzer 9–10/12) с drift_dev (13–14). После изменения `artifacts/P1.6/P-2.log` — exit 0. Метаданные pub.dev и changelog Freezed, обоснование выбора и последствия — ADR-097. Полный отчёт: `findings/P1.6-completion.md`.
