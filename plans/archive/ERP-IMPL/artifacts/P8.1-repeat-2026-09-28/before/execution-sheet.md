# Исполнительный лист ERP-IMPL — 2026-09-28

Все 64 item терминальны в принятом scope. P1 имеет принятые deviations;
P7.4 — SDK-only closed-deviations D64. P7.5–P7.8 — SDK GREEN по
D67/D68/D70/D71. Внешние product/publisher/hardware/platform outcomes
остаются deferred/unaccepted; SDK GREEN не означает product/release readiness.

**Design gate:** finish D72 сводит текущие authored carriers. До GREEN audit
его fingerprint новое Task execution не допускается. Предыдущие audit GREEN
относятся к историческим fingerprint. Точное состояние выдаёт
`plan-work.py design-gate --plan-dir plans/ERP-IMPL`.

**Следующий шаг:** `task:plan-audit ERP-IMPL design`.
После GREEN audit отдельно рассмотреть исходный запрос владельца
`task:plan-run ERP-IMPL P8.1`: это повторная пересверка свежести, а не новая
приёмка прежнего отчёта от 2026-07-27. Finish не открывает P8 автоматически.

Полный реестр 49 admissions — таблица `execution-sheet/v1` в `roadmap.md`.
Команды копируются из неё; прежние группы и маршруты сохранены. P7 остаётся
набором solo outcomes, общей атомарной Batch нет.

| Item | SDK acceptance | Отложенная внешняя приёмка |
|:--|:--|:--|
| P7.5 | D67: contract/validator/negative corpus | RegCloud/publisher/X5, docs/backlog/regcloud-external-acceptance.md |
| P7.6 | D68: regcontent/ETL, synthetic signed SQLite/PG fixtures | SP-21/X5/AiFina, docs/backlog/p76-external-acceptance.md |
| P7.7 | D70: support/redaction/collectors/verifier после SDK P7.4/P7.6 | product builds, 16h soak, restore, R/F/SP, docs/contracts/productionization-acceptance.md |
| P7.8 | D71: developer kit/CLI/headless contracts после SDK P7.7 | productionization/platform donors, docs/contracts/platform-expansion-acceptance.md |

SDK client и publisher X5 не образуют цикл разработки. Фактический X5/M3.7
integration acceptance требует настоящих pinned donor outputs. Missing donor
pins/receipts оставляют внешний gate pending; SDK fixtures их не заменяют.
Scope/Required Reads/Validation — в item specs; supporting dossier P7 — в Inputs.
Push/publish/release/payments и изменения чужих репозиториев требуют своей
авторизации и не входят в design finish.
