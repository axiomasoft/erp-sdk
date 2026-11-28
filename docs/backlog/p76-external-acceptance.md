# P7.6 — внешняя приёмка RC/ETL и AiFina

Вынесено из executable ERP-IMPL P7.6 по решению владельца D68 (2026-09-28).
Статус: deferred / unaccepted. Реализация и fixture tests SDK остаются
в P7.6. Production/product/release readiness до внешних evidence не заявляется.

1. Закрепить publisher/RegHub owner, repo, plan, item, commit/build и actual
   SP-21 signed vectors. Synthetic SDK vectors не заменяют эту приёмку.
2. Получить production X5 .atcp и независимое квалифицированное экспертное
   заключение по `docs/contracts/regcloud-acceptance.md`; сверить package
   digest/version/jurisdiction/channel и legal anchors.
3. Выполнить publisher→SDK apply+golden на actual clean SQLite/PostgreSQL,
   с pinned SDK build, raw logs и hashes. Локальные signed fixture tests
   проверяют SDK, но не принимают production X5.
4. Получить AiFina donor receipts M3.1–M3.12/SP-24..26/SP-30 из owning
   product plan `2026.07.27-AIFINA`, с owner/repo/build/evidence pins.
   Для 1С нужны source integrity, forward ОСВ parity,
   `suspense_balancing=0` и пустой `suspense_unmapped`; Σд=Σк недостаточно.
5. Провести product cloud↔box drills, остановку writers на cutover,
   RPO/RTO/restore и решение OQ-3 по шифрованию в отдельно принятом scope.

Связанный backlog: `regcloud-external-acceptance.md` (D67, P7.5).
Возврат к этим работам требует отдельного owner-directed admission и
реальных donor pins. SDK GREEN не закрывает чужие product milestones,
не подтверждает лицензирование, deployment, release или hardware gates.
