---
title: "08 — Reporting & Semantic Layer: report-engine как семантический слой Axioma"
project: Axioma (AxiomaErpSdk / AiFina / AiResto / Regulatory Cloud)
type: design-spec
status: reviewed (RV-9 2026-07-08, правки внесены; F-08 2026-07-07 — создана; research U9 ✅ Perplexity LIVE + adversarial)
created: 2026-07-07
inputs: [00_MASTER_PLAN_V3, 01_Data_Model_and_Tax_Engine, 02_Codebase_Architecture, 04_UI_Shell_and_Interface, 05_Design_System, 07_Internationalization, U9_semantic_layers, U3_owner_first_ux]
tags: [axioma, reporting, semantic-layer, metric-store, lookml-analog, rpt-schema, statutory, multi-currency, drill, mcp-metrics, bi-in-erp]
---

# 08. Reporting & Semantic Layer

> **Назначение.** Самодостаточный канон отчётного контура Axioma: **report-engine как
> семантический слой** (аналог LookML/Cube/dbt-metrics) — централизованные определения метрик,
> через которые ходят И человеческий drill (04 INV-DRILL-1), И MCP-tool AI-агента (04 §7, U3) —
> **один контракт, не два кодовых пути**. Определяет: модель определений (semantic model / metric /
> dimension), единый Semantic Query Contract, `rpt_*`-схему (флеш 01 §6.2), разделение
> «конструктор отчётов vs statutory-отчёты контентом» (суб-пакет country pack — 07 §2.1), экспорт
> (адаптер 05 §2.2), мультивалютные отчёты (functional currency — 07 §3). Документ достаточен для
> генерации ТЗ реализации **без чтения переписки**.
>
> **Место в каноне.** Подчиняется `00_MASTER_PLAN_V3.md` (решения, борды, инварианты §3.4) и
> опирается на: `01` (схема `fin_*`/`rpt_*`, инвариант I1 Σд=Σк по `base_amount_minor`), `02`
> (топология — report-engine живёт в `axioma_data`, §2.4.5; lint `axioma_no_raw_sql`), `04` §7
> (INV-DRILL-1, INV-REPORT-1, MCP-кит), `05` §2.2/§4.4 (export-адаптер, dataviz-токены), `07` §2.1/§3
> (country pack, IAS 21 functional currency). Спорные развилки — §11; новые ADR — §12; ретро-дельты
> в 00–05 — §10 (нормативный канон, в доках-целях — маркеры сюда).
>
> **Research-грунт.** `research/U9_semantic_layers.md` (5 запросов Perplexity LIVE 2026-07-07,
> включая adversarial-пасс failure-modes) + `U3_owner_first_ux`. Внешние факты — из U9 с
> источником; `[UNVERIFIED]` — в реестр 00 §12.3.

---

## 0. TL;DR

1. **Report-engine = семантический слой, а не «конструктор SQL».** Метрики определены ОДИН раз
   (governed), потребители (drill, MCP-tool, экспорт) выбирают из сертифицированного каталога —
   не пишут запрос. Это core-инфраструктура для AI, не удобство BI (U9 §0, §4).
2. **Один контракт (INV-DRILL-1 реализован).** `SemanticQuery { describe · validate · run }` —
   интерфейс, экспортируемый report-engine из `axioma_data`. Human-drill (`axioma_ui`) и
   MCP-metric-tool (`axioma_mcp`) — ДВА клиента ОДНОГО контракта. Права AI ⊆ прав инициатора
   (06/ADR-010). RV-9: governance двухступенчатый — сперва runtime `can()` по требуемым abilities
   (effect + obligations, deny-by-default), затем RLS-компилируемое подмножество предикатов
   инжектится в WHERE (06 §6.4); некомпилируемое остаётся runtime. Гарантия INV-SEM-2 — ОБЩИЙ
   кодовый путь, не «идентичный предикат между каналами».
3. **Governed core, без halo.** Существующий lint `axioma_no_raw_sql` (02, ADR-006) запрещает
   raw-SQL вне `axioma_data/lib/src/`; RV-9: его одного мало — экспортируемые read-API
   репозиториев/проекций достижимы без raw-SQL, поэтому + новый custom-lint: `axioma_ui`/`axioma_mcp`
   не импортируют repository/projection-read-API для аналитики (только `SemanticQuery`) — вместе
   это INV-SEM-1. «Единственный источник истины» держится тем, что обходному пути некуда деться
   (U9 §5 F-a — миф SSOT снят структурно).
4. **Два слоя отчётности (U9 §3).** (a) **statutory** — GL-driven, шаблоны-контент, суб-пакет
   country pack `l10n_xx_reports` (07 §2.1, ADR-058); НЕ конструктор. (b) **ad-hoc конструктор** —
   metadata-driven над семантическим слоем; читает уже посчитанные балансы, НЕ переизобретает
   учётную логику. Мера тегирована `currency_role` + `statutory_safe`.
5. **Мультивалюта на functional-currency (07 §3).** Отчёт меряет в `base_amount_minor` (functional,
   инвариант I1); transaction currency сохраняется; presentation currency = отчётный слой,
   **deferred v2+** (07 §3.1). Closing-курс — только переоценка/`fin_fx_revaluation`, НЕ real-time
   (07 §3.4).
6. **Offline-first без warehouse (U9 §6).** Семантический слой компилирует governed-метрики → SQL
   над Drift/SQLite напрямую (запиннутый стек), hot-агрегаты — материализованные `rpt_rollup`
   (disposable P5). DuckDB — опц. OLAP-ускоритель, **[UNVERIFIED]/deferred** (UV-4), НЕ в критпути.
7. **Типы метрик first-class:** simple/cumulative/ratio/derived — в реестре, НЕ в layout отчёта
   (LookML-урок U9 §5 F-i — иначе period-over-period и маржа невоспроизводимы).
8. **`rpt_*`-схема DoD-safe.** Определения метрик = контент (append, seeded country-pack/модулями);
   run — append-only снапшот; rollup — disposable. Ни одна `rpt_*` не несущая (журнал/документы/
   party) → T1→T2 без миграций несущих таблиц (07 §10.4).

---

## 1. Принципы отчётного контура

| # | Принцип | Основание |
|:--|:--|:--|
| RP1 | **Semantic-first.** Метрика определена один раз; каждый потребитель запрашивает семантический контракт, не сырьё. | U9 §0/§1 (semantic-first pattern); 04 §7 |
| RP2 | **Один контракт для человека и AI.** Drill = свойство биндинга к метрике семантического слоя, не виджета (INV-DRILL-1); MCP-tool получает тот же каталог. | 04 §7 (line 514/528); U9 §4 |
| RP3 | **Governed core, halo некуда деться.** Аналитический SQL — только внутри report-engine (`axioma_no_raw_sql`); нет raw-query API наружу. | 02 ADR-006; U9 §5 F-a |
| RP4 | **Двухступенчатый governance (RV-9).** (a) runtime `can()` по требуемым abilities → effect + obligations (deny-by-default); (b) RLS-компилируемое подмножество PDP (tenant-isolation + row/column-предикаты) инжектится в WHERE ДО исполнения, не пост-фильтром. Некомпилируемое (amount-limits с subject-attrs, ai_tier, channel-гейты, obligations) — только runtime. | 06 §6.4/§5.2; U9 §4 |
| RP5 | **Statutory ≠ ad-hoc.** Учётная логика (переоценка/закрытие/консолидация) — в statutory-слое-контенте; конструктор её потребляет, не пересчитывает. | U9 §3; 07 §2.1 |
| RP6 | **Валюта — размерность с ролями.** Не множитель. Мера тегирована currency_role; трансляция по policy (spot/closing/average), конверсия один раз при постинге. | 07 §3; U9 §3/§0.5 |
| RP7 | **Воспроизводимость (report-as-of).** run пинит версию определения + версии метрик + `knowledge_at`; regeneration прошлого периода по правилам его периода. RV-9: `run(as_of)` применяет `posted_at ≤ as_of` поверх диапазона `occurred_on` — иначе ретро-корректировка (01 §3.9 posted_at) меняет запиненный отчёт. | 01 §6.2/§3.9 п.5; U9 §6 |
| RP8 | **Метрика — версионируемый код-ассет.** version + owner + провенанс; правка = новая версия. Против semantic debt (U9 §5 F-b). | U9 §5 |
| RP9 | **Объяснимость встроена.** `run` возвращает explanation-data (семантические объекты; RV-9: компилированный SQL — только server-side в `rpt_run`, не caller'у) — вход для explain (P10, Фаза 09) и audit. | U9 §4; 04 §7 anomaly-card |
| RP10 | **Offline-first, в запиннутом стеке.** SQL над Drift/SQLite; rollup-материализация для перфа; второй движок (DuckDB) — опция, не зависимость. | U9 §6; 00 Stack Lockfile |

---

## 2. Архитектура: где живёт report-engine

### 2.1 Решение — сублой в `axioma_data`, НЕ новый модуль

Report-engine — **семантический сублой внутри `axioma_data`** (`packages/axioma_data/lib/src/
reporting/`), рядом с `projections/projection_builder.dart` (P5). **Модуль НЕ новый — 16 пакетов
остаются 16** (D49/ADR-063). Обоснование:

- Семантический слой = read-model/projection-концерн; `axioma_data` уже владеет проекциями (P3/P5,
  02 §2.4.5) и `rpt_*`-схемой (01 §6.2 — таблицы уже в data-слое).
- Существующий lint `axioma_no_raw_sql` (ADR-006) уже запирает весь raw-SQL в
  `packages/axioma_data/lib/src/` → raw-SQL-обход закрыт. RV-9: но экспортируемые read-API
  репозиториев/проекций `axioma_data` достижимы из `axioma_ui`/`axioma_mcp` БЕЗ raw-SQL → INV-SEM-1
  требует ещё custom-lint «axioma_ui/axioma_mcp не импортируют repository/projection-read-API для
  аналитики (только `SemanticQuery`)» — эпик tools/D (IT-3), держатель в 00 §12.2.
- `axioma_data` ниже `axioma_ui`/`axioma_mcp` по графу §3.1 (02) → оба потребителя могут зависеть
  от экспортируемого интерфейса вниз, без инверсии слоёв и цикла.
- Отклонённая альтернатива «`axioma_report` = модуль #17» (§11 F-08.1): бамп 16→17 — wide-blast
  (правки §4.1/§4.2/D30/Фаза-0-0.3/02/03), не оправдан для projection-концерна (Rule of Three не
  сработал: один потребитель-класс метрик, не три независимых).

### 2.2 Экспортируемый контракт и швы

Report-engine экспортирует из `axioma_data` **интерфейс `SemanticQuery`** (§4) + реестр метрик.
Швы (пакет вызывает интерфейс/грань, не наоборот — паттерн грани `Authz` из 06 §5.1):

```
                       ┌───────────────── axioma_ui (drill: INV-DRILL-1)
                       │                   catalog/export → AxExportAdapter (05 §2.2)
 axioma_data ──────────┤
  └ reporting/         └───────────────── axioma_mcp (metric-tool: list/describe/validate/run — U3)
     ├ metric_registry        (оба — КЛИЕНТЫ одного SemanticQuery-контракта)
     ├ query_compiler ──→ Authz-грань (06): runtime can() + RLS-подмножество в WHERE (INV-SEM-2, RV-9)
     ├ rpt_schema (SchemaModule)          finance-баланс: base_amount_minor (01 §2.4, I1)
     └ rollup_builder (disposable P5)
```

- **Никакого нового contract-пакета:** `SemanticQuery` — обычный экспортируемый интерфейс
  `axioma_data` (как `ProjectionBuilder`, `TemporalRepository`). Contracts/ остаётся 5 (RV-8).
- **PDP двухступенчато (RV-9):** `run()` сперва зовёт runtime `can(subject, action, resource,
  context)` по всем требуемым abilities метрики → effect + obligations (deny-by-default); затем
  `query_compiler` инжектит RLS-компилируемое подмножество (tenant-isolation + row/column-предикаты,
  06 §6.4) в WHERE metric-SQL. Некомпилируемые предикаты (amount-limits/ai_tier/channel) остаются
  runtime. Human-drill и MCP идут ОДНИМ кодовым путём; при разных context (channel/actor_kind/
  ai_tier) решения легитимно различаются.
- **Финанс:** report-engine читает `fin_balance_projection`/`fin_journal_line` по
  `base_amount_minor` (functional, I1) — НЕ пересчитывает FX (RP5).

### 2.3 Три контура деплоя (04 §2)

Report-engine контур-агностичен (модуль не видит `DeployProfile` — 04 §2.3). Отличия — через
capabilities/runtime-state (04 §2.1), не `if(deployMode)`:

| Контур | Что | Гейт |
|:--|:--|:--|
| **standalone** | полный семантический слой + конструктор + rollup локально; экспорт CSV и печать через ОС; PDF/XLSX — отдельная OSS-реализация по D43 | `usageAnalytics`/лицензия |
| **local server** | то же + мультиюзер-доступ к общим определениям | `usageAnalytics` |
| **cloud** | + per-org общие метрики; presentation-currency-консолидация (v2+); опц. warehouse/DuckDB за той же семантической границей | `usageAnalytics` + `hostedBilling` |

`usageAnalytics` — entitlementCap (04 §2.1, per-org план); резолвится после S5. AI-Tier-3
metric-tool — entitlement-gated (04 §2.1, 06). Семантическая граница абстрагирует `base_relation` →
cloud-контур позже подставляет warehouse/DuckDB без изменения определений метрик (U9 §6).

---

## 3. Семантический слой: модель определений

Канон-референс — dbt MetricFlow (U9 §2). Два объекта: **semantic model** и **metric**; плюс
**dimension**. Хранятся как **контент** (не хардкод) — country-pack и модули добавляют декларативно
через `contributes.reports`/`contributes.metrics` манифеста (02 `axioma_module_api`).

### 3.1 Semantic model

Бизнес-гранулярное представление (факт/справочник) — узел семантического графа.

| Часть | Смысл | У нас |
|:--|:--|:--|
| **base_relation** | таблица/проекция-источник | `fin_balance_projection`, `fin_journal_line`, `doc_document`, … |
| **entities** | бизнес-ключи для джойнов | `org_id`, `account_version_id`, `party_id`, `article_id`, `direction_id` |
| **primary_time_dim** | ось периода | `occurred_on` (01 §2.4 — отчётный срез); RV-9: модели над append-only-леджерами ОБЯЗАНЫ экспонировать и transaction-time (`posted_at`/`recorded_at`) как dimension — вход report-as-of (RP7) |
| **measures** | агрегируемые числовые поля + тип агрегации | `sum(base_amount_minor)`, `count(*)` |
| **dimensions** | атрибуты среза | `account_version_id`, `party_id`, `occurred_on@{day,month,quarter,fy}` |

Entities образуют граф → компилятор планирует multi-hop джойны по ОДНОМУ join-path для всех
потребителей (начало governance, U9 §2). Fiscal-calendar — таблицами (`ref_production_calendar` +
`ref_working_week`, 01/07), НЕ ad-hoc date-math (U9 §6).

### 3.2 Metric — типы (first-class, НЕ table-calc)

| Тип | Определение | Пример | Правило |
|:--|:--|:--|:--|
| **simple** | одна measure + агрегация + опц. фильтр | `revenue = sum(base_amount_minor) filter side=credit ∧ account.kind=income` | базовый |
| **cumulative** | накопление по временнóму окну | `cash_ytd` (running total) | `window_spec` (тип окна + time_dim); движок держит windowing |
| **ratio** | numerator / denominator (метрики/measures) | `gross_margin = gross_profit / revenue` | `numerator_metric_id`/`denominator_metric_id`; консистентен по гранулярностям |
| **derived** | выражение над другими метриками | `net_revenue = revenue − refunds` | `rpt_metric_dependency`; движок резолвит зависимости |

**Инвариант INV-SEM-5:** cumulative/ratio/derived — типы В РЕЕСТРЕ, запрещены агрегатные выражения
в layout отчёта (LookML-урок U9 §5 F-i — иначе period-over-period нельзя переиспользовать и
воспроизвести).

### 3.3 Атрибуты меры (governance-теги)

Каждая `rpt_metric` несёт:
- **`currency_role`** ∈ {transaction, functional, presentation} — какую валютную роль меряет (§7).
  Для MVP функциональные метрики — `functional`; `presentation` — v2+ (07 §3.1).
- **`statutory_safe BOOL`** — можно ли использовать в statutory-отчёте (мера читает официальные
  посчитанные балансы, не пересчитывает FX/переоценку — RP5, U9 §3).
- **`version` + `owner` + `superseded_by_id`** — версионирование supersede-цепочкой (RP8,
  INV-SEM-3; RV-9: не valid-time — §5); правка определения = новая версия, старые run'ы пинят
  прежнюю (report-as-of).
- **`scope_semantics`** ∈ {org_wide, row_scoped} + опц. `row_scoped_allowed BOOL` (RV-9) —
  семантика охвата агрегата (§4): org_wide-агрегат при row-scoped visibility subject'а → deny с
  объяснением, не тихо отфильтрованный «орг-итог»; opt-in `row_scoped_allowed` → фильтрованный
  результат с обязательным индикатором «filtered/row-scoped».
- **`format_role`** — presentation-роль числа (money/quantity/percent), рендер через примитив
  `money(amountMinor, currency, formatLocale)` (05 Δ05-1), accounting-формат в финтаблицах.

### 3.4 DSL как контент, не код

Определения — строки `rpt_*`-таблиц (§5), сидятся SDK (базовый набор ядра) + country-pack + модули
(`contributes.metrics`). НЕ Dart-код (иначе метрика не контент → нельзя доставить пакетом, ADR-013
«UI-бандлы/определения — данные в БД/пакетах, не код»). Ядро владеет своими метриками, country-pack —
своими (чёткая authority против stewardship-bottleneck U9 §5 F-e). Число метрик ядра — десятки, не
тысячи; конструктор создаёт **derived-метрики над governed-базой**, НЕ новые сырые (против metric
sprawl U9 §5 F-f).

---

## 4. Единый Semantic Query Contract (реализация INV-DRILL-1)

**Центральный дизайн-объект фазы.** 04 §7 утверждает принцип («человеческий drill и MCP-tool ходят
через один контракт»), но контракт НЕ определяет — это greenfield фазы 08. Форма (U9 §4 — governed-
контракт, НЕ text-to-SQL):

```
interface SemanticQuery {
  describe()                         → Catalog { models[], metrics[], dimensions[], validCombos }
  validate(SemanticRequest)          → Ok | Reject { reason }   // до исполнения; в т.ч. «metric access denied» (RV-9)
  run(SemanticRequest, ActorContext) → Result { rows[], columns[]{…, masked}, explanation,
                                                appliedGovernance, obligations[] }
                                     | Reject { reason }        // RV-9: deny ≠ пустой результат
}

ActorContext = Subject + AuthzContext (06: channel, actor_kind, ai_tier, …)   // RV-9

SemanticRequest {
  metric_keys[]        // выбор из каталога, НЕ SQL
  group_by[]           // dimensions (+ time grain)
  filters[]            // одобренные операторы над dimensions
  time_range
  currency_role?       // §7; дефолт functional
  as_of?               // knowledge_at (report-as-of, RP7); RV-9: posted_at ≤ as_of + occurred_on-диапазон
}
```

### 4.1 Контрактные обязательства

| Метод | Обязательство | Инвариант |
|:--|:--|:--|
| **describe** | отдаёт РОВНО сертифицированный каталог (метрики/размерности/валидные комбинации); MCP-кит строится из ЭТОГО реестра (04 §6.5 — один source of truth) | INV-SEM-1 |
| **validate** | отклоняет неизвестную метрику / невалидный джойн / запрещённый фильтр / неоднозначный entity-scope — ДО исполнения (U9 §4); RV-9: + причина «metric access denied» (subject без полного набора abilities метрики) | INV-SEM-1 |
| **run** | RV-9: (a) runtime `can()` по требуемым abilities → effect + obligations (deny-by-default), затем (b) RLS-компилируемое подмножество row-scope в WHERE (06 §6.4); некомпилируемые предикаты — runtime; возвращает `explanation` (семантические объекты, БЕЗ raw SQL — INV-SEM-6) + `appliedGovernance` + `obligations[]`; deny → явный `Reject{reason}`, не пустые rows | INV-SEM-2, INV-SEM-6 |

**Governance-правила `run()` (RV-9):**

- **Metric → abilities.** Метрика требует ОБЪЕДИНЕНИЕ read-abilities по всем своим base_relations
  (напр. `fin.entry.read + doc.document.read + party.party.read`); у subject нет ЛЮБОЙ из них →
  deny (`Reject`), не частичный расчёт.
- **Aggregate vs row-scope.** `scope_semantics: org_wide | row_scoped` (§3.3): org_wide-агрегат при
  row-scoped visibility subject'а (напр. `created_by==self`) → DENY с объяснением — не тихо
  отфильтрованное число под видом орг-итога; opt-in `row_scoped_allowed: true` → фильтрованный
  результат + обязательный индикатор `appliedGovernance` «filtered/row-scoped» в UI/MCP-результате.
- **Obligations.** Метрика, касающаяся base_relation с sensitivity ≥ sensitive ⇒ obligation
  `auditRead` (06 §6.5) в `Result.obligations[]`; исполняет вызывающий PEP (`axioma_ui`/
  `axioma_mcp`) ДО выдачи данных — семантический путь не обходит `authz_read_audit`/INV-AZ-9.
- **Deny ≠ empty.** `run()` возвращает явный `Reject{reason}`, отличимый от пустого набора строк;
  агент никогда не получает 0 строк вместо deny (ложный «зарплата = 0»).
- **Column masking.** Компилятор применяет column-level masking в SELECT-проекции по
  ability+sensitivity (06 §3.3 — list-without-read маскирует значения; WHERE-инжект этого не умеет);
  метаданные колонок `Result` — `masked: bool`.
- **Mixed-currency.** Валидатор: агрегация над measure с `currency_role=transaction` ТРЕБУЕТ
  `currency` в group_by, иначе метрика non-additive/drill-only (запрет кросс-валютного сложения
  07 §3.3 распространяется на компилированный SQL).

### 4.2 Два клиента одного контракта

- **Human-drill (`axioma_ui`).** Drill = биндинг виджета к `metric_key` (INV-DRILL-1: свойство
  биндинга к метрике, не виджета). Путь `aggregate → rows → source-document`, односторонний:
  `run(metric)` → `run(metric, group_by=finer)` → `run` до `fin_journal_line`/`doc_document`. Экран
  `report` обязан иметь слот `narrative` над таблицами (INV-REPORT-1, 04 §7).
- **MCP-metric-tool (`axioma_mcp`).** Инструменты `list_metrics / describe_metric / validate_query /
  run_query` (U9 §4) — тонкая обёртка над `SemanticQuery`. Агент выбирает из каталога, НЕ пишет SQL;
  `run_query` под `ActorContext` инициатора → права AI ⊆ прав инициатора (ADR-010, INV-SEM-2).
  Схема БД остаётся за семантической границей — агенту table-level свобода недоступна (U9 §4).

**Один путь к данным.** Оба клиента вызывают ОДИН интерфейс; нет второго кодового пути, нет
расхождения «что drill показал vs что MCP вернул» (U9 §5 F-a снят). `explanation` из `run` — вход
для anomaly-card `{statement, driver_refs[], confidence, suggested_action, source_entries[]}` (04 §7)
и для explain-trace (P10, Фаза 09).

---

## 5. `rpt_*`-схема (флеш 01 §6.2; Δ01-8)

Флеш стабов 01 §6.2 (`rpt_definition (+lines, mappings)`, `rpt_run`) + новые семантические таблицы.
**Все — контент/снапшот/disposable, ни одной несущей** → DoD-safe (07 §10.4 carve-out). Ключи —
ULID (ADR-023). RV-9: определения метрик — операционный контент, НЕ битемпоральные регуляторные
данные: вместо 4 темпоральных колонок (01 §3.2) — supersede-цепочка `version + superseded_by_id`
для `rpt_semantic_model`/`rpt_metric`/`rpt_definition`; report-as-of гарантирован version-pinning
в `rpt_run`, не valid-time (колоночный состав выровнять в 01 §6.2 при следующем флеше). Маркер
в 01 → §10.

### 5.1 Семантический слой (новые — Δ01-8)

#### `rpt_semantic_model` — узел семантического графа (контент, версионируемый)
| Поле | Тип | Примечание |
|:--|:--|:--|
| `id` | ULID PK | |
| `model_key` | TEXT | `balance`, `journal`, `document`, … (уникален в версии) |
| `base_relation` | TEXT | имя проекции/таблицы-источника |
| `primary_time_dim` | TEXT | напр. `occurred_on` |
| `default_grouping` | JSON | дефолтные размерности |
| `owner` | TEXT | `core` / `pack:ru` / `module:<key>` |
| `version`, `superseded_by_id` | | RV-9: supersede-цепочка (не valid-time) |

#### `rpt_metric` — определение метрики (контент, версионируемый)
| Поле | Тип | Примечание |
|:--|:--|:--|
| `id` | ULID PK | |
| `metric_key` | TEXT | `revenue`, `gross_margin`, `cash_ytd` |
| `model_id` | FK → rpt_semantic_model | |
| `type` | ENUM | `simple\|cumulative\|ratio\|derived` |
| `expression` | TEXT | measure/агрегат (simple); выражение (derived) |
| `filter_expr` | TEXT NULL | опц. фильтр меры |
| `grain` | TEXT | базовая гранулярность |
| `currency_role` | ENUM **NOT NULL** | RV-9: MVP CHECK сужен до `transaction\|functional`; `presentation` добавляется в v2 (deferred/non-runnable — не должен сидиться сейчас); дефолт при создании — `functional`; статутори → `functional` (PF-1: было NULL — противоречило канону INV-SEM-4 «тегирована NOT NULL») |
| `statutory_safe` | BOOL | §3.3/RP5; RV-9: enforcement — expression-валидатор, не CHECK (§6.3) |
| `scope_semantics` | ENUM | RV-9: `org_wide\|row_scoped` (§3.3/§4) |
| `row_scoped_allowed` | BOOL | RV-9: opt-in фильтрованного результата для org_wide (§4) |
| `numerator_metric_id`, `denominator_metric_id` | FK NULL | ratio |
| `window_spec` | JSON NULL | cumulative (окно + time_dim) |
| `format_role` | TEXT | money/quantity/percent (05 Δ05-1) |
| `owner` | TEXT | authority |
| `version`, `superseded_by_id` | | RV-9: supersede-цепочка (INV-SEM-3; не valid-time) |

#### `rpt_dimension` — размерность среза (контент)
| Поле | Тип | Примечание |
|:--|:--|:--|
| `id` | ULID PK | |
| `dim_key` | TEXT | |
| `model_id` | FK → rpt_semantic_model | |
| `expr` | TEXT | выражение размерности |
| `kind` | ENUM | `time\|categorical` |
| `data_type` | TEXT | |
| `owner`, `version` | | |

#### `rpt_metric_dependency` — граф зависимостей derived-метрик
| Поле | Тип |
|:--|:--|
| `metric_id` | FK → rpt_metric |
| `depends_on_metric_id` | FK → rpt_metric |
| (PK = пара; RV-9: запрет циклов — проверка при регистрации метрики/pack-apply (как non-overlap `TemporalRepository`) + depth-guard в resolver'е; CI property-тест один не видит runtime-комбинации паков: pack A `m1=m2−x`, module B `m2=m1+y`) | |

### 5.2 Statutory / определения отчётов (флеш стабов 01 §6.2)

#### `rpt_definition` — † версионируемое определение отчёта (RV-9: supersede-цепочка `version + superseded_by_id`, не 4 темпоральные)
`report_key` (`pnl`, `cashflow`, `usn_kudir`, …) + строки отчёта; owner (`pack:ru` для statutory).
RV-9: только pack/statutory-контент (append/supersede, UPDATE/DELETE запрещены); пользовательские
сохранённые отчёты — в `rpt_saved_view` (§6.2).
#### `rpt_definition_line` — строка отчёта
| Поле | Тип | Примечание |
|:--|:--|:--|
| `id` | ULID PK | |
| `definition_id` | FK | |
| `line_no`, `parent_line_id` | | иерархия строк |
| `label_i18n` | JSON | locale-map (07 Δ01-7) |
| `sign` | ENUM | нормализация знака (U9 §6 signed-fact) |
| `metric_key` NULL / `aggregation` | | привязка строки к метрике семантического слоя |

#### `rpt_definition_mapping` — маппинг «счёт/статья → строка» с validity
| Поле | Тип | Примечание |
|:--|:--|:--|
| `definition_id`, `line_id` | FK | |
| `selector` | JSON | account_version/article/direction → строка |
| `valid_from`, `valid_to` | | резолв на период отчёта (01 §3.9 п.5) |

#### `rpt_saved_view` — пользовательский сохранённый отчёт (мутабельная; RV-9, Δ01-8-амендмент)
| Поле | Тип | Примечание |
|:--|:--|:--|
| `id` | ULID PK | |
| `org_id`, `owner_user_id` NULL | | владелец org/user |
| `title`, `layout` JSON | | выбор метрик/размерностей + layout + runtime-params + security-context |
| `created_at`, `updated_at` | | обычный CRUD — НЕ темпоральная (в отличие от pack-owned `rpt_definition`) |

### 5.3 Снапшот и кэш

#### `rpt_run` — снапшот сформированного отчёта (append-only; из 01 §6.2 + Δ01-8)
| Поле | Тип | Примечание |
|:--|:--|:--|
| `id`, `org_id`, `report_key` | | |
| `definition_version_id` | FK | пин версии определения |
| `metric_versions` | JSON | **пин версий использованных метрик** (report-as-of, INV-SEM-3); RV-9: ТРАНЗИТИВНОЕ замыкание по `rpt_metric_dependency` на момент run — derived пинит и версии своих суб-метрик |
| `period`, `params` JSON | | |
| `generated_at`, `knowledge_at` | | as-of (по чему считали) |
| `currency_role`, `presentation_currency` NULL, `fx_policy` | | §7 |
| `result_hash`, `payload_ref` | | «как подано» vs «как по текущим» = diff двух run |
| `compiled_sql` | TEXT | RV-9: полный компилированный SQL — server-side для audit/P10 (INV-SEM-6); caller'у НЕ отдаётся |

#### `rpt_rollup` — материализованный hot-агрегат (disposable P5, rebuildable)
| Поле | Тип | Примечание |
|:--|:--|:--|
| `id`, `metric_key`, `dims_hash`, `grain`, `period` | | ключ кэша |
| `value_minor`, `currency` | | |
| `watermark`, `built_at` | | инвалидация как `fin_balance_projection` (01, P5) |

Rollup — опция перфа (U9 §5 F-g / §6): materialized при медленном live-view; пересобираем из
журнала, балансу не подлежит (P5). Не обязателен для корректности.

---

## 6. Statutory vs конструктор (два слоя, один леджер)

Модель U9 §3 (SAP/Dynamics/Odoo/NetSuite): statutory и ad-hoc над ОДНИМ леджером; ad-hoc НЕ
переизобретает учётную логику.

### 6.1 Statutory-отчёты = контент суб-пакета country pack (ADR-065, амендмент ADR-058)

- Живут в **отдельном суб-пакете** country pack (`l10n_xx_reports`, Odoo-правило — 07 §2.1): другой
  цикл обновления, другой риск; едет по той же `(jurisdiction, channel)` version-lane + per-country
  TUF `stable/urgent` (07 §2.3); golden-прогон per-jurisdiction; независимый rollback (supersedes).
- Определение — `rpt_definition` (+lines +mapping), `report_key` ∈ {`pnl`, `cashflow`, `usn_kudir`,
  декларации}. Строки привязаны к `statutory_safe`-метрикам; маппинг «счёт → строка» с validity
  резолвится на период отчёта (01 §3.9 п.5, RP7).
- РАЗДЕЛЕНИЕ operating/statutory-mapping — по SAP-образцу; alternative-account-mapping в
  reporting-слое (07 §2.1, v2+).
- НЕ конструктор: statutory-структура фиксирована регулятором → шаблон-контент, не свободный запрос
  (U9 §3).

### 6.2 Ad-hoc конструктор = metadata-driven над семантическим слоем

- Сохранённый отчёт = «выбор метрик/размерностей + layout + runtime-params + security-context»
  (U9 §3) — RV-9: НЕ строки темпоральной pack-owned `rpt_definition` (там UPDATE/DELETE запрещены),
  а мутабельная `rpt_saved_view` (§5.2, owner=`org`/`user`); `rpt_definition` остаётся
  pack/statutory-темпоральной. Δ01-8-амендмент.
- Читает `statutory_safe`-меры (официальные балансы) для «официальных» чисел; analytical-only меры
  (бюджет/сценарий) могут пересчитывать трансляцию по другим ставкам — помечены НЕ statutory_safe.
- Конструктор порождает **derived-метрики над governed-базой**, не сырые (INV-SEM-5, против sprawl).
- Экран — архетип `report` (04 §3.1): слоты `narrative`(обяз.) · `params` · `chart` · `data-table`
  · `export`.

### 6.3 Консистентность двух слоёв (U9 §3)

Правило: statutory гоняет переоценку/консолидацию → результат в `fin_fx_revaluation`/балансы;
конструктор ЧИТАЕТ их для официальных мер. Каждая мера декларирует `currency_role` + `statutory_safe`
→ невозможно, чтобы ad-hoc-отчёт тихо обошёл учётную политику (U9 §3, F-h). Enforcement — RV-9:
expression-валидатор + контракт-тест (statutory_safe-метрика ссылается только на functional/
base-колонки, без fx_*/rate-функций) — SQL CHECK не валидирует free-text expression; CHECK
остаётся только для enum/NOT NULL.

---

## 7. Мультивалютные отчёты (functional currency — 07 §3)

### 7.1 Базлайн — functional currency

Отчёт меряет в **`base_amount_minor`** (functional currency org, `core_organization.
functional_currency` — 07 §3.1, Δ01-1); инвариант I1 (Σд=Σк) — по нему (01). Transaction currency
(`amount_minor`+`currency`) сохраняется на строке всегда → drill до документа показывает исходную
валюту. Конверсия — ОДИН раз при постинге (`exchange_rate_id`, 01 §2.4); отчёт выбирает колонку, НЕ
пересчитывает (RP5/RP6, U9 §3).

### 7.2 Роли валют и policy трансляции

| Роль | Носитель | В отчёте |
|:--|:--|:--|
| transaction | `fin_journal_line.currency` | drill-деталь; мера с `currency_role=transaction` (документ-нативные) |
| **functional** | `base_amount_minor` | **базлайн всех агрегатов** (MVP) |
| presentation | отчётный слой | **deferred v2+** (07 §3.1 — консолидация; presentation = reporting-роль) |

- `rate_type ∈ {spot, closing, average, historical}` (07 §3.2). **Closing — только отчётная
  переоценка** (`fin_fx_revaluation`, unrealized на отчётную дату, монетарные статьи); в real-time
  НЕ используется (07 §3.4 — устаревший closing занижает сумму, обход SoD). Отчёт, берущий closing,
  якорится на отчётную дату.
- Кросс-курсы — runtime-triangulation, не хранятся (07 §3.2).
- Presentation-currency-консолидация (несколько org в одну валюту группы) — **v2+**, за той же
  семантической границей (currency_role=presentation активируется без миграции — новые метрики-
  контент, DoD-safe).

### 7.3 Рендер (05 Δ05-1)

Числа отчёта/экспорта — примитив `money(amountMinor, currency, formatLocale)` (05 §7.2): decimals из
ISO 4217/`ref_currency` (не из locale), accounting-формат в финтаблицах, **ISO-код на значении при
mixed-currency** колонке (Δ05-1). Tabular figures в тултипах/колонках (05 §5).

---

## 8. Экспорт (адаптер 05 §2.2)

Экспорт отчёта — через существующий **`AxExportAdapter`** (05 §2.2,
`catalog/export/` → `adapters/export_own_csv.dart`; другой адаптер возможен лишь после
отдельного решения D43). Report-engine отдаёт нормализованный
табличный результат (`Result.rows` + метаданные колонок с `format_role`/`currency`); адаптер
рендерит. **Текущий OSS-контракт** (05 §2.1c, D43):

| Формат | Текущий OSS-бэкенд (`own_csv`) | Следующий шаг |
|:--|:--|:--|
| CSV | ✅ | контрактные тесты |
| печать через ОС | ✅ | платформенная проверка |
| PDF | ✗ | отдельная OSS-реализация и приёмка |
| XLSX | ✗ | отдельная OSS-реализация и приёмка |

- OSS-first = осознанное отсутствие PDF/Excel до собственной реализации (05 §2.3/D43; для
  финансового ERP — существенный gap, RAID-строка). Report-engine это НЕ решает — отдаёт результат;
  выбор бэкенда = DI-биндинг продуктового SDK (05 §2.2, D-04.7).
- **Chart** в отчёте — блок `chart` (04 §6.1) через `AxChartAdapter`, палитра `dataviz.*` (05 §4.4):
  различимость серий НЕ только цветом (маркер/паттерн/direct-label), обязательная текст-альтернатива
  (data-table-репрезентация, WCAG 1.1.1). Dashboard-геометрия — 12-кол, kpi-tile span 3/6/12, cap
  ≤24 виджета/страница (05 §6.1/§6.3).
- **Narrative** (INV-REPORT-1): экспорт отчёта включает narrative-блок (что·почему·проверить) над
  таблицами — иначе AXF-узел отчёта не валиден (04 §7).
- **Statutory-экспорт**: формат регулятора (напр. КУДиР) — из `rpt_definition` statutory-контента;
  PDF/печать обязательны для подачи → при OSS-first PDF остаётся релизным ограничением до
  отдельной реализации и валидации нормативных форм (RAID); Syncfusion не служит обходом D43.

---

## 9. Инварианты и спайки

### 9.1 Инварианты фазы (семейство INV-SEM-*, чтобы не путать с owner-first INV-REPORT-1)

| ID | Инвариант | Enforcement-якорь |
|:--|:--|:--|
| **INV-SEM-1** | Единственный путь к аналитике — `SemanticQuery`; конструктор и MCP-tool физически НЕ имеют raw-доступа к `fin_*`/`rpt_*` мимо metric-binding | Lint `axioma_no_raw_sql` (02 ADR-006): raw-SQL только в `axioma_data/lib/src/`; RV-9: + новый custom-lint — `axioma_ui`/`axioma_mcp` не импортируют repository/projection-read-API для аналитики (только `SemanticQuery`); lint — эпик tools/D (IT-3), держатель в 00 §12.2 |
| **INV-SEM-2** | RV-9: `run()` = (a) runtime `can()` по требуемым abilities → effect + obligations (deny-by-default), затем (b) RLS-компилируемое подмножество row-scope в WHERE (06 §6.4); некомпилируемые предикаты (amount-limits/ai_tier/channel) и obligations — runtime. Права AI ⊆ прав инициатора. Гарантия — ОБЩИЙ кодовый путь: один subject И один context (channel/actor_kind/ai_tier) → одно решение и один компилированный предикат для drill и MCP; при разных context решения легитимно различаются | `run()` обязан пройти Authz-грань (06 §6.4) до компиляции; property-тест «drill и MCP под одним subject+context → идентичное решение и предикат» |
| **INV-SEM-3** | Определение метрики версионируется; `rpt_run` пинит версии метрик (RV-9: транзитивное замыкание по `rpt_metric_dependency` на момент run) + `knowledge_at`; RV-9: `run(as_of)` применяет `posted_at ≤ as_of` поверх occurred_on-диапазона — иначе ретро-корректировка меняет запиненный отчёт | `rpt_run.metric_versions` (транзитивный пин) + `definition_version_id` + `result_hash`; regeneration-тест (01 §3.9 п.5) |
| **INV-SEM-4** | Мера тегирована `currency_role` (NOT NULL) + `statutory_safe`; statutory-отчёт читает только statutory_safe-меры | CHECK (enum/NOT NULL) на `rpt_metric`; RV-9: statutory_safe — expression-валидатор + контракт-тест (§6.3), не CHECK |
| **INV-SEM-5** | cumulative/ratio/derived — типы в реестре, НЕ агрегатные выражения в layout | layout-слой без агрегатов; lint/схема-валидатор определений |
| **INV-SEM-6** | RV-9: explanation двухуровневый — полный компилированный SQL персистится server-side (`rpt_run.compiled_sql`) для audit/P10; caller-facing `explanation` (агент/UI) = семантические объекты (metric/dimension keys, фильтры, applied-governance summary), БЕЗ raw SQL/имён таблиц (§4.2 — схема БД за семантической границей) | контракт-тест: `explanation` ≠ ∅ ∧ не содержит SQL/имён таблиц; SQL — только в `rpt_run` |

Enforcement — форма контракта/схемы + lint'ы (RV-9: включая custom-lint read-API), НЕ дублирующие
рантайм-проверки (стиль 04 §7); runtime `can()`/obligations — часть самого контракта `run()`
(06 §6.4), не дублёр инвариантов.
Семейство `INV-SEM-*` регистрируется в 00 §3.4 (§10).

### 9.2 Спайки (риск-первыми)

- **SP-17 Перф семантического слоя на SQLite** (`08 §5/§6`) — доказать: metric-запрос (агрегат +
  multi-hop джойн + RLS-предикат) P95 на прототипе «журнал 100k строк» (совмещаемо с SP-14); rollup-
  материализация + инвалидация по watermark; план запроса использует индекс на SQLite и PG (паритет
  диалектов). [UNVERIFIED U9 §7 — бенчмарки на реальных объёмах] — **зарегистрирован как UV-10
  в реестре 00 §12.3 (PF-1); держатель — этот спайк (IT-1); вход — volume-model (00 §12.2)**.
- **SP-18 Двухступенчатый governance в `run()`** (`08 §4/§9`) — RV-9: доказать: runtime `can()`
  (effect + obligations) + компиляция RLS-подмножества в WHERE дают идентичное решение и предикат
  для human-drill и MCP под одним subject И context (channel/actor_kind/ai_tier); при разных
  context (drill: channel=ui/tier 0 vs MCP: channel=mcp/actor=ai) решения легитимно расходятся —
  тест фиксирует ОБЩИЙ кодовый путь, не равенство предикатов между каналами; deny-by-default;
  deny → `Reject`, не пустые rows; паритет SQLite↔PG.

---

## 10. Ретро-дельты (НОРМАТИВНЫЙ канон; в доках-целях — маркеры сюда)

Конвенция как 07 §10: этот раздел — единственный канон намерения; при расхождении инлайн-текста в
целевом доке с ним — канон здесь. Дельты фазы 08 нумеруются `Δ08-*` (в целевые доки — маркеры).

### 10.1 Схема (01) — Δ01-8

| Δ | Правка |
|:--|:--|
| **Δ01-8** | Флеш стабов 01 §6.2: `rpt_definition` → (`rpt_definition` + `rpt_definition_line` + `rpt_definition_mapping`); `rpt_run` += `metric_versions JSON` (RV-9: транзитивный пин), `currency_role`, `presentation_currency NULL`, `fx_policy`, `compiled_sql` (RV-9). Новые семантические таблицы (контент/disposable): `rpt_semantic_model`, `rpt_metric`, `rpt_dimension`, `rpt_metric_dependency`, `rpt_rollup` (P5). RV-9-амендмент: + мутабельная `rpt_saved_view` (org/user-сохранённые отчёты — §5.2/§6.2); темпоральность определений — supersede-цепочка `version + superseded_by_id`, не 4 колонки (колоночный состав выровнять в 01 §6.2 при следующем флеше). Все — не несущие (каталог/снапшот/проекция) → DoD 07 §10.4 carve-out соблюдён. Канон — 08 §5. |

### 10.2 Топология кода (02) — Δ02-6

| Δ | Правка |
|:--|:--|
| **Δ02-6** | `axioma_data` §2.4.5 += сублой `reporting/` (semantic layer: `metric_registry`, `query_compiler`, `rollup_builder`, экспорт интерфейса `SemanticQuery`) — рядом с `projections/`. Модуль НЕ новый (16 остаётся 16, D49/ADR-063). `axioma_no_raw_sql` (ADR-006) — raw-SQL-якорь INV-SEM-1; RV-9: + новый custom-lint — запрет импорта repository/projection-read-API из `axioma_ui`/`axioma_mcp` для аналитики (только `SemanticQuery`); lint — эпик tools/D (IT-3), держатель в 00 §12.2. Потребители `axioma_ui`(drill)/`axioma_mcp`(metric-tool) зовут интерфейс `SemanticQuery` (не пакет — швов вниз по графу §3.1, цикла нет). Contracts/ остаётся 5 (нового contract-пакета нет). Канон — 08 §2/§4. |

### 10.3 UI/Design (04, 05) — маркеры-реализации

| Δ | Правка |
|:--|:--|
| **Δ04-2** | INV-DRILL-1 «один контракт» РЕАЛИЗОВАН: контракт = `SemanticQuery {describe·validate·run}` (08 §4); drill = биндинг к `metric_key`, MCP-tool = второй клиент того же интерфейса. 04 §7 текст не меняется (реализация, не правка) — маркер-указатель на 08 §4. |
| **Δ05-3** | Экспорт отчёта потребляет `AxExportAdapter` как есть (05 §2.2); report-engine отдаёт нормализованный результат с `format_role`/`currency` для рендера `money`-примитивом (Δ05-1). 05 не меняется — маркер-указатель. |

> Δ04-2/Δ05-3 — маркеры-реализации (целевые доки не меняются, ссылаются на 08). Δ01-8/Δ02-6 —
> нормативные правки: требуют инлайн-маркера в 01/02 (внесены этой фазой).

### 10.4 00 MASTER (обязательная часть фазы)

Внесены этой фазой в `00_MASTER_PLAN_V3.md`:
- **§2.3 фаза-таблица:** `08` вынесен из backlog-строки в собственную строку (статус
  draft-for-review).
- **§3.2 решения D49–D53** (см. §12 — маппинг на ADR).
- **§3.3 ADR-реестр:** указатель `ADR-063..067 — 08_… §12`; амендменты из 08 (ADR-058/ADR-010).
- **§3.4 реестр инвариантов:** группа «Reporting/Semantic» = `INV-SEM-1..6`, канон `08_… §9`.
- **§8 спайки:** SP-17, SP-18 (после SP-16/SP-UI-1).
- **§12.3 UNVERIFIED:** UV-4 (DuckDB Dart-FFI); RV-9: + UV-10 (перф семантического слоя на SQLite;
  держатель SP-17/IT-1).
- **§13 провенанс:** строка фазы 08.

### 10.5 Статус внесения
Δ01-8 ✅ инлайн 01 · Δ02-6 ✅ инлайн 02 · 00-дельты ✅ · Δ04-2/Δ05-3 = маркеры (целевые доки не
трогаются) · RUNBOOK F-08 ✅.

---

## 11. Обсуждение (развилки — закрыты решением, не вопросом)

- **F-08.1 — report-engine: модуль vs сублой.** Рассмотрено `axioma_report` #17. **Отклонено** →
  сублой в `axioma_data` (D49/ADR-063): projection-концерн, `axioma_data` уже владеет проекциями;
  бамп 16→17 — wide-blast без выгоды (Rule of Three не сработал). Плюс: `axioma_no_raw_sql` уже даёт
  raw-SQL-часть enforcement INV-SEM-1 бесплатно (RV-9: + custom-lint на read-API-импорты, §9).
- **F-08.2 — движок: SQL-над-Drift vs DuckDB.** DuckDB даёт колоночный перф, но вне запиннутого
  стека + Dart-FFI незрел 2026 (UV-4). **Решение:** SQL над Drift/SQLite + `rpt_rollup`-
  материализация (D53/ADR-067); DuckDB — опц. cloud-ускоритель за семантической границей, deferred.
- **F-08.3 — presentation currency.** Консолидация нескольких org в валюту группы. **Deferred v2+**
  (07 §3.1) — currency_role=presentation активируется добавлением метрик-контента (DoD-safe), без
  миграции. MVP функционально RUB/functional (07 §3.5).
- **F-08.4 — per-tenant кастомные метрики.** Напряжение «статичный governed-каталог vs per-org
  правки» (U9 §2 хвост). **Решение:** ядро/pack-метрики — governed-контент (authority); org/user —
  только derived-метрики над ними (owner=org/user), НЕ новые сырые (INV-SEM-5, против sprawl).

---

## 12. Новые ADR (проекты)

| ADR | Название | Решение | Блокирует |
|:--|:--|:--|:--|
| **ADR-063** | Report-Engine as Semantic Layer (in `axioma_data`) | report-engine = семантический сублой в `axioma_data`, НЕ новый модуль; метрика-как-контент; `axioma_no_raw_sql` + custom-lint read-API (RV-9) = enforcement governed-core | реализация reporting; §5 схема |
| **ADR-064** | One Semantic Query Contract | `SemanticQuery {describe·validate·run}` — единый контракт human-drill (INV-DRILL-1) + MCP-tool (U3); RV-9: governance двухступенчатый — runtime `can()` + RLS-подмножество в WHERE (06 §6.4); НЕ text-to-SQL | 04 §7 реализация; Фаза 09 (explain) |
| **ADR-065** | Statutory-as-content vs Ad-hoc-constructor | statutory = суб-пакет country pack `l10n_xx_reports` (контент, амендмент ADR-058); ad-hoc = конструктор над семантическим слоем; consistency `statutory_safe` | 07 §2.1; country-pack сборка |
| **ADR-066** | Multi-currency reporting baseline | отчёты на functional currency (I1/`base_amount_minor`); presentation — v2+; closing — reporting/reval-only (07 §3.4) | 07 §3; v2 консолидация |
| **ADR-067** | Metric-as-content + rollup materialization | определения — `rpt_*`-контент + версионирование; hot-агрегаты — `rpt_rollup` (P5); DuckDB deferred (UV-4) | §5 схема; SP-17 |

Амендменты существующих: **ADR-058** (+statutory report sub-package материализован — 08 §6.1);
**ADR-010** (+права AI-metric-tool ⊆ инициатора через двухступенчатый governance: runtime `can()` +
RLS-инжект, RV-9 — 08 §4). Регистрируются в 00 §3.3
приписыванием к указателю, не правкой оригинальных строк (конвенция 00).

## 13. Провенанс

| Блок | Основа |
|:--|:--|
| D49–D53, ADR-063..067, SP-17/18, INV-SEM-1..6, Δ01-8/Δ02-6 | `08_Reporting_Semantic_Layer.md` (Фаза 08); `research/U9_semantic_layers.md` (5 запросов Perplexity LIVE 2026-07-07 + adversarial failure-modes пасс); `U3_owner_first_ux`; anchor-факты — 01 §6.2/§2.4, 02 §2.4.5, 04 §7, 05 §2.2/§4.4, 07 §2.1/§3 |
| Единый контракт (§4) | 04 §7 (INV-DRILL-1 принцип) + U9 §4 (governed-контракт, Cube MCP 2026, Anthropic analytics stack) |
| Два слоя statutory/ad-hoc (§6) | U9 §3 (SAP MCA / Dynamics / Odoo `l10n_xx_reports` / NetSuite); 07 §2.1 |
| Мультивалюта (§7) | 07 §3 (IAS 21); U9 §3 (currency-roles) |
| Offline-без-warehouse (§2/§5) | U9 §6 (embedded OLAP, metric-as-metadata); 00 Stack Lockfile |
| Adversarial-защиты (§1/§9) | U9 §5 (failure-modes: SSOT-миф, semantic debt, sprawl, access-drift, lineage) → контр-меры INV-SEM-* |
