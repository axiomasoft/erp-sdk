---

## Итог SDK 2026-09-28 — P9

[P9-final-sdk-acceptance.md](P9-final-sdk-acceptance.md): два независимых
аудита, все 64 IDs, final fix/coverage/hash reconciliation и ограничения.
SDK scope GREEN; product/publisher/hardware/production/platform gates pending.
Первичная owner команда исторических P8.2–P8.6 unverified.

type: findings-index
plan: ERP-IMPL
updated: 2026-07-12
---

# INDEX — findings/blueprints кодовой волны Axioma ERP (2026-07-12)

Охват: `05-Projects/03-Packages/AxiomaErpSdk/plans/ERP-IMPL/findings/` — 22 файла (11 RAG-выжимок + 11 blueprints; раскладка нормализована в findings/ по plan-protocol §16, имена BP-*).
Фазы: P1 = IT-0 bootstrap, P2 = IT-1 спайки SP-1..27, P3 = design-контракты, P4–P7 = эпики.
Все верификации датированы 2026-07-12. «LIVE» = детерминированный первоисточник (pub.dev API / sqlite.org / postgresql.org / syncfusion.com), «PPLX» = perplexity-синтез, «adv» = пойманное и разрешённое противоречие источников.

## Текущая пересверка 2026-09-28 — P8.1 attempt 2

Актуальные версии/лицензия/SDK-статусы: [RAG-P8-stack-recheck-2026-09-28.md](RAG-P8-stack-recheck-2026-09-28.md).
Предыдущие даты и выводы ниже — история исходных findings. Повтор не заменяет
отчёт 2026-07-27. Все 30 опубликованных пинов проверены pub.dev API;
30 pinned versions существуют. Новые конфликты/ограничения — D76 proposed,
open-questions.md. SIG OTel Dart создан 2026-09-04; donation SDK ещё открыт.
Факты и первичные hashes: artifacts/P8.1-repeat-2026-09-28/validation.json.

## Таблица файлов

| Файл | Что внутри | Потребители | Верификация |
|:--|:--|:--|:--|
| `P1-stack-lockfile-rag.md` | Ранняя сверка Stack Lockfile 00 §6 с pub.dev; вердикт по mcp_dart здесь УСТАРЕЛ | P1.2 (история) | PPLX LIVE; mcp_dart-вердикт опровергнут — версии отсюда НЕ брать |
| `RAG-P1-stack-melos.md` | Канон пинов 22 пакетов, готовый root pubspec, melos-скрипты, selective CI --diff; OQ-1 разрешён | P1.1–P1.3, P1.5, OQ-1 | LIVE pub.dev + adv (PPLX-стейл mcp_dart дважды опровергнут); 7 [UNVERIFIED] |
| `RAG-P1-custom-lint.md` | Гейт P1.6: custom_lint 0.8.1 (analyzer ^8) vs drift_dev 2.34 (analyzer ^13) НЕ резолвятся; native-fallback + cookbook 5 линтов | P1.6, P2.9 | LIVE pub.dev; 1 [UNVERIFIED] |
| `BP-P1-repo-skeleton.md` | Полный скелет монорепо: дерево 25 workspace-членов, root pubspec, versions.yaml (8 lanes D34), deps-матрица §3.1, dep_graph_check-код, bootstrap-последовательность | P1.1, P1.2, P1.3 | Транскрипция канона 02; пины из RAG-P1-stack-melos; 0 [UNVERIFIED] |
| `BP-P1-ci-workflows.md` | 6 workflow-YAML (ci/golden_tax/compat/api_diff/export_contracts/release), branch protection, guard-тест, честные no-op стабы | P1.5 | Транскрипция 02 §6.1–6.2 + RAG-melos; 3 [UNVERIFIED] (postgres-мажор, dart_apitool) |
| `BP-P1-lints.md` | tools/axioma_lints: ГЕЙТ-0 резолв-проба, полный код 5 правил на analyzer-8, фикстуры expect_lint, dep_graph_check (21 пакет) | P1.6, P2.9 | Транскрипция 02 §3.1–3.2 + RAG-custom-lint; 2 [UNVERIFIED] (metadata-API @Temporal) |
| `RAG-P2-sp1-mcp.md` | OQ-1 снят детерминированно: mcp_dart 2.2.0 существует (latest 2.2.2); cookbook сервера + ToolRegistry + stdio-harness + 8 камней | P2.1 (SP-1), IT-6 | LIVE pub.dev API + adv; 3 [UNVERIFIED] (ревизия спеки, автовалидация args) — не блокируют |
| `RAG-P2-pg-parity.md` | Пины drift/drift_postgres/postgres, мульти-диалект build.yaml, 13 паритет-ловушек, GHA-job PG, harness «1 тест-набор × 2 диалекта» | P2.3, все PG-спайки | LIVE pub.dev + доки drift; 6 [UNVERIFIED], гл. SUM(bigint)→numeric |
| `RAG-P2-sp10-drift-temporal.md` | drift 2.34 = BEGIN IMMEDIATE нативно, sqlite3 3.4.0 фикс wedged connection; non-overlap 3 слоями; cookbook supersede/DDL/EXPLAIN | P2.10 (SP-10) | LIVE changelog; 2 [UNVERIFIED] (drift_postgres×2.34.x, '?'-плейсхолдеры) |
| `BP-P2-temporal.md` | TemporalRepository + SP-10 PoC: 8 развязок brief↔RAG, mixin TemporalColumns, supersede() 6 шагов оба диалекта, PG DDL EXCLUDE, тест-скелеты О-1/О-2/О-6/О-8 | P2.10, P5.2/D7 | Транскрипция канона 01 §3.2/§3.8 + RAG-sp10; 3 [UNVERIFIED] (kiri_check API, '?'→'$n') |
| `RAG-P2-sp12-rls.md` | Session-var канон set_config(is_local:true), простые предикаты политик, FORCE RLS + 2-ролевой harness, ABAC→POLICY компилятора в природе нет | P2.12, P2.13, P5.3 | LIVE postgresql.org + adv (PPLX инвертировал is_local — пойман); остатки [UNVERIFIED]: 6 позиций |
| `BP-P5-authz-pdp.md` | axioma_authz: 12 таблиц authz_*, can() шаги 0–7, снапшот-кэш p99<1мс, RLS-компилятор (GUC axioma.org_id), 4 PEP-моста, property PDP↔RLS | P2.12, P2.13, P5.3 | Транскрипция 06 + SP-12-13 brief; adv: 'app.org_id' из постановки → канон 'axioma.org_id'; 0 [UNVERIFIED] |
| `RAG-P2-sp14-15-ui-stack.md` | UV-1 зелёный: Syncfusion Community solo-dev проходит; SfDataGrid 100k строк при fixed rowHeight; fallback trina_grid/fl_chart; DTCG→свой codegen | P2.14, P2.15 (SP-14/15) | LIVE syncfusion.com + pub.dev; 4 [UNVERIFIED] (Linux-бенчей нет — свой в P2.14) |
| `RAG-P2-sp16-i18n.md` | JSON locale-map держит индексы; кириллический CI не решается движком SQLite → app-computed sort-key; *_i18n = TEXT оба диалекта; план Б side-table | P2.16 (SP-16) | LIVE sqlite.org/PG docs; 7 [UNVERIFIED] |
| `RAG-P2-sp17-sqlite-perf.md` | Aggregate-before-join + covering index, rollup watermark + ON CONFLICT, методика harness W10/M1000/R5/P95; WITHOUT ROWID-пример PPLX опровергнут докой | P2.17, P3.2, P5.2 | LIVE + WebFetch sqlite.org ×2 + adv; 3 [UNVERIFIED] (закрывает сам harness) |
| `BP-P2-perf-harness.md` | Perf-harness tools/perf/ (D7): схема журнала, datagen seed-детерминизм, Q1–Q5, 4 сценария, volume-model, процедура вердикта UV-10 | P2.17, P3.2/H10, P5.2, SP-14/18 | Транскрипция 08 §9.2 / 00 §12.2–12.3 + RAG-sp17; 14 [UNVERIFIED] (volume-строки = assumptions до SP-14/CD) |
| `RAG-P2-misc-packages.md` | PBT = kiri_check 1.3.1 (glados заморожен); sqlcipher_flutter_libs EOL → sqlite3 3.x + PRAGMA key; Ed25519 = cryptography_plus 3.0.0; OTel Dart SDK нет → UV-8 | P2.4, P2.5, P2.10, P4.3, P2.22 | LIVE pub.dev детерминированно + adv (PPLX↔pub — в пользу pub); 1 [UNVERIFIED] |
| `BP-P4-money-utils.md` | Money int minor + операторы, Decimal-мост divRounded (6 режимов), allocate largest-remainder на BigInt, Ulid/Clock/BusinessDate/DateRange, CanonicalJson + facts_hash | P1.3, P4.1 | Транскрипция 02 §2.2/§7.3/§7.5 + 01 I7 + D45/D29; 0 [UNVERIFIED] |
| `BP-P1-contracts-granes.md` | axioma_contracts целиком: Result/Failure (8 ветвей) + FailureCodes, 9 граней AxiomaContext, LocaleContext, SyncableEntity, правила extends-эволюции | P1.3, P4.3, все PEP-мосты | Транскрипция 02 §2.2/§3.3–3.4/§7.3/§8.4 + Δ02-2; 0 [UNVERIFIED] |
| `BP-P6-tax-domain.md` | axioma_tax: sealed RateSchedule + Bracket, TaxRule/Applicability/FormulaStep, calculate() чистая 0–5, Resolver 6 шагов + specificityScore, trace-hash, карта 15 свойств §9.2 | P6.1–P6.4, P2.11 | Транскрипция 01 §3.3–3.7/§9.2 + 02 §2.4.6; 0 [UNVERIFIED] |
| `BP-P4-events-core.md` | axioma_events + axioma_core: CorrelationId/EventEnvelope/EnvelopeFactory, EventBus с изоляцией подписчиков, middleware-цепочка PEP, KernelBootstrap FSM, DI Riverpod, DeployProfile D28 | P4.2, P4.3 | Транскрипция 02 §2.4.2–2.4.3/§7.3–7.4 + 12 §3 (D76/RV-9/INV-OBS-1); 0 [UNVERIFIED] |
| `BP-P2-axf-compiler.md` | AXF-компилятор SP-UI-1: JSON Schema 6 примитивов, YAML-канонизация 8 правил, пайплайн 5 стадий → reactive_forms, whitelist-evaluator на expressions, fallback-таблица | P2.21, P7.2 / эпик UI | Транскрипция 02 §9 ADR-028 + 03 §4.1–4.4; 0 [UNVERIFIED] (пин expressions — RAG-сверка при исполнении) |

## Несущие вердикты

1. **OQ-1 закрыт детерминированно**: `mcp_dart 2.2.0` — community-пакет (leehack.com), живая линия 2.x, latest 2.2.2; «0.6.1» = стейл Perplexity (дважды воспроизведён, дважды опровергнут pub.dev API); официальный `dart_mcp` 0.5.2 (labs.dart.dev) — отдельный experimental, НЕ пиннить.
2. **Гейт P1.6**: custom_lint 0.8.1 (analyzer ^8) и drift_dev 2.34 (analyzer ^13) НЕ резолвятся в одном workspace — при фейле ГЕЙТ-0 fallback на нативные analyzer plugins (analysis_server_plugin 0.3.19, Dart ≥3.10).
3. **P2.10 упрощён пинами**: drift ≥2.34.0 = нативный BEGIN IMMEDIATE, sqlite3 ≥3.4.0 (вышел 2026-07-12) фиксит wedged connection после BUSY_SNAPSHOT — ручной workaround из ТЗ вычеркнут.
4. **PG18 prod-ready с WITHOUT OVERLAPS**, но базовая страховка non-overlap — частичный EXCLUDE USING gist + btree_gist (покрывает PG16/17/18); WITHOUT OVERLAPS частичным не бывает; PG-миграции — внешним SQL (Migrator drift SQLite-only).
5. **UV-1 зелёный**: Syncfusion Community License (<$1M выручки, ≤5 dev, ≤10 сотрудников, ≤$3M капитала ever) — solo-dev проходит, дефолт в силе; fallback trina_grid 2.2.2 (MIT) + fl_chart 1.2.0.
6. **PBT-канон**: kiri_check 1.3.1 (shrinking + stateful для последовательностей supersede); glados 1.1.7 заморожен ~2 года = fallback; checks — не PBT.
7. **Крипто/шифрование**: sqlcipher_flutter_libs и sqlite3_flutter_libs официально EOL — SQLCipher через sqlite3 3.x build hooks (sqlite3mc) + PRAGMA key; Ed25519 offline-lease — cryptography_plus 3.0.0.
8. **Кириллический case-insensitive НЕ решается движком SQLite** (NOCASE ASCII-only, ICU нет) — обязательны app-computed sort-key колонки с бинарным порядком; *_i18n хранить TEXT на обоих диалектах (jsonb ломает байт-паритет).
9. **RLS-канон**: set_config(..., is_local: true) внутри явной транзакции; политики — простые предикаты (org_id = NULLIF(current_setting(...))); FORCE RLS + двух-ролевой harness обязательны; готового ABAC→CREATE POLICY компилятора в природе нет — свой (SP-12) обоснован.
10. **Инструментальная дисциплина**: melos пин ^7.8.2 как dev_dep, запуск только `dart run melos` (global activate ставит 8.x с breaking changes); даты на PG — int64 epoch UTC (dateTime()/currentDateAndTime ломаются); OTel Dart SDK официального нет → UV-8 подтверждён, ObservabilitySink — единственный контракт.

## Противоречия и открытое

**Разрешённые противоречия (все — в пользу детерминированного источника/канона):**
- `P1-stack-lockfile-rag.md` («mcp_dart latest = 0.6.1») опровергнут `RAG-P1-stack-melos.md` и `RAG-P2-sp1-mcp.md` — файл частично superseded, версии из него не брать.
- Perplexity-синтез пойман на 3 инверсиях: mcp_dart latest (стейл), полярность is_local у set_config (инвертирована), пример WITHOUT ROWID (для int PK выгоды нет). Правило волны: версии и полярности API — только детерминированно (pub.dev API / первоисточник-дока), PPLX — только как наводка.
- RAG-cookbook sp10 предлагал UNIQUE на sp_current — сломал бы модель нескольких активных версий канона 01 §3.2; blueprint-temporal разрешил: частичный UNIQUE WHERE superseded_by_id IS NULL. `currentSlice` в каноне §3.8 не существует (только supersede/asOf).
- Постановка SP-12 несла GUC `app.org_id` — канон 06 §6.4 требует `axioma.org_id`; BP-authz-pdp разрешил в пользу канона.
- Дрейфы канона 00 §6 vs pub.dev (не противоречия, а minor-обновления при пиннинге P1.2): riverpod 3.2.1→3.3.2, drift 2.34→2.34.1, drift_postgres →1.3.1, very_good_analysis 10.2→10.3.0, glados → точный пин 1.1.7.

**Главные [UNVERIFIED]-остатки (по убыванию риска):**
1. Совместимость drift_postgres 1.3.1 × drift 2.34.x + конверсия '?'-плейсхолдеров в customSelect на PG — закрывает спайк P2.10/P2.3 (sp10 + pg-parity).
2. SUM(bigint)→numeric на PG может ломать типовой паритет golden'ов — spike-инструкция в RAG-P2-pg-parity для P2.3.
3. Volume-model perf-harness — все строки assumptions до калибровки SP-14/CD; пороги T_warm=200ms/T_cold=500ms P95 — рабочие, не канон.
4. metadata-API для маркера @Temporal в линте no_temporal_update (BP-P1.6); точные имена API kiri_check (blueprint-temporal).
5. CI: мажор postgres-образа и версия dart_apitool (BP-P1.5); там же нерешённое владельцем плана — exit 0 на тег-триггерных release/export-стабах (зелёный стаб не публикует) и ловушка «required-check + paths-фильтр = вечный pending».
6. Точная ревизия MCP-спеки 2025-11-25 и автовалидация args в mcp_dart — не блокируют SP-1.
7. STAT4 в сборке SQLite, оверхед Drift, абсолютные P95 — закрывает сам harness P2.17.
8. Пин `expressions` для AXF-evaluator — RAG-сверка по дисциплине P1-stack-lockfile при исполнении P2.21.

## Порядок чтения для исполнителя

**P1.1–P1.3 (bootstrap монорепо + scaffold):**
1. `BP-P1-repo-skeleton.md` — главный, исполняется по нему.
2. `RAG-P1-stack-melos.md` — пины и melos-cookbook (все `any` закрывать через `dart pub info`).
3. Для P1.3 (contracts/values): `BP-P1-contracts-granes.md` + `BP-P4-money-utils.md` (код values готов, utils — пустой скелет до P4.1).
4. `P1-stack-lockfile-rag.md` — НЕ читать за версиями (superseded), только как история OQ-1.

**P1.5 (CI):** `BP-P1-ci-workflows.md` → `RAG-P1-stack-melos.md` (дисциплина melos/--diff/fetch-depth).

**P1.6 (линты):** `BP-P1-lints.md` (сначала ГЕЙТ-0!) → `RAG-P1-custom-lint.md` (native-fallback §2.6, analyzer-8 element-модель).

**P2 спайки (карта item → файлы):**
| Item | Читать |
|:--|:--|
| P2.1 (SP-1 MCP) | `RAG-P2-sp1-mcp.md` |
| P2.3 (pg-parity) | `RAG-P2-pg-parity.md` (spike SUM(bigint) обязателен) |
| P2.4/P2.5 (PBT) | `RAG-P2-misc-packages.md` |
| P2.9 (линты v2) | `BP-P1-lints.md` (секция достройки) |
| P2.10 (SP-10 temporal) | `BP-P2-temporal.md` → `RAG-P2-sp10-drift-temporal.md` → kiri_check из `RAG-P2-misc-packages.md` |
| P2.11 (tax-спайк) | `BP-P6-tax-domain.md` |
| P2.12/P2.13 (RLS/PDP) | `BP-P5-authz-pdp.md` → `RAG-P2-sp12-rls.md` |
| P2.14/P2.15 (UI) | `RAG-P2-sp14-15-ui-stack.md` |
| P2.16 (i18n) | `RAG-P2-sp16-i18n.md` |
| P2.17 (perf/UV-10) | `BP-P2-perf-harness.md` → `RAG-P2-sp17-sqlite-perf.md` |
| P2.21 (AXF) | `BP-P2-axf-compiler.md` |
| P2.22 (obs) | `RAG-P2-misc-packages.md` (вердикт OTel/UV-8) |

**P4–P7 (эпики):** P4.1 → `BP-P4-money-utils.md`; P4.2/P4.3 → `BP-P4-events-core.md` + `BP-P1-contracts-granes.md`; P4.3 (Ed25519) → `RAG-P2-misc-packages.md`; P5.2 → `BP-P2-temporal.md` + `BP-P2-perf-harness.md`; P5.3 → `BP-P5-authz-pdp.md`; P6.1–P6.4 → `BP-P6-tax-domain.md`; P7.2 → `BP-P2-axf-compiler.md`.
