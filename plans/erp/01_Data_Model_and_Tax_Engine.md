---
title: "01 — Модель данных экосистемы Axioma и темпоральный налоговый движок"
project: Axioma (AxiomaErpSdk / AiFina / AiResto)
type: design-spec
status: reviewed (RV-1 2026-07-07 — правки внесены: 2 blocker / 11 issue / 8 nit; RV-8 2026-07-07 — ключ курса +source, ref_working_week, Δ01-7-аннотации)
created: 2026-07-07
inputs: [R1_tax_model_rf, R2_temporal_db_patterns, R3_erp_data_models, R4_1c_analysis, R5_law_monitoring, R6_flutter_extensibility, R7_vault_canon_gaps, V1_tax_verification, V2_tech_verification, V3_completeness_gaps, axioma-master-plan, axioma-plan-v2]
tags: [axioma, data-schema, tax-engine, temporal, drift, sqlite, postgresql]
---

# 01. «Идеальная БД» экосистемы Axioma: модель данных + темпоральный налоговый движок

> **Назначение.** Самодостаточная спецификация логической модели данных AxiomaErpSdk и продуктов
> AiFina / AiResto: ядровые сущности, темпоральный налоговый движок (rule-as-data),
> регуляторный контент-пакет, расширяемость схемы, версионирование справочников,
> различия профилей деплоя. Документ рассчитан на реализацию **без чтения переписки** —
> все решения обоснованы внутри, спорные развилки вынесены в раздел «Обсуждение».
>
> **Совместимость с каноном.** Документ НЕ ломает ADR-001..012 (Dart Everywhere, Multi-Repo,
> Dual Backend, MCP-only AI, Finance Immutability, Plugin Isolation, Offline-First Sync,
> Money Type, Versioning, AI Tiers, FFI, AI Provider). Всё, что требует изменения канона,
> вынесено в §10 «Обсуждение» и §11 «Новые ADR».

> **⚠ Ретро-дельта Фазы 07 (Internationalization) → `07_Internationalization.md` §10.1 (Δ01-1..7).**
> Нормативные правки схемы до IT-0: `core_organization` +`country_jurisdiction_id`+`functional_currency`,
> −`inn/kpp`; реестры `party_identifier`/`party_industry_code` вместо колонок ИНН/КПП/ОГРН/ОКВЭД;
> `party_status.status_kind` → каталог-контент; `ref_production_calendar` +`jurisdiction_id`;
> `tax_tax.in_ens` → `attrs JSON`; `fin_journal_line.rub_amount_minor` → `base_amount_minor`;
> новая `ref_currency`; `ref_exchange_rate` → ключ `(from,to,rate_type,date,source)` (RV-8);
> +`ref_working_week` — рабочая неделя контентом (Δ01-4/RV-8); i18n `*_i18n`
> locale-map для name/label/title справочников. При расхождении текста ниже с 07 §10 — канон 07 §10.

> **⚠ Ретро-дельта Фазы 08 (Reporting & Semantic Layer) → `08_Reporting_Semantic_Layer.md` §10.1 (Δ01-8).**
> Флеш `rpt_*`-стабов §6.2 + семантический слой: `rpt_definition` → (`rpt_definition` +
> `rpt_definition_line` + `rpt_definition_mapping`); `rpt_run` += `metric_versions JSON`,
> `currency_role`, `presentation_currency NULL`, `fx_policy`; новые таблицы `rpt_semantic_model`,
> `rpt_metric`, `rpt_dimension`, `rpt_metric_dependency` (контент, версионируемые) и `rpt_rollup`
> (disposable P5). Все — не несущие (каталог/снапшот/проекция), DoD 07 §10.4 carve-out соблюдён.
> Канон схемы — 08 §5. При расхождении текста ниже с 08 §5 — канон 08 §5.
>
> **⚠ Ретро-дельта Фазы 09 (AI Orchestration UX) → `09_AI_Orchestration_UX.md` §11.1 (Δ01-9).**
> Новое append-only/audit-семейство `ai_*` (structured trace диалога, INV-ASSIST-7):
> `ai_conversation` (org_id, initiator_user_id, ui_language, started_at) · `ai_turn` (conversation_id,
> role, uttered_text, detected_language, tier_decisions JSON, created_at) · `ai_action_trace`
> (turn_id, tool_key, args_hash, plan_step, verdict, `authz_trace_ref` FK→`sys_audit_record`,
> `explanation_ref`, `override_reason` NULL, created_at). Все — **append-only, audit-class, ни одной
> несущей** → DoD 07 §10.4 carve-out. ULID PK (ADR-023). Канон — 09 §10/§4.2. При расхождении — 09.
>
> **⚠ Ретро-дельта Фазы 10 (Regulatory Cloud) → `10_Regulatory_Cloud.md` §12.1 (Δ01-10).**
> Клиентское семейство `regc_*` (§4.3) дополняется двумя **операционными** таблицами (не несущими, не
> audit-class): **`regc_tuf_state`** (`role` root/timestamp/snapshot/targets, `version INT`, `expires_at`,
> `raw_meta`, `verified_at`) — персист TUF-метаданных для rollback/freeze/replay-защиты через рестарт и
> офлайн (нет Dart-native TUF, R8 → ручная верификация); монотонный version-guard в app-логике (mutable
> current-state, не CHECK). **`regc_channel_subscription`** (`org_id` FK, `jurisdiction`, `channel`
> stable|urgent, `region_scope NULL`, `entitlement_ref NULL`) — на какие каналы подписан клиент. Обе —
> операционный конфиг (mutable допустимо; DoD 07 §10.4 carve-out — не несущие). ULID PK (ADR-023). Канон —
> 10 §3.4/§8. При расхождении — 10.
>
> **⚠ Ретро-дельта Фазы 11 (Onboarding & 1C Migration) → `11_Onboarding_1C_Migration.md` §10.1 (Δ01-11).**
> Семейство `imp_*` (staging §2.7 — `imp_batch`/`imp_row`/`doc_draft_entry` уже есть) дополняется
> **операционными** migration-таблицами (не несущие, mutable): **`imp_source`** (провенанс выгрузки:
> kind/source_instance/source_config/source_version/file_checksum/imported_at — INV-MIG-7); **`imp_identity_map`**
> (1С-GUID `external_id` → `internal_id ULID`, `matched_by`, `superseded_by_id` — INV-MIG-4/5);
> **`imp_account_map`** (контент-правила COA/субконто → `target_account_id`+`analytics_rule`); **`imp_reconciliation`**
> (`package`, `sum_debit_base`/`sum_credit_base`, `suspense_balance`, `parity_report`, `confirmed_by` —
> INV-MIG-3). Новый **`fin_account.kind='suspense'`** (virtual балансирующий счёт, аналог 1С-000). Новая
> `party_identifier_scheme`-запись **`1c.guid`** (source-scoped, контент, не дедуп-ключ — 07 §5). Все `imp_*`
> — операционный конфиг/staging (mutable; DoD 07 §10.4 carve-out). ULID PK (ADR-023). `fin_journal_entry.origin`
> уже несёт `'import'`. Канон — 11 §2/§4/§5/§6. При расхождении — 11.

> **⚠ Ретро-дельта Фазы 12 (Observability & SLO) → `12_Observability_SLO.md` §10.1 (Δ01-12).**
> (1) **Линковка аудита:** `sys_audit_record` и `authz_read_audit` (06 §2.2) += колонка **`correlation_id`**
> (W3C-traceparent-совм.) — один ключ соединяет write/read-аудит с telemetry-span (INV-OBS-1/5). (2) **Consent:**
> `sys_setting`-запись **`telemetry_opt_in`** (bool, per-инсталляция; дефолт off в standalone — 152-ФЗ, INV-OBS-4).
> (3) **Disposable-телеметрия `obs_*`** — **вне канонической бизнес-схемы**: отдельный bounded ring-buffer
> (SQLite-файл/сегменты, at-rest SQLCipher standalone; per-signal квоты, evict-oldest), **НЕ несущие, НЕ
> audit-class, mutable/disposable, не в бэкапе, не в mode-migration-паритете** (DoD 07 §10.4 carve-out, как
> `rpt_rollup` 08 / `regc_tuf_state` 10). Может жить в собственном файле вне Drift-схемы (SP-27 решает). Канон —
> 12 §2/§3/§8. При расхождении — 12.

> **⚠ Ретро-дельта Фазы 13 (Licensing & Billing) → `13_Licensing_Billing.md` §10.1 (Δ01-13).**
> Семейства **`lic_*`** (standalone/on-prem: `lic_license`, `lic_activation` — реестр выданных lease +
> fingerprint-биндинг) и **`bill_*`/`publisher_*`** (cloud: `bill_subscription`, `bill_invoice`,
> `bill_payment_method`, `usage_event`/`usage_rollup_daily`, `tenant_module_entitlement`,
> `publisher_settlement`/`publisher_payout_batch`) — **вне канонической темпоральной бизнес-схемы**:
> операционный конфиг + финпоток. Леджеры `usage_event`/`publisher_*`/`bill_invoice` — **append-only (I2)**;
> статусные FSM — mutable. Все ULID PK (ADR-023). **DoD 07 §10.4 carve-out** (не несущие, не в mode-migration-
> паритете), как `regc_*`/`obs_*`. Секреты (токены карт) — encrypted envelope. `bill_*`/`publisher_*` —
> cloud-only; `lic_*` — standalone/on-prem. Канон — 13 §8. При расхождении — 13.

---

## 1. Принципы модели данных

### 1.1 Десять принципов (нормативные)

| # | Принцип | Формулировка | Источник |
|:--|:---|:---|:---|
| P1 | **Rules-as-data** | Всё регуляторное поведение (ставки, пороги, льготы, дедлайны, коэффициенты) — записи в таблицах, не код. Изменение закона = доставка данных, не релиз SDK. Ни один налоговый параметр не существует как enum/константа в Dart | R1 §6.3, R4 §7 (боль 1С №2), R7 (a) |
| P2 | **Append-only прошлое** | Финансовые факты (проводки, документы, аудит) не мутируют. Исправление — только сторно/корректирующий документ (ADR-005). Каскадное «перепроведение задним числом» как класс отсутствует | ADR-005, R4 §3 |
| P3 | **Лёгкая битемпоральность регуляторных данных** | Налоговые правила и юрисдикции несут две оси: valid time (`valid_from`/`valid_to`, когда правило юридически действует) + knowledge time (`recorded_at`/`superseded_by_id`, когда система об этом узнала). Транзакционным данным вторая ось не нужна — её роль выполняет иммутабельность документа | R2 §2.3, R3 §7, обоснование в §3.2 |
| P4 | **Одна логическая модель, два физических диалекта** | Схема выражается в common-denominator подмножестве SQL (SQLite ∩ PostgreSQL) через Drift. Все инварианты enforce'ятся в repository-слое SDK; PG-специфичные constraints (RLS, EXCLUDE, триггеры) — только **дополнительная** страховка, никогда не единственная | ADR-003, R2 §1.4, R6 §7.3 |
| P5 | **Балансы = disposable-проекции** | Ни один агрегат (остаток, оборот, накопитель) не является первоисточником: всё деривируется из append-only журнала и может быть снесено и пересобрано. Материализация — оптимизация, не истина | R3 §4 (beancount), R4 §2.3 |
| P6 | **Глобально-уникальные PK** | Все PK — ULID (строка 26 симв., сортируемая по времени). Никаких autoincrement: слияние standalone-баз в сервер и офлайн-синк требуют бесконфликтных ключей | R6 §3.3 п.5, V3 D-3 |
| P7 | **Money = int minor units** | Суммы — `amount_minor BIGINT` + `currency CHAR(3)` (ADR-008). Ставки/курсы/коэффициенты — `*_nano BIGINT` (значение × 10⁹, прецедент `exchange_rate.rate_nano`). `double` запрещён линтером | ADR-008, R7 (a) «позитив» |
| P8 | **Расширение без ALTER ядра** | Плагины и пользователь расширяют схему через (а) JSON-колонку `ext` + реестр деклараций полей, (б) собственные таблицы в неймспейсе `plg_*` с независимой цепочкой миграций. Runtime-DDL на таблицах ядра запрещён | R2 §6, R3 §8 п.21–23, R6 §2.3 |
| P9 | **Контент ≠ код** | Регуляторный контент-пакет — подписанные ДАННЫЕ; он не содержит и не исполняет код ни при каких условиях. Страновые вычислительные особенности — только узкие плагин-хуки через AxiomaContext | R3 §8 п.5–6, R5 §4, ADR-006 |
| P10 | **Объяснимость by design** | Каждый расчёт налога сохраняет evaluation trace (версии правил, входы, шаги, ссылка на НПА). «Почему налог = X на дату D» отвечается из данных, не из повторного расчёта и не из LLM | R2 §4.2, V3 A-9 |

Дополнительно: **префикс таблицы = bounded context** (`fin_`, `tax_`, `doc_`, `party_`, `ref_`, `regc_`, `ext_`, `sys_`), а не тип таблицы; **конвенция интервалов** — `[valid_from, valid_to)`, `valid_to` эксклюзивный, `NULL` = открыт, флагов `is_current` нет (текущесть деривируется).

### 1.2 Анти-паттерны 1С и конкурентов, исключённые конструкцией

| Анти-паттерн | Кто | Чем заменён |
|:---|:---|:---|
| Изменение закона = релиз кода конфигурации | 1С | P1 + контент-пакеты (§4) |
| Перепроведение задним числом, «граница последовательности», ночные регламентные | 1С | P2: сторно-only, инкрементальный пересбор проекций |
| Периодический регистр: только «с даты», без «по дату», без юрисдикций, без knowledge time | 1С | Явные интервалы + иерархия юрисдикций + P3 |
| Лимит 5 субконто, реструктуризация при изменении аналитики | 1С | P8: `ext` + dimension-поля документа/проводки |
| Мутабельный налог, на который ссылаются проведённые документы (тихое изменение истории) | Odoo (#196816) | Версии правил + снапшот применённого расчёта в документе (§3.7) |
| Cancel+Amend — отмена GL-записей задним числом | ERPNext | P2 |
| Online-пересчёт отчётов по сырому леджеру O(N) | ERPNext | P5: материализованные проекции с декларируемой инвалидацией |
| 2-legged журнал с ограничением типов операций | Firefly III | Multi-leg двойная запись (§2.4; см. Обсуждение §10.4) |
| Nested set (lft/rgt) для деревьев справочников | ERPNext | Materialized path + темпоральные рёбра |
| Классический EAV как основное хранилище custom fields | — | P8 (JSON + реестр; см. Обсуждение §10.3) |

---

## 2. Ядровые сущности SDK

### 2.1 Обзор (ER-диаграмма ядра)

```mermaid
erDiagram
  CORE_ORGANIZATION ||--o{ CORE_MEMBERSHIP : ""
  CORE_USER ||--o{ CORE_MEMBERSHIP : ""
  CORE_ORGANIZATION ||--|| PARTY_PARTY : "self_party"
  CORE_ORGANIZATION ||--o{ PARTY_PARTY : "контрагенты"
  PARTY_PARTY ||--o{ PARTY_STATUS : "интервальные статусы"
  PARTY_PARTY ||--o{ PARTY_REGISTRATION : "история регионов"
  CORE_ORGANIZATION ||--o{ ORG_TAX_PROFILE : "СНО по датам"
  CORE_ORGANIZATION ||--o{ DOC_DOCUMENT : ""
  DOC_DOCUMENT ||--o{ DOC_LINE : ""
  DOC_DOCUMENT ||--o{ FIN_JOURNAL_ENTRY : "постинг"
  FIN_JOURNAL_ENTRY ||--|{ FIN_JOURNAL_LINE : "≥2 ноги"
  FIN_ACCOUNT ||--o{ FIN_ACCOUNT_VERSION : "SCD2"
  FIN_ACCOUNT_VERSION ||--o{ FIN_JOURNAL_LINE : "early binding"
  FIN_JOURNAL_ENTRY o|--o| FIN_JOURNAL_ENTRY : "reversal_of"
  FIN_JOURNAL_LINE }o--o| TAX_CALCULATION : "trace"
  DOC_DOCUMENT }o--o| TAX_CALCULATION : "trace"
  CORE_ORGANIZATION ||--o{ SYS_AUDIT_RECORD : ""
```

### 2.2 `core_organization` — тенант и юрлицо

Организация — одновременно tenant (граница изоляции, `org_id` во всех прикладных таблицах)
и хозяйствующий субъект. Налоговый профиль организации **не** хранится статичным полем
(анти-паттерн `organization.sno` из текущей схемы AiResto): он темпорализован
в `org_tax_profile` (§2.6), а реестровые статусы — в `party_status` через self-party.

Ключевые поля: `id ULID PK`, `name`, `country_jurisdiction_id FK NOT NULL` + `functional_currency CHAR(3) FK → ref_currency` (Δ01-1; `inn`/`kpp` упразднены → `party_identifier` self-party, Δ01-2), `self_party_id FK → party_party`,
`settings JSON` (ai_tier, auto_post_sync, gap_threshold_days), `period_locked_until DATE`
(soft close, см. §6.3), `deleted_at NULL`, `created_at`.

### 2.2.1 TZ-семантика дат (PF-1; ERP-IMPL D41)

- `core_organization.settings.timezone` — явная IANA time zone организации,
  задаваемая при создании/онбординге. Часовой пояс устройства/сервера не является fallback.
- `doc_date`, дата проводки, `due_on`, календарные и периодные DATE — BusinessDate:
  календарная дата организации, без UTC offset. Date-only ввод не сдвигается при sync/export.
- Если вход — instant, слой границы один раз переводит его в org-TZ и выделяет BusinessDate.
  Нет/невалидна org-TZ — ошибка валидации, а не неявная локальная дата.
- `created_at`, `posted_at`, `recorded_at`, audit timestamps — UTC instant; local rendering
  не меняет записанное значение. Моносемантика recorded_at и temporal supersede сохраняется.
- Смена настройки TZ влияет на новые преобразования instant→date, не пересчитывает
  сохранённые документы, проводки, due dates и журнал. Дедлайн по due_on и business-day
  календарю — дата в org-TZ; UTC instant для scheduler выводится из неё явно.

Округление уже нормировано в §3.3 как major/minor; российские названия валютных единиц
не становятся enum-литералами универсального контракта.

### 2.3 `party_party` — единый контрагент/лицо (PayerProfile)

Одна сущность для: самой организации (self-party), контрагентов, физлиц, банков, госорганов.
Обоснование объединения: налоговые предикаты одинаково применяются к «себе»
(какая у нас СНО, мы в реестре МСП?) и к контрагенту (он самозанятый НПД? — влияет на
взносы и НДФЛ при выплатах). Дублировать модель статусов дважды — гарантированный дрейф.

| Поле | Тип | Примечание |
|:---|:---|:---|
| `id` | ULID PK | |
| `org_id` | ULID FK | tenant; self-party тоже принадлежит org |
| `kind` | ENUM | `legal` / `entrepreneur` / `person` / `self_employed` / `bank` / `state` |
| `name` | TEXT | имя собственное — не локализуется (Δ01-7) |
| — идентификаторы | реестр | Δ01-2: `party_identifier (scheme, value, valid_from/to, source, recorded_at, superseded_by_id)`; каталог `party_identifier_scheme` — контент. Дедуп — по приоритетной схеме юрисдикции (РФ: `ru.inn`) |
| — отраслевые коды | реестр | Δ01-3: `party_industry_code (party_id, scheme, code)` + `ref_industry_scheme` |
| `ext` | JSON | расширения (P8) |
| `is_active`, `created_at` | | |

**`party_status`** — интервальные членства в реестрах (R1: «все статусы — интервальные, не булевы поля»):
`id`, `org_id`, `party_id FK`, `status_kind FK → ref_party_status_kind` (каталог-контент, Δ01-3; РФ-набор `msp_micro`/…/`npd_payer` едет country pack'ом), `valid_from DATE`, `valid_to DATE NULL`, `source TEXT` (реестр ФНС/Минцифры + дата выгрузки), `recorded_at`.
Потеря статуса задним числом (исключение из реестра МСП) = закрытие интервала — резолвер налога на прошлую дату видит статус, действовавший тогда.

**`party_registration`** — история регионов регистрации: `party_id`, `jurisdiction_id FK`, `valid_from`, `valid_to NULL`. Нужна для правил, зависящих от истории плательщика (анти-«налоговый туризм» УСН: 3 года прежняя ставка после переезда — R1 §2.2).

### 2.4 Документ и операция: `doc_document` → `fin_journal_entry`

Паттерн 1С «документ = бизнес-событие, проведение = атомарная материализация последствий»
берём (R4 §6), но прошлое иммутабельно: перепроведения нет, отмена = сторно.

**`doc_document`** — заголовок первичного документа (счёт, акт, накладная, чек, выписка-строка, ордер):

| Поле | Тип | Примечание |
|:---|:---|:---|
| `id` | ULID PK | |
| `org_id` | ULID FK | |
| `doc_type` | TEXT | неймспейс типа: `core.invoice`, `resto.receipt`, `plg_salary.payroll` |
| `number`, `doc_date DATE` | | дата документа (начисление) |
| `party_id` | FK NULL | контрагент |
| `status` | ENUM | `draft` → `posted` → (`reversed`); FSM по типу документа |
| `currency`, `total_minor BIGINT`, `total_tax_minor BIGINT` | | итоги — снапшот, не пересчёт |
| `tax_calculation_id` | FK NULL | trace применённого налогового расчёта (§3.7) |
| `origin` | ENUM | `manual`/`import`/`sync`/`draft_ai`/`draft_ocr` |
| `ext` | JSON | P8 |
| `posted_at`, `posted_by`, `created_at` | | после `posted` — заголовок и строки иммутабельны |

**`doc_line`** — строка документа: `id`, `org_id`, `document_id FK`, `line_no`, `product_ref NULL`,
`qty_nano`, `price_minor`, `amount_minor`, `tax_rule_version_id FK NULL` (какая версия правила
применена к строке), `tax_amount_minor`, `ext JSON`.

**`fin_journal_entry`** — заголовок проводки, append-only (ADR-005):
`id ULID`, `org_id`, `document_id FK NULL` (Регистратор — источник), `occurred_on DATE`
(отчётный разрез), `posted_at TIMESTAMPTZ`, `description`, `reversal_of_id FK NULL`
(сторно ссылается на оригинал), `origin`, `posted_by`, `idempotency_key UNIQUE NULL`.
Сторно (`Reversal.of()`) **копирует у ног оригинала** `account_version_id`, `tax_calculation_id`
и аналитики (RV-1 I-9): нейтральность I12 держится на грануле версии счёта — даже если счёт
был superseded между постингом и сторно, вклад пары в `fin_balance_projection` по
`account_version_id` равен нулю.

**`fin_journal_line`** — нога проводки (multi-leg, Σдебет = Σкредит на entry):

| Поле | Тип | Примечание |
|:---|:---|:---|
| `id`, `org_id`, `entry_id FK` | | |
| `side` | ENUM | `debit` / `credit` |
| `account_version_id` | ULID FK | **суррогат версии счёта** (SCD2 early binding, §6.1) |
| `amount_minor` | BIGINT | > 0; оригинальная валюта |
| `currency` | CHAR(3) | |
| `base_amount_minor` | BIGINT | Δ01-6: сумма в functional currency org по курсу `ref_exchange_rate` на дату; фиксируется при постинге |
| `exchange_rate_id` | FK NULL | NULL при transaction = functional currency (Δ01-6) |
| `article_id`, `direction_id`, `party_id` | FK NULL | аналитические измерения (расширяемые через `ext`, не «5 субконто») |
| `tax_calculation_id` | FK NULL | ссылка на trace, если нога — налоговая |
| `ext` | JSON | P8 |

Инвариант двойной записи (`SUM(debit) = SUM(credit)` per entry) проверяется в транзакции
`Ledger.post()` (единственная точка создания — ADR-005) **и** дублируется CHECK/триггером в PG
(defense in depth, P4). `JournalEntry` в Dart остаётся const-объектом без сеттеров —
модель ADR-005 не меняется, меняется только гранулярность хранения (см. Обсуждение §10.4).

### 2.5 `fin_account` — план счетов (SCD2)

Управленческий план счетов темпорален (beancount `open/close`, R3 §4):

- **`fin_account`** — lineage: `id ULID`, `org_id`, `code UNIQUE(org_id)`, `kind`
  (`bank`/`cash`/`card_acquiring`/`virtual`/…), `currency`, `opened_on`, `closed_on NULL`.
  Проводка на счёт вне `[opened_on, closed_on)` отклоняется.
- **`fin_account_version`** — SCD2-версии атрибутов (имя, группа, флаги): `id ULID PK`
  (суррогат версии), `account_id FK`, `name_i18n` (locale-map — только для имён из COA-шаблона
  пакета; переименованное/добавленное пользователем per org — single-string без перевода,
  Δ01-7/RV-7), `parent_path TEXT` (materialized path
  иерархии на момент версии), `valid_from`, `valid_to NULL`.
  При постинге в `fin_journal_line` стемпится `account_version_id` — исторические отчёты
  агрегируют по замороженным ключам без as-of join'ов (§6.1).

### 2.6 `org_tax_profile` — СНО организации во времени

Закрывает дыру R7 (a)-7 и V3 V-10: выбор системы налогообложения — интервальное состояние,
а не поле. Один резолвер СНО для чека AiResto и проводки AiFina.

`id`, `org_id`, `regime_code FK → tax_regime` (`osno`/`usn_income`/`usn_income_expense`/`psn`/`npd`/`ausn`/`eshn`), `valid_from DATE`, `valid_to DATE NULL`, `attrs JSON`
(объект УСН, номер патента, ...), `recorded_at`. Переход УСН→ОСНО среди года (слетел с лимита) —
закрытие интервала ретро-датой + knowledge time фиксирует, когда узнали (§3.2).

### 2.7 Прочие ядровые сущности

Сохраняются из текущей схемы AiFina (с переносом под префиксы и multi-leg): `core_user`,
`core_membership` (роли, `direction_scope`), `ref_article` (статьи, иерархия materialized path,
`is_sensitive`), `ref_direction`, `ref_exchange_rate` (глобальная, `rate_nano`,
ключ `(currency_from, currency_to, rate_type, rate_date, source)` + `method`; каталог
`ref_rate_source` — контент — Δ01-6/RV-8), `doc_draft_entry` (мутабельная staging-зона AI/OCR/импорта —
единственное место write для Tier 1, ADR-010), `doc_attachment` (первичка, sha256, retention),
`imp_batch`/`imp_row` (импорт выписок, dedup_hash), `sync_inbox`/`sync_outbox` (ADR-007),
`sys_audit_record` (append-only). Полный перечень — §8.

---

## 3. Темпоральный налоговый движок

### 3.1 Требования из предметной области (сводка фактов R1/V1)

Модель обязана выражать без изменения кода:

1. **Ступенчатые графики, зашитые одним законом** — НДС-порог УСН 60→20 млн (2025→2026), далее 15/10 млн в 2030/2031; турналог 1→5% (2025→2029).
2. **Перезапись будущих версий до вступления в силу** — ФЗ № 228-ФЗ от 04.07.2026 сдвинул уже принятые ступени 15/10 млн с 2027/2028 на 2030/2031. Будущее изменяемо ⇒ нужен knowledge time.
3. **Ретроактивные улучшающие поправки** (ст. 5 НК: обратная сила разрешена, если улучшает).
4. **Многоступенчатые шкалы трёх типов**: маржинальная (НДФЛ 13/15/18/20/22% к превышению), переключение целиком (НДС УСН 5→7→22% с месяца после превышения), сплит по базе (взносы 30%/15,1% до/сверх предельной базы 2 979 000 ₽).
5. **Территориальная иерархия**: федерация → субъект (85+) → муниципалитет (ОКТМО) → нас. пункт; спецзоны (ОЭЗ/ТОР/«Сириус»/Байконур) вне иерархии. Региональные УСН 1–6%/5–15%, ПВД ПСН по группам МО, турналог и земельный — муниципальные.
6. **Предикаты применимости**: форма (ЮЛ/ИП/самозанятый), ОКВЭД ∈ именованный перечень (перечни версионируются отдельно: 54 вида взносов МСП, ИТ-перечень, региональные списки каникул), реестровые статусы (интервальные), доля профильного дохода ≥70%, «впервые зарегистрирован», история региона (3 года).
7. **Событийные триггеры**: превышение running total активирует другую версию правила «с месяца, следующего за…» или ретроактивно «с начала периода» (потеря ПСН).
8. **Параметры-константы по годам**: дефляторы (УСН 1,090; ПСН 1,253 на 2026), МРОТ (27 093 ₽), предельная база — правила ссылаются на них формулой, произведение не «впекается».
9. **Гарантии заморозки**: НПД — ставки/лимит нельзя ухудшать до 31.12.2028 (атрибут `freeze_until`).
10. **Календарь обязанностей**: ЕНС/ЕНП 25-е/28-е числа + перенос по производственному календарю (ст. 6.1 НК).
11. **Двойная дата-семантика**: УСН — кассовый метод (дата оплаты), НДС — отгрузка; одна операция резолвится двумя датами по разным налогам (V3 V-6).
12. **Объём изменений**: ~30–35 федеральных законов-поправок/год + сотни региональных актов — обновление правил это конвейер (§4), не миграция.

### 3.2 Выбор паттерна темпоральности: лёгкая битемпоральность (решение)

**Рассмотрено:** (а) чистый effective dating (`valid_from`/`valid_to` + audit log);
(б) полный Snodgrass-bitemporal (две пары интервалов, sequenced-запросы по обеим осям);
(в) **лёгкая битемпоральность**: effective dating + append-only версии строк
(`recorded_at`, `superseded_by_id`) вместо UPDATE.

**Решение — (в).** Обоснование:

| Критерий | (а) effective | (б) full bitemporal | (в) лёгкая (выбор) |
|:---|:---|:---|:---|
| «Какая ставка действовала на дату D» | ✅ | ✅ | ✅ |
| «Что система знала при расчёте K» (кейс № 228-ФЗ; спор с ФНС «считали по действовавшей тогда редакции») | ❌ | ✅ | ✅ (`recorded_at ≤ K AND (superseded… > K)`) |
| Реализуемость на SQLite (нет range-типов/exclusion) | ✅ | ❌ тяжело (две пары интервалов + sequenced-инварианты приложением) | ✅ (~4 колонки, append-only дисциплина) |
| Sequenced/nonsequenced запросы по двум осям | — | ✅ (не нужны: нет ни одного сценария продукта) | — |
| Инфраструктурная цена | 0 | высокая (свой временной джойн-слой) | ~0 |

Ключевой аргумент (R2 §2.3): **у Axioma транзакционная битемпоральность уже есть бесплатно** —
append-only `fin_journal_entry` + снапшот применённого правила в документе = transaction time
на уровне фактов. Отдельная тяжёлая механика нужна только **правилам**, и там достаточно
append-only версий. Полная Snodgrass-модель отклонена как невыразимая на SQLite и избыточная
(глубина развилки — Обсуждение §10.1).

**Конвенции (нормативные, единые для всех темпоральных таблиц):**

- `valid_from DATE NOT NULL`, `valid_to DATE NULL` — `[from, to)`, NULL = открыт;
- `recorded_at TIMESTAMPTZ NOT NULL` — когда версия записана; `superseded_by_id ULID NULL` — ссылка на заместившую версию (заполняется у старой при append новой);
- **UPDATE/DELETE на темпоральных таблицах запрещены** (кроме заполнения `superseded_by_id` и закрытия `valid_to` — обе операции только внутри `TemporalRepository.supersede()`, см. §3.8);
- non-overlap активных версий по ключу **`(rule_key, jurisdiction_id)`** (RV-1 B1: региональный override федерального правила с тем же `rule_key` — легитимное сосуществование, не overlap; у таблиц без юрисдикции ключ = бизнес-ключ: `(param_key, year)`, `set_key`, `(party_id, scheme)`); два правила одного ключа с разной applicability и пересекающимся интервалом — ошибка контента (§3.4). Прикладной инвариант + property-тест; в PG дополнительно `WITHOUT OVERLAPS` (PG18) / `EXCLUDE USING gist` как страховка (P4) — предусловие: generated `daterange`-колонка STORED поверх `valid_from/valid_to` + `btree_gist` (range-тип обязателен, две DATE-колонки констрейнтом не покрываются);
- ретроактивная поправка = новая версия с прошлым `valid_from` и свежим `recorded_at`; старая версия остаётся читаемой as-of-knowledge.

### 3.3 Сущности налогового домена (ER)

Все таблицы — в модуле **`axioma_tax`** (новый модуль SDK №14, между `axioma_data`
и `axioma_finance` — закрывает V3 A-1; критический путь Этапа 1 становится
`utils → events → core → data → tax → finance`).

```mermaid
erDiagram
  TAX_TAX ||--o{ TAX_RULE : ""
  TAX_REGIME ||--o{ TAX_RULE : ""
  REF_JURISDICTION ||--o{ TAX_RULE : "зона актуальности"
  REF_JURISDICTION ||--o{ REF_JURISDICTION : "parent"
  TAX_RULE ||--o| TAX_RATE_SCHEDULE : ""
  TAX_RATE_SCHEDULE ||--|{ TAX_BRACKET : ""
  TAX_RULE }o--|| REF_LEGAL_SOURCE : "статья/закон"
  TAX_RULE }o--o| REGC_PACKAGE : "доставлен пакетом"
  REF_ACTIVITY_SET ||--o{ REF_ACTIVITY_SET_ITEM : "ОКВЭД-перечень"
  TAX_RULE }o--o{ REF_ACTIVITY_SET : "applicability"
  TAX_CALCULATION ||--|{ TAX_CALC_STEP : "trace"
  TAX_CALCULATION }o--|| TAX_RULE : "версии правил"
  TAX_PAYER_STATE }o--|| CORE_ORGANIZATION : "накопители"
  TAX_OBLIGATION }o--|| TAX_TAX : ""
  TAX_OBLIGATION }o--o| TAX_DEADLINE_RULE : ""
  REF_PRODUCTION_CALENDAR ||--o{ TAX_OBLIGATION : "перенос дат"
```

#### `ref_jurisdiction` — иерархия зон актуальности (темпоральная)

| Поле | Тип | Примечание |
|:---|:---|:---|
| `id` | ULID PK | |
| `parent_id` | FK NULL | РФ → субъект → МО → нас. пункт |
| `kind` | ENUM | `country` / `region` / `municipality` / `settlement` / `special_zone` |
| `code` | TEXT | ОКТМО (8/11), код субъекта ФНС, ISO для страны; спецзоны — свой код |
| `path` | TEXT | materialized path для fallback-каскада (`ru/73/73701000`) |
| `name_i18n` | JSON | locale-map (Δ01-7) |
| `valid_from`, `valid_to`, `recorded_at`, `superseded_by_id` | | границы МО меняются — юрисдикции тоже темпоральны |

Глобальный справочник (без `org_id`), сид и обновления — контент-пакетами (§4).
Объём полной иерархии до нас. пунктов ~100k строк; в клиент грузится **страна + субъекты +
МО регионов присутствия организации** (см. NFR §9.4), полная — в облаке издателя.

#### `tax_tax` и `tax_regime` — реестры

`tax_tax`: `code PK` (`vat`, `profit`, `usn`, `psn`, `npd`, `ausn`, `eshn`, `ndfl`,
`social_contrib`, `property_org`, `transport`, `land`, `trade_fee`, `tourist_tax`),
`name_i18n` (Δ01-7), `level ENUM` (federal/regional/local), `administrator`, `attrs JSON` (Δ01-5: `{"ru.ens": true}` вместо колонки `in_ens`).

`tax_regime`: `code PK`, `name_i18n` (Δ01-7), `payer_kinds` (ЮЛ/ИП/физ), `experiment_until DATE NULL`
(АУСН 31.12.2027, НПД 31.12.2028), `freeze_until DATE NULL` (гарантия неухудшения),
`compatible_with` JSON (ПСН+УСН — да; УСН+ОСНО — нет).

#### `tax_rule` — атом модели (версионируемое правило)

| Поле | Тип | Примечание |
|:---|:---|:---|
| `id` | ULID PK | **суррогат версии** |
| `rule_key` | TEXT | стабильный бизнес-ключ lineage: `usn.income.rate.base`, `vat.rate.standard`, `usn.vat.threshold.exemption` |
| `tax_code` | FK → tax_tax | |
| `regime_code` | FK NULL → tax_regime | |
| `rule_kind` | ENUM | `rate` / `threshold` / `exemption` / `min_tax` / `coefficient` / `deduction` / `base_rule` / `deadline` |
| `jurisdiction_id` | FK → ref_jurisdiction | правило хранится один раз на максимально высоком уровне; наследуется вниз, если ниже не переопределено |
| `applicability` | JSON | типизированный селектор применимости (§3.4) |
| `date_basis` | ENUM | по какой дате резолвится: `accrual` (отгрузка/начисление — НДС, прибыль) / `cash` (оплата — УСН, НПД) / `payment_due` (срок уплаты из `tax_obligation`) / `registration` (каникулы: дата из `party_registration` self-party — факт плательщика, не документа). `facts.dates` = {doc, shipment, payment} + производные плательщика (RV-1 N-1) |
| `value_nano` | BIGINT NULL | скалярное значение (ставка 6% = 60_000_000) — для простых правил |
| `schedule_id` | FK NULL → tax_rate_schedule | для шкал |
| `formula` | JSON NULL | декларативная процедура шагов (§3.5) — для составных |
| `rounding` | JSON | контракт округления per-rule: `{unit: "major"|"minor", mode: "half_up"|"half_even", scope: "per_document"|"per_line"|"per_payer_period"}` — юрисдикционно-нейтральные литералы (PF-1; для РФ major=рубль по НК ст. 52, minor=копейки для счетов-фактур) |
| `priority` | INT | tie-break при равной специфичности |
| `legal_source_id` | FK → ref_legal_source | |
| `freeze_until` | DATE NULL | «законом гарантировано не изменится до…» |
| `content_package_id` | FK NULL → regc_package | как доставлено |
| `valid_from`, `valid_to` | DATE | valid time |
| `recorded_at`, `superseded_by_id` | | knowledge time |

#### `tax_rate_schedule` + `tax_bracket` — шкалы

`tax_rate_schedule`: `id`, `application ENUM` — **`marginal`** (НДФЛ: ставка к превышению),
**`switch`** (НДС УСН: вся база по ставке ступени), **`split_base`** (взносы: до/сверх
предельной базы per-сотрудник), `base_ref` (какой накопитель: `income_ytd`,
`employee_base_ytd`, `income_ytd_combined_psn_usn`).

`tax_bracket`: `schedule_id FK`, `seq`, `lower_minor BIGINT` (граница; может ссылаться
на параметр: `lower_param_ref = 'social.base_cap'` — тогда `lower_minor` NULL),
`rate_nano BIGINT`, `fixed_minor BIGINT NULL` (фикс. часть), `min_minor NULL` /
`max_minor NULL` (кап/минимум: турналог ≥100 ₽/сутки).

#### `ref_index_coefficient` — параметры-константы по годам

`id`, `param_key` (`deflator.usn`, `deflator.psn`, `mrot`, `social.base_cap`,
`fixed_contrib.ip`), `year INT`, `value_nano BIGINT / value_minor BIGINT`,
`legal_source_id`, `recorded_at`, `superseded_by_id`. `UNIQUE(param_key, year)` среди
незамещённых. Формулы правил ссылаются на `param_ref`, никогда на вычисленное произведение.

#### `ref_activity_set` — именованные перечни ОКВЭД (first-class, версионируемые)

`ref_activity_set`: `id`, `set_key` (`msp_contrib_54`, `it_pp1729`, `holidays.reg73`),
`valid_from/to`, `recorded_at`, `superseded_by_id`.
`ref_activity_set_item`: `set_id FK`, `scheme FK → ref_industry_scheme`, `code_prefix TEXT` (Δ01-3; матч по префиксу: `62.`, `10.13`).
Перечень меняется независимо от ставок — своя версионность.

#### `ref_legal_source` — правовой якорь

`id`, `kind` (federal_law/gov_decree/ministry_order/regional_law/municipal_act),
`number`, `title_i18n` (Δ01-7), `published_at DATE`, `effective_at DATE`, `eo_number TEXT`
(номер официального опубликования pravo.gov.ru — стабильный ID), `url`.
Обеспечивает аудируемость + UX «проверь первоисточник» + юрзащиту (R5 §5.3 п.2).

#### `ref_production_calendar` — производственный календарь как данные

`id`, `jurisdiction_id FK`, `cal_date DATE` — `UNIQUE(jurisdiction_id, cal_date)` (Δ01-4), `day_kind ENUM` (work/weekend/holiday/moved),
`year`, `legal_source_id`, + темпоральные колонки §3.2 (RV-1: ретро-перенос дат должен быть
воспроизводим as-of-knowledge — иначе replay дедлайнов ломается). Ежегодное ПП РФ о переносах — контент-пакетом.
Дедлайн 25-е/28-е попадает на выходной → перенос на следующий рабочий (ст. 6.1 НК).
«Рабочий день» резолвится как (недельная маска юрисдикции + календарь исключений):
маска — **`ref_working_week (jurisdiction_id, weekday_mask)`**, контент country pack
(Δ01-4/RV-8, 07 §7) — зашитого Sat/Sun-допущения в коде нет.

#### `tax_obligation` + `tax_deadline_rule` — календарь обязанностей

`tax_deadline_rule` (версионируемое правило, те же 4 темпоральные колонки):
`rule_key`, `tax_code`, `kind` (declaration/notification/payment), `formula JSON`
(«25-е число месяца, следующего за кварталом»), `shift_policy` (`next_workday`).
`tax_obligation` (генерируемый артефакт per-org, пересобираемый — P5): `org_id`,
`tax_code`, `period_key`, `due_on DATE` (после переноса), `amount_minor NULL`
(оценка для прогноза кассового разрыва — закрывает V3 B-2), `status`, `deadline_rule_version_id`.

#### `tax_payer_state` — накопители (running totals)

Материализованная проекция от журнала/документов (P5: пересобираемая):
`org_id`, `party_id NULL` (для баз per-сотрудник), `metric_key`
(`income_ytd.usn`, `income_ytd.combined_psn_usn`, `employee_count`, `employee_base_ytd`,
`vat_special_rate_quarters`), `period_year`, `as_of DATE`, `value_minor / value_nano`,
`source_watermark` (позиция журнала, до которой агрегировано), `rebuilt_at`.
Инвалидация — от событий постинга/сторно; полный rebuild — идемпотентная операция.
Порого-триггерные правила (НДС-ступени, лимиты режимов) читают накопители как факты (§3.6).

### 3.4 Applicability — типизированный селектор применимости

`tax_rule.applicability` — JSON-объект строгой схемы (валидируется при импорте пакета).
Каждое поле — конъюнктивный предикат; отсутствие поля = «любое». Никакого Тьюринг-полного
кода (P9); выразительности полей + декларативных условий достаточно для всех кейсов R1
(проверено на: каникулы ИП, взносы МСП 15%, ИТ-льгота, анти-туризм, ПВД ПСН):

```json
{
  "payer_kind":       ["entrepreneur"],
  "regime":           ["usn_income"],
  "activity_in_set":  "holidays.reg73",
  "status_required":  ["msp_small", "msp_micro"],
  "status_absent":    [],
  "share_of_income":  {"activity_set": "holidays.reg73", "gte_pct": 70},
  "first_registered": {"within_periods": 2},
  "registered_in":    {"jurisdiction": "ru/73", "min_years": 3},
  "threshold":        {"metric": "income_ytd.usn", "lt_minor": 45000000000},
  "object_kind":      null,
  "predicate":        null
}
```

Поле `predicate` — зарезервированный escape hatch для CEL-подобного boolean-выражения
над явно переданным контекстом (только сравнения/логика, без циклов и IO). **В v1 не
реализуется** (YAGNI — R2 §4.3); включение потребует ADR (Обсуждение §10.2).

**Резолюция правила** (SAP access sequence × 1С СрезПоследних, R2 §7.1):

1. Кандидаты: `rule_key`-семейство или (`tax_code`,`rule_kind`) × `valid_from ≤ tax_date < valid_to` × `superseded_by_id IS NULL` (или as-of-knowledge при replay).
2. Фильтр по юрисдикции: от самой специфичной зоны субъекта вверх по `path` (нас. пункт → МО → субъект → РФ + спецзоны).
3. Фильтр по applicability против фактов контекста.
4. Победитель: max(specificity score) — глубина юрисдикции × заполненность селектора; tie-break `priority`. Равный score+priority: если кандидаты не побайтно эквивалентны — **ошибка резолва** (surface, не молчаливый выбор; `id`-tie-break допустим только для полных дублей). Per-pack валидатор ловит ничьи внутри одного пакета; кросс-пакетные коллизии (федеральный × региональный пакеты, применённые независимо) per-pack проверкой невидимы — resolve-time детект обязателен (property §9.2).

### 3.5 Формулы: три слоя (решение)

По результатам обзора SAP/Odoo/Avalara/1С (R2 §3–4: **никто из лидеров не хранит код в БД**):

| Слой | Что | Носитель | Покрывает |
|:---|:---|:---|:---|
| 1 | Параметры | колонки `value_nano`, brackets, коэффициенты | ~95% изменений НК (ставки, пороги, даты) |
| 2 | Схемы расчёта | `formula` JSON: типизированный enum шагов `percent_of_base` / `fixed_per_unit` / `bracket_apply` / `subtract_deduction` / `min_cap` / `max_cap` / `multiply_param` / `compound_on_previous` — линейная последовательность, валидируется схемой, не Тьюринг-полная | составные расчёты (ПСН = ПВД × физпоказатель × коэффициенты; минимальный налог УСН 1%) |
| 3 | Предикаты применимости | typed-поля applicability; CEL-выражения — отложены | условия льгот |

Полноценные скрипты (dart_eval/hetu/Lua) в налоговом расчёте **запрещены**: ломают
аудируемость, детерминизм и tier-политику ADR-010. Расширение enum шагов — минорный релиз SDK
(редкое событие; всё частое — слои 1 и 3). Развилка — Обсуждение §10.2.

### 3.6 Расчёт как чистая функция

Целевая сигнатура (`axioma_tax`, Dart):

```dart
/// Детерминированная чистая функция: без clock/random/IO.
/// ruleset — снимок правил as-of (tax_date по valid time, knowledgeAt по knowledge time);
/// facts — явный контекст: документ/строки, профиль плательщика, накопители, статусы.
TaxResult calculate({
  required TaxRuleset ruleset,     // rules + schedules + params, разрешённые резолвером
  required TaxFacts facts,         // суммы (Money), даты, СНО, ОКВЭД, статусы, running totals
});
// TaxResult: суммы per-налог (Money), применённые rule_version_id,
//            EvaluationTrace (шаги, базы, ставки, legal_ref), warnings.
```

Свойства (нормативные):

1. **Детерминизм**: одинаковые (ruleset, facts) → бит-в-бит одинаковый результат на SQLite и PG, на любом устройстве (CI-инвариант — §9.3).
2. **Дата-семантика** (V3 V-6): движок получает `facts.dates` как набор {doc_date, shipment_date, payment_date}; каждое правило само декларирует `date_basis` — по какой из дат резолвится его версия. Одна операция законно считается по двум датам для разных налогов (НДС по отгрузке 31.12.2025 → 20%; УСН по оплате 05.01.2026 → правила 2026).
3. **Округление — параметр правила**, не глобаль: `rounding` из `tax_rule` (V3 V-7). Промежуточные вычисления — `Decimal`; итог — Money int minor units (ADR-008).
4. **Накопители — вход, не побочный эффект**: движок читает `tax_payer_state` как факт; обновление накопителей — отдельная проекция после постинга. Пороговые переключения («с месяца, следующего за месяцем превышения») выражаются правилом-threshold, чей `applicability.threshold` сравнивает накопитель на дату. **Инвариант свежести (RV-1 I-10)**: сборщик фактов перед `calculate()` обязан убедиться, что `source_watermark` накопителя ≥ позиции последнего постинга, влияющего на metric; устаревший накопитель = отказ расчёта с re-агрегацией, не тихий неверный налог на кассе.
5. **Никаких обращений к БД изнутри**: резолвер (`TaxRuleResolver`) собирает `TaxRuleset` до вызова; сам расчёт — pure. Это делает движок тривиально property-тестируемым.

### 3.7 Evaluation trace и снапшот в документе

Ответ на анти-паттерн Odoo (мутация ставки тихо меняет историю) и требование
объяснимости (P10):

**`tax_calculation`** — заголовок расчёта: `id ULID`, `org_id`, `calculated_at`,
`engine_version` (semver `axioma_tax`), `ruleset_knowledge_at TIMESTAMPTZ`
(as-of knowledge, по которому собран ruleset), `facts_hash` (sha256 канонизированных входов),
`facts_snapshot JSON` (RV-1 I-2: сами канонизированные входы — суммы, даты, статусы, значения
накопителей + их watermark; replay §3.9 п.3 читает снапшот, а не реконструирует disposable-проекции),
`document_id FK NULL`, `total_tax_minor`, `status` (`applied`/`superseded_by_recalc`).

**`tax_calc_step`** — шаги trace: `calculation_id FK`, `seq`, `tax_code`,
`rule_version_id FK → tax_rule.id`, `step_kind`, `base_minor`, `rate_nano`,
`result_minor`, `bracket_id NULL`, `note` (сработавшая ветка applicability),
`legal_source_id` (денормализовано для отчёта «почему»).

Правила связывания: `doc_line.tax_rule_version_id`, `doc_document.tax_calculation_id`,
`fin_journal_line.tax_calculation_id`. **Документ самодостаточен**: удаление/замещение
версии правила в мастер-данных не меняет ни копейки в истории. MCP-tool `explain_tax(document_id)`
(Tier 0) рендерит trace человеко-читаемо со ссылками на НПА — продуктовый differentiator.

### 3.8 TemporalRepository — единая механика записи

Все темпоральные таблицы пишутся **только** через один Dart-API `axioma_data`
(закрывает V3 A-2/A-3; триггеры БД — опциональная PG-страховка):

```dart
abstract interface class TemporalRepository<T extends TemporalRow> {
  /// Append новой версии: в ОДНОЙ транзакции (BEGIN IMMEDIATE на SQLite):
  /// 1) перечитать активные версии ключа (rule_key, jurisdiction_id), проверить non-overlap;
  /// 2) проставить superseded_by_id замещаемым версиям (если замещение);
  /// 3) вставить новую строку (recorded_at = clock.now()).
  Future<T> supersede(T newVersion, {List<String> supersedes});

  /// Срез: активные версии на дату (+ опционально as-of knowledge).
  Future<List<T>> asOf(DateTime validAt, {DateTime? knowledgeAt});
}
```

Запрет UPDATE/DELETE на темпоральных таблицах — custom-lint (в пакете к SP-9; carve-out:
`TemporalRepository.supersede()` — единственное разрешённое место записи `valid_to`/`superseded_by_id`,
иначе линт блокирует сам supersede) + `REVOKE`/триггеры в PG-профиле (REVOKE UPDATE — кроме
колонок `valid_to, superseded_by_id` для роли SDK). Конкурентная запись: SQLite — `BEGIN IMMEDIATE`
(один писатель по построению профилей, §7); PG — advisory lock по `rule_key`.

### 3.9 Ретроактивные изменения и пересчёт исторических отчётов

Политика (согласована с ADR-005, расширяет его — см. ADR-014):

1. **Закрытый период не пересчитывается.** Ретро-поправка = новая версия правила
   (прошлый `valid_from`, свежий `recorded_at`) + **корректировочные документы в текущем
   открытом периоде** (сторно + перерасчёт), созданные workflow «Retroactive Change» (draft
   → человек утверждает; масштабные пересчёты AI готовит только как draft — ADR-010).
2. **Поиск затронутых документов** — детерминированный запрос: документы, у которых
   `tax_calc_step.rule_version_id` замещён новой версией с пересекающимся valid-интервалом.
3. **Отчёт «как считали тогда»**: replay с `knowledgeAt = дата исходного расчёта` обязан
   воспроизвести исходный результат бит-в-бит (property-тест §9.3, «replay invariant»).
4. **Отчёт «как должно быть по текущему знанию»**: тот же движок с `knowledgeAt = now`.
   Diff двух прогонов = сумма корректировки — основа UX «исправительных документов».
5. **Регенерация регламентного отчёта прошлого периода по правилам его периода** —
   версия определения отчёта + маппинги + правила резолвятся на `report period`,
   агрегация — по замороженным `account_version_id`/`rule_version_id` из проводок (§6.2).

---

## 4. Регуляторный контент-пакет

### 4.1 Формат `.atcp` (Axioma Tax Content Package)

Версионированный подписанный ZIP **данных** (никогда не кода — P9):

```text
axioma-tax-content-2026.07.2.atcp
├── manifest.json        # package_id, version (CalVer YYYY.MM.seq), channel: stable|urgent,
│                        # created_at, content_schema_version, min_sdk_version,
│                        # supersedes: [package_ids], scope: {federal | region-XX},
│                        # item_counts, sha256 по каждому файлу
├── rules/
│   ├── federal.jsonl            # RuleChange-записи: append-версии tax_rule / deadline_rule
│   └── region-73.jsonl          # региональные — инкрементально, по подписке на регионы
├── dictionaries/
│   ├── jurisdictions-delta.jsonl  # ОКТМО-дельты, спецзоны
│   ├── activity-sets.jsonl        # перечни отраслевых кодов (scheme, prefix — Δ01-3)
│   ├── params.jsonl               # дефляторы, МРОТ, предельные базы
│   ├── calendar-2027.jsonl        # производственный календарь (per jurisdiction — Δ01-4)
│   ├── currencies.jsonl           # ref_currency (Δ01-6)
│   ├── identifier-schemes.jsonl   # party_identifier_scheme (Δ01-2)
│   ├── industry-schemes.jsonl     # ref_industry_scheme (Δ01-3)
│   ├── party-status-kinds.jsonl   # ref_party_status_kind (Δ01-3)
│   └── coa-template.jsonl         # шаблон плана счетов country pack (07 §2.1)
├── golden/                       # golden-тесты «закон как тест»: вход → ожидаемый налог
│   └── usn-2026.cases.jsonl      #   исполняются клиентом ПОСЛЕ применения пакета
├── release-notes.md              # человекочитаемо, ссылки на НПА
└── provenance.jsonl              # per-rule: eo_number, reviewer, timestamps, confidence
```

Каждая запись `rules/*.jsonl` — это ровно вставка версии в темпоральную таблицу
(`supersede`-семантика §3.8): `{rule_key, op: "append"|"supersede", supersedes: [ids],
payload: <tax_rule row>, valid_from, valid_to, legal_source, jurisdiction}`.
UPDATE существующих периодов в формате не существует по построению.

### 4.2 Подпись и доверие (TUF-схема)

- Пакеты — immutable targets; издатель ведёт метаданные `root / targets / snapshot / timestamp` (TUF). `timestamp` защищает от freeze/replay-атак: клиент знает, что канал жив и он не на подмороженном снапшоте.
- **Threshold-подпись stable-канала** (целевая: 2-из-3 — контент-редактор + релиз-инженер; при bus factor = 1 на старте — 1-из-2 с офлайн root-ключом и обязательной эскалацией в ADR-016, риск V3 V-9).
- Клиентский модуль **`axioma_regcontent`** (модуль SDK №15): verify chain → schema-валидация (`content_schema_version` совместим?) → dry-run валидаторов (non-overlap, ставки в диапазонах, valid_from ≥ published_at, юрисдикции резолвятся) → **транзакционное применение** через TemporalRepository → прогон golden-тестов пакета → запись в реестр.
- Транспорт недоверен by design: HTTPS/CDN, файл с флешки (air-gapped AiResto/on-prem), вложение — подпись решает всё.

### 4.3 Реестр применённых пакетов (в БД клиента)

**`regc_package`**: `id` (package_id издателя), `version`, `channel`, `scope`,
`content_schema_version`, `signature_meta JSON`, `manifest_hash`.
**`regc_apply_log`** (append-only): `package_id`, `applied_at`, `sdk_version`,
`items_applied INT`, `golden_passed BOOL`, `status` (`applied`/`failed`),
`error NULL`, `supersedes_log_id NULL`. Откат — не мутация строки (I2): применение
supersedes-пакета пишет НОВУЮ запись со ссылкой на замещённую. Реестр — основание claim-процедуры ToS («гарантия только при актуальных
пакетах», R5 §5.3 п.7-8) и вход для баннера «контент старше N дней».

### 4.4 Канал доставки и совместимость

| Аспект | Решение |
|:---|:---|
| Cloud (AiFina SaaS) | издатель применяет пакеты в облаке централизованно; тенанты получают правила мгновенно |
| Local server / on-prem | автозагрузка по HTTPS при наличии сети + ручной импорт файла в admin-UI |
| Standalone / air-gapped | импорт файла (USB); UI-предупреждение при `applied_at` старше 30/90 дней |
| Каденция | baseline раз в 2 недели + `urgent`-канал out-of-band (модель Sovos); lead time — трекинг законопроектов (статус «подписан Президентом») даёт подготовку пакета до вступления в силу |
| Совместимость | `content_schema_version` (формат payload) ↔ `min_sdk_version`; SDK принимает пакеты своей мажорной версии схемы контента и на 1 младше (N-1); несовместимый пакет отклоняется ДО каких-либо записей |
| Rollback | только `supersedes`-пакетом (append новых версий), не удалением; документы, проведённые по ошибочному правилу, корректируются workflow §3.9 |
| Bootstrap (RV-1 I-7) | базовый пакет (страна-узел `ref_jurisdiction`, `ref_currency` c RUB, схемы идентификаторов/статусов) — **предусловие создания первого org** (обязательные FK Δ01-1); шипается с инсталлятором standalone/on-prem, в cloud применён издателем заранее; «регионы присутствия» (§9.4) догружаются после создания org отдельной подпиской |
| Версионный lane | `contentPackVersion` добавляется в реестр version lanes ADR-009 (v2 §8.1 его не содержит — дыра V3 G-1) |
| Применение на живой системе | PG: одна транзакция вставок, операционные таблицы не блокируются. SQLite (standalone/POS): писатель на файл один (§3.8) — транзакция применения блокирует постинг на своё время (WAL даёт читателей, но не второго писателя), поэтому apply планируется в idle-окно (вне смены AiResto; транзакция < 5 c — §9.4), при недоступности окна — отложенный apply с баннером. Атомарность сохраняется: одна транзакция, не chunked (RV-1 I-5) |

Пайплайн издателя (Law Watch Agent: pravo.gov.ru / api.duma.gov.ru / regulation.gov.ru →
structural diff → LLM-экстракция по схеме → валидаторы → human-in-the-loop → подпись) —
отдельный облачный сервис, **вне клиентского SDK**; его дизайн — R5 §3 и ADR-016.
Для настоящего документа важен только контракт формата и применение.

---

## 5. Расширяемость схемы

### 5.1 Custom fields: JSON-колонка + реестр деклараций (решение)

Сравнение (R2 §6, R3 §8 п.21–23; полная развилка — Обсуждение §10.3):

| Критерий | EAV | JSON/JSONB + реестр (выбор) | Namespace-таблицы per-plugin |
|:---|:---|:---|:---|
| Паритет SQLite↔PG под Drift | ✅ | ✅ (PG jsonb; SQLite TEXT + json1) | ✅ |
| Типизация | ❌ | ⚠️ в реестре/приложении | ✅ |
| Индексируемость | ❌ | ✅ PG: expression/GIN; SQLite: **generated columns** + обычные индексы | ✅ |
| Миграция на новое поле | не нужна | не нужна (кроме индекса) | ALTER на каждое поле |
| Отчёты/агрегации | ❌ join-взрыв | ⚠️ по индексированным ключам | ✅ |

**Норматив (трёхуровневый):**

1. **Колонка `ext` (JSON)** есть на расширяемых сущностях ядра: `doc_document`, `doc_line`,
   `fin_journal_line`, `party_party`, `core_organization`, `ref_article`. Прямой ключ доступа
   в `ext` неймспейсится плагином: `{"plg_salary": {...}, "user": {...}}` (`user` — зона
   user-defined полей «добавить реквизит» без кода).
2. **`ext_field_def`** — реестр деклараций: `id`, `org_id NULL` (NULL = задано плагином
   глобально; not null = пользовательское), `entity`, `owner` (`plg_<name>` | `user`),
   `field_key`, `value_type ENUM` (text/int/money/date/bool/ref/enum), `enum_values JSON NULL`,
   `indexed BOOL`, `required BOOL`, `label_i18n` (locale-map, Δ01-7 — манифесты 03 уже несут
   i18n-map), `valid_from/valid_to` (поле можно вывести из
   оборота, не теряя исторические данные), `recorded_at`.
   Реестр — источник для UI-форм, QueryBuilder, MCP-схем (`aiToolSchemaVersion` пересобирается
   при изменении реестра — закрывает V3 E-2) и экспорта.
3. **`indexed: true`** → генератор миграций SDK создаёт: PG — expression-индекс
   `((ext #>> '{plg_x,field}'))` или GIN; SQLite — **generated column** (STORED) + обычный
   индекс. Единый Dart-API запросов; SQL за кулисами диалект-специфичен.

**Тяжёлые домены плагинов** (склад, зарплата, лояльность) — собственные таблицы
`plg_<name>_*` через существующий `EntitySchema` API `axioma_data` (§A канона):
обычные Drift-таблицы, полные индексы/FK, регистрация только через AxiomaContext.
**EAV как основное хранилище запрещён**; допустим только сам реестр `ext_field_def`.

Деактивация плагина: таблицы `plg_*` и ключи `ext.plg_<name>` **не удаляются**
(финансовая история может ссылаться) — помечаются orphaned в реестре плагинов;
физическая очистка — только явной операцией администратора с экспортом.

### 5.2 Plugin namespace и миграции плагинов

- **`ext_plugin`**: `id`, `plugin_key` (`plg_salary`), `version`, `min_sdk_version`,
  `manifest JSON` (capabilities, permissions, declared entities/fields/tools),
  `status` (`active`/`disabled`/`orphaned`), `installed_at`.
- **`ext_plugin_schema_version`**: `plugin_key`, `schema_version INT`, `applied_at`,
  `migration_hash` — независимая forward-only цепочка миграций per-plugin
  (реестр из R6 §2.3). Ядро при старте сверяет матрицу «schemaVersion ядра × версии
  плагинов» (lane `pluginManifestVersion` ADR-009); несовместимость = плагин disabled,
  не падение системы.
- Multi-tenant PG (cloud): таблицы `plg_*` — общие (shared schema), активация плагина
  per-org — флаг в `ext_plugin_org` (`org_id`, `plugin_key`, `enabled`), RLS как у ядра.
  DDL выполняется один раз при установке плагина оператором облака, не per-tenant
  (runtime-DDL per-tenant — анти-паттерн Odoo, отвергнут).
- Namespace-изоляция: плагин видит только свои `plg_<self>_*` + ядровые сущности через
  Repository API + чужие данные только по явному контракту manifest'а (`reads: [doc_document]`).
  Подтверждение реализуемости на Drift — спайки SP-2/SP-3 (предусловие, V3 E-1).

---

## 6. Версионирование справочников и период-закрытие

### 6.1 SCD2 + early binding (норматив)

Для справочников, участвующих в отчётах (план счетов, статьи, направления, налоговые группы):

1. Версии атрибутов — SCD2 (`*_version`-таблица: суррогат версии, бизнес-ключ,
   `valid_from/valid_to`), правка = закрыть строку + вставить новую (через TemporalRepository).
2. **Early binding**: при постинге в строку проводки стемпится суррогат версии
   (`account_version_id`). Исторический отчёт = агрегация по замороженным ключам —
   быстро, воспроизводимо, без as-of join'ов. Late binding (join по бизнес-ключу на дату) —
   только для аналитики «как выглядело бы по текущей структуре».
3. Иерархии — materialized path в версии узла (перенос счёта в другую группу = новая версия);
   nested set отвергнут (дорогая реструктуризация живого дерева — боль ERPNext).

### 6.2 Версионирование отчётов

> **Δ01-8 (Фаза 08): семантический слой и флеш стабов — канон 08 §5.** `rpt_*` — report-engine как
> семантический слой (аналог LookML): определения метрик централизованы, human-drill (04 INV-DRILL-1)
> и MCP-tool ходят через один контракт `SemanticQuery`. Ниже — итоговый состав.

- **`rpt_semantic_model`** (контент, версионируемая) — узел семантического графа: `model_key`,
  `base_relation` (`fin_balance_projection`/`fin_journal_line`/`doc_document`), `primary_time_dim`
  (`occurred_on`), `default_grouping JSON`, `owner` (`core`/`pack:xx`/`module:key`).
- **`rpt_metric`** (контент, версионируемая) — определение метрики: `metric_key`, `model_id`,
  `type ENUM(simple|cumulative|ratio|derived)`, `expression`, `filter_expr NULL`, `grain`,
  `currency_role ENUM(transaction|functional) NOT NULL` (CHECK; дефолт `functional`; statutory → functional; `presentation` добавляется в ENUM при v2 — RV-9: выровнено с 08 §5.1/INV-SEM-4, было NULL + presentation),
  `statutory_safe BOOL`, `numerator_metric_id`/`denominator_metric_id NULL` (ratio),
  `window_spec JSON NULL` (cumulative), `format_role`, `owner`, версия. Типы cumulative/ratio/derived
  — в реестре, НЕ table-calc в layout (INV-SEM-5).
- **`rpt_dimension`** (контент) — размерность среза: `dim_key`, `model_id`, `expr`,
  `kind ENUM(time|categorical)`, `data_type`, `owner`, версия.
- **`rpt_metric_dependency`** — граф зависимостей derived-метрик (`metric_id`,
  `depends_on_metric_id`; запрет циклов — property-тест).
- **`rpt_definition`** (версионируемая, 4 темпоральные колонки): `report_key` (`pnl`,
  `cashflow`, `usn_kudir`); statutory — контент суб-пакета country pack `l10n_xx_reports` (07 §2.1).
  Строки — **`rpt_definition_line`** (`definition_id`, `line_no`, `parent_line_id`, `label_i18n`,
  `sign`, `metric_key NULL`/`aggregation`); маппинг «счёт/статья → строка» — **`rpt_definition_mapping`**
  (`definition_id`, `line_id`, `selector JSON`, validity; резолв на период отчёта — §3.9 п.5).
- **`rpt_run`** — снапшот каждого сформированного отчёта: `id`, `org_id`, `report_key`,
  `definition_version_id`, **`metric_versions JSON`** (пин версий метрик — report-as-of),
  `period`, `params JSON`, `generated_at`, `knowledge_at` (as-of, по которому считали),
  **`currency_role`, `presentation_currency NULL`, `fx_policy`**, `result_hash`, `payload_ref` (S3/файл).
  «Как подано» vs «как по текущим правилам» = diff двух run'ов.
- **`rpt_rollup`** — материализованный hot-агрегат (disposable P5, rebuildable): `metric_key`,
  `dims_hash`, `grain`, `period`, `value_minor`, `currency`, `watermark`, `built_at`. Инвалидация как
  `fin_balance_projection`; балансу не подлежит (опция перфа, не корректности).
- Регенерация отчёта прошлого периода по правилам его периода: definition + маппинги +
  налоговые правила резолвятся на период отчёта (valid time), knowledge — по выбору
  (на момент подачи / текущее) — §3.9 п.5.

### 6.3 Период-закрытие

- `core_organization.period_locked_until DATE` — **soft close**: постинг с
  `occurred_on ≤ lock` блокируется; обход — право `fin_director` + обязательный
  `sys_audit_record.reason` (текущий инвариант AiFina №5, сохраняется).
- **`fin_period_close`** — журнал закрытий (append-only): `org_id`, `period_end`,
  `kind` (`soft`/`hard`), `closed_by`, `closed_at`, `reopened_by_id NULL`.
  Hard close — необратим без reopen-записи; reopen — тоже append.
- **Пересечение с ретро-правилами** (V3 B-8): изменение закона в закрытом периоде НЕ
  открывает период — корректировка проводится следующим открытым периодом (§3.9 п.1),
  разница фиксируется отдельным corrective-документом со ссылкой на исходный.
  Дата запрета 1С как административная настройка заменена инвариантом схемы + журналом.

---

## 7. Профили деплоя: что меняется в схеме

### 7.1 Матрица

| | Standalone (SQLite) | Local server (SQLite→PG) | Cloud (PG, multi-tenant) |
|:---|:---|:---|:---|
| Процессов у БД | ровно 1 (desktop app; instance-lock + детект сетевой ФС) | ровно 1 (Shelf-сервер) | пул соединений Serverpod |
| **Логическая модель** | **идентична** | **идентична** | **идентична** |
| `org_id` | присутствует везде (single-tenant всё равно заполняет) | присутствует | присутствует + RLS |
| RLS-политики | — (нет механизма) | — / PG: включены | обязательны (`POLICY org_isolation`) |
| EXCLUDE/WITHOUT OVERLAPS на темпоральных | — (нет механизма) | PG-вариант: включены (generated `daterange` STORED + `btree_gist`) | включены (то же предусловие) |
| Append-only enforce | repository + SQLite-триггеры | + PG `REVOKE UPDATE, DELETE` | + PG REVOKE + триггеры |
| Backup | `VACUUM INTO` по расписанию | Litestream (LTX) → S3/MinIO / pg_dump | managed PITR |
| Шифрование at-rest | SQLCipher (ADR-015) | диск/СУБД | СУБД + инфраструктура |

### 7.2 Доказательство «в логической модели не меняется ничего»

**Утверждение.** Множество допустимых состояний данных и все контракты чтения/записи
одинаковы во всех трёх профилях.

1. **Схема одна**: единственный владелец схемы — Drift-миграции Axioma (ADR-020 §11);
   одна и та же Dart-декларация таблиц открывается как `NativeDatabase` (SQLite) и
   `PgDatabase`. Типы — common-denominator (TEXT/INTEGER/BIGINT/JSON-as-TEXT); ничего
   PG-only в колонках нет.
2. **Инварианты живут в repository-слое SDK** (P4): двойная запись — в `Ledger.post()`,
   темпоральность — в `TemporalRepository.supersede()`, tenant-scope — в репозиториях
   `axioma_data`. Слой один и тот же бинарно во всех профилях ⇒ множество достижимых
   состояний задаётся им, а не движком БД.
3. **Всё PG-специфичное — строго аддитивные ограничения** (RLS, EXCLUDE, REVOKE, триггеры),
   дублирующие уже действующие прикладные инварианты. Аддитивное ограничение сужает
   множество состояний, допускаемых *движком*, но не меняет множество состояний,
   достижимых *через SDK* — оно уже было подмножеством. Следствие: данные, созданные
   в любом профиле, валидны в любом другом.
4. **Прямое следствие для миграции между профилями**: перенос standalone→server —
   потабельный ETL через один и тот же Drift-API, сверка по встроенному инварианту
   Σдебет=Σкредит; ULID-ключи (P6) исключают конфликт ключей и позволяют слияние баз.
5. **Единственная деградация — глубина defense-in-depth**, не поведение: в SQLite-профилях
   изоляция/иммутабельность держится одной линией (repository) вместо двух. Для
   single-user standalone это осознанно принято (ADR-015) и компенсируется шифрованием
   файла + instance-lock.

Проверка утверждения автоматизируется: CI гоняет весь contract-test-suite и golden-тесты
налогового движка на обоих бэкендах и сравнивает результаты бит-в-бит (§9.3).

---

## 8. Полный перечень таблиц ядра

Детально (★) — главные; остальные — кратко. Все таблицы: `id ULID PK`, `created_at`;
все tenant-таблицы: `org_id NOT NULL`. Темпоральные (†): + `valid_from`, `valid_to`,
`recorded_at`, `superseded_by_id`.

### core_ / party_

| Таблица | Ключевые поля | Прим. |
|:---|:---|:---|
| ★ `core_organization` | name, country_jurisdiction_id, functional_currency (Δ01-1), self_party_id, settings JSON, period_locked_until, deleted_at | §2.2 |
| `core_user` | email UNIQUE, auth-поля, name, status | глобальная |
| `core_membership` | org_id, user_id, role, direction_scope | UNIQUE(org_id,user_id) |
| ★ `party_party` | kind, name, ext, is_active — идентификаторы/коды в реестрах (Δ01-2/3) | §2.3 |
| † `party_identifier` | party_id, scheme FK, value, source | Δ01-2; non-overlap (party_id, scheme) |
| `party_identifier_scheme` | scheme_key, validation JSON | каталог-контент |
| `party_industry_code` | party_id, scheme FK, code | Δ01-3 |
| † `party_status` | party_id, status_kind FK → ref_party_status_kind, source | интервальные реестры; каталог-контент (Δ01-3) |
| † `party_registration` | party_id, jurisdiction_id | история регионов |
| † `org_tax_profile` | regime_code, attrs JSON | СНО по датам, §2.6 |

### doc_ / fin_

| Таблица | Ключевые поля | Прим. |
|:---|:---|:---|
| ★ `doc_document` | doc_type, number, doc_date, party_id, status, currency, total_minor, total_tax_minor, tax_calculation_id, origin, ext, posted_at/by | §2.4 |
| ★ `doc_line` | document_id, line_no, product_ref, qty_nano, price_minor, amount_minor, tax_rule_version_id, tax_amount_minor, ext | |
| `doc_draft_entry` | status, source, предлагаемые поля, revision (optimistic lock), journal_entry_id | staging AI/OCR (ADR-010) |
| `doc_attachment` | document_id/draft_id (ровно один — CHECK), s3_key, sha256, ocr_result JSON, retention_until | ≥5 лет |
| ★ `fin_journal_entry` | document_id, occurred_on, posted_at, reversal_of_id, origin, posted_by, idempotency_key | append-only |
| ★ `fin_journal_line` | entry_id, side, account_version_id, amount_minor, currency, base_amount_minor (Δ01-6), exchange_rate_id, article_id, direction_id, party_id, tax_calculation_id, ext | §2.4 |
| `fin_account` | code, kind, currency, opened_on, closed_on | lineage |
| † `fin_account_version` | account_id, name_i18n (Δ01-7/RV-7: pack — locale-map, user — single-string), parent_path | SCD2, early binding |
| `fin_period_close` | period_end, kind, closed_by/at, reopened_by_id | append-only |
| `fin_balance_projection` | account_version_id, as_of, balance_minor, watermark | disposable (P5) |
| `fin_fx_revaluation` | period, rates snapshot, corrective entry refs | контракт переоценки |

### tax_ (все правила †)

| Таблица | Ключевые поля | Прим. |
|:---|:---|:---|
| `tax_tax` | code PK, name_i18n, level, administrator, attrs JSON | реестр налогов (Δ01-5/7) |
| `tax_regime` | code PK, payer_kinds, experiment_until, freeze_until, compatible_with | |
| ★† `tax_rule` | rule_key, tax_code, regime_code, rule_kind, jurisdiction_id, applicability JSON, date_basis, value_nano, schedule_id, formula JSON, rounding JSON, priority, legal_source_id, freeze_until, content_package_id | §3.3 |
| `tax_rate_schedule` | application (marginal/switch/split_base), base_ref | |
| `tax_bracket` | schedule_id, seq, lower_minor/lower_param_ref, rate_nano, fixed_minor, min/max_minor | |
| †`tax_deadline_rule` | rule_key, tax_code, kind, formula JSON, shift_policy | |
| `tax_obligation` | tax_code, period_key, due_on, amount_minor, status, deadline_rule_version_id | генерируемая (P5) |
| `tax_payer_state` | party_id NULL, metric_key, period_year, as_of, value, source_watermark | накопители, rebuildable |
| ★ `tax_calculation` | calculated_at, engine_version, ruleset_knowledge_at, facts_hash, facts_snapshot JSON (RV-1 I-2), document_id, total_tax_minor, status | trace-заголовок |
| ★ `tax_calc_step` | calculation_id, seq, tax_code, rule_version_id, step_kind, base_minor, rate_nano, result_minor, legal_source_id | trace-шаги |

### ref_ (глобальные, без org_id; версии †)

| Таблица | Ключевые поля | Прим. |
|:---|:---|:---|
| ★† `ref_jurisdiction` | parent_id, kind, code (ОКТМО/субъект), path, name_i18n (Δ01-7) | §3.3 |
| † `ref_activity_set` / `ref_activity_set_item` | set_key / (scheme, code_prefix) | перечни отраслевых кодов (Δ01-3) |
| † `ref_index_coefficient` | param_key, year, value | дефляторы/МРОТ/базы |
| `ref_legal_source` | kind, number, title_i18n (Δ01-7), published_at, effective_at, eo_number, url | правовой якорь |
| † `ref_production_calendar` | jurisdiction_id, cal_date, day_kind, year | UNIQUE(jurisdiction_id,cal_date) — Δ01-4; ст. 6.1 НК |
| `ref_currency` | code PK, numeric_code, minor_exponent, rounding_mode_amount/price, override_source | Δ01-6; сид контентом |
| `ref_exchange_rate` | currency_from, currency_to, rate_type, rate_date, source, rate_nano, method | PK(from,to,type,date,source) — Δ01-6/RV-8; каталог `ref_rate_source` — контент |
| † `ref_working_week` | jurisdiction_id, weekday_mask | недельная маска рабочих дней — контент (Δ01-4/RV-8; 07 §7) |
| `ref_article`, `ref_direction` | org-справочники аналитик (SCD2-lite: name-версии при необходимости) | tenant |

### regc_ / ext_ / imp_ / sync_ / sys_ / rpt_

| Таблица | Ключевые поля | Прим. |
|:---|:---|:---|
| `regc_package` | version, channel, scope, content_schema_version, signature_meta, manifest_hash | §4.3 |
| `regc_apply_log` | package_id, applied_at, sdk_version, golden_passed, status | append-only |
| `ext_field_def` | entity, owner, field_key, value_type, indexed, required, label_i18n (Δ01-7) | §5.1 |
| `ext_plugin` | plugin_key, version, min_sdk_version, manifest JSON, status | |
| `ext_plugin_schema_version` | plugin_key, schema_version, applied_at, migration_hash | |
| `ext_plugin_org` | plugin_key, enabled | активация per-tenant |
| `imp_batch` / `imp_row` | source, status / raw JSON, dedup_hash UNIQUE(org), bank_transaction_id | дедуп выписок |
| `sync_outbox` / `sync_inbox` | idempotency_key UNIQUE, schema_version, type, payload, status | ADR-007; + originNodeId/DeviceId, logicalVersion (v2 §8.2) |
| `sys_audit_record` | actor_kind (user/ai/system), actor_id, initiator_user_id, action, object_type/id, old/new JSON, reason | append-only, бессрочно |
| `sys_setting` | key UNIQUE, value JSON, updated_at | PF-1 settings-мини-дельта: per-инсталляция KV (**носитель `telemetry_opt_in`** Δ01-12/INV-OBS-4); НЕ tenant-scoped; реализация IT-3 (эпик D) |
| `org_setting` | org_id, key, value JSON, updated_at; UNIQUE(org_id, key) | PF-1: org-настройки — **источник атрибутов `subject.org.*`** словаря PDP (06 §4.2, вкл. `ai_max_tier[ability]`/`ai_tier3_enabled`); tenant; реализация IT-3 (D/AZ) |
| † `rpt_definition` | report_key; statutory — суб-пакет country pack (Δ01-8/08 §6.1) | §6.2 |
| `rpt_definition_line` | definition_id, line_no, parent_line_id, label_i18n, sign, metric_key | Δ01-8, §6.2 |
| `rpt_definition_mapping` | definition_id, line_id, selector, validity | Δ01-8, §6.2 |
| `rpt_semantic_model` | model_key, base_relation, primary_time_dim, owner, version | Δ01-8 контент, 08 §5 |
| `rpt_metric` | metric_key, type, expression, currency_role, statutory_safe, version | Δ01-8 контент, 08 §5 |
| `rpt_dimension` | dim_key, model_id, expr, kind, owner | Δ01-8 контент, 08 §5 |
| `rpt_metric_dependency` | metric_id, depends_on_metric_id | Δ01-8, derived-граф |
| `rpt_run` | report_key, definition_version_id, metric_versions, period, knowledge_at, currency_role, result_hash, payload_ref | снапшоты (Δ01-8) |
| `rpt_rollup` | metric_key, dims_hash, grain, period, value_minor, currency, watermark | Δ01-8 disposable (P5) |

### authz_ (bounded context прав — канон 06)

Полная спецификация — `06_Roles_and_Access.md` §2.2. Здесь — реестр для §8-полноты (RV-2): `authz_role`,
`authz_ability`, `authz_role_ability`, `authz_user_role` (†-lite: `valid_from/valid_to`), `authz_policy`,
`authz_delegation` (append-only, `expires_at NOT NULL`), `authz_resource_grant`, `authz_sod_rule`,
`authz_role_review`, `authz_approval` (состояние dualControl), `authz_read_audit` (append-only,
конфигурируемый retention), `authz_rules_version` (per-org + per-subject счётчик инвалидации).
Индексы: `(org_id, user_id)` на user_role/delegation; частичный `WHERE revoked_at IS NULL AND expires_at > now`.

### lic_ / bill_ / publisher_ (bounded context лицензий/биллинга — канон 13)

Полная спецификация — `13_Licensing_Billing.md` §8 (Δ01-13). Здесь — реестр для §8-полноты (RV-9):
клиентская сторона — минимальный `lic_state` (текущий lease + верификационное состояние; standalone/on-prem);
издательская сторона (license-authority / billing-backend, вне 16 модулей — D82): `lic_license` (реестр
выданных lease), `lic_activation` (история активаций/move-flow), `bill_subscription`, `bill_invoice`
(append-only, чек 54-ФЗ per operation), `usage_event` / `usage_rollup_daily`, `publisher_settlement`,
`publisher_payout_batch` (леджеры — append-only I2, §9.1).

Индексная политика — по образцу текущей схемы AiFina §5 (составные `(org_id, occurred_on)` и т.д.) +
для темпоральных таблиц: `(rule_key, jurisdiction_id, valid_from)` и `(jurisdiction_id, tax_code, valid_from)` + `tax_calc_step.rule_version_id` (ретро-поиск §3.9 п.2 — RV-1 N-5) +
частичный «текущий срез» (`WHERE superseded_by_id IS NULL`); урок 1С про дорогие исторические
срезы закрыт материализованной проекцией `tax_rule_current` (disposable).

---

## 9. Инварианты и тест-стратегия модели

### 9.1 Инварианты схемы (нарушение = блокировка мержа)

| # | Инвариант | Где enforce |
|:--|:---|:---|
| I1 | Σдебет = Σкредит per `fin_journal_entry` — **по `base_amount_minor`** (functional currency org, Δ01-6); суммы в transaction currency балансу не подлежат | `Ledger.post()` транзакция + PG CHECK/триггер |
| I2 | `fin_journal_entry`, `fin_journal_line`, `sys_audit_record`, `regc_apply_log`, `fin_period_close` + биллинг-леджеры `usage_event`, `publisher_settlement`, `publisher_payout_batch`, `bill_invoice` (Δ01-13/RV-9) — append-only | repository (insert-only) + PG REVOKE + SQLite-триггеры |
| I3 | Темпоральные таблицы: non-overlap валид-интервалов активных версий per **`(rule_key, jurisdiction_id)`** / бизнес-ключ таблицы (`party_identifier` — `(party_id, scheme)`) | `TemporalRepository.supersede()` + PG WITHOUT OVERLAPS/EXCLUDE по generated daterange (страховка) |
| I4 | `recorded_at` монотонно в цепочке версий; `superseded_by_id` ацикличен | supersede() |
| I5 | Проводка ссылается на версии счёта и налогового расчёта (`account_version_id`, `tax_calculation_id → rule_version_id`), не на «текущие» записи. Аналитики `article_id`/`direction_id`/`party_id` — сознательно late binding: исторический отчёт по ним отражает текущую структуру, не структуру на дату (§6.1) | тип API постинга |
| I6 | Постинг в закрытый период запрещён (обход = право + reason) | Ledger.post() |
| I7 | Деньги — BIGINT minor units; ставки — `*_nano`; `double` отсутствует | custom-lint SP-9 + типы Drift |
| I8 | `org_id NOT NULL` во всех tenant-таблицах; кросс-org ссылки невозможны | repository scope + RLS (PG) |
| I9 | Проводка на счёт вне `[opened_on, closed_on)` запрещена | Ledger.post() |
| I10 | `tax_rule.legal_source_id NOT NULL` — версия без правового якоря не проходит валидацию пакета и не попадает в ruleset (статуса «draft» у версии правила нет — черновики живут у издателя, не в клиентской схеме) | валидатор пакета + resolver |
| I11 | Контент-пакет не содержит исполняемого кода; неизвестные поля payload = reject | schema-валидация `axioma_regcontent` |
| I12 | Сторно нейтрально: entry + reversal ⇒ вклад в любой баланс = 0 | конструкция Reversal.of() |

### 9.2 Property-тесты налогового движка (обязательный CI-lane)

Генеративные тесты (fast-check-стиль) поверх чистой функции §3.6:

| Свойство | Формулировка |
|:---|:---|
| **Детерминизм** | ∀ (ruleset, facts): calculate() дважды → идентичный результат и trace-hash |
| **Диалект-паритет** | ∀ кейс: результат на SQLite-собранном ruleset == PG-собранном, бит-в-бит до копейки |
| **Replay** | ∀ проведённый расчёт: calculate(ruleset as-of его knowledge_at, facts из trace) == сохранённый результат |
| **Непрерывность шкал** | ∀ marginal schedule: f(base) непрерывна в границах brackets; f монотонно неубывающая по базе |
| **Switch-шкалы** | ∀ switch schedule: на границе результат меняется скачком ровно один раз; ставка до/после соответствует brackets |
| **Границы дат** | ∀ правило с valid_to=D: расчёт на D−1 берёт старую версию, на D — новую ([from,to) эксклюзивность); спец-кейсы 31.12→01.01 (НДС 20→22%) |
| **Дата-семантика** | операция с shipment=2025-12-31, payment=2026-01-05: НДС по правилам 2025, УСН по правилам 2026 |
| **Округление** | Σ(per-line rounding) vs per-document rounding расходится ≤ n копеек и соответствует decl. scope (включая `per_payer_period` — накопительное округление за период); идемпотентность округления |
| **Резолвер: детерминированность** | ∀ (date, zone, context): ровно один победитель; перестановка порядка вставки правил не меняет результат |
| **Резолвер: наследование зон** | правило субъекта перекрывает федеральное, муниципальное — оба; удаление муниципального возвращает субъектное |
| **Non-overlap** | последовательность supersede-операций (включая конкурентные) никогда не создаёт пересечения интервалов |
| **Накопители** | rebuild(журнал) == инкрементальное состояние `tax_payer_state`; после сторно rebuild == инкремент |
| **Ретро-нейтральность** | ретро-версия правила не меняет ни одного сохранённого `tax_calculation`; diff-прогон находит ровно затронутые документы |
| **Мультивалютный баланс** (RV-1 I-1) | ∀ entry с ногами в разных валютах: Σд=Σк держится по `base_amount_minor`; по transaction-валютам инвариант не применяется |
| **Сторно на version-грануле** (RV-1 I-9) | reversal копирует `account_version_id`/`tax_calculation_id` оригинала; вклад пары в `fin_balance_projection` по version_id = 0 |
| **Ничья специфичности** (RV-1 I-6) | два неэквивалентных правила с равным score+priority на одном `(rule_key, jurisdiction)` → резолв падает ошибкой, не выбирает молча по id; включая кросс-пакетный случай |
| **Свежесть накопителей** (RV-1 I-10) | calculate() с накопителем, чей watermark < позиции последнего влияющего постинга, — отклоняется до re-агрегации |

### 9.3 Golden-тесты «закон как тест»

Кейсы «вход → ожидаемый налог» с привязкой к статье НК живут **в контент-пакете** (§4.1)
и версионируются вместе с правилами: смена закона = правило + golden-кейсы одним изменением.
Клиент прогоняет golden после применения пакета (`regc_apply_log.golden_passed`);
CI издателя — на всей матрице исторических пакетов. Стартовый набор: НДС 20/22% + ступени
УСН 5/7%, НДФЛ 5 ступеней (маржинальность!), взносы 30/15,1 + МСП 15% (>1,5 МРОТ),
УСН 6/15 + минимальный 1% + региональные, ПСН (ПВД × показатель × дефлятор), каникулы, НПД.

### 9.4 NFR (численные, из V3 §8)

| NFR | Значение |
|:---|:---|
| Латентность `TaxRuleResolver` | p99 < 10 мс на строку чека (POS-критично); кэш per (org, date) покрывает шаги 1–2 резолюции (кандидаты + юрисдикция); applicability-фильтр по фактам строки/плательщика — внутри бюджета 10 мс |
| as-of запрос на истории 5+ лет | p99 < 100 мс (индексы §8 + `tax_rule_current`) |
| Объём справочников в клиентской SQLite | ≤ 50 МБ: юрисдикции — только регионы присутствия; полный ОКТМО не грузится на POS/mobile |
| Применение пакета на живой системе | PG: без остановки операций; SQLite: idle-окно (вне смены), транзакция вставок < 5 с на baseline-пакет |
| Детерминизм SQLite↔PG | 100% golden/property кейсов бит-в-бит — блокирующий CI-gate |
| Retention | финдоки ≥ 5 лет; аудит-лог бессрочно; рост standalone-файла мониторится (лимит SQLite 281 ТБ — не 1С-4ГБ, но алерт на 10 ГБ) |

---

## 10. Обсуждение — спорные развилки

### 10.1 Глубина битемпоральности

| Вариант | Плюсы | Минусы |
|:---|:---|:---|
| A. Только effective dating | минимальная схема; проще объяснять | кейс № 228-ФЗ (перезапись будущего) и споры «чем считали тогда» не воспроизводимы; аудит слабее |
| B. Лёгкая битемпоральность (append-версии + recorded_at/superseded_by) — **рекомендация** | отвечает на оба вопроса («что действовало» / «что знали»); ~4 колонки; выразимо на SQLite; replay-инвариант тестируем | нет sequenced-запросов «истории знаний об истории»; superseded-цепочки требуют дисциплины supersede() |
| C. Полный Snodgrass (sys_from/sys_to интервалами, sequenced-семантика) | академически полный time-travel | невыразим constraint'ами на SQLite; свой временной джойн-слой; ни один сценарий продукта не требует sequenced-запросов; цена >> пользы |

**Рекомендация: B.** Точка пересмотра: если появится продукт-требование «аудитор листает
эволюцию знаний о периоде как timeline» — миграция B→C возможна без потери данных
(recorded_at/superseded_by конвертируются в sys-интервалы механически). Закрепить в ADR-014.

### 10.2 DSL формул: данные vs sandboxed-выражения

| Вариант | Плюсы | Минусы |
|:---|:---|:---|
| A. Только параметры + enum-шаги (слои 1–2) — **рекомендация v1** | 100% аудируемость; детерминизм конструкцией; путь SAP/Avalara/1С; расширение enum — редкое контролируемое событие | экзотическое правило может потребовать минорного релиза SDK (но НЕ релиза для смены ставок) |
| B. + CEL-предикаты (слой 3) | закрывает длинный хвост условий применимости без релиза; выражения статически валидируемы, нет циклов | Dart-пакет `cel` dormant (~2 года, V2 №15) → свой mini-evaluator = собственная поверхность багов в налоговом контуре |
| C. Полноценный скриптинг (dart_eval/Lua/hetu) | максимум гибкости | ломает аудируемость/детерминизм/tier-политику ADR-010; 10–20x медленнее; sandbox — своя CVE-поверхность. **Отвергнуть окончательно** |
| D. Формулы в самом контент-пакете как исполняемые выражения | «всё данными» | превращает пакет в код → рушит P9 и всю модель доверия подписи. **Отвергнуть** |

**Рекомендация: A сейчас, B — по триггеру** «двух подряд случаев, когда typed-полей
applicability не хватило» (правило двух). Решение слоя 3 — отдельная секция ADR-014
со статусом deferred.

### 10.3 EAV vs JSONB vs namespace-таблицы

| Вариант | Плюсы | Минусы |
|:---|:---|:---|
| A. Классический EAV | нет миграций; «бесконечная» гибкость | нет типов; join-взрыв; отчёты — боль; отвергнут обоими лидерами (Odoo/ERPNext) |
| B. Runtime-DDL реальными колонками (путь Odoo ir.model.fields) | first-class поля, полные индексы | ALTER на живых больших таблицах; в multi-tenant PG = DDL-шторм; на SQLite + Drift кодоген runtime-DDL несовместим с типизированной схемой |
| C. JSON `ext` + реестр деклараций + генерируемые индексы; тяжёлые домены — `plg_*`-таблицы — **рекомендация** | единственная семантика, одинаковая на SQLite и PG; индексируемо на обоих (generated columns / expression-GIN); новые поля без миграций; реестр даёт типизацию, UI, MCP-схемы | типы enforce'ятся приложением, не СУБД; сложные агрегации по ext-полям медленнее реальных колонок (митигируется: частое поле «повышается» до колонки миграцией плагина) |

**Рекомендация: C** (гибрид). Правило повышения: ext-поле, попавшее в горячие
отчёты/индексы, продвигается в реальную колонку `plg_*`-таблицы очередной миграцией
плагина — путь эволюции предусмотрен. Закрепить в ADR-017.

### 10.4 Multi-leg `fin_journal_line` vs текущая 2-leg схема AiFina

Текущая `Database_Schema (AiFina)` хранит `debit_account_id`/`credit_account_id` в одной
строке. ADR-005 это **не** фиксирует (требует «сбалансированный набор дебет/кредит»,
иммутабельность, сторно — всё сохраняется). Против 2-leg: зарплата (начисление/НДФЛ/взносы),
эквайринг (выручка/комиссия), расщепление платежа не выражаются одним документом
(урок Firefly III, R3 №17). За 2-leg: проще UI и текущие отчёты AiFina.
**Рекомендация:** header+lines в SDK-ядре; для простых операций AiFina API даёт хелпер
`Ledger.postSimple(debit, credit, amount)`, генерирующий 2 ноги — UI не усложняется.
Это правка схемы продукта (не ADR), но требует обновления `Database_Schema (AiFina)` — не молча.

### 10.5 Скоуп налогов AiFina (ADR-019 — предусловие объёма реализации)

Модель данных настоящего документа поддерживает оба исхода, но объём **контента** и
таблиц-потребителей различается: (а) «расчёт-для-прогноза» (сколько отложить, календарь,
напоминания) — нужны tax_rule/obligation/payer_state; (б) «полноценная бухгалтерия»
(КУДиР, декларации, ЕНС-сверка) — плюс регламентные отчёты `rpt_*` в налоговой части и
статус налогового агента. **Рекомендация:** (а) в MVP; схема заложена так, что (б)
добавляется контентом и отчётами без изменения ядра. Требует ADR-019 до старта эпика T.

### 10.6 Мелкие развилки

- **NULL vs sentinel `9999-12-31` для `valid_to`**: выбран NULL (единая конвенция R2 §5.6, Drift-дружелюбно, нет магических дат). Минус — составные индексы с NULL чуть хуже; митигируется частичным индексом «текущего среза».
- **Хранение trace: колонка JSON vs таблица `tax_calc_step`**: выбрана таблица (запросы «все документы по правилу X» нужны ретро-workflow §3.9); JSON-дубль в `tax_calculation.summary` допустим как denorm для UI.
- **Threshold-подпись при bus factor = 1**: временная схема 1-из-2 с офлайн root — осознанный компромисс, честно фиксируется в ADR-016 с датой пересмотра (второй maintainer).

---

## 11. Новые ADR (заголовок + решение + последствия)

Нумерация согласована с R7/V3 (013 зарезервирован ссылкой в Architecture_AiFina §11).
Настоящий документ — draft-основание для ADR-014/016/017/020/023; остальные названы
для полноты реестра.

| ADR | Решение | Последствия |
|:---|:---|:---|
| **ADR-013 Client Plugin Strategy** | v1 battery-included + manifest-активация; v2 server-driven UI (rfw/Stac) для форм/отчётов; исполняемые расширения — только desktop/server (subprocess+gRPC / spawnUri); dart_eval — формулы вне налогового контура | границы для БД: UI-бандлы и manifest'ы — данные в БД/пакетах, не код |
| **ADR-014 Temporal Tax Model** (этот документ, §3) | Модуль `axioma_tax`; rule-as-data; лёгкая битемпоральность (§3.2); TemporalRepository; date_basis per-rule; rounding per-rule; чистая функция + trace; ретро-политика «закрытый период не пересчитывается, корректировка текущим»; отказ от enum-ставок (`VatCalculator` мигрирует на резолвер); чек AiResto и проводка AiFina считаются одним движком | эпик F Этапа 1 проектируется под резолвер сразу; SP-4 расширяется до Rounding Contract; расширяет ADR-005 (политика ретро) и ADR-008 (`*_nano` для ставок) |
| **ADR-015 Standalone Mode + 3 профиля** | AiFina получает профиль standalone (1 процесс, SQLite, instance-lock, детект сетевой ФС, SQLCipher); матрица §7 заменяет D13; RLS-деградация компенсируется одной линией + шифрованием | правка Architecture_AiFina §0/§1 и master plan §5 — до генерации кода |
| **ADR-016 Regulatory Content Pack** (этот документ, §4) | Формат .atcp; TUF-подпись (threshold; временно 1-из-2 при bus factor 1); модуль `axioma_regcontent`; lane `contentPackVersion` в ADR-009; air-gapped импорт; golden-тесты в пакете; rollback только supersedes-пакетом | Law Watch Agent — отдельный сервис издателя (вне SDK); ToS-каркас R5 §5.3; MVP-скоуп контента: федеральный УСН/ПСН/НДС/взносы/НДФЛ + 1–2 пилотных региона |
| **ADR-017 Schema Extensibility** (этот документ, §5) | `ext` JSON + `ext_field_def` + генерируемые индексы; `plg_*`-таблицы с независимыми миграциями; EAV запрещён; деактивация плагина не удаляет данные; ext-поля видимы в QueryBuilder/MCP/экспорте | предусловие — спайки SP-2/SP-3; правило повышения поля до колонки |
| **ADR-018 License Model** | offline **Ed25519-lease** (формализован Фазой 13 → `13_…` §2; RSA — легаси за интерфейсом), fingerprint+дрейф, TTL+grace, fail-closed, read-only при истечении | вне схемы; таблицы **`lic_*`** (`13_…` §2; было `sys_license_state` — переименовано PF-1) |
| **ADR-019 Tax Scope AiFina** | развилка §10.5 — принять ДО эпика T | определяет объём контента и `rpt_*` |
| **ADR-020 Schema Ownership** | Схемой БД владеют исключительно Drift-миграции Axioma; Serverpod ORM в cloud — транспорт/auth, `enableMigrations: false`; два владельца схемы запрещены | обвязка миграций в CI/CD своя; интеграционные тесты обоих движков с Фазы 0 |
| **ADR-021 Payroll Strategy** | зарплата = отдельный продукт-плагин с собственным решением (считать vs импортировать); наивный расчёт запрещён | схема ядра держит только импорт проводок ЗП; полный расчёт — после ADR |
| **ADR-022 SDK Layering** | слои base (core/utils/events/data/**tax**/finance) → domain (docs/parties/inventory/reports) → vertical (fiscal/receipt; ocr/bank); критический путь `utils→events→core→data→tax→finance` | master plan §4.2/4.3 пересобирается; `axioma_tax` и `axioma_regcontent` — модули №14/15 |
| **ADR-023 Global PK Policy** | ULID (uuid v7-совместимый по сортируемости) для всех PK; autoincrement запрещён | слияние баз и mode-migration ETL без remap ключей |

---

## 12. Провенанс

| Раздел | Основные источники |
|:---|:---|
| §1 Принципы | R1 §6.3; R2 §7.2; R3 §8–9; R4 §5–7; R6 §7; ADR-005/006/008 |
| §2 Ядро | Database_Schema (AiFina) (базовая структура, инварианты, RLS, индексы); axioma_data/axioma_finance (контракты API); R1 §6.1 п.9 (PayerProfile→party_status); R3 §4 (open/close счетов), §8 п.17 (multi-leg), п.24 (materialized path); R7 (a) (org_tax_profile) |
| §3 Налоговый движок | R1 §1–6 + V1 (факты НК РФ, 14 верифицированных утверждений; кейс № 228-ФЗ); R2 §1–5, §7 (темпоральные паттерны, выбор repository-слоя, 3 слоя формул, SCD2/early binding); R3 §3 (Tryton date ranges), §7–8 (bitemporal best practice, access sequence); R4 §2.2 (уроки периодических регистров), §3 (сторно vs перепроведение); V3 V-6/V-7/A-1..A-9 (date semantics, rounding, контракты) |
| §4 Контент-пакет | R5 §1, §3–4 (источники pravo.gov.ru/СОЗД, формат .atcp, TUF, каденция Sovos/Avalara, ToS); R3 §6 (прецеденты Avalara/Odoo l10n); V3 G-1..G-6, V-9 (key ceremony) |
| §5 Расширяемость | R2 §6 (сравнительная таблица EAV/JSON/таблицы, индексация generated columns/GIN); R3 §1.4/2.2/8 п.21–23 (Odoo ir.model.fields, Frappe fixtures); R4 §2.5 (ПВХ); R6 §2.2–2.3 (manifest, plugin_schema_versions); R7 (d), V3 E-1..E-6 |
| §6 Версионирование/закрытие | R2 §5 (SCD2 + report_def + report_run); R3 §4 (beancount); V3 A-6, B-8 |
| §7 Профили | R6 §3, §6 (standalone, WAL/сетевые ФС, ETL SQLite→PG, матрица режимов); R4 §1 (анти-референс файлового 1С); R7 (b); V2 №4, №7 (drift_postgres stable 1.3.x) |
| §8 Таблицы | синтез §§2–6 + Database_Schema (AiFina) §2/§5 |
| §9 Тесты/NFR | R2 §4.2 (golden/«закон как тест»); V3 §8 (NFR), A-3/A-7; master-plan SP-4/SP-9 |
| §10–11 | R7 «Реестр ADR», V3 §1/§10 (развилки V-1..V-10, порядок ADR); V2 (верификация технических утверждений) |

> Факты налогового законодательства актуальны на 2026-07-07 (верификация V1, адверсариальная);
> сами значения ставок/порогов в этом документе — **иллюстративный контент**, канонический
> источник значений — контент-пакеты, не спецификация.
