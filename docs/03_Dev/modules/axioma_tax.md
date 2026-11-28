---
type: module-spec
project: AxiomaErpSdk
module: axioma_tax
layer: Tax
deps: [axioma_core, axioma_data, axioma_events]
status: stub
created: 2026-07-07
updated: 2026-07-07
---

# axioma_tax

> [!warning] Stub — канон спеки в plans/erp
> Полная спецификация модуля живёт в дизайн-программе:
> [[01_Data_Model_and_Tax_Engine]] §3 (`05-Projects/03-Packages/AxiomaErpSdk/plans/erp/01_Data_Model_and_Tax_Engine.md`),
> решения D24–D25 и ADR-014 — [[00_MASTER_PLAN_V3|00 MASTER]] §3.2/§4.1.
> Этот файл — навигационная заглушка vault-канона; не детализировать здесь.

**Ответственность:** модуль №14 (слой Tax) — темпоральный налоговый движок. Позиция в графе: между [[axioma_data]] и [[axioma_finance]]; критический путь Этапа 1 — `utils → events → core → data → tax → finance`.

- Темпоральные сущности `tax_*`/`ref_*`: юрисдикции, правила, шкалы, налоговый календарь, накопители `tax_payer_state`.
- `TaxRuleResolver(date, jurisdiction, СНО, context) → правило из БД` — каскад юрисдикций, applicability, специфичность.
- Расчёт — чистая функция `calculate(ruleset, facts)` + evaluation trace (снапшот в документе); лёгкая битемпоральность (valid time + knowledge time).
- Rounding Contract: rounding per-rule, Decimal→Money.
- MCP-tool `explain_tax` (Tier 0) — рендер trace.

**Инвариант (D25):** ни один налоговый параметр не существует как enum/константа в Dart — rules-as-data; `VatRate`/`TaxSystem`-enum'ы упразднены. Чек [[AiResto]] и проводка [[AiFina]] считаются ОДНИМ движком (54-ФЗ при реформе НДС-2026).

**Отделён от `axioma_finance` (D24):** finance остаётся чистой двойной записью; фискализация AiResto использует движок без finance-зависимостей.

Эпик реализации: T (T1–T8) — [[00_MASTER_PLAN_V3|00 MASTER]] §8, Этап 1; предусловие — ADR-019 (Tax Scope). Спайки: SP-10, SP-11.
