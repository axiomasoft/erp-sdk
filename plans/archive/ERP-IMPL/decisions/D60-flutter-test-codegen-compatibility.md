---
id: D60
date: 2026-09-27
status: accepted
item: P7.2
items: [P7.2]
supersedes: []
superseded_by: null
---

## Решение

Владелец разрешил: «Да, согласовать зависимости и проверить codegen».
P7.2 дополнительно включает contracts/axioma_contracts/pubspec.yaml для
совместимого dev constraint freezed ^3.2.5 вместо ^4.0.2. Runtime
freezed_annotation ^3.1.0 и публичные модели не меняются. Проверить codegen,
contracts, utils/authz и весь analyze. Dependency overrides не применяются.

## Почему

Flutter 3.47.0 и стабильный 3.47.5 используют test_api 0.7.12 / matcher 0.12.20.
freezed 4.0.2 требует analyzer ^14.0.0; доступный test с этими Flutter pins
допускает analyzer <14. Workspace resolution воспроизводимо не проходит.
Изолированный solver probe с freezed ^3.2.5, Flutter SDK, test, kiri_check,
build_runner и dart_style проходит. Полная workspace совместимость проверяется
после применения изменения. Дизайн UI и runtime contracts не пересматриваются.
