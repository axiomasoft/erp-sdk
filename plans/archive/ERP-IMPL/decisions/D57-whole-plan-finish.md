---
id: D57
date: 2026-09-27
status: accepted
item: finish
items: [finish, P7, P7.1, P7.2, P7.3, P7.4, P7.5, P7.6, P7.7, P7.8]
supersedes: []
superseded_by: null
---
# D57 — whole-plan finish и текущий маршрут ERP-IMPL

**Actor:** GPT-6 Sol/high, plan-design finish.
**Evidence:** явный выбор владельца Sol для этого finish; design-context facade,
P7 contracts/D56, journal и artifacts/P5.3/validation.json.

## Решение

Свести все 8 фаз / 64 items и сохранить существующие формальные группы Routing.
P1–P6 и P8 закрыты; P1 имеет принятые deviations. Восемь будущих P7 outcomes
остаются solo. Рекомендуемый порядок: P7.1 → P7.3 → P7.2 → P7.4;
P7.5 может готовить publisher gate после P7.1, P7.6 требует P7.1/P7.3 и
verified SP-21, а для production — X5. P7.7 требует P7.4/P7.6;
P7.8 требует P7.7. X5 readiness receipt экспортируется до terminal closure
полного P7.5; это предотвращает искусственный цикл P7.5↔P7.6.

Execution sheet показывает только оставшуюся работу, roadmap сохраняет точные
provider-neutral admissions всех фаз. Следующий semantic Next ровно один:
task:plan-audit ERP-IMPL design. Execution P7 допускается только после
независимого GREEN для fingerprint, записанного finalize-design --finish.

Для текущего finish владелец выбрал Sol/high вместо фиксированного маршрута
skill frontier/high. Это локальное исключение для сведения готовых контрактов;
маршруты implementation items и независимого audit не меняются. Design-only
фасад вызван напрямую: CLI capture_launch требует danger-full-access и frontier,
хотя здесь нет execution admission. Реальный route — implementation/high,
реальный sandbox — workspace-write; route proof frontier не создавался,
настройки sandbox и установленный Task runtime не изменялись.

## Почему

Исходный execution sheet показывал закрытые P1–P6 как будущие новые сессии и
P7.2 перед необходимым P7.3. Финальный лист должен отражать durable state и
потребление outputs, сохраняя конкретные независимые product/publisher gates.
P5.3 имел отсутствующую строку write-site в generated Completion Notes;
исходный validation receipt уже содержит pre_mutation/pre_final allow.

## Consequences

Дополнить P5.3 append-only observation по исходному receipt, не переписывая
closed-green событие и не заявляя повторный прогон тестов. Регенерировать
owned state/status/decision views, проверить supporting artifacts, dry-render
готовых будущих items и whole-plan schema; записать finish fingerprint/receipt.
Product code, принятые инварианты и чужие изменения сохраняются. Finish не
является GREEN design audit, запуском реализации, уведомлением donor owner,
release или приёмкой внешнего product/hardware результата.
