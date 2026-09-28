> D67 (2026-09-28): прежняя полная external acceptance P7.5 ниже — контракт
> отложенного backlog `docs/backlog/regcloud-external-acceptance.md`.
> Terminal P7.5 теперь SDK-only; production gates P7.6–P7.8 сохранены.

# P7 — worked acceptance examples

Все суммы/правила ниже синтетические и не являются налоговым контентом.
Это expected outcomes для будущих tests, не отчёт об их запуске.

## 1. Multi-leg functional balance (P7.1 / PT-14)

Org functional=RUB. Debit: 100 USD minor с frozen base=9000 RUB minor;
credit: 9000 RUB minor/base=9000. Entry проходит I1, хотя 100 != 9000.
Замена base credit на 8999 → полный rollback, нет header/legs/tax/group/audit.
Same-currency postSimple(100 RUB minor) → 2 ноги по 100, rateId=null.
Overflow sum > int64 при валидных отдельных legs → failure до write.

## 2. Version-bound reversal (P7.1 / PT-15)

Post на account version A1 и tax calculation T1; затем supersede счёта A2.
Reverse сохраняет A1/T1/exchangeRateId/analytics/ext, меняет side.
Balance по A1: debit 100 + credit 100 = 0; A2 не получает записи.
Повтор original idempotency key → тот же reversal ID. Новый key на уже
reversed original → ConflictFailure; нет второго эффекта.

## 3. Exact raw + freshness (P7.1)

Синтетическая rounding minor half-up, накопитель raw=10.4/emitted=10.
Следующая raw emission=0.4 → total raw=10.8, rounded=11, emission=1.
TaxEmission.rawDecimal='0.4'; diagnostic floor trace.baseMinor=0 не источник raw.
Группа журнала хранит raw delta 0.4 и emitted delta 1 вместе.
После restart/rebuild raw='10.8', emitted=11; snapshot старого расчёта неизменен.
No-op group продвигает coverage, а не дату последнего изменения метрики.
Retro posting с новой sequence делает старые facts stale до catch-up.
Snapshot v1 содержит minorPerMajor и все applicability поля; hash меняется
при изменении income share, scheme-qualified activity code или даты.

## 4. Commit order и несколько tax dates (P7.1)

H=10. Writer A получает org-lock; writer B ждёт. A rollback → B получает
следующий свободный диапазон, никакой невидимый commit <= checkpoint.
Документ shipment=2025-12-31/payment=2026-01-05: accrual delta идёт в 2025,
cash delta в 2026, две classified groups одного атомарного entry, positions
11/12. head=12, read(10,12) возвращает обе. Missing group 11 → fail source
completeness check, не тихий checkpoint 12. Empty-delta entry тоже имеет group.
При overlapping требовании одной composite metric для разных лет текущий
TaxFacts не может представить оба значения: explicit unsupported conflict
до записи; не выбирать год по max date и не терять одну базу.

## 5. Period close / concurrency (P7.1)

Soft lock=2026-08-31: post 08-31 denied; 09-01 allowed. fin_director без reason
тоже denied; с reason создаёт post+audit атомарно. Hard close 08-31: даже
fin_director сначала делает отдельный reopen record. Историческая close row
не меняется. Concurrent close и post имеют сериализованный outcome, не TOCTOU.
Tax retro-content не снимает hard close; corrective document в открытом периоде.

## 6. RC format (P7.1)

Manifest N/N-1, allowlisted JSONL и matching item counts/hashes → ParsedPack.
Это ещё не VerifiedPack; вызов apply у непредоставленной реализации невозможен.
Unknown payload field, '../escape', duplicate manifest, executable file,
unsupported schema, слишком большая строка/архив → typed reject, zero writes.
Полная ZIP/TUF реализация проверяется отдельно в P7.6, RC parser не выдаёт trust.

## 7. UI/MCP и документные контракты (P7.2/P7.3)

Один SemanticRequest от human drill и MCP инициатора A возвращает один
результат/denial. Подмена org B/tool-result инструкцией не меняет principal.
Confirmation на revision=3 не исполняется при revision=4/истёкшем TTL.
Смена порядка 50 contributions не меняет shell layout; карточка не попадает
в primary-nav через неверный typed target. Отказ capability скрывает вклад,
прямой command всё равно проверяет PDP. Notifications/auth lifecycle имеют
собственный owner и outage/recovery сценарий в it7-index.

## 8. Offline fiscal (P7.4)

Устройство приняло чек, ответ потерян. После restart job=uncertain;
worker делает reconciliation по device receipt identity, не второй fiscal send.
Print retry не инициирует fiscal/payment повторно. Sync duplicate envelope
не удваивает Ledger. Все три queue сохраняют correlation, не card/customer data.
Emulator PASS отдельно от donor hardware smoke; product MVP gate требует оба.
D64: если stock ATOL JSON не позволяет доказать identity/hash исходного чека,
queryReceipt=unknown → manual recovery, автоматического resend нет. SDK-only
closed-deviations допустим, hardware/M2.5 остаются pending. Illustrative dev-seed
G1–G10 не становится X5; fractional marked goods без reviewed profile отклоняются.

## 9. Publisher/client (P7.5/P7.6)

Valid signed synthetic pack нужен для разработки клиента; он не X5 baseline.
Actual X5 содержит independent expert review + digest. Tampered target или
старый snapshot после restart → reject; altered golden → content/state rollback.
Root update требует подписи threshold старого и нового root. Metadata другого
jurisdiction/channel не принимается даже при совпавших version numbers.
При entitlement lapse старые расчёты/replay остаются доступны.

## 10. ETL и продуктовый импорт (P7.6)

ETL snapshot сохраняет entry IDs/accountVersion/tax snapshots/groups; повтор
после crash не вызывает Ledger.post. Canonical source/target hash совпадает,
проекции восстанавливаются с нуля. При mismatch cutover не происходит.
Для 1С import net-zero suspense_unmapped с двумя противоположными legs
**не проходит**: требование «пусто» сильнее net=0. Проверяется forward ОСВ
по target-grain плюс source row count/checksum/Σд=Σк, не только баланс entry.

## 11. Productionization (P7.7)

16h shift evidence содержит start/end и непрерывный raw log на pinned build.
Двухминутный smoke не проходит проверку R4. Restore drill измеряет фактические
RPO/RTO и сверяет данные. Canary PII в free-text/paths не должен появиться ни
в durable telemetry payload, ни в support export после второго прохода.

## 12. Developer platform (P7.8)

CLI scaffold→manifest validate→test→reproducible archive работает offline.
Unknown permission, incompatible host или revoked activation дают denial.
Unload удаляет listeners/routes/tools; fake runtime не допускает foreign tenant.
Artifact build не считается submission/publish. SDK contract tests не закрывают
недоставленный RegHub/billing/vertical donor outcome.

## Refresh D72 — 2026-09-28, после SDK P7.7/P7.8

Предыдущие формулировки сохранены как история дизайна. Для актуального SDK
terminal acceptance применяются D70/D71 и текущие item specs P7.7/P7.8:
P7.7 производит support/redaction, collectors и offline verifier после SDK
P7.4/P7.6, без ожидания product builds. P7.8 производит developer kit/CLI,
headless contract suite и pending inventory после SDK P7.7.
R/F/SP actual-build soak/restore, hardware, productionization и platform donor
receipts остаются deferred/unaccepted. Synthetic/local checks и ожидаемый exit 1
на pending manifests подтверждают только SDK tooling. Они не удовлетворяют
внешним product/release prerequisites. Контракты внешней приёмки:
`docs/contracts/productionization-acceptance.md` и
`docs/contracts/platform-expansion-acceptance.md`.

D72 сводит уже принятый scope, не меняет денежные/temporal/tenant инварианты,
SQL ownership, публичные API или число пакетов. SDK outcomes терминальны;
новых атомарных Batch и циклов между SDK и внешними receipts не появляется.
