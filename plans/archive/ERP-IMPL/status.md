<!-- plan-projection
projection: status-view
projection_version: v1
source_scope: plan core + phases + journal
through: 2026-09-28
inputs_sha256: c4c670856bc8593dff8537bd987ec61ee5ab873273a610b0aa5ae19db18af776
generated_by: task plan-views status
-->

# Статус плана

> Не править руками: это генерируемый вид.

## 0. Meta

| Поле | Значение |
|:--|:--|
| Version | 0.4.1 |
| Status | 🟠 Done with deviations |
| Last Updated | 2026-09-28 |

## 4. Phase Index & Status Board

| Phase | Title | Items 🟢/всего | Status |
|:--|:--|:--|:--|
| P1 | IT-0: Bootstrap монорепо `axioma_erp_sdk` (Фаза 0) | 10/12 | 🟠 Done with deviations |
| P2 | IT-1: Спайки риска (SP-1..20 + SP-UI-1 + SP-27) | 22/22 | 🟢 Done |
| P3 | Ранние сквозные design-контракты (дыры 00 §12.2) | 3/3 | 🟢 Done |
| P4 | IT-2: Эпики U / EV / C (utils · events · core) | 3/3 | 🟢 Done |
| P5 | IT-3: Эпики PL / D / AZ (plugins · data+temporal+ext+reporting · authz) + settings-дельта | 6/6 | 🟢 Done |
| P6 | IT-4: Эпик T `axioma_tax` (T1..T8) | 4/4 | 🟢 Done |
| P7 | IT-5..IT-12: finance, SDK consumers и продуктовые гейты | 7/8 | 🟠 Done with deviations |
| P8 | Дизайн-доводка несущего (frontier) + RAG-пересверка стека | 6/6 | 🟢 Done |
| P9 | Итоговые аудиты реализации и целостность SDK | 3/3 | 🟢 Done |

## Phase P1

| ID | Title | Status | Updated |
|:--|:--|:--|:--|
| P1.0 | Переезд SSOT плана в репо `erp-sdk` (D29) | 🟢 Done | 1970-01-01 |
| P1.1 | Каркас монорепо в репо `erp-sdk` (дерево корня §2.1) | 🟢 Done | 1970-01-01 |
| P1.2 | pub workspace + melos 7.8 + versions.yaml | 🟢 Done | 1970-01-01 |
| P1.3 | Scaffold 16 packages + 5 contracts | 🟠 Done with deviations | 1970-01-01 |
| P1.4 | CLAUDE.md + AGENTS.md: инварианты, запреты, карта | 🟢 Done | 1970-01-01 |
| P1.5 | CI-workflows: lint→test(SQLite+PG)→golden→compat | 🟠 Done with deviations | 1970-01-01 |
| P1.6 | very_good_analysis + базовый custom-lint | 🟢 Done | 2026-09-24 |
| P1.7 | pre-commit + SemVer + version lanes (versions.yaml реестр) | 🟢 Done | 2026-09-24 |
| P1.8 | PR-template + branch-правила | 🟢 Done | 2026-09-24 |
| P1.9 | ADR-раунд #1: accepted + drafts + headers (D40) | 🟢 Done | 2026-09-24 |
| P1.10 | ADR-раунд #2: приёмка ADR-024..096 + 4 амендмента + evaluator-placement | 🟢 Done | 2026-09-24 |
| P1.11 | Примеры SDK: два скелета и членство в workspace | 🟢 Done | 2026-09-24 |

## Phase P2

| ID | Title | Status | Updated |
|:--|:--|:--|:--|
| P2.1 | SP-1 mcp_dart PoC | 🟢 Done | 2026-09-24 |
| P2.2 | SP-2 Drift namespace-изолятор (R-3) | 🟢 Done | 2026-09-24 |
| P2.3 | SP-3 QueryBuilder→Drift (R-3) | 🟢 Done | 2026-09-24 |
| P2.4 | SP-4 НДС-округление + property-test (→ Rounding Contract T5) | 🟢 Done | 2026-09-24 |
| P2.5 | SP-5 Reversal linkage | 🟢 Done | 2026-09-24 |
| P2.6 | SP-6 EventBus доставка/отписка | 🟢 Done | 2026-09-24 |
| P2.7 | SP-7 Riverpod 3 scope-изоляция | 🟢 Done | 2026-09-24 |
| P2.8 | SP-8 LLMProvider адаптер (GigaChat + YandexGPT) | 🟢 Done | 2026-09-24 |
| P2.9 | SP-9 custom-lint (полная батарея §3.2) | 🟢 Done | 2026-09-24 |
| P2.10 | SP-10 temporal-on-Drift (несущий) | 🟢 Done | 2026-09-24 |
| P2.11 | SP-11 резолвер-латентность p99<10мс (несущий) | 🟢 Done | 2026-09-24 |
| P2.12 | SP-12 RLS-из-политик (несущий) | 🟢 Done | 2026-09-24 |
| P2.13 | SP-13 PDP-латентность p99<1мс (несущий) | 🟢 Done | 2026-09-24 |
| P2.14 | SP-14 Grid & density калибровка + volume-model | 🟢 Done | 2026-09-24 |
| P2.15 | SP-15 Token codegen pipeline | 🟢 Done | 2026-09-24 |
| P2.16 | SP-16 i18n-поля на Drift + план Б до фриза (несущий) | 🟢 Done | 2026-09-24 |
| P2.17 | SP-17 Перф семантического слоя SQLite (UV-10 harness, несущий) | 🟢 Done | 2026-09-24 |
| P2.18 | SP-18 PDP-инжект в metric-SQL (несущий) | 🟢 Done | 2026-09-24 |
| P2.19 | SP-19 Оркестрация: латентность+детерминизм (несущий) | 🟢 Done | 2026-09-24 |
| P2.20 | SP-20 Trace-grounded explanation + injection-corpus (несущий) | 🟢 Done | 2026-09-24 |
| P2.21 | SP-UI-1 AXF-компилятор | 🟢 Done | 2026-09-24 |
| P2.22 | SP-27 ObservabilitySink-PoC + correlation_id | 🟢 Done | 2026-09-24 |

## Phase P3

| ID | Title | Status | Updated |
|:--|:--|:--|:--|
| P3.1 | H9 Sync Protocol Contract | 🟢 Done | 2026-09-25 |
| P3.2 | H10 Test & Perf Strategy Contract | 🟢 Done | 2026-09-25 |
| P3.3 | Auto-update канал + подпись desktop-сборок (H4-амендмент) | 🟢 Done | 2026-09-25 |

## Phase P4

| ID | Title | Status | Updated |
|:--|:--|:--|:--|
| P4.1 | Эпик U `axioma_utils` + значимые типы contracts/values | 🟢 Done | 2026-09-26 |
| P4.2 | Эпик EV `axioma_events` | 🟢 Done | 2026-09-26 |
| P4.3 | Эпик C `axioma_core` | 🟢 Done | 2026-09-26 |

## Phase P5

| ID | Title | Status | Updated |
|:--|:--|:--|:--|
| P5.1 | Эпик PL `axioma_plugins` | 🟢 Done | 2026-09-26 |
| P5.2 | `axioma_data` ядро: db/dialect/connection, SchemaModule'и, миграции, репозитории, tenancy | 🟢 Done | 2026-09-26 |
| P5.3 | `TemporalRepository` (D7): supersede/asOf, non-overlap, диалект-паритет | 🟢 Done | 2026-09-27 |
| P5.4 | `ext/` (D8) + settings D10 + каркас проекций | 🟢 Done | 2026-09-26 |
| P5.5 | Эпик AZ `axioma_authz` | 🟢 Done | 2026-09-26 |
| P5.6 | reporting/-сублой (D9): семантический слой отчётности | 🟢 Done | 2026-09-27 |

## Phase P6

| ID | Title | Status | Updated |
|:--|:--|:--|:--|
| P6.1 | T1–T2: сущности + резолвер | 🟢 Done | 2026-09-27 |
| P6.2 | T3–T4: `calculate()` + шкалы + trace + снапшот | 🟢 Done | 2026-09-27 |
| P6.3 | T5–T6: Rounding Contract + накопители `tax_payer_state` | 🟢 Done | 2026-09-27 |
| P6.4 | T7–T8: property-lane `§9.2`, golden-lane, dev-seed | 🟢 Done | 2026-09-27 |

## Phase P7

| ID | Title | Status | Updated |
|:--|:--|:--|:--|
| P7.1 | IT-5: Ledger multi-leg, finance→tax replay и RC1–RC3 | 🟢 Done | 2026-09-27 |
| P7.2 | IT-6: host shell, router, MCP и assistant contracts | 🟢 Done | 2026-09-27 |
| P7.3 | IT-7: H1–H10/P1–P7 контракты исполнения | 🟢 Done | 2026-09-27 |
| P7.4 | IT-8: offline SDK и интеграционный гейт AiResto | 🟠 Done with deviations | 2026-09-27 |
| P7.5 | IT-9: SDK контракт и валидатор приёмки Regulatory Cloud | 🟢 Done | 2026-09-27 |
| P7.6 | IT-10: SDK regcontent и Mode Migration ETL (D68) | 🟢 Done | 2026-09-28 |
| P7.7 | IT-11: SDK productionization tooling (D70) | 🟢 Done | 2026-09-28 |
| P7.8 | IT-12: developer kit и platform expansion gate | 🟢 Done | 2026-09-28 |

## Phase P8

| ID | Title | Status | Updated |
|:--|:--|:--|:--|
| P8.1 | RAG-пересверка стека | 🟢 Done | 2026-09-28 |
| P8.2 | Frontier-проход: деньги | 🟢 Done | 1970-01-01 |
| P8.3 | Frontier-проход: темпоральность | 🟢 Done | 1970-01-01 |
| P8.4 | Frontier-проход: права | 🟢 Done | 1970-01-01 |
| P8.5 | Frontier-проход: налоги | 🟢 Done | 1970-01-01 |
| P8.6 | Сведение: reconcile контрактов фаз + `roadmap.md` | 🟢 Done | 1970-01-01 |

## Phase P9

| ID | Title | Status | Updated |
|:--|:--|:--|:--|
| P9.1 | Sol: аудит всего реализованного SDK и автофиксы | 🟢 Done | 2026-09-28 |
| P9.2 | Grok: независимый аудит всего SDK, автофиксы и recheck | 🟢 Done | 2026-09-28 |
| P9.3 | Финальная проверка исправлений и закрытие принятого SDK scope | 🟢 Done | 2026-09-28 |

## 6. Update Log

| Дата | Кто (role/model) | Что |
|:--|:--|:--|
| 1970-01-01 | migration/current-state-v1 | plan-run · closed-green · Layout v2 current-state import from legacy status 🟢 Done; chronology: artifacts/migration-source-v1/journal.jsonl |
| 1970-01-01 | migration/current-state-v1 | plan-run · closed-green · Layout v2 current-state import from legacy status 🟢 Done; chronology: artifacts/migration-source-v1/journal.jsonl |
| 1970-01-01 | migration/current-state-v1 | plan-run · closed-green · Layout v2 current-state import from legacy status 🟢 Done; chronology: artifacts/migration-source-v1/journal.jsonl |
| 1970-01-01 | migration/current-state-v1 | plan-run · closed-deviations · Layout v2 current-state import from legacy status 🟠 Done with deviations; chronology: artifacts/migration-source-v1/journal.jsonl |
| 1970-01-01 | migration/current-state-v1 | plan-run · closed-green · Layout v2 current-state import from legacy status 🟢 Done; chronology: artifacts/migration-source-v1/journal.jsonl |
| 1970-01-01 | migration/current-state-v1 | plan-run · closed-deviations · Layout v2 current-state import from legacy status 🟠 Done with deviations; chronology: artifacts/migration-source-v1/journal.jsonl |
| 1970-01-01 | migration/current-state-v1 | plan-run · closed-green · Layout v2 current-state import from legacy status 🟢 Done; chronology: artifacts/migration-source-v1/journal.jsonl |
| 1970-01-01 | migration/current-state-v1 | plan-run · closed-green · Layout v2 current-state import from legacy status 🟢 Done; chronology: artifacts/migration-source-v1/journal.jsonl |
| 1970-01-01 | migration/current-state-v1 | plan-run · closed-green · Layout v2 current-state import from legacy status 🟢 Done; chronology: artifacts/migration-source-v1/journal.jsonl |
| 1970-01-01 | migration/current-state-v1 | plan-run · closed-green · Layout v2 current-state import from legacy status 🟢 Done; chronology: artifacts/migration-source-v1/journal.jsonl |
| 1970-01-01 | migration/current-state-v1 | plan-run · closed-green · Layout v2 current-state import from legacy status 🟢 Done; chronology: artifacts/migration-source-v1/journal.jsonl |
| 1970-01-01 | migration/current-state-v1 | plan-run · closed-green · Layout v2 current-state import from legacy status 🟢 Done; chronology: artifacts/migration-source-v1/journal.jsonl |
| 1970-01-01 | migration/v2 | plan-design · in-progress · Layout v2 migration activation; source tree archived in artifacts/migration-source-v1. |
| 2026-09-24 | codex | plan-run · in-progress · — |
| 2026-09-24 | codex | plan-run · closed-green · ГЕЙТ-0: исход (2), native CLI. V1–V10 GREEN, включая чистый checkout Flutter 3.47.0. D39/ADR-097: конфликт Freezed/drift_dev устранён. Коммиты 76a473a, 5da3dba. Полный вывод проб и Completion Notes: findings/P1.6-completion.md. |
| 2026-09-24 | codex | plan-run · no-op · Gate evidence: artifacts/P1.6/write-site.json
write-site: pre_mutation: allow · pre_final: allow |
| 2026-09-24 | codex | plan-exec · in-progress · — |
| 2026-09-24 | codex | plan-exec · closed-green · Hook: clean pass, dirty format rejected; 8 lanes parsed. Product commit 7f5a596. |
| 2026-09-24 | codex | plan-exec · in-progress · — |
| 2026-09-24 | codex | plan-exec · closed-green · PR template has 5 required checks; branching guide present. Product commit 96e3009. |
| 2026-09-24 | codex | plan-exec · no-op · write-site: pre_mutation: allow · pre_final: allow |
| 2026-09-24 | codex | plan-exec · no-op · write-site: pre_mutation: allow · pre_final: allow |
| 2026-09-24 | codex | plan-run · in-progress · — |
| 2026-09-24 | codex | plan-run · closed-green · note сокращена; полный текст: journal.jsonl:24 |
| 2026-09-24 | codex | plan-run · in-progress · — |
| 2026-09-24 | codex | plan-run · decision-pending · D41 awaits owner acceptance: 73 ADR drafts + ADR-097 (utils, 16 core); four RV-4 resolutions and canon patch prepared. Source validation/analyze/test:unit PASS. See findings/P1.10-review.md and artifacts/P1.10/validation.json. |
| 2026-09-24 | codex | plan-run · closed-green · note сокращена; полный текст: journal.jsonl:27 |
| 2026-09-24 | codex | plan-exec · in-progress · — |
| 2026-09-24 | codex | plan-exec · closed-green · P1.11: два Dart-скелета и workspace; pub get, melos bootstrap, analyze, format, test:unit PASS (24 пакета). Commit 519b685; pubspec.lock без дельты. OQ-9 сохраняется. |
| 2026-09-24 | codex | plan-exec · no-op · write-site: pre_mutation: allow · pre_final: allow |
| 2026-09-24 | codex | plan-exec · in-progress · — |
| 2026-09-24 | codex | plan-exec · closed-green · SP-1 подтверждён: mcp_dart 2.4.2; stdio client/tool/argsSchema PASS, lockfile enforce/analyze/test PASS; commit 8c22412. Cookbook 2.2 уточнён в README. |
| 2026-09-24 | codex | plan-exec · no-op · write-site: pre_mutation: allow · pre_final: allow |
| 2026-09-24 | codex | plan-run · in-progress · — |
| 2026-09-24 | codex | plan-run · closed-green · SP-2 confirmed; 14 SQLite/PG tests, analyze/format/enforced lockfile PASS; commit 1dfc447. write-site: pre_mutation: allow · pre_final: allow |
| 2026-09-24 | codex | plan-run · in-progress · — |
| 2026-09-24 | codex | plan-run · closed-green · SP-3 confirmed with existing parity guardrails; 17 SQLite/PG tests, analyze/format/enforced lockfile PASS; commit 6a57fdb. write-site: pre_mutation: allow · pre_final: allow |
| 2026-09-24 | codex | plan-run · no-op · write-site: pre_mutation: allow · pre_final: allow |
| 2026-09-24 | codex | plan-run · no-op · write-site: pre_mutation: allow · pre_final: allow |
| 2026-09-24 | codex | plan-run · in-progress · — |
| 2026-09-24 | codex | plan-run · closed-green · SP-4 confirmed: 8 tests, seeded PBT, cumulative retro catch-up, analyze/format/enforced lockfile PASS; commit 46540c8. write-site: pre_mutation: allow · pre_final: allow |
| 2026-09-24 | codex | plan-run · no-op · write-site: pre_mutation: allow · pre_final: allow |
| 2026-09-24 | codex | plan-exec · in-progress · — |
| 2026-09-24 | codex | plan-exec · closed-green · SP-5 confirmed: 2 tests including seeded PBT, analyze/format/enforced lockfile PASS; commit 2bd5642. write-site: pre_mutation: allow · pre_final: allow |
| 2026-09-24 | codex | plan-exec · in-progress · — |
| 2026-09-24 | codex | plan-exec · closed-green · SP-6 confirmed: 3 tests, async/sync isolation and unload; analyze/format/enforced lockfile PASS; commit b4e9e7a. write-site: pre_mutation: allow · pre_final: allow |
| 2026-09-24 | codex | plan-exec · in-progress · — |
| 2026-09-24 | codex | plan-exec · closed-green · SP-7 confirmed: 2 tests org/module isolation and pure Dart bootstrap; analyze/format/enforced lockfile PASS; commit 7d75613. write-site: pre_mutation: allow · pre_final: allow |
| 2026-09-24 | codex | plan-exec · in-progress · — |
| 2026-09-24 | codex | plan-exec · closed-green · SP-8 confirmed with mock HTTP: GigaChat OAuth+chat and Yandex AI Studio chat normalization, 3 tests; API RAG 2026-09-24; commit e9ce3c9. write-site: pre_mutation: allow · pre_final: allow |
| 2026-09-24 | codex | plan-exec · in-progress · — |
| 2026-09-24 | codex | plan-exec · closed-green · SP-9 confirmed: 5 new rules, native positive/negative fixtures, 6 plugin tests and 24-package melos analyze PASS; commit 2bdc0e7. write-site: pre_mutation: allow · pre_final: allow |
| 2026-09-24 | codex | plan-exec · no-op · write-site: pre_mutation: allow · pre_final: allow |
| 2026-09-24 | codex | plan-exec · no-op · write-site: pre_mutation: allow · pre_final: allow |
| 2026-09-24 | codex | plan-exec · no-op · write-site: pre_mutation: allow · pre_final: allow |
| 2026-09-24 | codex | plan-exec · no-op · write-site: pre_mutation: allow · pre_final: allow |
| 2026-09-24 | codex | plan-exec · no-op · write-site: pre_mutation: allow · pre_final: allow |
| 2026-09-24 | codex | plan-run · no-op · Retrospective boundary transcription from original route and closed-green validation artifacts; no product checks rerun.
write-site: pre_mutation: allow · pre_final: allow |
| 2026-09-24 | codex | plan-run · no-op · Retrospective boundary transcription from original route and closed-green validation artifacts; no product checks rerun.
write-site: pre_mutation: allow · pre_final: allow |
| 2026-09-24 | codex | plan-run · in-progress · — |
| 2026-09-24 | codex | plan-run · closed-green · SP-10 confirmed: 28 tests SQLite/PG; non-overlap, rollback, parity and indexes PASS. Commit bc8e03b; artifacts/P2.10/validation.json. Executable SQL clarifications for D7: proposed D42.
write-site: pre_mutation: allow · pre_final: allow |
| 2026-09-24 | codex | plan-run · in-progress · — |
| 2026-09-24 | codex | plan-run · closed-green · SP-11 confirmed within warm in-memory PoC: worst p99 4.127 us over 3x10k lines; 7 tests PASS. Commit 5fd2b54; artifacts/P2.11/validation.json. Synthetic rule volume pending P2.14/P2.17.
write-site: pre_mutation: allow · pre_final: allow |
| 2026-09-24 | codex | plan-run · in-progress · — |
| 2026-09-24 | codex | plan-run · closed-green · note сокращена; полный текст: journal.jsonl:65 |
| 2026-09-24 | codex | plan-run · in-progress · — |
| 2026-09-24 | codex | plan-run · closed-green · SP-13: 25 tests PASS; AOT p99 can=2us, batch200=299us, compile=10384us. Role17 rebuilds 5 holders; others p99=2us. Commit 5481eda; artifacts/P2.13/validation.json; REPORT.md records PoC limits.
write-site: pre_mutation: allow · pre_final: allow |
| 2026-09-24 | codex | plan-run · in-progress · — |
| 2026-09-24 | codex | plan-run · decision-pending · P2.14 partial OSS fallback commit bce9c4e; 8 tests, analyze, format, plan-lint PASS. SfDataGrid license absent (owner); 100k Linux and two-backend parity remain unverified. Await license or owner-approved acceptance change; P2.15 batch held. |
| 2026-09-24 | codex | plan-run · closed-green · OSS-first D43: trina_grid 100k compact 59.98/60.87 fps; dense 240px 55.96 fps disclosed. 8 tests, analyze, format, plan-lint PASS. Commits bce9c4e/188d2c6; artifacts/P2.14/validation.json. |
| 2026-09-24 | codex | plan-run · in-progress · — |
| 2026-09-24 | codex | plan-run · closed-green · SP-15 DTCG codegen/contrast gate: 13 pairs x 2 modes; 6 tests, enforced lockfile, analyzer, formatter, drift check PASS. Commit 111238e; artifacts/P2.15/validation.json. |
| 2026-09-24 | codex | plan-run · no-op · Retrospective boundary transcription from plan-work prepare and validation receipt; no product checks rerun.
write-site: pre_mutation: allow · pre_final: allow |
| 2026-09-24 | codex | plan-run · no-op · Retrospective boundary transcription from plan-work prepare and validation receipt; no product checks rerun.
write-site: pre_mutation: allow · pre_final: allow |
| 2026-09-24 | codex | plan-run · in-progress · — |
| 2026-09-24 | codex | plan-run · closed-green · SP-16: 10 SQLite/PG tests, parity 1307521 bytes, unforced ru/en indexes, append migration PASS; D44 canonical fallback. Plan B before freeze; commit 7ecdf88; artifacts/P2.16/validation.json.
write-site: pre_mutation: allow · pre_final: allow |
| 2026-09-24 | codex | plan-run · in-progress · — |
| 2026-09-24 | codex | plan-run · closed-green · SP-17: 7 tests, 14 reports; 100k P95 18.780ms, 1M live 299.270ms/rollup 19.164ms; SQLite+PG indexed scope. Commit f7151d5.
write-site: pre_mutation: allow · pre_final: allow |
| 2026-09-24 | codex | plan-run · in-progress · — |
| 2026-09-24 | codex | plan-run · closed-green · SP-18: 21 SQLite/PG tests; 60 oracle cases per engine; shared human/MCP runtime+SQL path, explicit denies, masking/audit. Commit dc9b66d.
write-site: pre_mutation: allow · pre_final: allow |
| 2026-09-24 | codex | plan-run · in-progress · — |
| 2026-09-24 | codex | plan-run · closed-green · sp19_orchestration: 14 tests PASS; report spikes/sp19_orchestration/README.md; commit 29a091b.
write-site: pre_mutation: allow · pre_final: allow |
| 2026-09-24 | codex | plan-run · in-progress · — |
| 2026-09-24 | codex | plan-run · closed-green · sp20_explanation: 15 tests PASS; report spikes/sp20_explanation/README.md; commit e065d95.
write-site: pre_mutation: allow · pre_final: allow |
| 2026-09-24 | codex | plan-exec · in-progress · — |
| 2026-09-24 | gpt-6-sol/medium | plan-exec · closed-green · SP-UI-1: 3 tests PASS; e98455d. write-site: pre_mutation: allow · pre_final: allow |
| 2026-09-24 | codex | plan-exec · in-progress · — |
| 2026-09-24 | gpt-6-sol/medium | plan-exec · closed-green · SP-27: 4 tests PASS, 100k appends mean 3.33 us; 215bcd5. write-site: pre_mutation: allow · pre_final: allow |
| 2026-09-24 | gpt-6-sol/medium | plan-close · in-progress · Inline phase close after P2.22 |
| 2026-09-24 | gpt-6-sol/medium | plan-close · closed-green · P2: 22/22 GREEN; direct close after SP-UI-1 and SP-27 |
| 2026-09-24 | gpt-6-sol/medium | plan-exec · local-repair · write-site: pre_mutation: allow · pre_final: allow |
| 2026-09-24 | gpt-6-sol/medium | plan-exec · local-repair · write-site: pre_mutation: allow · pre_final: allow |
| 2026-09-25 | codex | plan-exec · in-progress · — |
| 2026-09-25 | gpt-6-sol/medium | plan-exec · closed-green · H9 sync protocol ready; five sections and source review PASS; commit 81a73fb; write-site pre_mutation/pre_final allow. |
| 2026-09-25 | gpt-6-sol/medium | plan-exec · local-repair · write-site: pre_mutation: allow · pre_final: allow |
| 2026-09-25 | codex | plan-exec · in-progress · — |
| 2026-09-25 | gpt-6-sol/medium | plan-exec · closed-green · H4 amendment ready; RAG 2026-09-25; commit 9ad02f6; write-site: pre_mutation: allow · pre_final: allow |
| 2026-09-25 | gpt-6-sol/medium | plan-exec · local-repair · write-site: pre_mutation: allow · pre_final: allow |
| 2026-09-25 | codex | plan-exec · in-progress · — |
| 2026-09-25 | gpt-6-sol/medium | plan-exec · closed-green · H10 ready; 21 packages, 13 parity traps, six sections and volume-model PASS; commit 68c178d; write-site: pre_mutation: allow · pre_final: allow |
| 2026-09-25 | gpt-6-sol/medium | plan-close · in-progress · Inline phase close after P3.2 |
| 2026-09-25 | gpt-6-sol/medium | plan-close · closed-green · P3: 3/3 GREEN; H9, H10 and auto-update contracts ready; direct close |
| 2026-09-25 | gpt-6-sol/medium | plan-exec · local-repair · write-site: pre_mutation: allow · pre_final: allow |
| 2026-09-26 | codex | plan-run · in-progress · — |
| 2026-09-26 | gpt-6-sol/high | plan-run · closed-green · Utils/values/obs ready; 36 tests, A/M 2000 cases/group; native/wasm parity; coverage 99.51%/90.20%; D45 accepted; uuid v7 fallback, SP-27 closed. Commit 9881550; findings/P4.1-completion.md (incl. Pending Work). write-site: pre_mutation: allow · pre_final: allow |
| 2026-09-26 | gpt-6-sol/high | plan-run · local-repair · Metadata only: normalize P4.2/P4.3 read carriers; refresh states; preserve original GREEN evidence.
write-site: pre_mutation: allow · pre_final: allow |
| 2026-09-26 | codex | plan-run · in-progress · — |
| 2026-09-26 | gpt-6-sol/high | plan-run · closed-green · Events/contracts delivered; D46 accepted; 64 tests; events coverage 100%, contracts 93.03%; analyze/format/deps PASS. Commit 82e67a7; findings/P4.2-completion.md.
write-site: pre_mutation: allow · pre_final: allow |
| 2026-09-26 | codex | plan-run · in-progress · — |
| 2026-09-26 | gpt-5.6-sol/high | plan-run · closed-green · Command chain, kernel FSM/rollback, Riverpod scopes, profiles/scheduler and exact-byte Ed25519 licensing delivered. 17 core tests; workspace analyze/format/deps and invariants PASS. Commit 346f4ec; findings/P4.3-completion.md. pre_mutation: allow · pre_final: allow |
| 2026-09-26 | gpt-5.6-sol/high | plan-close · in-progress · — |
| 2026-09-26 | gpt-5.6-sol/high | plan-close · closed-green · P4: 3/3 GREEN; utils, events and core critical path delivered; direct close after P4.3. |
| 2026-09-26 | gpt-5.6-sol/high | plan-run · local-repair · Metadata only: normalize P4.3 write-site evidence and P5.1 source carrier; refresh projections; preserve original GREEN evidence. write-site: pre_mutation: allow · pre_final: allow |
| 2026-09-26 | gpt-5.6-sol/high | plan-run · local-repair · write-site: pre_mutation: allow · pre_final: allow |
| 2026-09-26 | codex | plan-exec · in-progress · — |
| 2026-09-26 | gpt-6-sol/medium | plan-exec · closed-green · P5.1 GREEN: 58ff222; 14 plugin tests, workspace analyze/format/dep graph PASS; schema fallback D47. write-site: pre_mutation: allow · pre_final: allow |
| 2026-09-26 | gpt-6-sol/medium | plan-exec · local-repair · write-site: pre_mutation: allow · pre_final: allow |
| 2026-09-26 | codex | plan-run · in-progress · — |
| 2026-09-26 | gpt-6-sol/high | plan-run · closed-green · P5.2 GREEN: 099e160; analyze/21 tests/format/dep graph PASS; D48, ADR-098; independent review closed.
write-site: pre_mutation: allow · pre_final: allow |
| 2026-09-26 | codex | plan-run · in-progress · — |
| 2026-09-26 | codex | plan-run · decision-pending · D42 proposed: PG generated range and INSERT-before-retire EXCLUDE conflict reproduced. SP-10 selected 6 tests PASS; product code unchanged. Await owner decision; findings/P5.3-decision-pending.md. |
| 2026-09-26 | codex | plan-run · in-progress · Owner accepted D42; P5.3 resumed in same run. Typed temporal implementation and focused SQLite/PG tests ready; full property validation running. |
| 2026-09-26 | codex | plan-run · closed-green · D7 GREEN: 500 seq/dialect, 50 races/dialect, SHA parity. PG $n/int4 OK; ?=42601. M-3 both lint branches confirmed. 47+2 tests; workspace analyze/test PASS. D42 accepted; ADR-099. Commit eeee346; findings/P5.3-completion.md. |
| 2026-09-26 | codex | plan-exec · in-progress · — |
| 2026-09-26 | codex | plan-exec · closed-green · P5.4 GREEN: 90055c1 + 0fa4c9d; 74 SQLite/PG tests, RLS EXPLAIN, migrations, projections and analyze/format PASS. D49/ADR-100; D50/backfill: findings/P5.4-completion.md.
write-site: pre_mutation: allow · pre_final: allow |
| 2026-09-26 | codex | plan-run · in-progress · — |
| 2026-09-26 | codex | plan-run · decision-pending · D51 proposed: Authz/PEP contract and scope, RLS TRUE/M3 oracle, max-version stale hit. PG and counter probes PASS; product unchanged. Await owner decision; findings/P5.5-decision-pending.md. |
| 2026-09-26 | codex | plan-run · no-op · Owner accepted D51: migrate Authz/PEP, correct RLS/M3 and version stamp; continue P5.5 same run. Accounting correction: this owner-decision acknowledgement is not a second execution start. Original exact line and SHA-256 retained in artifacts/P5.5/journal-correction.json. |
| 2026-09-26 | codex | plan-run · local-repair · note сокращена; полный текст: journal.jsonl:129 |
| 2026-09-26 | codex | plan-run · closed-green · P5.5 GREEN: 1ca0972; D51/ADR-101. Authz 56 PASS; PG 120000 comparisons; M1–M12 killed; AOT p99 10 us/batch200 919 us. Analyze/affected tests PASS. findings/P5.5-completion.md.
write-site: pre_mutation: allow · pre_final: allow |
| 2026-09-27 | codex | plan-run · in-progress · — |
| 2026-09-27 | codex | plan-run · decision-pending · D52 proposed: exact query authorization missing from Authz; type-level deny and org-wide RLS superset reproduced by Dart probe PASS. Product unchanged; await owner decision. findings/P5.6-decision-pending.md. |
| 2026-09-27 | codex | plan-run · no-op · Owner accepted D52 and requested flexible/configurable implementation; continue same durable run. QueryAuthz exact residual and scoped integration authorized. |
| 2026-09-27 | codex | plan-run · closed-green · note сокращена; полный текст: journal.jsonl:134 |
| 2026-09-27 | codex | plan-run · closed-green · Inline phase closure after P5.6: 6/6 GREEN; phase_close_gate allow, no admitted phase audit. Plugins, data/temporal/ext/settings/projections/reporting and Authz delivered. Evidence artifacts/P5.6/phase-gate.json. |
| 2026-09-27 | codex | plan-run · no-op · Validation receipt gates persisted in artifacts/P5.6/validation.json. Completion projection metadata only.
write-site: pre_mutation: allow · pre_final: allow |
| 2026-09-27 | codex | plan-run · in-progress · — |
| 2026-09-27 | codex | plan-run · decision-pending · D53 proposed: missing non-temporal tax content read port and ref-schema transition. Existing DdlPolicy probe PASS; product unchanged. Await owner decision; findings/P6.1-decision-pending.md. |
| 2026-09-27 | codex | plan-run · no-op · Owner delegated necessary well-supported decisions on 2026-09-27; D53 accepted by executor. Resume same P6.1 run; data content read/snapshot and migration scope authorized. |
| 2026-09-27 | codex | plan-run · closed-green · P6.1 GREEN: 1148cc9; D53/ADR-103. Tax 47 / data 101 tests PASS; SQLite/PG replay and migration; workspace analyze PASS; warm p99 1.449–1.608 ms. findings/P6.1-completion.md; artifacts/P6.1/validation.json. |
| 2026-09-27 | codex | plan-run · closed-green · Closure projection repair: unsupported Accepted integration label converted to quotation; spec binding refreshed, tested product tree unchanged. P6.1 GREEN 1148cc9; tax 47/data 101 PASS. findings/P6.1-completion.md. |
| 2026-09-27 | codex | plan-run · in-progress · — |
| 2026-09-27 | codex | plan-run · decision-pending · D54 proposed: rounding/storage prerequisites and snapshot/raw-accumulator/BracketApply conflicts. Diagnostic probe PASS; no product edits or GREEN. findings/P6.2-decision-pending.md. Await owner decision; resume same run. |
| 2026-09-27 | codex | plan-run · no-op · Owner delegated P6.2 decisions in this session; D54 accepted. Resume same run with exact arithmetic, complete replay snapshot and narrow tenant storage integration. |
| 2026-09-27 | codex | plan-run · closed-green · P6.2 GREEN: a6aefbe; D54/ADR-104. Tax 71/data 101 PASS, workspace analyze PASS, 500 deterministic pairs, exact trace stdout twice. findings/P6.2-completion.md; artifacts/P6.2/validation.json. |
| 2026-09-27 | codex | plan-run · in-progress · — |
| 2026-09-27 | codex | plan-run · decision-pending · D55 proposed: tenant data port for tax_payer_state beyond original Files. Diagnostic PASS; new N7/N8 plus existing rounding/calculate: 16 PASS, analyze/format PASS. No library edits or GREEN. Await owner; resume same run. findings/P6.3-decision-pending.md. |
| 2026-09-27 | codex | plan-run · no-op · Owner accepted D55: narrow tenant payer-state storage integration. Resume same run with exact raw storage, atomic projection/checkpoint, rebuild and N9/T-15 validation. |
| 2026-09-27 | codex | plan-run · closed-green · P6.3 GREEN: b47dc78; owner-accepted D55/ADR-105. Tax 95/data 102 PASS; N7-N9, T-15, SQLite/PG rollback/migration/concurrency, analyze/format PASS. findings/P6.3-completion.md; artifacts/P6.3/validation.json. |
| 2026-09-27 | codex | plan-run · in-progress · — |
| 2026-09-27 | codex | plan-run · closed-green · note сокращена; полный текст: journal.jsonl:151 |
| 2026-09-27 | codex | plan-run · closed-green · Inline phase closure after P6.4: 4/4 GREEN; phase_close_gate allow, no admitted audit. T1–T8 delivered; 139 tax PASS, complete property/golden/seed lane. PT-14/PT-15 Ledger follow-up IT-5. artifacts/P6.4/phase-close-gate.json. |
| 2026-09-27 | codex | plan-run · no-op · Phase closure provenance: reuse recorded artifacts/P6.1/validation.json; no product rerun or execution restart.
write-site: pre_mutation: allow · pre_final: allow |
| 2026-09-27 | codex | plan-run · no-op · Phase closure provenance: reuse recorded artifacts/P6.2/validation.json; no product rerun or execution restart.
write-site: pre_mutation: allow · pre_final: allow |
| 2026-09-27 | codex | plan-run · no-op · Phase closure provenance: reuse recorded artifacts/P6.3/validation.json; no product rerun or execution restart.
write-site: pre_mutation: allow · pre_final: allow |
| 2026-09-27 | codex | plan-run · no-op · Phase closure provenance: reuse recorded artifacts/P6.4/validation.json; no product rerun or execution restart.
write-site: pre_mutation: allow · pre_final: allow |
| 2026-09-27 | codex | plan-design · no-op · Design finalized; execution has not started. |
| 2026-09-27 | codex | plan-design · no-op · Design finalized; execution has not started. |
| 2026-09-27 | gpt-6-sol/high | plan-design · no-op · Historical boundary transcription from artifacts/P5.3/validation.json (2026-09-26, eeee346); no product checks rerun; original closed-green preserved. D57.
write-site: pre_mutation: allow · pre_final: allow |
| 2026-09-27 | gpt-6-sol/high | plan-design · no-op · Design finalized; execution has not started. |
| 2026-09-27 | gpt-6-sol/high | plan-audit · audit-green · GREEN design audit: 8 phases/64 items/49 admissions; schema/support/bundle checks PASS, no material findings. Owner authorized Sol/high; same-root pass, no external reviewer claimed. findings/2026-09-27-design-audit.md. |
| 2026-09-27 | codex | plan-run · in-progress · — |
| 2026-09-27 | gpt-6-sol/high | plan-run · decision-pending · D58 proposed: Ledger write transaction conflicts with outermost read-only tax content snapshot. SQLite/PG probe confirms; pinned CandidateSet prototype passes. Exact emissions WIP retained; no finance GREEN. findings/P7.1-decision-pending.md. |
| 2026-09-27 | gpt-6-sol/high | plan-run · closed-green · 3386587; D58 accepted; 7 mandatory checks PASS; actual Ledger PT14/PT15 500 cases/property/dialect SQLite+PG; pre-final allow. Evidence: findings/P7.1-completion.md, artifacts/P7.1/validation.json. Foreign dirty preserved. |
| 2026-09-27 | codex | plan-exec · in-progress · — |
| 2026-09-27 | gpt-6-sol/medium | plan-exec · closed-green · 7010b8e; IT7 contracts GREEN: 17 H/P, 7 scenarios, 101 local links; author documentation review only. pre-final allow. findings/P7.3-completion.md; artifacts/P7.3/validation.json. Runtime/production not claimed; foreign dirty preserved. |
| 2026-09-27 | gpt-6-sol/medium | plan-exec · no-op · Append-only projection repair from artifacts/P7.3/validation.json; product bytes unchanged.
write-site: pre_mutation: allow · pre_final: allow |
| 2026-09-27 | codex | plan-run · in-progress · — |
| 2026-09-27 | gpt-6-sol/high | plan-run · closed-green · note сокращена; полный текст: journal.jsonl:169 |
| 2026-09-27 | codex | plan-run · in-progress · — |
| 2026-09-27 | codex | plan-run · closed-deviations · d69bc80; SDK checks GREEN. D64: hardware/AiResto M2.5 pending; manual unknown recovery; production review external. G1–G10 SQLite/PG and SQLCipher PASS. Fresh design finish/audit next. findings/P7.4-completion.md; artifacts/P7.4/validation.json. |
| 2026-09-27 | codex | plan-design · no-op · Design finalized; execution has not started. |
| 2026-09-27 | gpt-6-astra/xhigh | plan-audit · audit-green · GREEN: 8 phases/64 items/49 admissions; D66 exceptions reviewed, 24 log hashes match; no unexpected errors. One same-root pass, no independent author claimed. findings/2026-09-27-design-audit-D66.md. Product unchanged; next P7.5. |
| 2026-09-27 | codex | plan-run · in-progress · — |
| 2026-09-27 | codex | plan-run · decision-pending · note сокращена; полный текст: journal.jsonl:175 |
| 2026-09-27 | gpt-6-sol/medium | plan-run · closed-green · note сокращена; полный текст: journal.jsonl:176 |
| 2026-09-28 | codex | plan-design · no-op · Design finalized; execution has not started. |
| 2026-09-28 | codex/gpt-6-sol/high | plan-audit · audit-green · Fresh independent admission design-delta review within authorized P7.6 plan-run; no separately invoked Astra audit claimed. findings/2026-09-28-p76-admission-review.md; D69 narrow verified compatibility; SDK/external tests not claimed. |
| 2026-09-28 | codex | plan-run · in-progress · — |
| 2026-09-28 | codex/gpt-6-sol/high | plan-run · closed-green · SDK GREEN D68; 102 unique tests covered via affected/targeted runs; analyze/format/deps/diff PASS. External acceptance deferred/unaccepted. findings/P7.6-completion.md; artifacts/P7.6/validation.json
write-site: pre_mutation: allow · pre_final: allow |
| 2026-09-28 | codex | plan-run · in-progress · — |
| 2026-09-28 | codex/gpt-6-sol/high | plan-run · closed-green · SDK-only GREEN D70: 32 tests, workspace/tool analyze, format/diff PASS. Pending production manifest rejected exit 1. External R/F/SP and product/hardware acceptance unaccepted; no production-ready claim. findings/P7.7-completion.md |
| 2026-09-28 | codex | plan-close · closed-green · SDK-only GREEN D71 по прямому owner instruction: 48 tests; analyze/deps/format PASS. External acceptance DEFERRED. Новый Task invocation/route/admission не заявлен. findings/P7.8-completion.md |
| 2026-09-28 | gpt-6-astra/high | plan-design · no-op · Design finalized; execution has not started. |
| 2026-09-28 | gpt-6-astra/xhigh | plan-audit · audit-green · GREEN D72: 8 phases/64 items/49 admissions; 47 log hashes match; five verified legacy label exceptions. N1: P8.1 Inputs/Files need normalization before separate repeat admission. findings/2026-09-28-design-audit-D72.md. Product unchanged; successor not executed. |
| 2026-09-28 | gpt-6-astra/high | plan-design · no-op · Design finalized; execution has not started. |
| 2026-09-28 | gpt-6-astra/xhigh | plan-audit · audit-green · GREEN N1/D73: 8 phases/64 contracts/49 slots; P8.1 dry PASS; verified D72 reuse, five legacy labels. findings/2026-09-28-design-audit-P81-repeat.md. Product/spec/history unchanged. Next: parent P8.1 implementation/high, attempt=2; not started by audit. |
| 2026-09-28 | gpt-6-sol/high | plan-run · in-progress · — |
| 2026-09-28 | gpt-6-sol/high | plan-run · closed-green · Повтор D75: фактура 2026-09-28, 30 pins, primary evidence и D76. История P8/2026-07-27 сохранена. Task 0.25.1. write-site: pre_mutation: allow · pre_final: allow |
| 2026-09-28 | gpt-6-sol/high | plan-run · no-op · write-site: pre_mutation: allow · pre_final: allow |
| 2026-09-28 | gpt-6-astra/high | plan-design · no-op · Design finalized; execution has not started. |
| 2026-09-28 | gpt-6-astra/xhigh | plan-audit · audit-green · GREEN D77: 9 phases/67 contracts/52 admissions; D72 five exceptions and 47 logs verified; runbook bound; P9 dry bundles/order PASS. findings/2026-09-28-design-audit-P9.md. Product unchanged; next P9.1 Sol/high in owner-requested new session. |
| 2026-09-28 | codex-gpt-6-sol | plan-run · in-progress · — |
| 2026-09-28 | gpt-6-sol/high | plan-run · closed-green · 64 IDs проверены; F001–F010 fixed; binding runbook, affected rechecks и H10 PASS. D78 принят владельцем. Внешние gates pending. write-site: pre_mutation: allow · pre_final: allow |
| 2026-09-28 | gpt-6-sol/high | plan-run · no-op · Уточнение формата Completion Notes: коды из actual native validation.json вынесены в отдельную строку; terminal/status/run не изменяются.
write-site: pre_mutation: allow · pre_final: allow |
| 2026-09-28 | codex | plan-run · in-progress · — |
| 2026-09-28 | gpt-6-sol/high | plan-run · closed-green · Independent native Grok/high covered 64 IDs; G-2 fixed and Grok rechecked; G-5 comments fixed. Binding runbook PASS. External gates pending.
write-site: pre_mutation: allow · pre_final: allow |
| 2026-09-28 | gpt-6-sol/high | plan-run · in-progress · — |
| 2026-09-28 | gpt-6-sol/high | plan-run · closed-green · note сокращена; полный текст: journal.jsonl:199 |
| 2026-09-28 | gpt-6-sol/high | plan-run · closed-green · note сокращена; полный текст: journal.jsonl:200 |
| 2026-09-28 | Codex/owner-request | plan-close · closed-green · Прямой запрос владельца: архивировать план, исключить локальные файлы из Git, создать коммиты и push. Natural-language maintenance; Task route не подменяется. 67 items / 9 phases terminal verified before move; SDK-only scope unchanged; root contract migrated to docs. |

## Owner Gates

- P1.3: known deviation
- P1.5: known deviation
- P7.4: known deviation
