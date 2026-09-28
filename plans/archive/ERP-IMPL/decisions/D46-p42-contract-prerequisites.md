---
id: D46
date: 2026-09-26
status: accepted
item: P4.2
items: [P4.2]
supersedes: []
superseded_by: null
---
## Решение

Владелец: «Да, реализовать и записать решение» (2026-09-26).
P4.2 включает отсутствующие обязательные зависимости: Result/Failure из
BP-P1 §2–3, OrgId (ULID tenant), Initiator/ActorKind из BP-P4 §2.
Командные конверты остаются P4.3. В sealed Failure сохраняются все восемь
канонических ветвей, чтобы последующее наполнение не ломало exhaustive switch.
ValidationFailure допускает явный машинный code; default остаётся
`validation_failed`. Result имеет канонический err и требуемый P4 alias failure.

EnvelopeFactory использует существующий Observability.currentContext /
runWithContext с TelemetryContext (P4.1), Clock.nowUtc и Ulid.toBytes вместо
несуществующих CorrelationContext, Clock.now и Ulid.bytes. Initiator в конверте
и аргументе называется initiator (исправление опечатки actor).

Subscriber failure записывается как events.subscriber_failed, stable error_code
EVT_SUBSCRIBER_FAILED, в Zone с correlation_id конверта. Текст исключения,
stack и произвольный owner не попадают в телеметрию: BP-P4 пример конфликтует
с принятым фасадом P4.1 и 12 §3.2 (без PII). Logger не расширяется.

Validation исправляется механически: melos exec --scope=axioma_events -- dart test,
реальный tools/dep_graph_check/bin/dep_graph_check.dart. Нужны адресная зависимость
axioma_events→contracts и coverage ≥80% (H10), включая CI и lockfile.
Существующие файлы владельца сохраняются. Дизайн-канон не изменяется.

## Почему

Публичные типы обязательны для EventEnvelope и validateSubscriptions, но P1
создал только scaffold, а P4.1 реализовал значения/телеметрию. Без расширения
Scope P4.2 не компилируется. BP-P1 фиксирует validation_failed, тогда как
BP-P4 требует EVT_UNKNOWN_SUBSCRIPTION. Принимается ограниченная совместимая
дельта ValidationFailure, а не отдельная таксономия ошибок внутри events.
Фабрика и шина переиспользуют завершённый фасад P4.1; второй Zone-контекст и
обход sanitizer не создаются. Решение принято до первой product write.
