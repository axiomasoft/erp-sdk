---
id: D76
status: proposed
date: 2026-09-28
item: P8.1
items: [P8.1]
supersedes: []
superseded_by: null
---
# D76 — текущая совместимость generator graph и локального Flutter

## Решение

Нужен отдельный продуктовый/toolchain scope на выравнивание generator graph:
текущий contracts/axioma_cli/pubspec.yaml точно фиксирует analyzer 12.1.0,
а drift_dev 2.35.0 требует >=13 <15. Чистый Dart solver подтверждает пустое
пересечение. contracts/axioma_contracts/pubspec.yaml всё ещё объявляет
Freezed ^3.2.5, хотя D39 принял ^4.0.2. Не переносить исторический GREEN P1.6
на эту текущую комбинацию. Общий baseline solver на default local Flutter
не принят: standalone Dart не обнаруживает SDK; Flutter 3.35.7 блокируется
по meta против analyzer 12.1.0. Не считать это обновлённым CI/build acceptance.
Evidence: findings/RAG-P8-stack-recheck-2026-09-28.md и
artifacts/P8.1-repeat-2026-09-28/{probe-results.json,isolated-results.json}.

## Почему

P8.1 разрешает пересверку и фиксацию фактов, но владелец явно исключил продукт
ERP и отложенную внешнюю приёмку. Поэтому зависимости, SDK и historical item
spec digests не меняются. Документационный результат P8.1 завершается с
наблюдаемыми фактами и явно названными ограничениями; remedy не выбирается
исполнителем и не подменяет прежние outcomes.
