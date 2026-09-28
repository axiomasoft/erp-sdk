---
type: adr
project: AxiomaErpSdk
status: accepted
created: 2026-09-24
updated: 2026-09-24
---

# ADR-097: Native-линты и совместимый генераторный тулчейн

## Контекст

P1.6 обнаружил два независимых конфликта единого pub workspace: `custom_lint ^0.8.1` требует `cli_util ^0.4.2`, а melos 7.8.2 — `^0.5.0`; контрольный `drift_dev ^2.34.5` требует analyzer 13–14, а `freezed ^3.2.5` допускает 9–10/12. Отдельный контур плагина решает первый конфликт, но не второй. Владелец потребовал исправить оба в этой сессии (ERP-IMPL D39).

## Решение

- Использовать `analysis_server_plugin 0.3.23` / `analyzer 14.4.0` (точные пины API: native host резолвит плагин отдельно от его lockfile) вне root workspace, подключая плагин через top-level `plugins:`. Диагностики проверяются реальным `dart analyze`; CI обязательно запускает негативную канарейку.
- Обновить dev-зависимость `freezed` в axioma_contracts до `^4.0.2`. Этот стабильный релиз использует analyzer 14 и сохраняет `freezed_annotation 3.1.0`.
- Для генераторного workspace поднять минимальный Dart с 3.12 до 3.13 и CI Flutter с 3.44.0 до 3.47.0. Ограничения runtime библиотек не расширяются: новых языковых конструкций в них нет.
- Сохранить melos `^7.8.2`, drift_dev `^2.34.5` в пробах и все остальные предметные пины. Overrides запрещены.
- Корневой lockfile и lockfiles автономного контура коммитятся. CI проверяет резолюцию корня с `--enforce-lockfile`.

## Альтернативы

- Оставить Freezed 3: контроль P-2 и будущее добавление drift_dev ломают root solver.
- Понизить drift_dev: теряются канонические возможности Drift, вариант запрещён P1.6.
- Выбрать Freezed 4.0.0-dev.3 ради Dart 3.12: совместимость возможна, но стабильный генератор предпочтительнее prerelease.
- Изолировать генерацию отдельным новым workspace: это дополнительная архитектура и перенос существующего build_runner pipeline; для текущего пустого scaffold не требуется.

## Последствия и проверка

В репозитории до изменения нет `@freezed`/`@Freezed`-моделей и generated Freezed-файлов. Breaking change Freezed 4 (запрет `final` в параметрах конструктора) существующий код не затрагивает. Проверяются реальная генерация временной модели, bootstrap, анализ/юнит-тесты workspace, повторная контрольная P-2 и чистый checkout. Конкретные команды и результаты — `plans/archive/ERP-IMPL/findings/P1.6-completion.md`.

Эта запись заменяет только соответствующие версии базового стека `plans/erp/00_MASTER_PLAN_V3.md §6`; прежний текст сохраняется как история. Локальный standalone Dart 3.13.4 соответствует новому минимуму; старый локальный Flutter не используется в проверках Dart-workspace.

## Источники

- https://pub.dev/api/packages/freezed/versions/4.0.2 — SDK >=3.13, analyzer ^14, freezed_annotation 3.1.0.
- https://github.com/rrousselGit/freezed/blob/master/packages/freezed/CHANGELOG.md — изменения 4.0.0–4.0.2.
- https://docs.flutter.dev/release/release-notes/release-notes-3.47.0 — ветка Flutter 3.47/Dart 3.13.
- https://dart.dev/tools/analyzer-plugins — native plugins, top-level configuration, CLI diagnostics.
