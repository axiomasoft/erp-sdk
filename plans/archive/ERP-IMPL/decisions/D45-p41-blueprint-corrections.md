---
id: D45
date: 2026-09-26
status: accepted
item: P4.1
items: [P4.1]
supersedes: []
superseded_by: null
---
## Решение

Принять две ограниченные поправки к обязательному блюпринту P4.1.
Владелец 2026-09-26: «принимаю, главное, чтобы не было костылей. Делай что нужно». Публичные сигнатуры и режимы округления
сохраняются; дизайн-канон сохраняется; D45 уточняет исполнимый item.

1. `allocate`: вычислять сумму весов в BigInt и брать модуль после
   преобразования amountMinor в BigInt. Контракт research/10 §1.6 допускает
   любые неотрицательные int-веса и все int64-суммы; буквальное тело BP §3.1
   нарушает этот контракт. Точные замены:

   ```dart
   final den = weights.fold<BigInt>(
     BigInt.zero, (sum, weight) => sum + BigInt.from(weight),
   );
   if (den == BigInt.zero) throw ArgumentError('sum of weights must be > 0');
   final total = BigInt.from(amountMinor).abs();
   ```

   Остальные шаги largest-remainder, знак и tie-break по индексу сохраняются.
   Добавить проверки minInt64, `[maxInt64, maxInt64]` и `[maxInt64, 1]`.

2. Разрешить вызов `DateTime.now().toUtc()` только в реализации
   `SystemClock.nowUtc()` из BP §5. Остальные потребители получают Clock
   через инъекцию. Проверка P4.1 на полное отсутствие `DateTime.now()`
   несовместима с явно требуемой реализацией SystemClock; заменить её
   проверкой единственного разрешённого места плюс unit-тестом UTC.
   Обход через алиас/другой системный API не предлагается.

## Почему

Item P4.1 требует буквального тела BP с конечными дельтами Δ1–Δ5 и прямо
предписывает эскалацию при конфликте входов. Указанных двух поправок
в списке дельт нет. Владелец разрешил указанные поправки и необходимые изменения реализации/приёмки.

На native Dart `minInt64.abs()` остаётся отрицательным, а сумма двух
maxInt64-весов становится -2. Следовательно, эталонный allocate вычисляет
неверные доли для допустимых входов. Воспроизведение:
`dart plans/ERP-IMPL/artifacts/P4.1/allocation-boundary-probe.dart`;
вывод: `artifacts/P4.1/allocation-boundary-probe.log`.

## Исполнимость Validation

Обнаружены также устаревшие команды Validation, требующие механической
правки в рамках принятого решения:

- `dart run melos run test --scope=...` завершился exit 1:
  `ScriptNotFoundException`. Корень содержит `test:unit` и `test:property`,
  но не `test`. Прямой запуск всего набора двух пакетов:
  `dart run melos exec --scope=axioma_utils --scope=axioma_contracts -- dart test`;
  общий workspace lane: `dart run melos run test:unit`.
- Checker находится в `tools/dep_graph_check/bin/dep_graph_check.dart`,
  а не `tools/axioma_lints/bin/dep_graph_check.dart`.
- Детерминизм повторов проверять с `--reporter=expanded`, чтобы таймер
  compact-репортера не делал побайтовый diff нестабильным.

## Дополнительные носители

Разрешение владельца «Делай что нужно» покрывает необходимые `pubspec.lock`
для зависимостей utils, README contracts с публичным API и адресный backend-lane `.github/workflows/ci.yaml`: native
+ wasm и запрет dart2js предусмотрены research/10 §3. Остальные CI jobs сохраняются.

## Граница

На момент обнаружения конфликтов product-файлы ещё не менялись. После
принятия D45 реализация и приёмка выполнены в том же durable run.
Product commit: `9881550`; отчёт: `findings/P4.1-completion.md`;
машинное evidence: `artifacts/P4.1/validation.json`.
