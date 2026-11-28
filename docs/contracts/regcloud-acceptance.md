# Regulatory Cloud acceptance — v1

P7.5 принимает внешние результаты X1–X8/SP-21/SP-22/SP-23/SP-31.
Норматив: `plans/erp/10_Regulatory_Cloud.md`, `01_Data_Model_and_Tax_Engine.md`
§4, `13_Licensing_Billing.md` §4–5; ownership — ERP-IMPL dossier §4.
Этот контракт фиксирует требования замороженного дизайна, не подтверждает
актуальность законов, поставщиков, тарифов или их API.

## Граница и допуск

Publisher — отдельный сервис, не SDK package. Его repo/plan/item/owner,
commit/build и разрешение на исполнение закрепляет владелец donor plan.
SDK admission не разрешает изменения чужого репозитория, публикацию, выпуск
ключей, deploy, платежи или смену entitlement. Пути отсутствующих donor plans
не угадываются. SP-31 исполняется только в разрешённом sandbox; live payout
из его результата не следует. В evidence допустимы только публичные metadata,
редактированные raw logs и предметные артефакты; приватные ключи запрещены.

Запуск из корня SDK:

```bash
dart run tool/regcloud_acceptance.dart --receipt plans/archive/ERP-IMPL/artifacts/P7.5/publisher-receipt.json
```

`--policy PATH` позволяет явно указать отдельно проверенные pins. По умолчанию
это `docs/contracts/regcloud-acceptance-policy.json`. Receipt не может
сам назначить доверенного producer, SDK build, экспертное заключение или
разрешение на sandbox. Эти pins вносит владелец после проверки источника.
Политика — доверенный review-controlled вход, не самоподписанное утверждение.
Изменение policy вместе с подложным receipt обходит эту организационную
границу: CLI не является системой удостоверения личности или подписи receipts.

Exit 0 означает только `evidence-consistent`. Терминальный GREEN требует
предметной проверки полноты и подлинности owner/expert, всех X/SP receipts,
и реального X5 apply+golden на чистой SQLite и PostgreSQL. Exit 1 означает
missing/unknown/failed/malformed evidence. Отсутствующие donors оставляются
пустыми и блокируют приёмку. `limitations` должны быть пусты; незакрытые
ограничения не скрываются за PASS. CLI не запускает команды из receipts.

## Три контрактных шва

| Шов | Обязательства |
|:--|:--|
| `.atcp` | Immutable ZIP данных: manifest (package_id, CalVer YYYY.MM.seq, jurisdiction, channel, scope, content_schema_version, min_sdk_version, supersedes, item_counts, SHA-256 файлов), rules, dictionaries, golden, release-notes и provenance. Только append/supersede; произвольный код/выражения запрещены. Деньги — minor, ставки — nano. N/N-1 и minSdk проверяются до записи. |
| RuleChange | Адресуемый source с eo_number/unit/publication time, typed old/new, valid period, jurisdiction/conditions фиксированной грамматики, supersedes, review. Anchor сверяется с изменённым source-unit. Impact определяется детерминированно; неизвестный параметр — high. High-impact всегда принимает человек. |
| TUF | Ed25519; независимые roots/state per (jurisdiction, channel), stable/urgent; sequential root chaining с threshold старого **и** нового root; timestamp expiry/rollback, snapshot→targets version/hash, target hash/length. Durable floors переживают restart, выводятся также из append-only apply log. |

Полная проверка ZIP/TUF/apply — P7.6. Apply через TemporalRepository и SQL-owner
axioma_data: одна транзакция content + golden + registry + accepted-state.
Golden failure откатывает всё; notice после commit. SQLite apply в idle,
без chunked intermediate state. Целевой root/targets threshold 2-из-3;
bootstrap 1-из-2 допустим только по документированной церемонии до первого
платящего on-prem/standalone. Root всегда offline. Компрометация одного
bootstrap root требует out-of-band восстановления. Restore всей БД может
переоткрыть rollback window; offline freshness advisory, не доказательство.

## Обязательные результаты

Машиночитаемые имена проверок задаёт `requiredChecks` в
`tool/regcloud_acceptance.dart`; каждая перечисленная проверка обязательна,
дополнительные или пропущенные ключи отклоняются.

| Milestone | Содержимое воспроизводимых доказательств |
|:--|:--|
| X1 | Immutable targets, stable/urgent/air-gap, изоляция страны/канала. |
| X2 | Collect→normalize→filter→diff→extract→review→package/sign→distribute; append-only source snapshots; anchors; параметризация страны. |
| X3 | PDP/audit, accept/correct/reject, high-impact и ensemble disagreement → human; corrections → eval. Auto-approve только после SP-22, low-impact, sampling 1–5%; rejection >5%/48h либо rolling window останавливает auto. |
| X4 | Публичная запись церемонии: offline root, threshold gate, rotation/revocation, bootstrap compromise procedure. Никаких secret keys. |
| X5 | Production baseline, package digest, version/scope, anchors, независимый квалифицированный expert acceptance, actual clean SQLite/PG apply+golden на pinned SDK build. |
| X6 | Golden внутри каждого пакета, отдельный размеченный eval-set, per-field agreement monitoring и обратная связь reviewer. |
| X7 | Lapse прекращает обновления; старые правила/расчёты/replay остаются. Staleness banner; overdue high-impact urgent → blocking dialog. Entitlement per org/jurisdiction/channel/region, включая федеральный NULL scope. |
| X8 | Restore и key-revocation drills, source-health/fallback, delivery SLA, monitoring стоимости и cadence. |
| SP-21 | Реальные подписи, old/new threshold/chaining, tamper/rollback/freeze/mix-match, restart floors, binding targets, обе страны/каналы, valid apply и atomic golden rollback. |
| SP-22 | 200–300 размеченных примеров; measured precision/recall для rate/threshold/date в [0,1]. Auto-approve требует high-impact recall ≥0.99; иначе весь поток human. |
| SP-23 | Outage→fallback, added/modified/repealed на реальных редакциях, FN sampling с принятой donor-методикой/порогом. |
| SP-31 | Owner-authorized split sandbox, reconciliation по gross/commission/processing/tax/net, матрица ОСНО/УСН/НПД; не утверждение live payout. |

Только true-флаги недостаточны: reviewer сопоставляет именованные checks с
исходными логами, input fixtures, командами и результатами. CLI удостоверяет
структуру/байты/связи, не исполняет TUF, не оценивает законодательство, не
доказывает компетенцию reviewer и не проверяет семантику текстового лога.
Screenshots не являются raw evidence.

## Receipt schema v1

Все объекты имеют **точный** набор полей ниже. Unknown fields/version отвергаются.
Строки непустые; commit/sdk_build — полный lowercase 40-hex Git SHA.
Все ссылки Artifact = `{path, sha256, length}`: непустой локальный файл,
relative path от директории **верхнего publisher receipt**, lowercase SHA-256
его фактических bytes, длина bytes. Traversal/absolute paths и symlink escape
запрещены. Пути внутри вложенных reports сохраняют ту же базовую директорию.
Нельзя подставить screenshot вместо raw log. Команды — воспроизводимые строки,
но CLI никогда их не исполняет.

| Объект | Поля |
|:--|:--|
| Policy | `schema_version=regcloud-acceptance-policy/v1`, `sdk_build`, `contract_sha256` (bytes этого документа), `donors` (точно X1–X8/SP-21/22/23/31 → Producer), `expert_review_sha256`, `authority_sha256`. |
| Producer | `repo`, `plan`, `item`, `owner`, `commit`, `build`. Полное равенство отдельному policy pin. Разным milestones разрешены разные owners/repositories. |
| Publisher receipt | `schema_version=regcloud-publisher-receipt/v1`, `contract_sha256`, `sdk_build`, `milestones` (точно те же X/SP → Artifact reports). |
| Milestone report | `schema_version=regcloud-milestone/v1`, `milestone`, `status=PASS`, `producer`, `sdk_build`, `contract_sha256`, `command`, `environment` (production/integration/sandbox), `exit_code=0`, `checks` (все requiredChecks → true), `raw` (непустой список Artifact), `limitations=[]`, `details`. SP-31 environment строго sandbox. |
| X5 details | `content_class=production`, `package` (Artifact `.atcp`), `package_id`, `version` (CalVer), `jurisdiction`, `channel` (stable/urgent), `scope` (непустой список), `legal_anchors` (непустой список Anchor), `expert_review` (Artifact), `runs` (sqlite/postgres → Artifact). |
| Anchor | `eo_number`, `unit`, `source` (Artifact исходного официального документа/юнита). Полноту покрытия всех правил подтверждает эксперт. |
| Expert review | `schema_version=regcloud-expert-review/v1`, `reviewer`, `qualification`, `independent=true`, `reviewed_at` (UTC ISO-8601), `decision=accepted`, `package_sha256`, `package_id`, `version`, `jurisdiction`, `channel`, `scope`, `legal_anchors`. Все поля scope/version/anchors связаны с X5 точным равенством; hash заключения отдельно закреплён policy. |
| X5 run | `schema_version=regcloud-x5-run/v1`, `engine` (sqlite/postgres), `package_sha256`, `sdk_build`, `consumer=axioma_regcontent:M3.7`, `clean_database=true`, `apply=PASS`, `golden=PASS`, `golden_cases` (int >0), `command`, `environment` (integration/production), `exit_code=0`, `raw` (непустой список Artifact). |
| SP-22 details | `examples` (int 200–300), `per_field` (rate/threshold/date → {precision, recall}), `auto_approve` (bool), `high_impact_recall` ([0,1], ≥0.99 если auto_approve). |
| SP-31 details | `authority` (Artifact). |
| Sandbox authority | `schema_version=regcloud-sandbox-authority/v1`, `owner`, `scope=SP-31:sandbox-only`, `producer` (равен SP-31 donor), `approved=true`; SHA отдельно закреплён policy. |

У остальных milestones `details={}`. Новые поля требуют новой версии контракта,
не молчаливого расширения доверенных данных. JSON object keys должны быть
уникальны; producer обязан выдавать обычный JSON без неоднозначных duplicate keys.

## X5 → P7.6/M3.7 и specimens

Независимый publisher выдаёт signed fixtures по замороженному формату, не ждёт
завершения P7.6. P7.6 разрабатывается на signed synthetic vectors/SP-21.
Финальный `tool/regcontent_acceptance.dart --receipt .../x5-receipt.json`
(P7.6) получает экспорт **X5 details**, применяет фактический production target
на чистых SQLite/PG и сохраняет X5 run reports. Publisher receipt ссылается
на те же bytes. Этот runner ещё не реализуется в P7.5.

Экспорт X5 до остальных X milestones допустим при отдельно закреплённых package
hash/producer commit/expert review и двух actual client runs. Сам экспорт не
закрывает P7.5 и не даёт production M3.8 без принятой проверки X5/M3.7.
Не создавать `x5-receipt.json` с фиктивным production PASS.

`packages/axioma_regcontent/test/publisher_acceptance/` содержит исполняемый
**синтетический specimen структуры receipts** с явной маркировкой raw fixtures.
Он доказывает поведение валидатора, не подпись `.atcp`, не X5 и не donor acceptance.
Negative corpus: missing X5, dev-seed/synthetic, tampered digest/length,
RED SP, unknown producer, stale build, missing expert, unknown fields/schema,
path escape, missing DB run, zero golden, bad auto-approval recall, no authority.
Для production потребуются настоящие signed good/tampered/expired/root-rotation/
mix-match/restart vectors с raw evidence независимого producer (SP-21).
