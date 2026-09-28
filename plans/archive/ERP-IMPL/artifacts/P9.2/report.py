"""Render root reconciliation without rewriting the independent provider reports."""
from pathlib import Path
import json

ROOT = Path(__file__).resolve().parents[4]
OUT = Path(__file__).resolve().parent

checks = ['workspace-resolve', 'lane-generate', 'lane-format', 'lane-analyze', 'lane-deps-check',
          'lane-test-unit', 'lane-test-sqlite', 'lane-test-pg', 'lane-test-property', 'lane-golden-tax']
assert all(json.loads((OUT / (name + '.json')).read_text())['exit_code'] == 0 for name in checks)
coverage = json.loads((OUT / 'coverage.json').read_text())
recheck = json.loads((OUT / 'grok-recheck.json').read_text())
assert recheck['material_unresolved_defects'] == [] and recheck['verdict'] == 'PASS'
baseline = json.loads((OUT / 'baseline.json').read_text())
report = '''# P9.2 — независимый Grok-аудит SDK P1–P8, исправления Sol и delta recheck

Дата: 2026-09-28. Task root — provider-attested Codex `gpt-6-sol/high`,
thread `01a0e947-ca16-78e2-884c-121bc525d5e6`, run
`3455940016acb73ccd455e2c9093aee60ddcb346df022776cb1a612890c0bc5f`.
Reviewer — native Cursor `grok-4.7-high`, session
`0fca62e0-50c1-4178-a43f-37e7ad8b725e`. Первичный аудит и его продолжения
исполнялись `--mode ask`, отдельно от Sol P9.1. До окончания first-pass coverage
Grok не читал Sol findings/coverage/fixes/validation; native tool calls — только
Read/Grep/Glob. CLI version, argv, request/response/session metadata и hashes
сохранены в `artifacts/P9.2/grok*-{request,response,proof,capture}.json`.
Модель ответа подтверждена provider-owned assistant metadata Cursor, не только argv.

Все **64 historical ID** имеют отдельную строку corrected independent coverage,
связь с настоящим immutable spec, SHA и corroborating native read/search operations.
Grok выполнял статический аудит; runtime PASS ниже — выполненные команды root.
Carrier SHA не означает чтение каждой строки: offsets, limits, H/M confidence и
ограничения reviewer сохранены в coverage.json и оригинальном ответе.

Первый ответ был неполным: P2 сгруппирована, часть carriers не открыта.
Продолжение неверно связало некоторые surfaces с ID. Root дал дословный map
первичных specs; Grok исправил registry и дочитал недостающие carriers. Это
продолжения одного первого аудита, не новые полные аудиты. Все исходные ответы
сохранены без правки. Ни initial incomplete, ни shifted table не выдаются за
принятую coverage. Во время first-pass product SHA inventory не изменился.
Grok использовал текст другой установки `/usr/lib/dart` 3.13.4; этот факт не
подменяет acceptance на bundled Dart 3.13.3.

## Findings и reconciliation

| ID | Исходный класс | Итог и evidence |
|:--|:--|:--|
| G-1 | Major | False positive, снят самим Grok. Native Dart 3.13.3 заворачивает max+1 в minInt64; Money бросает MoneyOverflowError с точным BigInt. M1–M9: 7 tests PASS, включая M7. Money не менялся. `money-repro`, `canonical-money-before/after`; согласуется с Sol P9.1. |
| G-2 | Minor | Новый дефект, отсутствовал в Sol F001–F010: tufCanonical допускал непарные surrogates, utf8.encode терял различие с U+FFFD. Red regression exit 1; теперь reject в values/keys до signing encode. Два regression tests и старый canonical test PASS. Valid surrogate pairs/U+FFFD/кириллица/quotes/backslash сохраняются. Grok delta recheck: confirmed/fixed. |
| G-3 | Observation | Не accepted defect: I1 балансирует functional amounts; finance-ledger.md прямо требует explicit balancing legs. Автоматическая раздача FX-остатка изменила бы принятый контракт. Grok согласился; finance не менялся. |
| G-4 | Nit | Исторический grep BEGIN IMMEDIATE охватывает separate telemetry sqlite writer, а не только temporal Drift path. Ограничение documented; authored specs и пять D72 exceptions не менялись. |
| G-5 | Nit | Комментарии CLI/MCP ещё ссылались на melos 7/custom_lint. Приведены к D39/D78 native graph; pins, deps, public API и metadata models не менялись. Format/analyze/deps/API PASS; Grok recheck closed. |

Новых material SDK defects в продолжениях/recheck нет. Raw Grok verdict:
**Material unresolved defects: empty.** Root воспроизвёл Money/TUF claims и сверил
остальные наблюдения с принятыми контрактами;
не принято новых exceptions/deferrals. В signature path исправлен malformed-input
reject; обход TUF threshold/raw SHA binding исходной находкой не утверждается.
`collision=false` в after-probe — отказ первой строки до сравнения, а не сравнение
двух успешных encodings; сохранение U+FFFD доказывает отдельный passing regression.

## Runtime acceptance

Flutter **3.47.3**, bundled Dart **3.13.3**, тот же SDK/lock graph D78.
Настоящий workspace locked resolve + generate/format/analyze/deps/unit/sqlite/pg/
property/golden выполнен заново после всех четырёх source/test/comment правок;
каждая команда exit 0. Analyze/format — 24 пакета, unit — 21 Dart + 3 Flutter,
SQLite/PG — по 5 tagged пакетов, property — 4, golden — tax на двух диалектах.
Generate выбирает 0 builders по принятому D78, это не test coverage.
Локальный PG fixture доступен; PG lane не пропущен. Два vendor/hardware skips
в fiscal остаются отдельными external limitations, synthetic ABI их не принимает.

Дополнительные проверки: lint + настоящая negative canary, native/Wasm 1000-case
parity/dart2js reject, corrupt amount/trace golden rejection, все 17 tax lanes,
shrinking, IT8 emulator, resolver benchmark, reporting 5 runs, token regeneration,
четыре pending external verifier refusals. Их source/log hashes и затронутые
rechecks связаны в verification.json. Reporting P95 median **16.655 ms** < 200 ms;
resolver p99 **1.409–1.534 ms** < 10 ms — synthetic/warm SDK benchmarks, не production SLO.
API checker PASS. Actionlint PASS; remote GitHub и shellcheck не утверждаются.
H10 critical coverage из P9.1 reuse только по неизменённым critical lib/test inputs,
SDK и raw passing profile hashes; нет нового измерения или снижения thresholds.

Native Task 0.25.2: current design GREEN fingerprint/runbook unchanged;
fresh views/dry P9.3 bundle, ровно пять D72 historical lint exceptions и прежний
prose-path warning, новых ошибок нет. Штатные write-site/terminal/delivery
receipts сохраняются отдельно. P9.3 этой работой не выполняется.

## Сохранение и пределы

Baseline HEAD `BASELINE_HEAD`, **BASELINE_FILES** regular file hashes и исходный
staged/unstaged/untracked status. Чужие исходники, canon/Layout, historical reports
и journal prefix сохранены; root axioma_utils owner delta остаётся unstaged.
Свои четыре product paths и evidence выделены отдельно. Generated views принадлежат
native Task; provider runtime log не product edit. Без reset/clean/stash чужого дерева.

Первичная owner-команда исторических P8.2–P8.6 остаётся unverified; её не
реконструировали. Historical PoC/research/provider text не является новой runtime
приёмкой. D64/D67/D68/D70/D71, OQ-3, production/product/publisher/hardware и
platform outcomes остаются pending у своих owners. Предыдущий analyzer SIGBUS
incident не объявлен permanently fixed; текущий полный analyze PASS с parallelism 4.

## Coverage всех 64 ID

Полный первичный Grok текст — artifacts/P9.2/grok-corrected-coverage.md.
Ниже registry принятых specs; substantive static checks/confidence/paths/SHA и
нативные операции — coverage.json. Runtime checks проверены отдельно root.

| ID | Принятый item |
|:--|:--|
'''
report = report.replace('BASELINE_HEAD', baseline['head']).replace('BASELINE_FILES', str(len(baseline['file_sha256'])))
mapping = {e['item_id']: e for e in json.loads((OUT / 'coverage-map.json').read_text())['entries']}
for entry in coverage['entries']:
    title = mapping[entry['item_id']]['title'].split(' — ', 1)[-1].replace('|', '\\|')
    report += f"| {entry['item_id']} | {title} |\n"
(ROOT / 'plans/ERP-IMPL/findings/P9.2-grok-audit.md').write_text(report)
print(json.dumps({'report': 'P9.2-grok-audit.md', 'IDs': len(coverage['entries'])}))
