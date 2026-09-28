---
id: D78
status: accepted
date: 2026-09-28
item: P9.1
items: [P9.1]
supersedes: []
superseded_by: null
---

# D78 — согласованный stable toolchain без неиспользуемых генераторов

## Вход владельца

В текущем P9.1 владелец разрешил самостоятельно согласовать актуальный стек:
«пакет разрабатывается с нуля, его ещё никто не использует», «Делай под последние
версии, как угодно, лишь бы без костылей», «Это не обязательно спрашивать».
Первичный текст сохранён в brief/01-refinements.md, раздел P9.1 toolchain.
Решение адресно уточняет generator/Flutter часть D39 и D60; native lint, отсутствие
overrides и остальные требования D39 сохраняются. Старые решения не переписаны и не целиком superseded: их native lint и прочие ограничения сохраняются.

## Почему

Настоящий workspace на локальном Flutter 3.47.0 разрешается с Freezed
3.2.6-dev.1/analyzer 12.1.0. После применения принятого ^4.0.2 solver падает:
Freezed требует analyzer >=14 <15; Flutter 3.47.0 и актуальный stable 3.47.3
фиксируют test_api 0.7.12/matcher 0.12.20, совместимые только с test 1.31.1,
который требует analyzer <14. Logs: artifacts/P9.1/baseline-resolve.json,
aligned-resolve.json, flutter-3.47.3-test-pubspec.log, package registry captures.

Первичный поиск по packages/contracts/examples не нашёл @freezed, part *.freezed.dart,
build_runner builders или генерируемых Drift-моделей. Генерация исходного workspace
обработала 34 inputs, создала **0 outputs**. Contracts уже содержат собственные
immutable/sealed Dart-типы; data использует принятый runtime SchemaModule/Drift API.

## Решение

| Вариант | Совместимость / цена |
|:--|:--|
| Freezed 4 + текущий единый Flutter workspace | Solver FAIL; не выбирается. |
| Отдельный codegen package | Дополнительный graph и orchestration ради нуля моделей; не выбирается. |
| Прежний prerelease Freezed | Сохраняет неиспользуемую зависимость и старый analyzer; не выбирается. |
| Existing native immutable/sealed types, без неиспользуемого codegen | Выбран: публичные типы и wire/storage форматы сохраняются, нет нового пакета. |

Удалить неиспользуемые freezed_annotation/freezed/build_runner из contracts.
Переход на Freezed не требуется для уже реализованной семантики. Future codegen
принимается с конкретной моделью/потребителем и реальным генерационным тестом.
Generic generate lane сохраняется для пакетов с build_runner; ноль выбранных
пакетов здесь означает подтверждённое отсутствие generators, не приёмку outputs.

Выбрать актуальный stable Flutter 3.47.3 с его штатным bundled Dart; не изменять
vendor SDK/test pins. CLI analyzer — последняя стабильная совместимая линия 13.3.0;
автономный native lint graph сохраняет собственный analyzer 14.4.0. Обновить melos
до stable 8.9.0; остальные runtime dependencies обновлять только при доказанной
необходимости, без blanket upgrades и dependency_overrides.

## Проверка и границы

API extraction на новом SDK сравнен с пятью reviewed моделями: сигнатуры,
декларации и exports идентичны. Только packageDependencies изменились у
axioma_contracts (удалён freezed_annotation) и axioma_cli (analyzer 13.3.0).
Обновляются эти две metadata-модели и их SHA в index.json; diff сохранён
в artifacts/P9.1/*-api.diff. API gate не ослабляется.

Acceptance — настоящий flutter pub get, все binding lanes runbook, native lint
fixtures, API baseline, affected CLI/plugin tests и unchanged public/storage
contracts. PASS отмечается только после фактического выполнения. При несовместимости
чинить конкретную причину, не ослаблять gates. Это owner-authorized реализационное
решение P9.1: исторические P1–P8 specs/receipts/canon сохраняются. Authored Task
contracts не меняются; оценка fingerprint записывается в artifacts/P9.1.
