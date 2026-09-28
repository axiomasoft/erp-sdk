"""Render the review findings and all 64 coverage rows; no lifecycle writes."""
from pathlib import Path
import json
root=Path(__file__).resolve().parents[4];out=Path(__file__).resolve().parent
entries=json.loads((out/'coverage.json').read_text())['entries']
body='''# P9.1 — независимый Sol-аудит текущего SDK P1–P8

Дата: 2026-09-28. Root: provider-attested `gpt-6-sol/high`, thread
`01a0e8dc-867c-7911-a9a6-f62b21374582`, durable run
`bbe8c1e85f09c8404b2b78e6104e0fa8911e482495d604d0b3d20c1f6600c3e5`, attempt 1.
Task source 0.25.2; старт до продуктовых правок. Sources: artifacts/P9.1/{route,start-event,environment,baseline}.json.
Это первый полный аудит текущей реализации; P9.2 и P9.3 этим отчётом не закрываются.

Проверены принятые claims всех **64 P1–P8 IDs**, первичные implementation/test seams
и обязательные runtime lanes. Historical Done не использован как доказательство
корректности или первичной команды владельца. В coverage.json сохранены spec SHA,
пути и SHA первичных источников, claim, checks, confidence и ограничения каждого ID.
История не переисполнена. Внешние D64/D67/D68/D70/D71 gates и OQ-3 сохраняются pending.

## Findings и исправления

| ID / severity | Воспроизведение, нарушенный claim | Исправление и recheck |
|:--|:--|:--|
| F001 Major | D76/D39: Freezed 4 не разрешается в настоящем Flutter workspace; старый graph выбирал prerelease Freezed/analyzer 12.1. `aligned-resolve` exit 1. Генераторов/outputs нет. | Прямое делегирование владельца записано в brief и accepted D78. Flutter **3.47.3 / Dart 3.13.3**, CLI analyzer **13.3.0**, melos **8.9.0**; unused freezed_annotation/freezed/build_runner удалены. Native lint остаётся автономным с analyzer **14.4.0**. Никаких overrides, нового package или vendor patches. `workspace-green`, `lint-tests`, API extraction PASS. |
| F002 Major | P1/P7 acceptance: `test:unit` запускает Flutter код через Dart (`dart:ui` missing); sqlite/pg выбирают untagged suites и Flutter (`exit 79`, load errors), а CI использует несогласованные PG credentials. | Dart и Flutter runners разделены; sqlite/pg/property selectors выбирают реальные tagged пакеты; CI и локальный PG fixture согласованы. Все девять melos lanes + locked resolve PASS. `actionlint` PASS. Ноль генерационных пакетов честно относится к D78, а не к test coverage. |
| F003 Major | P4.3 / retry-safe write: одновременные повторы одного ключа на двух bus с общим store исполняют handler/audit дважды. `idempotency-red-clean` exit 1: expected 1, actual 2. | Синхронное резервирование очереди по (store identity, org, command, key), освобождение в finally. Regression: concurrent retry, failed business result, thrown Error, независимый другой tenant, обычный retry и null-key пути. `core-boundaries-final` PASS, 27 tests; middleware/PEP/audit порядок сохранён. Межпроцессная транзакция остаётся host boundary, не обещание этого in-process lock. |
| F004 Major | P7.5/P7.8/tests: publisher suite меняет process-global cwd/exitCode; CLI и PDP vectors зависят от cwd. Это ломает полный unit/coverage runner (`unit-stable`, `coverage-events-fixed`). | Package URI → абсолютные пути; CLI verifier выполняется в отдельном subprocess с собственным cwd и проверенным exit code; глобальное состояние тестов не мутируется. `workspace-green`, `coverage-final`, `core-coverage-final` PASS. |
| F005 Major | P7.8 / честный API gate: после legitimate dependency reconciliation CLI API-check отвергает stale metadata, а workflow api_diff остаётся no-op. `cli-red-clean` exit 1. | Извлечены и сопоставлены все пять моделей. Public signatures/exports/declarations идентичны; меняются только dependencies у contracts и cli. D78 принимает эти две metadata-модели и SHA index. `tool/api_diff.dart` и CI запускают реальный существующий SDK checker/example consumer. `api-final`, API extraction и CLI integration PASS; gate не ослаблен. |
| F006 Major | P4.3 / рабочая DI assembly: первый dispatch собранного axiomaContext падает с `CircularDependencyError` (context→commandBus→context), хотя isolated bus tests зелёные. `core-composition-final` exit 1. | Оба взаимосвязанных объекта собираются одной private provider composition; public providers проектируют bus/context без обратного dependency edge. Public API не расширен. Regression через настоящий ProviderContainer: mandatory ports fail closed, readiness, command/audit retry и fresh denial. `core-composition-green`, `core-boundaries-final` PASS. |
| F007 Major | H10: прежний coverage script не включает существующих потребителей расширенного contracts (329/529 = 62.19%); core DI почти не проверен (3/84 provider lines). | Coverage включает реальные существующие consumer suites; новые meaningful DI/permission/error-boundary tests проверяют продуктовые исходы. Пороги не снижены, файлы не исключены из denominator. Events 100%, utils 92.97%, contracts 82.99%, core ≥90%. `core-coverage-final` PASS; critical-package измерения записаны отдельно. |
| F008 Major | P9 preservation / P5.6 reproducibility: performance runner hardcodes `artifacts/P5.6/perf` и при текущем recheck переписывает исторические runs. Обнаружено статически до запуска этого write. | Default output `build/semantic_reporting_perf`, явный `--out=DIR`. Пять настоящих 100k-row/1000-sample runs пишут в P9.1, P95 median **16.621 мс** < **200 мс**. `reporting-perf-fixed` PASS; baseline подтверждает неизменность P5.6 artifacts. |
| F009 Minor, fixed | P1.2: placeholder `compat` ссылается на отсутствующий tool/compat_check.dart. | Согласован с честным pending workflow D30: явное сообщение о требуемых product SDK releases; не выдаётся за compatibility acceptance. Product compatibility вне SDK scope; настоящий локальный API gate проверен отдельно. |

| F010 Major | H10: исходное полное измерение critical suites дало data 86.31%, authz 77.64%, finance 83.30%, fiscal 76.63%; meaningful consumer merge довёл data до 90%, но остальные три оставались ниже 90%. | Добавлены настоящие SQLite/PG delegation/revoke/resource/SoD и built-in-role checks, exact-date FX/exponent/refusal checks, compiled synthetic ATOL ABI для Unicode/resize/errors/deadline/queue плюс device status/shift/report lifecycle. Только прошедшие test runs участвуют в итоговом merge; denominator и пороги сохранены. Все шесть critical packages ≥90%; `critical-coverage-passing`, `late-tests-final`, `late-analysis-final` PASS. Это не приёмка vendor SDK/кассы. |

Все доказанные SDK Major исправлены и перепроверены. Fix manifest `artifacts/P9.1/fixes.json`
связывает каждый собственный изменённый файл с finding, hashes и checks. Не добавлена
новая публичная функциональность, не изменены wire/storage контракты, authored specs,
canon, старые receipts или historical terminal outcomes.

## Метод и межпакетные стыки

Money/Decimal: checked int64 guards, explicit six-mode signed division, exact nano-rate,
largest-remainder tie order, UTF-8 canonical JSON и surrogate/float reject; fresh native/Wasm
1000-case byte parity, dart2js rejection. Изменённые idempotency outcomes проверены
по явному перечню success/hit/error/throw/tenant boundary; процент строк их не заменяет.

Data/temporal: SQL находится в data; tenant repositories, WAL/instance-lock/network-FS
и PG adapters; lock до reread, atomic supersede, microsecond monotonic knowledge,
half-open validity и partial non-unique current index/EXCLUDE. Fresh SQLite и PG
500 seeded stateful trajectories; отрицательные overlap/foreign-org/rollback paths.

PDP/RLS: snapshot versions и адресная invalidation, direct delegation/revoke/clock anchor,
fail-closed attributes/obligations, exact query permits до и после async I/O. Real-PG corpus
120000 comparisons и compiler/force/tenant/check/GUC mutation gates. По D51 SQL может
консервативно расширять subset; окончательный residual PDP обязателен. AOT benchmark
использует текущий SDK Pdp, не код PoC: 50 roles, 500 policies, 100 subjects, 10000 balanced
allow/deny samples, 200-pair batches; p99 **11 мкс**, batch p99 **869 мкс**. Незатронутые
субъекты не перекомпилируются при role mutation.

Tax/finance/reporting: validated immutable ruleset, incremental F(y+a)−F(y), exact raw-ytd,
explicit rounding and deterministic closed facts/trace; replay/rebuild и reversal neutrality.
Все 17 canon properties и deliberate value/command shrinking исполнены; corrupted amount/trace
goldens отклоняются на обоих диалектах; canonical amounts/trace hashes SQLite/PG побайтно равны.
Ledger PT14/PT15 используют настоящий финансовый движок. Human/MCP используют один
SemanticQuery с governed authorization/masks/obligations; синтетический reporting benchmark
и warm 5000-rule resolver (p99 1.502–2.256 мс <10 мс) не являются production SLO.

Consumers: owned plugin contribution cleanup и compiled registry/activation; AXF shared
whitelisted evaluator, deterministic typed slots/persona budgets и fresh session command routing;
MCP closed schemas/tenant/tier/opaque confirmation/recheck; grounded explanation, bounded agent
loop/consent/transport limits; durable sync inbox/outbox/CAS/fencing/park/replay и print/fiscal
uncertain-result isolation. IT8 использует два эмулированных station host на SQLite/PG.
TUF verifies подписанные synthetic fixtures, durable rollback floors/atomic golden apply;
ETL snapshot/FK/hash/rebuild/atomic cutover сохраняет history и не повторяет Ledger.post.
Support bundle consent/redaction выполняются при записи и экспорте; quotas/recovery/fault paths
проверены локально. CLI создаёт, validates/builds/tests временный module, отвергает испорченный
manifest/API и выдаёт reproducible archive; network submit не выполнялся.

## Проверки и environment

Полная actual argv/UTC/exit/stdout/stderr/source hashes — `artifacts/P9.1/*.json` и hashed logs.
`workspace-green`: locked resolve + generate/format/analyze/deps/unit/sqlite/pg/property/golden,
exit **0**. Native analyze — 24 пакета, Dart unit — 21 пакет, Flutter unit — 3 пакета;
SQLite/PG — по 5 реальных tagged пакетов, property — 4, golden — tax на обоих диалектах.
Два поздних Error/tenant regression tests добавлены после старта общей команды и отдельно
перепроверены в `core-boundaries-final`/`core-coverage-final`; это явный affected rerun.
Поздние critical regression suites отдельно проверены: authz 21 tests на SQLite/PG,
fiscal 57 tests + 2 сохранённых official-SDK skips, FX 1 scenario с positive/negative исходами.
`late-analysis-final` проверяет все три затронутых пакета с `--fatal-infos` без diagnostics.
`late-tests-final` повторно проверяет минимальные format/import-only изменения.
H10 critical line coverage на неизменных lib denominators: data **4539/5027 =90.29%**,
authz **1248/1346 =92.72%**, tax **1808/1892 =95.56%**, finance **906/976 =92.83%**,
fiscal **1142/1254 =91.07%**, receipt **153/165 =92.73%**. LCOV и hashes raw passing profiles
сохранены; synthetic ABI не заменяет два отдельных пропущенных vendor smoke tests.
Selector zero/test exit79 не принят как coverage. Generate имеет 0 выбранных пакетов только
потому, что unused builders удалены по accepted D78; исходный build создал 0 outputs.
`lint-tests` даёт реальные native diagnostics; unchanged canary guard краснеет при отключении
plugin в изолированной копии (`canary-negative-final`, expected test exit 1).
`actionlint` **1.7.12**, workflow syntax PASS; shellcheck не установлен и отключён в actionlint,
это не claim shellcheck validation. Remote GitHub execution не выполнялось.

Четыре реальных offline verifier возвращают **exit 1**, как и должны для pending внешних
receipts. Внешняя приёмка не состоялась. Глобальный API extractor закреплён **dart_apitool 0.23.2**;
autonomous lint resolve и perf resolve выполнены по собственным lockfiles. SDK vendor не патчен.
Дефолтный старый PATH не использован как финальная acceptance среда.

## Сохранение и ограничения

Baseline фиксирует HEAD `313e2a728dcf754512c410e9ea6f6b1c8bb58492`, пустой index,
весь staged/unstaged/untracked inventory и **3205** file hashes до product edits.
Чужие authored изменения, plan/canon migration, package agentools_bridge, исторические
artifacts и journal prefix защищены и проверены. Собственный commit выделяется по manifest;
owner delta корневой dev dependency axioma_utils сохраняется отдельно в рабочем дереве. Generated Task
views обновляются только их native владельцами. Автоматически дописываемый provider-owned
`.codex/state/<current-thread>.tools.jsonl` — runtime log, не product edit.

Сохранены конкретные ограничения: оригинальная owner команда P8.2–P8.6 unverified;
исторические SP14 ~55.96fps и прочие device/PoC измерения не стали новой приёмкой;
remote LLM/network/hardware/product/publisher/production outcomes не подтверждены;
OQ-3, реальные keys/eligibility, production 16h soak/restore/calibration требуют своих owners.
Повторный текущий SDK аудит не является доказательством provenance старых поисковых/PoC сессий.

Native analyzer дважды давал SIGBUS при первых старых/cold cache запусках. Сохранены actual
exit logs, strace и primary Dart SDK plugin-manager source. Shared-cache compilation race
рассматривалась как гипотеза; доказанного causal SDK defect нет. Полные final 24-package
runs и controlled warm/cold four-package reproductions прошли с прежним parallelism 4,
без отключения plugin, анализа, pins или vendor patches. Это явно описанный environment
incident, не выдуманный permanent upstream fix.

Task native validation: current design GREEN fingerprint не изменён, runbook digest неизменён;
plan-lint сохраняет ровно пять D72 historical exceptions и прежнее P9.3 prose-path warning,
новых ошибок нет. Штатные pre_mutation/pre_final receipts, terminal/finalize, свежие views,
ready P9.2 dry bundle и post-close checkpoint находятся в validation.json/post-close.json.
P9.2 требует отдельной новой owner session по D77; Grok ещё не вызывался.

## Coverage всех 64 IDs

Ниже — принятый текущий surface и independently checked consumer. Полные primary paths,
SHA, confidence/limitations и отдельные historical boundaries находятся в coverage.json.
Документальные items означают review/reconcile; PoC rows означают перенос принятых вердиктов
в текущий SDK, без повторного исполнения старых spikes или исторической внешней приёмки.

| ID | Проверенный claim | Current evidence |
|:--|:--|:--|
'''
for e in entries:body+=f"| {e['item_id']} | {e['accepted_claim_reviewed']} | {', '.join(e['current_checks'])} |\n"
(root/'plans/ERP-IMPL/findings/P9.1-sol-audit.md').write_text(body)
print('Rendered 64-item report; terminal claims must be bound by validation before closure')
