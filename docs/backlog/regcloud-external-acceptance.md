# Regulatory Cloud — отложенная внешняя приёмка

Вынесено из executable ERP-IMPL P7.5 по решению владельца D67 (2026-09-28).
Статус: deferred / unaccepted. SDK P7.5 GREEN означает готовность acceptance
инструментов, не production content или готовность к release.

## Работа вне текущего плана

1. Установить и закрепить publisher/RegHub repo, plan, item, owner, commit/build.
2. Получить actual X1–X8 и SP-21/22/23/31 reports, raw logs и artifact hashes.
3. Принять production X5 .atcp: digest/version/scope/legal anchors и отдельное
   независимое квалифицированное экспертное заключение.
4. Связать package с actual clean SQLite/PostgreSQL apply+golden через
   P7.6/M3.7 на pinned SDK build. Это integration gate, не receipt specimen.
5. После отдельного scope admission закрепить owner-reviewed policy и
   проверить receipts по `docs/contracts/regcloud-acceptance.md`.

## Найденные inputs

Кандидат части donor seams:
`/home/vostrikov/Vaults/Brain/05-Projects/03-Packages/RegHub/plans/REGHUB/`.
По найденным plan/handoff: design P2 завершён; implementation P3 0/8,
репозиторий ещё не создан. P3.4 sign/provenance, P3.6 distribution,
P3.7 commerce/entitlement/payout. Это не принятый donor pin и не полный
Regulatory Cloud publisher. Single-MoR design не подтверждает SP-31 sandbox.

SDK evidence: `plans/archive/ERP-IMPL/findings/P7.5-checkpoint.md`,
`P7.5-resume-inputs.md`, `artifacts/P7.5/validation.json`.
Policy/receipt сохранены pending; fixtures синтетические.
Канон и требуемая полнота внешней приёмки сохранены в acceptance contract.

## Возврат к работе

Отдельный owner-directed publisher/external-acceptance scope; после получения
реальных inputs установить pins и выполнить приёмку. Без них запрещено
заявлять production X5, экспертную приёмку, live payout, deployment или
release readiness. Gates P7.6–P7.8 остаются в их собственных items.
