# Исполнение архитектурного аудита

Работа выполнена по команде владельца «исполняй его», 2026-10-08, поверх
`c554ffc72494da3a49b6a0c4f0d3eddc96f92ed9`. Исправления находятся в рабочем дереве;
commit, push, release и deployment не выполнялись. Исходный аудит и [замеры](https://github.com/axiomasoft/erp-sdk/tree/c739fba5278cf709e0fa90efafd5becd76ffdb87/audits/2026-10-08/evidence)
сохраняют состояние **до** исправлений. [Результаты повторных проверок](https://github.com/axiomasoft/erp-sdk/tree/c739fba5278cf709e0fa90efafd5becd76ffdb87/audits/2026-10-08/implementation-evidence) зафиксированы после исправлений.

Изменены гарантии выполнения команд, lifecycle, capabilities и очередей;
разделены внутренние обязанности data; добавлены CI-контроли и актуальная
документация. Число SDK-пакетов осталось 21 (16 core + 5 contracts).

Полная приёмка pinned Flutter/CI остаётся открытой: локально отсутствует Flutter
3.47.3. Native Dart/SQLite/PostgreSQL прогон завершён: **809 успешных тестов**,
19 дополнительных coverage loaders, **1 CLI failure из-за окружения, 3 skip**.
Контроль исходников до/после совпал. Это ограничение не скрывается
зелёными частичными проверками и не ослабляет пороги H10.

## Статус всех 17 рекомендаций

| ID | Реализация | Доказательство / граница |
|:--|:--|:--|
| AUD-01 | Выполнено | CommandStore владеет effect/audit/receipt; три явных completion режима; DB failure matrix, Ledger recovery, external intent recovery |
| AUD-02 | Выполнено | Fingerprint v1 связывает org/command/principal/payload/mode/version; canonical replay, conflict и fresh PDP |
| AUD-03 | Выполнено | Cleanup typed failure/Exception/Error/context/scheduler; retryCleanup при незавершённом drain; реальный SQLite reopen |
| AUD-04 | Выполнено | Serial task key, admission/drain, timeout/retry без закрытия используемых ресурсов |
| AUD-05 | Выполнено | Отдельный final AuthorizedDataAccess; runtime cast не раскрывает host; private repository fields и запрет прямой записи |
| AUD-06 | Выполнено | queued только после durable proposal ID; null/failure/empty sink не подтверждают очередь; restart integration |
| AUD-07 | Выполнено | Revoked actor/profile mismatch → manualRecovery до I/O; следующие jobs не голодают; fencing failure останавливает worker |
| AUD-08 | Выполнено | Отдельные libraries commands/jobs/reporting/deployment; SQL adapters внутри data; targeted SQLite/PG suites |
| AUD-09 | Выполнено; Flutter validation pending | Resolved export namespace, show/hide/reexport/inferred/generic/inherited fixtures; публичные JSON maps — Object? |
| AUD-10 | Выполнено | Finance в SQLite и PG lanes; отрицательная проверка пропуска finance; реальная sqlite-tag canary падает ожидаемо |
| AUD-11 | Выполнено | Reverse runtime/dev dependency closure, examples; shared/unknown/empty diff → full workspace |
| AUD-12 | Gate реализован; полная приёмка pending | H10 job для 21 пакета, импорт неиспользуемых libraries, per-package thresholds, source digest, artifacts при FAIL |
| AUD-13 | Выполнено | FinanceContext требует отдельный correlationId; SQLite/PG audit сохраняет request root, не object ID |
| AUD-14 | Выполнено | 21 source API baseline, классификация module/host/internal, CI delta; semantic module ABI gate сохранён |
| AUD-15 | Выполнено | README/pins/канон/ADR/bootstrap, удалены устаревшие scaffold/custom_lint инструкции; read-only preflight |
| AUD-16 | Выполнено | Strict parity между CLI и IDE dependency matrix; negative edge fixture; 15 tooling tests |
| AUD-17 | Выполнено в измеренном scope | Scoped trust/history/package reads и freshness aggregate; immutable floors/time сохранены; 1k/10k/100k, оба движка, EXPLAIN |

## Завершение команд и безопасность повторов

Основные файлы: [CommandSpec](../../packages/axioma_core/lib/src/commands/command_registry.dart),
[IdempotencyMiddleware](../../packages/axioma_core/lib/src/commands/middleware/idempotency_middleware.dart),
[CommandStore](../../packages/axioma_data/lib/src/commands/command_store.dart),
[CommandSchemaModule](../../packages/axioma_data/lib/src/schema/modules/command_schema.dart).
Решение и migration contract — [ADR-109](../../docs/adr/ADR-109.md).

| Сценарий | Гарантия |
|:--|:--|
| Atomic draft mutation | Handler, audit и receipt используют одну транзакцию того же database; Err/throw/commit failure откатывают всё |
| Успешный commit, потерянный ответ | Повтор с тем же fingerprint возвращает сохранённый результат; handler не вызывается |
| Ledger со своей транзакцией | Pending receipt создаётся до handler; durable business idempotency Ledger выдерживает повтор после потери ответа |
| External fiscal/device intent | Pending повтор вызывает только read-only reconciliation; без recovery возвращается явный recovery_required |
| Другой payload/principal/version | Conflict до повторного эффекта |
| Изменившиеся права | Новая PDP-проверка выполняется до replay |
| Неверный AuditSink | Отсутствующий связанный audit откатывает atomic completion |

`CommandResultCodec` декодирует результат ещё до commit. Typed domain values
и специализированные generic collections требуют явного кодека; переносимые
JSON values используют `Map<String,Object?>`/`List<Object?>`. Receipt version
меняется вместе с семантикой payload или форматом результата.

Новый `cmd_receipt` — opt-in host schema module с FK/RLS и unique org/command/key.
Скрытого создания таблиц при обычном открытии нет. Для существующей установки
host задаёт forward schemaVersion. `created_at` receipt и command audit — UTC
epoch microseconds, согласованные с финансовыми записями `sys_audit_record`.

27 command/data tests включают реальные SQLite и PostgreSQL: handler throw,
typed Err, audit SQL trigger, receipt SQL trigger, deferred commit FK failure,
restart, independent PG connections, codec/version, tenant и fresh PDP denial.
Ledger own-transaction recovery проверен отдельно на обоих движках.

## Lifecycle, restricted access и пользовательские статусы

[ADR-108](../../docs/adr/ADR-108.md) фиксирует новые обязательства host.
Bootstrap сохраняет исходную ошибку и отдельные cleanup diagnostics. Завершённые
стадии освобождаются в обратном порядке. Частично приобретённый ресурс до
успешного `start()` по-прежнему должен откатить владелец этой стадии.

Shutdown закрывает admission, ждёт scheduler и команды, затем закрывает ресурсы.
Timeout оставляет ресурсы открытыми для повторного drain; он не выдаётся за
отмену внешнего эффекта. Scheduler не запускает второй execution одного task key,
пока первый активен, и сообщает ошибки observer/Zone.

AuthorizedDataAccess больше не является OrgDataAccess во время исполнения.
Restricted graph не содержит database/authority/finance/tax/job capability;
repositories проверяют существующий PDP и durable read audit. Прямая mutation
через restricted facade запрещена. Native plugin в одном процессе остаётся
доверенным кодом в смысле process isolation: Dart API не объявляется sandbox.

Assistant `queueOffline` возвращает `Future<String>`; queued содержит proposalId.
Очередь проверена через реальный `AssistantPendingActions` и повторное открытие
БД. Print job с отозванным правом или несовместимым profile получает terminal
manualRecovery reason до устройства; неизвестный результат печати не resend-ится.

## Внутренние границы data

[ADR-110](../../docs/adr/ADR-110.md) описывает четыре внутренних protocol/storage
границы. Они не создают новых SDK packages и не раскрывают SQL потребителям.

```mermaid
flowchart LR
  H[Trusted host] --> F[AxiomaDatabase facade]
  F --> C[Command completion]
  F --> J[Durable jobs and authority]
  F --> R[Reporting and rollups]
  F --> D[Deployment and ETL]
  C --> CP[CommandPersistence]
  J --> WP[WorkPersistence]
  R --> RP[ReportingPersistence]
  D --> DP[DeploymentPersistence]
  CP --> S[Private data SQL adapters]
  WP --> S
  RP --> S
  DP --> S
  S --> DB[(SQLite / PostgreSQL)]
```

Общая storage library: **7 522 → 5 074 строки** (−32,5%), 28 файлов в обоих
снимках: вместо domain protocol parts остаются SQL adapter parts. Измеряется
область общей приватности, а не количество файлов ради количества файлов.
[Метрики](https://github.com/axiomasoft/erp-sdk/blob/c739fba5278cf709e0fa90efafd5becd76ffdb87/audits/2026-10-08/implementation-evidence/data-library-size.json).
Reporting/job protocols больше не имеют общего private namespace с Drift.
Deployment сохраняет существующий host callback rebuild API; это не обещание
полного отсутствия Dart import cycles во внутренних библиотеках.

WorkPersistence сохраняет deployed `sync:<org>` lock namespace. Migration fences,
FK deferral, RLS, temporal guards и schema/wire formats при переносах сохранены.
Убраны ненужные public backlinks `PluginMigrator.database`/`ModeMigration.database`.
Targeted suites: work+commands 29, reporting+ext 39, deployment 25 успешных тестов.

## CI, lint, публичный API и onboarding

- [CI selection](../../tools/dep_graph_check/lib/ci_selection.dart) читает настоящий
  workspace, включая prefix glob `packages/axioma_*`, runtime/dev edges и examples.
  Изменения общих inputs запускают полный workspace.
- [CI contracts](../../tools/dep_graph_check/lib/ci_contracts.dart) проверяют parity
  матриц и принадлежность текущих tagged suites lanes. Удаление finance из
  SQLite scopes ломает regression check. Отдельная canary подтверждает, что
  `-t sqlite` действительно исполняет намеренно падающий FX fixture.
  Метаданные читаются через AST, включая multiline/conditional tags; текстовые
  fixtures и комментарии не принимаются за декларацию suite.
- [Public dynamic lint](../../tools/axioma_lints/lib/src/no_dynamic_public.dart)
  обходит resolved export namespace. Fixtures проверяют direct/transitive/hidden,
  aliases, constructors, getters, inferred/raw generic и inherited signatures.
  Внутренние codec/FFI dynamic глобально не запрещаются.
- [Host API inventory](../../tools/host_api_baselines/README.md) содержит 21 пакет.
  Изменения требуют review baseline; CI сохраняет candidates и не принимает их
  автоматически. Source inventory дополняет semantic module ABI gate и не
  заменяет анализ imported inherited API либо third-party ABI.
- [Preflight](../../tool/preflight.py) сверяет системные SDK, CI pin и существование
  resolved package roots. Он ничего не устанавливает и не меняет pins.

Верхний README теперь ссылается на актуальные `plans/erp/`, `docs/adr/`,
workspace lockfile и version lanes. Устаревшие обещания «пуст до P2+» и будущего
подключения custom_lint удалены из активных manifests/barrels/README. Исторические
планы и архивные receipts не переписывались.

## Покрытие H10

[Инструмент и воспроизведение](../../tools/coverage/README.md),
[workflow](../../.github/workflows/ci.yaml). Gate исполняет все уровни, включая
unit/property/golden/SQLite/PG/Flutter. Пороги остаются 80% для каждого пакета,
90% для data/authz/tax/finance/fiscal/receipt. Export-only dev_sdk имеет N/A;
отсутствие покрытия исполняемого пакета — ошибка.

Loader импортирует каждую библиотеку `lib/`; real-VM regression проверяет,
что не вызванная функция даёт нулевые hits и остаётся в знаменателе. Parts идут
через owning library. Каждый пакет пишет в собственный каталог, результаты
объединяются по source/line. Исключаются только generated `*.g.dart`.
Дополнительно проверяется SHA-256 исходников, тестов и lockfile до/после запуска.

Первый эксперимент выявил коллизии одинаковых test paths между packages;
коллекторы разделены, потерянные hits не используются как доказательство приёмки.
Промежуточный прогон также обнаружил изменение исходников во время работы:
guard правильно запрещает принять такой snapshot. Итоговое evidence —
[`h10-current-source`](https://github.com/axiomasoft/erp-sdk/blob/c739fba5278cf709e0fa90efafd5becd76ffdb87/audits/2026-10-08/implementation-evidence/h10-current-source.json),
выполненный после остановки правок SDK-кода. В
[`summary.json`](https://github.com/axiomasoft/erp-sdk/blob/c739fba5278cf709e0fa90efafd5becd76ffdb87/audits/2026-10-08/implementation-evidence/h10-current/summary.json)
`unchanged_sources=true`; сохранены logs и перечень непокрытых строк.

| Критический пакет | Покрыто / строк | Процент | Порог |
|:--|--:|--:|--:|
| axioma_data | 4 988 / 5 322 | 93,72% | 90% |
| axioma_authz | 1 248 / 1 367 | 91,29% | 90% |
| axioma_tax | 1 811 / 1 892 | 95,72% | 90% |
| axioma_finance | 908 / 977 | 92,94% | 90% |
| axioma_fiscal | 1 142 / 1 254 | 91,07% | 90% |
| axioma_receipt | 160 / 171 | 93,57% | 90% |

Остальные исполняемые native-пакеты также выше 80%; минимальное измерение —
MCP 83,75%. CLI 85,39% измерено, но его suite имеет один FAIL и не принимается
по одному проценту. `axioma_dev_sdk` состоит из exports (N/A).

Полный H10 локально не принимается: Flutter packages не исполнены, CLI integration
с semantic extractor не проходит в этом окружении. `--native-only` всегда
возвращает NOT ACCEPTED, даже при достижении доступных числовых порогов.

## Regulatory content: измерения и пределы оптимизации

Data предоставляет `trustEvidence(jurisdiction,channel)`, `packageById`,
`appliedPackages` и `latestAppliedAt`. Floors и trusted time читаются вместе;
duplicate/package/supersession/freshness paths не выгружают целый каталог в Dart.
Все accepted records выбранной области остаются источником anti-rollback.
Проверка повторяется под writer lock; cache loss и clock rollback не ослабляют её.
Advisory freshness использует прежнюю immutable package metadata, включая legacy
receipts без заполненного accepted_metadata.

Harness: [bench_trust.dart](../../packages/axioma_regcontent/tool/bench_trust.dart).
Workload — один RU/stable accepted package и 1k/10k/100k accepted logs KZ/stable;
3 warmup, 10 измерений, median. Считается writer lock + storage reads; подписи,
ZIP, golden и полный apply latency в эксперимент не входят.

| Движок | Чужих записей | Прежние чтения, мс | Scoped чтения, мс |
|:--|--:|--:|--:|
| SQLite | 1 000 | 5,589 | 0,209 |
| PostgreSQL | 1 000 | 10,986 | 1,875 |
| SQLite | 10 000 | 95,303 | 0,830 |
| PostgreSQL | 10 000 | 104,884 | 8,635 |
| SQLite | 100 000 | 781,621 | 8,366 |
| PostgreSQL | 100 000 | 953,645 | 35,759 |

[Сводка измерений](https://github.com/axiomasoft/erp-sdk/blob/c739fba5278cf709e0fa90efafd5becd76ffdb87/audits/2026-10-08/implementation-evidence/regcontent-writer-summary.json) и
`regcontent-writer-*.log`. Linux x86_64, Dart 3.13.5, PG 17.10, локальный test
container. На хосте параллельно выполнялись validation workloads; CPU/governor
и disk cache не изолировались. Это диагностическое evidence снижения пересылки
и материализации, не SLO и не production benchmark по методике SP-17.

EXPLAIN сохраняет scan/parallel scan: новый индекс/миграция схемы здесь не
притворяются выполненными. Стоимость DB scan и история **того же** канала всё ещё
растут с объёмом; введение индекса/материализованного trust summary требует
отдельного apply budget и forward migration. Audit evidence не удаляется.

## Итоговые проверки

| Проверка | Итог | Evidence |
|:--|:--|:--|
| 19 native SDK suites, все tags, оба DB | 809 PASS, 19 loader PASS, 1 environment FAIL, 3 skip | [counts](https://github.com/axiomasoft/erp-sdk/blob/c739fba5278cf709e0fa90efafd5becd76ffdb87/audits/2026-10-08/implementation-evidence/h10-current/test-counts.json), [logs](https://github.com/axiomasoft/erp-sdk/tree/c739fba5278cf709e0fa90efafd5becd76ffdb87/audits/2026-10-08/implementation-evidence/h10-current) |
| Native analyze, fatal infos | PASS | [log](https://github.com/axiomasoft/erp-sdk/blob/c739fba5278cf709e0fa90efafd5becd76ffdb87/audits/2026-10-08/implementation-evidence/analyze-native-final.log) |
| AXF compiler/blocks analyze | PASS; полная Flutter UI не проверена | [log](https://github.com/axiomasoft/erp-sdk/blob/c739fba5278cf709e0fa90efafd5becd76ffdb87/audits/2026-10-08/implementation-evidence/ui-compiler-analysis.log) |
| Native lint/API inventory fixtures | 7 PASS, tool analyze PASS | [tests](https://github.com/axiomasoft/erp-sdk/blob/c739fba5278cf709e0fa90efafd5becd76ffdb87/audits/2026-10-08/implementation-evidence/lint-final.log), [analyze](https://github.com/axiomasoft/erp-sdk/blob/c739fba5278cf709e0fa90efafd5becd76ffdb87/audits/2026-10-08/implementation-evidence/analyze-tools-final.log) |
| Selection/matrix/tag contracts | 15 PASS | [log](https://github.com/axiomasoft/erp-sdk/blob/c739fba5278cf709e0fa90efafd5becd76ffdb87/audits/2026-10-08/implementation-evidence/ci-selection-final.log) |
| H10 policy + реальный VM denominator | 4 PASS | [log](https://github.com/axiomasoft/erp-sdk/blob/c739fba5278cf709e0fa90efafd5becd76ffdb87/audits/2026-10-08/implementation-evidence/coverage-policy.log) |
| Dependency matrix/package count gate | PASS, 16+5 | [log](https://github.com/axiomasoft/erp-sdk/blob/c739fba5278cf709e0fa90efafd5becd76ffdb87/audits/2026-10-08/implementation-evidence/dependency-gate-final.log) |
| Host API inventory check | PASS, 21 baseline | [log](https://github.com/axiomasoft/erp-sdk/blob/c739fba5278cf709e0fa90efafd5becd76ffdb87/audits/2026-10-08/implementation-evidence/host-api-final.log) |
| Example plugin lifecycle/contract | 3 PASS | [log](https://github.com/axiomasoft/erp-sdk/blob/c739fba5278cf709e0fa90efafd5becd76ffdb87/audits/2026-10-08/implementation-evidence/example-plugin.log) |
| FX sqlite canary | Ожидаемый тестовый FAIL обнаружен; проверка PASS | [log](https://github.com/axiomasoft/erp-sdk/blob/c739fba5278cf709e0fa90efafd5becd76ffdb87/audits/2026-10-08/implementation-evidence/fx-tag-canary.log) |
| Formatting изменённых Dart files | 87 файлов, 0 изменений | `dart format --output=none --set-exit-if-changed` |
| Workflow YAML, local Markdown links, diff whitespace | PASS | Локальная parse/link проверка, `git diff --check` |
| Pinned toolchain preflight | FAIL: отсутствующие Flutter roots/неверный системный Flutter | [log](https://github.com/axiomasoft/erp-sdk/blob/c739fba5278cf709e0fa90efafd5becd76ffdb87/audits/2026-10-08/implementation-evidence/preflight.log) |

Повторные targeted suites перечислены в соответствующих разделах и не
прибавляются повторно к итоговому счётчику native SDK. Skip принадлежат data (1)
и fiscal (2), сохранены как явные ограничения существующих тестов. Логи Drift
предупреждают о нескольких facade instances в intentional multi-connection
fixtures; независимые executors и PostgreSQL coordination проверяются тестами.

## Обязательные действия host при интеграции

1. Включить CommandSchemaModule в свою schema lane, связать один CommandStore
   с IdempotencyStore и AuditSink; выбрать completion mode для каждого handler.
2. Передать полный payload fingerprint encoding и durable result codec там,
   где используются domain types; сохранить business idempotency key в Ledger
   и external intent. Не помещать device/network I/O в atomic DB handler.
3. Передавать `FinanceContext.correlationId` из trusted command/system entry.
4. Адаптировать `queueOffline` к возврату сохранённого proposal ID.
5. Использовать restricted read capability без host cast; при cleanup timeout
   дождаться/reconcile активную работу и повторить cleanup/shutdown.

Эти изменения private host API описаны в ADR-108/109/110. Версии пакетов не
повышались: публикация SDK и подтверждение product compatibility не запрашивались.

## Сохранность и внешние ограничения

Изначальные `.gitignore`, `CLAUDE.md`, `.grok/` сохранены. `plans/ACTIVE.md` и
завершённый ERP-IMPL не менялись. SQL остаётся в data, monetary minor/nano int,
tenant predicates/RLS и temporal supersede сохранены.

Системный Flutter 3.35.7 не соответствует pin 3.47.3 / Dart ^3.13.0; четыре
Flutter package roots из resolved config отсутствуют. Preflight фиксирует FAIL,
а не подменяет SDK другой версией. AXF compiler/blocks анализируются отдельно,
полная UI/router/playground проверка и semantic API extraction требуют pinned
окружения. CI workflows написаны и проверены локальными инструментами, но запуск
GitHub Actions не выполнялся.

Production HIL, release/export/compat receipts, real restore и длительный soak
остаются внешними обязательствами из исходного аудита. Ни synthetic device tests,
ни эти локальные замеры не объявляются их приёмкой.

Временный PostgreSQL `erp-sdk-audit-20261008` после проверок остановлен.
Контейнер/volume, оставшиеся после исходного аудита, не удалялись.
