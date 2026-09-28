---
id: D67
status: accepted
date: 2026-09-28
item: P7.5
items: [P7.5, P7.6]
supersedes: []
superseded_by: null
---

## Решение

Владелец: «делай то, что можешь, остальное пока вынесем из плана».
Ранее явно разрешил текущую Sol-сессию без Astra и без циклов проверок.
P7.5 сокращён до готовности SDK acceptance contract, offline receipt validator
и synthetic negative corpus. Terminal GREEN означает только этот результат.
Неполученная внешняя приёмка удалена из terminal acceptance P7.5 и вынесена
за executable ERP-IMPL в `docs/backlog/regcloud-external-acceptance.md`.
Это изменение прежней границы P7.5 из D56, не отмена Regulatory Cloud канона.

## Последствия

- X1–X8/SP-21/22/23/31, production X5, эксперт и actual SQLite/PG e2e
  остаются unaccepted. Pending policy/receipt остаются пустыми и rejected.
- Production/release gates P7.6–P7.8 не сняты. P7.5 GREEN не поставляет
  verified SP-21 vectors или X5. Возвращение external acceptance — отдельный
  owner-directed scope с pinned donor, без переоткрытия SDK validator.
- Route P7.5 implementation/medium, review lite; self-check/affected evidence
  достаточны. Explicit owner scope amendment применяется в текущем durable
  checkpoint, без повторного prepare, подмены actual route или Astra.
- Старый design GREEN fingerprint исторический: эта ограниченная дельта
  проверяется на согласованность один раз; новый whole-plan audit GREEN
  не заявляется. Следующий item не запускается этим решением.

## Почему

Внешние доноры и эксперт недоступны; готовый SDK tooling можно принять
независимо. Явное изменение scope сохраняет честность GREEN и production gates.
