---
type: module-spec
project: AxiomaErpSdk
module: axioma_regcontent
layer: Tax
deps: [axioma_core, axioma_data, axioma_tax]
status: stub
created: 2026-07-07
updated: 2026-07-07
---

# axioma_regcontent

> [!warning] Stub — канон спеки в plans/erp
> Полная спецификация модуля живёт в дизайн-программе:
> [[01_Data_Model_and_Tax_Engine]] §4 (`05-Projects/03-Packages/AxiomaErpSdk/plans/erp/01_Data_Model_and_Tax_Engine.md`),
> решения D26–D27 и ADR-016 — [[00_MASTER_PLAN_V3|00 MASTER]] §3.2.
> Этот файл — навигационная заглушка vault-канона; не детализировать здесь.

**Ответственность:** модуль №15 (слой Tax) — клиентская сторона регуляторного контент-пакета `.atcp`: подписанный (TUF) ZIP чистых ДАННЫХ (правила/справочники/golden-тесты/провенанс), никогда кода.

Пайплайн применения: verify (подпись TUF) → schema-валидация → dry-run → транзакционное применение через TemporalRepository → golden-прогон → реестр `regc_*`.

- Version lane `contentPackVersion` (D34, амендмент ADR-009).
- Rollback — только supersedes-пакетом.
- Air-gapped импорт файлом для standalone / on-prem / AiResto; баннер staleness «старше N дней».
- `jurisdiction` — first-class поле пакета, TUF-каналы per-страна (D44/ADR-058, [[00_MASTER_PLAN_V3|00 MASTER]] §3.2).

**Издатель контента** — отдельный облачный продукт «Regulatory Cloud» (Этап X, D27): Law Watch Agent, human-in-the-loop, threshold-подпись — вне клиентского SDK и вне этого модуля.

Эпик реализации: RC — [[00_MASTER_PLAN_V3|00 MASTER]] §8, Этап 1.5/X.
