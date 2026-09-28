---
id: D65
date: 2026-09-27
status: accepted
item: finish
items: [finish, P7, P7.4, P7.5, P7.6, P7.7, P7.8]
supersedes: []
superseded_by: null
---
# D65 — refresh whole-plan finish после P7.4

Основание: явный `task:plan-design ERP-IMPL finish` и просьба владельца
экономно использовать ресурсы. Уточняет текущую границу D57 после принятых
D58–D64; не пересматривает их решения и не переписывает исторический аудит.

## Решение

Сохранить 8 фаз / 64 items / 49 admissions и прежние semantic Routing/Review.
P7.1/P7.2/P7.3 GREEN; P7.4 closed-deviations по D64. В оставшемся
исполнительном листе только P7.5–P7.8, все solo. После GREEN audit нового
fingerprint рекомендован P7.5. P7.6 потребляет SP-21 и X5 readiness отдельно
от полного terminal closure P7.5; искусственного цикла P7.5↔P7.6 нет.

Свести phase contract, dossier, worked example, plan/roadmap/handoff:
D63 разрешает receipt/assistant→data для durable очередей, сохраняя SQL в data
и tenant/CAS. AsyncLlmProvider сохраняет прежний sync API через adapter.
D64 допускает только SDK-only closed-deviations P7.4: hardware, AiResto M2.5,
production content/expert review остаются pending; unknown fiscal outcome
требует manual recovery без resend. Закрытие P7.4 не подтверждает product builds
для P7.7 и не ослабляет terminal acceptance остальных items.

Новый finish не переносит прежний GREEN на новый fingerprint. Единственный
semantic Next успешного finish — `task:plan-audit ERP-IMPL design`;
scope-complete/continue-root. Пока finalize не прошёл, текущий Next остаётся
`task:plan-design ERP-IMPL finish` для устранения зафиксированных конфликтов.
Execution и отдельный audit не выполняются этой командой.

## Почему

После P7.4 живые carriers противоречили D64 и показывали закрытые items как
будущие. Сведение устраняет эти расхождения, сохраняя проверенные outcomes
и явную границу внешней приёмки. Перепроверка продукта для этого не требуется.

## Проверка и пределы

Использовать runtime finalize-design --finish: declared supporting artifacts,
полный schema lint, Routing/admissions, dry-render готовых незакрытых items,
generated states/status/decisions и handoff receipt. Проверить design-gate:
после finish ожидается отсутствие GREEN audit именно текущего fingerprint.

Продуктовые evidence переиспользуются из journal и P7.4 validation receipt;
продуктовые тесты не перезапускаются, новых внешних фактов нет. Чужой dirty
diff сохраняется. Никаких product edits, donor changes, release или deploy.
