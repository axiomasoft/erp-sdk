---
title: "12 — Observability & SLO: телеметрия на трёх контурах, correlation через command-bus, SLO/error-budget, support bundle без PII"
project: Axioma (AxiomaErpSdk / AiFina / AiResto)
type: design-spec
status: reviewed (RV-9 2026-07-08, правки внесены; F-12 2026-07-08 — создана; research R9 ✅ Perplexity LIVE + adversarial)
created: 2026-07-08
inputs: [00_MASTER_PLAN_V3, 01_Data_Model_and_Tax_Engine, 02_Codebase_Architecture, 03_Developer_SDK_and_Module_Platform, 04_UI_Shell_and_Interface, 06_Roles_and_Access, 09_AI_Orchestration_UX, 10_Regulatory_Cloud, R9_observability_2026]
tags: [axioma, observability, slo, error-budget, telemetry, correlation-id, command-bus, support-bundle, opentelemetry, otlp, offline-first, 152-fz, health-signals, runbook]
---

# 12. Observability & SLO (наблюдаемость как часть продукта, а не «последующее улучшение»)

> **Назначение.** Самодостаточный канон **наблюдаемости и целевых уровней сервиса** экосистемы:
> (1) **три класса сигналов** и их разграничение — durable-**аудит** (юридический, `sys_audit_record`/
> `authz_read_audit`), disposable-**телеметрия** (метрики/логи/трейсы, bounded local store) и реактивные
> **health-сигналы** (кормят `ShellRuntimeState` 04 §2.1); (2) **correlation ID** — root минтится на входе
> каждой инициации (фабрика конвертов; read-path — PEP; RV-9), протаскивается через command-bus (03 §7.1) —
> один ключ связывает аудит (write и read), телеметрию и trace; (3) **телеметрия на трёх контурах
> деплоя** (D28: standalone — локальный лог + support bundle без PII, air-gap; local server — LAN-агрегация
> на authority-узел; cloud — полный OTLP-стек); (4) **SLO/error-budget** для критических путей
> (fiscal/sync/PDP/tax-резолвер/content-apply/print) с привязкой к порогам SP-11 (tax p99<10 мс) и SP-13
> (PDP p99<1 мс); (5) **алерты + runbook-скелеты**; (6) **мониторинг источников Regulatory Cloud** (X8,
> publisher-side); (7) **телеметрия/приватность** — 152-ФЗ, opt-in в standalone, 2-проходная санитизация
> без PII/контента документов. Документ достаточен для генерации ТЗ обсервабилити-сублоя, SLO-инструментовки
> и support-bundle-контракта **без чтения переписки**.
>
> **Внешние факты (Perplexity LIVE 2026-07-08, research R9):** **официального OpenTelemetry Dart SDK нет** —
> Dart назван «последним из топ-15 языков без официального OTel SDK»; кандидаты — `dartastic_opentelemetry`
> (донат на рассмотрении: traces ✓/metrics ✓/logs coming; OTLP gRPC+HTTP; desktop/server/web) и Workiva
> `opentelemetry` 0.18.11 (traces Beta / metrics Alpha / logs Unimplemented). Прямое следствие — **D77**:
> сигнал абстрагируется контрактом `ObservabilitySink`, ядро НЕ имеет жёсткой зависимости от конкретного
> OTel-SDK (страховка от R-11-класса рисков молодой зависимости).

---

## 0. TL;DR

1. **Наблюдаемость — в Definition of Done, не «потом» (принцип v2 §4.2).** Три класса сигналов строго
   разграничены: **аудит** (durable, юридический, append-only — `sys_audit_record` write / `authz_read_audit`
   read, уже в схеме 03 §7.1/06 §6.5) ≠ **телеметрия** (disposable, bounded ring-buffer, метрики/логи/трейсы) ≠
   **health** (реактивные производные сигналы для UI). Аудит НИКОГДА не живёт в disposable-store; телеметрия
   НИКОГДА не несёт PII/контент документа. **INV-OBS-3/5.**
2. **Обсервабилити = сквозной сублой, НЕ новый модуль (D75/ADR-084).** `axioma_utils` += `obs/` (структурный
   лог + correlation-context, zero-dep, доступен всем слоям); контракт-грань `ObservabilitySink`/
   `TelemetryContext` в `contracts/`; конкретные синки (локальный SQLite ring-buffer в `axioma_data`, OTLP-
   экспортёр-адаптер) — продуктовая проводка. **16 = 16** (нового SDK-модуля нет). Δ02-10.
3. **Correlation ID: фабрика конвертов + root-минт на каждой точке инициации (D76/ADR-085; RV-9).**
   Envelope-builder — единственная фабрика конвертов; root `correlation_id` (128-бит ULID-backed, на OTLP-wire —
   32-hex trace_id) минтится точкой инициации (UI/AXF, system/scheduler, sync-received, AI-executor, import-job);
   read-path без ambient-корреляции — PEP, пишущий `authz_read_audit`, минтит root сам. Id протаскивается в
   sync-batch / fiscal-op / print-job / KOT / MCP-tool. **`correlation_id` = `authz_trace_ref`-линковка**: один
   ключ соединяет `sys_audit_record` (write), `authz_read_audit` (read) и telemetry-span. Конверт без id
   отклоняется bus'ом (защита от hand-rolled конвертов в обход фабрики). INV-OBS-1/5.
4. **Вендор-абстрагированный OTLP, без жёсткой OTel-зависимости (D77/ADR-086).** Официального Dart OTel SDK
   нет (R9 LIVE) → целевой **проводной формат = OTLP**, но SDK за адаптером `ObservabilitySink`. Дефолт MVP —
   собственный структурный лог-пайплайн (JSON, correlated by trace_id), трейсы/метрики через OTLP-экспортёр
   там, где есть коллектор (cloud). Логи OTel в Dart не реализованы → своя лог-линия, корреляция по trace_id.
   INV-OBS-7. UV-8.
5. **Телеметрия на трёх контурах — модель идентична, отличается экспортёр (D78/ADR-087).** **Standalone:**
   локальный SQLite ring-buffer + support bundle, **облака нет**, upload — только явный opt-in/air-gap.
   **Local server:** LAN-агрегация телеметрии устройств на authority-узел (D17), опц. Litestream/коллектор.
   **Cloud:** полный OTLP + встроенные Serverpod logging/slow-query (ADR-003). Как D28 для данных: сбор один,
   ветвление — `ShellCapabilities`/экспортёр. INV-OBS-2.
6. **SLO/error-budget для критических путей (D79/ADR-088).** Каталог SLI: fiscal-op success + uncertain-rate
   (H6), sync backlog-age + drain, PDP `can()` p99<1 мс (SP-13), tax `calculate()` p99<10 мс (SP-11),
   content-apply success + staleness-age, print/KDS queue-lag, command-bus write success/p95. Каждый SLO несёт
   **error budget** и **burn-rate**-алерт; алерты — детерминированно из измеренных SLI, не из эвристик. RV-9:
   нечисловые пороги («< целевого») — держатель калибровки SP-28, алерт до калибровки не заводится; спайк-цель
   (SP-11/13) ≠ алерт-порог. INV-OBS-6.
7. **Алерты + runbook-скелеты.** Каждый SLO-порог → алерт с runbook (symptom / diagnostic / mitigation /
   verification / escalation / post-actions). Скелеты §6: sync-backlog-growth, fiscal-uncertain-spike,
   content-staleness, PDP-latency-regression, regcloud-source-down.
8. **Health-as-product: телеметрия кормит UI (D81/ADR-090).** Производные сигналы (`connected`, `syncBacklog`,
   `contentStaleness`, disk-free, license-deadline, migration-status) вычисляются обсервабилити-сублоем и
   поднимаются в `ShellRuntimeState` (04 §2.1) → capability-banner (04 §2.3). Наблюдаемость — продуктовая
   поверхность, не только ops-дашборд (v2 §4.2).
9. **Мониторинг Regulatory Cloud — publisher-side (D81/ADR-090, X8).** `axioma_regcloud` = publisher-инфра вне
   16 модулей (D60) → своя ops-телеметрия: source-freshness heartbeat (pravo.gov.ru/api.duma техработы — R-11),
   agreement-rate / rejection-rate (escalation >5%/48ч — D64), stage-latency, extraction-confidence-распределение,
   SLA доставки от публикации закона (D67). Отдельный телеметрический домен, НЕ клиентский PII.
10. **Приватность/152-ФЗ — телеметрия opt-in, support bundle без PII (D80/ADR-089).** Телеметрия в standalone —
    **opt-in**, согласие хранится локально, отключение **очищает** local telemetry-store. **2-проходная
    санитизация** (на запись И на экспорт): ни PII, ни контента документов, ни сырых финансовых значений, ни
    ПДн контрагентов. Support bundle = allow-list включаемого (`obs_*` + manifest; RV-9) + временное окно +
    редакция, явно инициируется пользователем,
    at-rest — SQLCipher (уже в standalone). Cloud-телеметрия — под tenancy, данные в РФ (D14). INV-OBS-3/4.

---

## 1. Принципы

| # | Принцип | Следствие в дизайне |
|:--|:---|:---|
| **P-O1** | **Наблюдаемость — часть DoD, не «улучшение».** Для offline-first + фискального + мультитенантного контура диагностируемость — требование прода (v2 §4.2). | Сигналы проектируются в Этапе 0.5 (H7/H8) до кода прода; instrumentation — сквозная, не дописывается позже. §2. D75. |
| **P-O2** | **Три класса сигналов не смешивать.** Аудит durable/юридический; телеметрия disposable/bounded; health — реактивная производная. | `sys_audit_record`/`authz_read_audit` ≠ `obs_*` ring-buffer ≠ `ShellRuntimeState`. §2.1. INV-OBS-5. |
| **P-O3** | **Один ключ связывает всё — корреляция с точки инициации.** RV-9: envelope-фабрика минтит root на каждом входе (UI/scheduler/sync/AI/import); read-path — PEP; command-bus протаскивает. | `correlation_id` в envelope → sync/fiscal/print/MCP; = `authz_trace_ref`. §3. D76. |
| **P-O4** | **Телеметрия не в горячем пути и не роняет бизнес-логику.** Сбой/переполнение телеметрии ≠ сбой продукта. | In-memory queue + фоновый воркер; переполнение → дроп low-priority, не блок; сбой экспорта не влияет на корректность. §2.2. INV-OBS-2. |
| **P-O5** | **Никакого PII/контента в телеметрии — by construction.** Наблюдаемость не добавляет приватностного риска сверх необходимого (152-ФЗ). | Строгая схема событий; 2-проходная санитизация (запись+экспорт); коды/флаги/псевдо-id, не значения. §8. D80. INV-OBS-3. |
| **P-O6** | **Проводной формат — OTLP; SDK — за адаптером.** Официального Dart OTel нет (R9); жёсткая привязка = R-11-риск. | Контракт `ObservabilitySink`; дефолт — свой лог-пайплайн + OTLP-экспортёр опц.; смена SDK не трогает ядро. §2.3. D77. INV-OBS-7. |
| **P-O7** | **Один сбор — три контура.** Как D28 для данных: логическая модель телеметрии идентична, отличается экспортёр. | Standalone=local+bundle, local=LAN-агрегация, cloud=OTLP; ветвление — `ShellCapabilities`. §4. D78. |
| **P-O8** | **SLO — измеримый порог, алерт — детерминированный.** Error budget вместо «кажется, тормозит». | Каталог SLI с числовыми порогами (SP-11/SP-13-привязка; нечисловые — держатель SP-28, RV-9); burn-rate-алерты из измеренных SLI. §5. D79. INV-OBS-6. |
| **P-O9** | **Наблюдаемость — продуктовая поверхность.** Владелец видит здоровье системы в UI, не в Grafana. | Health-сигналы → `ShellRuntimeState` (04 §2.1) → capability-banner (04 §2.3). §7. D81. |

---

## 2. Модель сигналов и контур сбора

### 2.1 Три класса сигналов (строгое разграничение — INV-OBS-5)

| Класс | Назначение | Хранилище | Retention | PII | Канон |
|:---|:---|:---|:---|:---|:---|
| **Аудит** (durable) | «кто что сделал/прочитал» — юридическая/безопасностная доказательная база | `sys_audit_record` (write, 03 §7.1), `authz_read_audit` (read-obligation `auditRead`, 06 §6.5), `ai_action_trace` (09/Δ01-9), `regc_apply_log` (10) | RV-9 per-table: `sys_audit_record` — бессрочно (финдоки ≥5 лет, D14); `authz_read_audit` — конфигурируемый, дефолт 3 года (06 §6.5); `ai_action_trace` — держатель retention 00 §12.2 (152-ФЗ-строка); `regc_apply_log` — ≥ сроков фискального хранения; все append-only (I2) | содержит по определению (subject/resource) — защищён PDP/RLS, не экспортируется в телеметрию | 06 §6.5, 09 §10, 10 |
| **Телеметрия** (disposable) | метрики / логи / трейсы для диагностики и SLO | `obs_*` — bounded local ring-buffer (отдельный SQLite-файл/сегменты), НЕ в бизнес-схеме/бэкапе | окно (дефолт 7 дней) + per-signal квоты; evict-oldest; дроп debug раньше error | **запрещён** — коды/флаги/псевдо-id (2-проходная санитизация §8) | этот док §2.2 |
| **Health** (реактивный) | производные сигналы для UI и capability-banner | не персистится — реактивная грань `ShellRuntimeState` (04 §2.1) | текущее значение | нет | 04 §2.1/§2.3 |

**Почему разграничение — инвариант, а не соглашение.** Смешать аудит с телеметрией = либо потерять юр-запись
при evict ring-buffer, либо утечь PII в диагностику. Аудит пишется через command-bus и PDP-obligations
(уже спроектировано 03/06), **телеметрия только наблюдает** и никогда не является источником истины для
прав/финансов/фискализации. Линковка между классами — только через `correlation_id` (§3), не через общий
стор.

**RV-9 — retention и провенанс SLI.** (1) После prune `authz_read_audit` (дефолт 3 года) кросс-классовая
диагностика деградирует до write-only — честная деградация, не потеря юр-записи. (2) SLI, соответствующие
security/fiscal-событиям (deny-rate, fiscal uncertain-result, tier-gate rejections), **деривируются из
durable audit-класса**; `obs_*` держит только эфемерные агрегаты — потеря телеметрии не теряет события.

### 2.2 Пайплайн: collection → local store → export (R9 §core-architecture)

```
[app-код: log()/metric()/span() через obs/-фасад axioma_utils]
      │  (correlation-context из Zone; НЕ блокирует — in-memory queue)
      ▼
(A) COLLECT   → структурное событие {ts, level, code, correlation_id, span_id?, fields:{...}}
                санитизация-проход #1 (на запись): маска/дроп PII-паттернов (§8)
      ▼
(B) LOCAL STORE → obs_* ring-buffer (append-only сегменты/SQLite): per-signal квоты
                  (logs/metrics/traces), evict-oldest, дроп debug<error при заполнении,
                  crash-safe (validate+recreate при повреждении); at-rest SQLCipher (standalone)
      ▼
(C) EXPORT (pluggable, читает из local store — offline = концерн экспортёра, не кода):
      ├─ телеметрия-бэкенд: фоновый воркер, batch+gzip, backoff+jitter, монотонный offset,
      │    идемпотентность по event_id; metered-network hint; «upload now» вручную;
      │    санитизация-проход #2 (на экспорт) — library-события вне схемы → DROP (RV-9 §8.2), остальное — редакция
      └─ support bundle (§8): окно + manifest + редакция → один архив, инициирует пользователь
```

**Ключ дизайна:** горячий путь дёшев (queue + фоновый воркер, не sync-on-event); offline vs online — это
про экспортёр, а не про весь код. «Нет сети никогда» — базовый кейс standalone/air-gap, не ошибка.

### 2.3 Обсервабилити-сублой (D75/ADR-084 — 16 = 16; Δ02-10)

| Компонент | Где живёт | Ответственность |
|:---|:---|:---|
| `obs/`-фасад (структурный лог, correlation-context, span-API) | сублой **`axioma_utils`** (zero-dep, доступен всем слоям, как и остальной utils) | публичный API узкий: `log(code, fields)`, `startSpan/endSpan`, `metric`, `captureException`; correlation-context в Zone |
| контракт `ObservabilitySink` / `TelemetryContext` | **`contracts/`** (внутренний интерфейс, как `SyncableEntity`/`Authz` — 02 §8.4) | абстрагирует конкретный SDK/экспортёр; ядро от OTel не зависит (D77). Contracts/ 5→5 по числу пакетов |
| локальный ring-buffer-синк | **`axioma_data`** (рядом с data-концернами; отдельный telemetry-файл, НЕ бизнес-БД) | bounded store §2.2 B; квоты/evict/crash-recovery |
| OTLP-экспортёр-адаптер | продуктовая проводка (`aifina_sdk`/`airesto_sdk`) | опц.; Dartastic/Workiva/собственный — за `ObservabilitySink`; активен там, где есть коллектор (cloud/local) |
| SLO/алерт/runbook-конфиг | **ops-артефакт** (не модуль): YAML/декларация в репо продукта | пороги §5, алерт-политики §6; версионируется, не код |

**16 = 16 сохраняется:** нового SDK-модуля нет — `obs/` = сублой utils, `ObservabilitySink` = грань
contracts (как `MigrationSourceAdapter` §11-Δ02-9 поднят внутри), синк = data-концерн, экспортёр = продуктовая
проводка, SLO-конфиг = ops. Обсервабилити **сквозная** (её зовёт каждый слой) → место — на дне графа
(`axioma_utils`), чтобы не создавать обратных рёбер (аналогия `Authz`-грани, потребляемой гейтами, 00 §4.2).

---

## 3. Correlation IDs через command-bus (D76/ADR-085)

### 3.1 Envelope + propagation

RV-9: **envelope-builder — единственная ФАБРИКА конвертов**, но root `correlation_id` минтится **каждой
точкой инициации**: UI-инициация (AXF), system/scheduler, sync-received операция, AI-executor, import-job,
fiscal-recovery loop. Единый write-path (03 §7.1: «UI-actions (AXF), автоматизации и AI зовут одни и те же
команды») гарантирует, что все они проходят через фабрику. Корреляция порождается на **входе запроса/сессии**
(request-scoped envelope / Zone-seed), не только на command-bus: read-path (repository-слой, команды нет)
без ambient-корреляции — PEP, пишущий `authz_read_audit`, минтит root id сам (§3.2). Bus отклоняет конверт
**без** id — защита от hand-rolled конвертов в обход фабрики, а не от легитимных вызовов (иначе отклонение
DoS-ило бы sync-received/import/scheduler). Command envelope несёт:

```
CommandEnvelope {
  command_id,            // ULID (D29)
  correlation_id,        // 128-бит, ULID-backed (RV-9); root — на точке инициации, наследуется вниз
  causation_id?,         // id команды-причины (цепочка)
  initiator: {user_id, actor_kind, session},  // из аутентифицированной сессии (INV-ASSIST-5)
  ...
}
```

`correlation_id` протаскивается в **порождённые операции**: `sync_batch` (M2.1), `fiscal_op` (M2.3, ККТ),
`print_job`/`KOT` (H5/AiResto), `mcp_tool_call` (09), проекции (P3). Границы процессов (LAN handheld→hub,
client→cloud) переносят его в заголовках (traceparent/baggage — R9). Каждый telemetry-span и лог-событие
несут тот же `correlation_id`.

**RV-9 — формат.** `correlation_id` = 128-битное значение (ULID-backed, ADR-023); на OTLP-wire рендерится
как 32-hex `trace_id` (traceparent-совместимо; OTLP trace_id = 16 байт); `span_id` — отдельное поле, не
часть correlation_id. Снимает несовместимость «W3C-traceparent» vs «ULID/строка» (Δ01-12 согласован).

### 3.2 Линковка аудит ↔ телеметрия ↔ trace (INV-OBS-1/5)

`correlation_id` **= `authz_trace_ref`-линковка**: один ключ соединяет три класса сигналов, не сливая их
сторы:

- `sys_audit_record.correlation_id` (write-решение allow, команда исполнилась — 03 §7.1) — Δ01-12;
- `authz_read_audit.correlation_id` (read-obligation `auditRead`, sensitive-данные — 06 §6.5) — Δ01-12;
- telemetry-span/лог (disposable) — тот же id.

Результат: инцидент диагностируется сквозь классы (телеметрия показала латентность → по `correlation_id`
поднимается точная команда в аудите → её PDP-trace 06 §5.2), **без** хранения PII в телеметрии и **без**
дублирования логики. RV-9: `authz_read_audit` пишется на READ-пути (repository-слой, команды нет) — без
request-scoped корреляции (§3.1) весь read-класс выпадал бы из линковки; при отсутствии ambient-id PEP
минтит root id в момент записи. **Конверт без `correlation_id` отклоняется bus'ом** (fail-closed для
линковки аудита — INV-OBS-1); достижимо только в обход фабрики конвертов — легитимные инициации всегда
минтят root (§3.1). Линковка write-решения с его причиной — security-релевантна: 06 §6.5 (read-audit) +
03 §7 (write-deny аудит, RV-2 N2) (PF-1: было «06 §188» — номер строки, не секции; RV-9: указатель разведён —
write-deny живёт в 03 §7, не в 06 §6.5).

---

## 4. Три контура деплоя (D78/ADR-087)

Логическая модель телеметрии **идентична** (как D28 для данных); отличается только экспортёр и агрегация.
Один build-артефакт, ветвление — `ShellCapabilities` (04 §2), а не код.

| | **Standalone** (файловый) | **Local server** | **Cloud** |
|:---|:---|:---|:---|
| Сбор | `obs/`-фасад → local ring-buffer | то же на каждом устройстве | то же |
| Хранилище телеметрии | SQLite ring-buffer, at-rest SQLCipher | локальный ring-buffer + агрегация на **authority-узле** (D17) | OTLP → коллектор/бэкенд |
| Экспорт | **нет облака**; `upload now` только opt-in/air-gap | опц. Litestream/коллектор (LAN); LAN-агрегация handheld/KDS/POS → hub | полный OTLP/gRPC + встроенные Serverpod logging/slow-query (ADR-003) |
| Диагностика поддержки | **support bundle** (§8) — основной форензик-артефакт | support bundle с hub + опц. дашборд | дашборды/трейсы бэкенда |
| SLO-мониторинг | локальные health-сигналы (§7); ретро по bundle | hub считает SLI по LAN | полный SLO/burn-rate |
| Приватность | **opt-in телеметрия**, согласие локально (§8) | opt-in per-инсталляция | под tenancy, данные в РФ (D14, 152-ФЗ) |

**Standalone — не «урезанный cloud»:** для ИП/микро без Docker основной канал диагностики — не всегда-онлайн
телеметрия, а **user-initiated support bundle** (R9). Инвестиция в bundle-пайплайн (§8) окупается: это
единственный форензик, когда клиент не разрешает постоянную телеметрию.

**AiResto local-контур:** authority-узел (D17) уже сериализует мутации/фискализацию/routing — он же
**естественная точка агрегации** телеметрии LAN-устройств (handheld/KDS/POS heartbeat, printer-queue-lag),
без отдельной инфраструктуры.

---

## 5. SLO / error budget (D79/ADR-088)

### 5.1 Каталог SLI критических путей

| Критический путь | SLI | Целевой порог (SLO) | Источник порога |
|:---|:---|:---|:---|
| **Fiscal-op (54-ФЗ, ККТ)** | success-rate; **uncertain-result-rate** (H6); latency чека | uncertain-result → 0 нерасшитых после recovery; чек p99 < целевого (SP-28-калибровка, RV-9) | H6 (fiscal recovery), M2.3 |
| **Sync** | **age of oldest unsynced event** (backlog-age); backlog-depth; success-rate | oldest-unsynced < N мин in-venue; drain после восстановления сети | M2.1; v2 §4.2 |
| **PDP `can()`** | p99 latency (прогретый снапшот) | **p99 < 1 мс** (50 ролей × 500 политик); `canBatch` 200 пар < 10 мс | **SP-13** (00 §8) |
| **Tax `calculate()`** | p99 latency на строку чека | **p99 < 10 мс/строку** (кэш ruleset per (org,date)) | **SP-11** (00 §8) |
| **Content-apply (regcontent)** | apply-success; verify-fail-rate; **staleness-age** (дней с последнего пакета) | verify-fail → 0 применённых; staleness < каденции (2 нед stable, D67) | 10 §8, X8 |
| **Print / KDS** | printer-job-lag; KOT-dispatch-latency | lag < целевого (SP-28-калибровка, RV-9); POS не ждёт печать (D18) | H5, D18 |
| **Command-bus write-path** | success-rate; p95 latency; idempotency-collision-rate | p95 < целевого (SP-28-калибровка, RV-9); collision → 0 двойных write (idempotency key, SP-19) | 03 §7.1, 09 SP-19 |
| **App/DB здоровье** | local disk-free; migration-status; WAL-health (instance-lock/network-FS, 00 §5) | disk > порога; миграция consistent; сетевая ФС в standalone → блок | 00 §5, M3.9 |
| **License** | license-status; next-validation-deadline | не истекла; предупреждение до дедлайна | ADR-018, F-13 |
| **AI tool-exec** | tier-gate-rejection-rate; turn-latency (SP-19); verifier-stop-trips | rejection в норме; turn p95 < целевого (SP-28-калибровка, RV-9); нет unbounded-ReAct | 09 §10, SP-19 |

**RV-9 — примечания к каталогу.** (1) Пороги «< целевого» — нечисловые: держатель калибровки — **SP-28**
(Этап 3.5); до численной калибровки — измерение без алерта (INV-OBS-6). (2) **Спайк-цель ≠ алерт-порог:**
SP-11/SP-13 p99 — PASS-критерии спайка на прогретом снапшоте; переиспользовать их как burn-rate-порог =
нулевой headroom и перманентный burn (03 §5.2 сам ожидает кэш-шторм после инвалидации). Алерт-порог =
sustained-window (p99 > порога на окне W, исключая post-invalidation warm-up) + headroom от прод-baseline;
SP-28 калибрует оба. (3) SLI security/fiscal-событий (deny-rate, fiscal uncertain-result, tier-gate
rejections) деривируются из durable audit-класса (§2.1); `obs_*` — эфемерные агрегаты: потеря телеметрии
не теряет события.

### 5.2 Error budget + burn-rate (INV-OBS-6)

Каждый SLO с целью доступности несёт **error budget** = (1 − SLO) за окно. Алерты — по **burn-rate**
(скорость сжигания бюджета), детерминированно из измеренных SLI, **не из эвристик** «кажется, медленно»:

- быстрый burn (напр. 2% бюджета за 1 ч) → страничный алерт (немедленный);
- медленный burn (напр. 10% за 6 ч) → тикет-алерт.

Пороги-цели доступности по контуру: **in-venue POS/fiscal (AiResto)** — высокая (простой = потеря выручки);
**AiFina cloud** — стандарт SaaS (напр. 99.9%). Конкретные числовые цели калибруются в SP-28 на прогретых
прототипах (числа-цели — ops-конфиг, не хардкод).

### 5.3 Привязка к спайкам

SLO-инструментовка **переиспользует** уже запланированные спайки латентности: SP-11 (tax-резолвер p99),
SP-13 (PDP p99), SP-19 (оркестрация turn-latency + idempotency). Новый **SP-28** — свести их в error-budget-
инструментовку + burn-rate-алерт-прототип на критических путях (fiscal/sync/content-apply), не замерявшихся
своими спайками.

---

## 6. Алерты + runbook-скелеты

Каждый SLO-порог → алерт с runbook по канону operator-трека (symptom / diagnostic / mitigation / verification
/ escalation / post-actions). Скелеты (заполняются в Этапе 3.5/prod-готовности; здесь — форма и минимум):

| Runbook | Symptom (алерт) | Diagnostic | Mitigation | Escalation |
|:---|:---|:---|:---|:---|
| **RB-SYNC-BACKLOG** | age-of-oldest-unsynced > N мин | по `correlation_id` — застрявший batch; сеть/authority-узел живы? split-brain? | восстановить LAN/authority (D16); дренаж очереди; degraded-mode UX (P6) | on-call при split-brain локального контура (v2) |
| **RB-FISCAL-UNCERTAIN** | uncertain-result-rate > 0 после recovery | ККТ FFI-статус (R-1); ОФД-канал; H6-очередь reconciliation | H6-recovery: сверить чек↔проводка; ручное подтверждение фиск-операции | немедленно (54-ФЗ: чек≠проводка = нарушение) |
| **RB-CONTENT-STALE** | staleness-age > каденции | последний `regc_apply_log`; entitlement-статус (D66); канал stable/urgent жив? | применить свежий пакет; при lapse — read-only + баннер (INV-REGC-9); air-gap импорт файлом | publisher-side X8 (источник/пайплайн) |
| **RB-PDP-LATENCY** | PDP p99 > алерт-порога на sustained-окне W, искл. post-invalidation warm-up (RV-9: SP-13 p99<1мс — спайк-цель, не алерт-порог; порог = baseline + headroom, калибрует SP-28) | размер снапшота; инвалидация кэша (per-subject vs org, RV-2 I2); busy-тенант | прогреть снапшот; проверить `authz_rules_version`-гранулярность | арх-ревью если структурная регрессия |
| **RB-REGCLOUD-SOURCE** | source-freshness heartbeat протух (TL;DR#9/F-12.7/D81 — RV-9: был указатель «§8», но §8 = privacy) | api.duma техработы (R-11)? pravo.gov.ru RSS? fallback-источник сработал? | переключить на fallback-канал (D63 Stage 0); ручной прогон Law Watch | publisher on-call; SLA-lag (D67) |

**Правило:** алерт без runbook не заводится (иначе алерт-шум без действия); runbook-скелет = часть DoD
prod-готовности контура, не «потом».

---

## 7. Health-as-product signals (D81/ADR-090)

Наблюдаемость — **продуктовая поверхность**, не только ops-дашборд (v2 §4.2). Обсервабилити-сублой вычисляет
производные health-сигналы из телеметрии/локальных метрик и поднимает их в реактивную грань `ShellRuntimeState`
(04 §2.1/ADR-045-амендмент) → capability-banner (04 §2.3):

| Health-сигнал | Источник | UI-эффект (04) |
|:---|:---|:---|
| `connected` | сетевой/authority-heartbeat | banner offline/degraded (04 §2.3); silent-fallback запрещён (INV-ASSIST-6, 09 §7) |
| `syncBacklog` | age-of-oldest-unsynced (§5.1) | индикатор «N операций не синхронизировано» |
| `contentStaleness` | staleness-age (§5.1) | баннер «правила старше N дней» (10 §8, D66) |
| `diskFree` / `migrationStatus` | app/DB здоровье (§5.1) | предупреждение до отказа (standalone) |
| `licenseStatus` | license-deadline (§5.1) | предупреждение до истечения (ADR-018) |

Разграничение (04 §2 RV-8): это **динамические** health-сигналы (`ShellRuntimeState`), НЕ статические
`deployCaps`/`entitlementCaps` (04 §2.1); модуль их **не** видит и не ветвится по ним в коде — только
декларативная оболочка отражает их в UI.

---

## 8. Телеметрия / приватность / support bundle (D80/ADR-089 — 152-ФЗ)

### 8.1 Приватность и opt-in (152-ФЗ)

- **Телеметрия в standalone — opt-in** для неэссенциальных сигналов (usage/perf). RV-9 — crash/error:
  exception message/stack = наивысший PII-риск (heap-значения, memo документа в сообщении) → crash-payload
  через тот же allow-list (§8.2): коды + стек-фреймы **без** locals/heap-значений; exception-message
  структурно отсекается (код ошибки + тип, не free-text) — либо канал целиком opt-in; статус per-юрисдикция —
  явный, дефолт-консервативный. **Согласие хранится локально**, уважается системный DO_NOT_TRACK.
- **Отключение телеметрии = one-click stop + purge** локального telemetry-store.
- **Строгая схема событий upfront:** какие поля, типы, могут ли содержать PII. Ни сырого пользовательского
  ввода, ни **контента документов** (memo/инвойс/договор — untrusted, 09 §8), ни **сырых финансовых значений**,
  ни ПДн контрагентов, ни путей с именами/email/user-id — только **коды ошибок, флаги, псевдонимные id**
  (стабильный `installation_id`, не раскрывающий личность).
- **Cloud-контур:** операционная телеметрия под tenancy, данные в РФ (D14); то же PII-исключение.

### 8.2 Двухпроходная санитизация (INV-OBS-3)

Центральный шаг санитизации выполняется **дважды**: (1) на запись в local store — ловит app-generated
события; (2) на экспорт — ловит **library-generated** события (сторонние пакеты логируют мимо схемы).
RV-9 — **allow-list-first**: deny-list дыряв by construction (лог зависимости «posting failed for amount
152340.00, party ООО Ромашка» не матчится ни одним паттерном) → библиотечные события, **не соответствующие
заявленной схеме событий (§8.1), дропаются по умолчанию**; блэклист-паттерны (email/токены/пути/ИНН-подобные,
маскирование/усечение) — defense-in-depth на уже allow-listed полях, не первичный барьер. Шифрование at-rest (SQLCipher,
уже в standalone) для операционных, но не-PII данных. Загрузка — только TLS с проверкой сертификата.

### 8.3 Support bundle (H8)

- **Временное окно** (напр. «последние 24 ч») логов/трейсов/метрик + метаданные конфигурации (версия app/
  OS/feature-flags) + **manifest** (JSON: состав, версии схем, время генерации).
- Только выбранные компоненты (sync/domain, не все UI-события); **санитизация** (§8.2) до записи в bundle.
- Один сжатый архив (`.zip`/`.tar.gz`), консистентная раскладка для support-тулинга.
- **Явно инициируется пользователем** (кнопка «Help / Диагностика»), с summary состава и напоминанием, что
  персональных/документных данных внутри **нет**.
- RV-9: bundle собирается **ALLOW-LIST'ом включаемого** (`obs_*`-классы + manifest + конфиг-метаданные),
  а не перечислением исключений. **Весь audit-класс §2.1** — `sys_audit_record`/`authz_read_audit`/
  `ai_action_trace`/`regc_apply_log` — вне allow-list'а by construction: юр-запись под PDP, не диагностика
  (было перечисление трёх таблиц — PII-плотный `authz_read_audit`, «кто-читал-что-sensitive», выпадал из
  исключения).

---

## 9. Инварианты и спайки

### 9.1 Инварианты фазы (семейство INV-OBS-*; канон — этот док)

| ID | Инвариант | Форма enforcement |
|:---|:---|:---|
| **INV-OBS-1** | RV-9: root `correlation_id` минтится каждой точкой инициации через фабрику конвертов (UI/scheduler/sync-received/AI/import) либо read-path PEP (команды нет); порождённые операции (sync/fiscal/print/KOT/MCP) наследуют id; конверт без id отклоняется bus'ом (fail-closed; достижимо только в обход фабрики) | фабрика конвертов + PEP-минт §3.1/§3.2; гейт command-bus (03 §7.1); property-тест «нет команды и нет записи `authz_read_audit` без correlation_id» |
| **INV-OBS-2** | Телеметрия не в горячем пути и не роняет бизнес-логику; переполнение/сбой → дроп low-priority, не блок/креш/порча | queue+фоновый воркер §2.2; квоты/evict; property-тест «сбой синка ≠ сбой команды» |
| **INV-OBS-3** | Ни PII, ни контента документа, ни сырых финзначений, ни ПДн в телеметрии/support bundle; санитизация 2-проходная (запись+экспорт) | RV-9 allow-list-first pipeline: схема событий §8.1; вне-схемные library-события → drop, блэклист = defense-in-depth §8.2; bundle = allow-list включаемого §8.3; redaction-lint + property-тест «bundle не содержит PII-паттернов» (SP-29) |
| **INV-OBS-4** | Телеметрия в standalone — opt-in; согласие локально; отключение очищает telemetry-store; cloud — под tenancy, но то же PII-исключение | consent-флаг (`sys_setting`); purge-процедура §8.1; тест «disable → store пуст» |
| **INV-OBS-5** | Три класса сигналов не сливаются: аудит durable/append-only ≠ телеметрия disposable/bounded ≠ health реактивный; линковка (вкл. read-класс `authz_read_audit`, RV-9) только по `correlation_id`, не общим стором | раздельные хранилища §2.1; `obs_*` вне бизнес-схемы/бэкапа; аудит через PDP-obligations (06) |
| **INV-OBS-6** | RV-9: каждый критический путь имеет явный SLI + числовой порог ЛИБО явного держателя калибровки (SP-28); алерт не заводится до численной калибровки; алерт — детерминированно из измеренного SLI по burn-rate (sustained-window; спайк-цель ≠ алерт-порог), не из эвристики | каталог §5.1 + RV-9-примечания + error-budget §5.2; SLO-конфиг как ops-артефакт; алерт без runbook не заводится (§6) |
| **INV-OBS-7** | Сигнал абстрагирован контрактом `ObservabilitySink`; ни один модуль не имеет жёсткой зависимости от конкретного OTel-SDK; local ring-buffer bounded (квота, evict-oldest) | грань `contracts/` §2.3; квоты §2.2; compile-гейт «utils/obs не импортирует конкретный OTel-пакет» |

Семейство `INV-OBS-*` опирается на: I2 (append-only аудит, 01 §9.1), INV-AZ-* (read-audit obligations, 06 §9),
ShellRuntimeState (04 §2.1). Не рантайм-проверки логики — форма контракта/пайплайна/схемы + property/контракт-
тесты (SP-27..29).

### 9.2 Спайки (риск-первыми)

| SP | Вопрос | Выход | Вход |
|:---|:---|:---|:---|
| **SP-27** | **OTel-Dart адаптер + local ring-buffer.** Dartastic vs Workiva vs собственный лог-пайплайн (R9: официального SDK нет; logs не реализованы); OTLP-экспорт из Shelf/Serverpod-хендлера (интерцептор, нет офиц. интеграции — R9); стоимость записи ring-buffer на горячем пути; бит-в-бит корректность propagation `correlation_id` через границы процессов (LAN/cloud) | контракт `ObservabilitySink` + дефолт-синк (local) + опц. OTLP-адаптер; замер overhead на low-end железе | Этап 0.5 (H7) → Этап 1 (utils) |
| **SP-28** | **SLO-инструментовка + error-budget.** Свести SP-11/SP-13/SP-19-замеры в SLI критических путей; замерить не-покрытые (fiscal-op, sync-backlog-age, content-apply); burn-rate-алерт-прототип; калибровка числовых целей доступности по контуру (in-venue vs cloud) | SLO-конфиг (ops-артефакт) + burn-rate-алерт-прототип + числовые цели | Этап 3.5 (prod-готовность); совмещаемо с SP-11/13/19 |
| **SP-29** | **Support-bundle редакция.** Корректность 2-проходной санитизации (property-тест: bundle НЕ содержит PII/контент-паттернов на корпусе реальных логов, вкл. library-generated); manifest-схема; air-gap-экспорт; покрытие блэклист-паттернов (email/ИНН/пути/токены) | контракт support-bundle + redaction-property-тесты + manifest-схема | Этап 3.5 (H8); standalone-канал |

---

## 10. Ретро-дельты (НОРМАТИВНЫЙ канон; в доках-целях — маркеры сюда)

Конвенция как 07/08/09/10/11: этот раздел — единственный канон намерения; при расхождении инлайн-текста —
канон здесь. Дельты фазы 12 → доки 01 (`Δ01-12`) и 02 (`Δ02-10`).

### 10.1 Схема (01) — Δ01-12

| Δ | Правка |
|:--|:--|
| **Δ01-12** | (1) **Линковка аудита:** `sys_audit_record` (03 §7.1) и `authz_read_audit` (06 §2.2) += колонка **`correlation_id`** (RV-9: 128-бит, ULID-backed; на OTLP-wire — 32-hex `trace_id`, traceparent-совместимо; `span_id` отдельно — §3.1) — один ключ соединяет write/read-аудит с telemetry-span (§3.2, INV-OBS-1/5). (2) **Consent-флаг:** `sys_setting`-запись `telemetry_opt_in` (bool, per-инсталляция; дефолт off в standalone — §8.1, INV-OBS-4). (3) **Disposable-телеметрия `obs_*`** — **вне канонической бизнес-схемы**: отдельный telemetry-store (SQLite-файл/сегменты, at-rest SQLCipher в standalone), bounded ring-buffer (per-signal квоты, evict-oldest, crash-recovery §2.2). `obs_*` — **НЕ несущие, НЕ audit-class, mutable/disposable, не в бэкапе, не в mode-migration-паритете** (DoD 07 §10.4 carve-out, как `rpt_rollup` 08 / `regc_tuf_state` 10). Формально телеметрия может жить в собственном файле вне Drift-схемы (движок сам управляет ring-buffer'ом) — SP-27 решает. Все ключи (где применимо) — ULID (ADR-023). Канон — 12 §2/§3/§8. Маркер в 01 → §11. |

### 10.2 Топология кода (02) — Δ02-10

| Δ | Правка |
|:--|:--|
| **Δ02-10** | (1) **`axioma_utils` += сублой `obs/`** (структурный лог + correlation-context в Zone + span/metric-API; zero-dep, на дне графа — сквозная обсервабилити не создаёт обратных рёбер, аналогия `Authz`-грани). НЕ новый модуль. (2) **`contracts/` += грань `ObservabilitySink`/`TelemetryContext`** (внутренний интерфейс, как `SyncableEntity`/`Authz` подняты §8.4) — абстрагирует SDK/экспортёр; **ядро не зависит от OTel** (D77/INV-OBS-7, официального Dart SDK нет — R9). Contracts/ 5→5 по числу пакетов (+интерфейс внутри). (3) **Локальный ring-buffer-синк** — концерн `axioma_data` (telemetry-store §2.2, отдельно от бизнес-БД). (4) **OTLP-экспортёр-адаптер** — продуктовая проводка (`aifina_sdk`/`airesto_sdk`), опц., за `ObservabilitySink`. (5) **SLO/алерт/runbook-конфиг** — ops-артефакт (YAML-декларация в репо продукта), не код. (6) **Correlation propagation** — command-bus envelope (03 §7.1) += `correlation_id`/`causation_id`; переносится в sync/fiscal/print/MCP. **16 = 16** (сублой utils + грань contracts + data-синк + продуктовый экспортёр + ops-конфиг — нового SDK-модуля нет). Канон — 12 §2.3/§3. Маркер в 02 → §11. |

### 10.3 00 MASTER (обязательная часть фазы)

Внесены этой фазой в `00_MASTER_PLAN_V3.md`:
- **§2.3 фаза-таблица:** `12` вынесен из backlog-строки в собственную строку (draft-for-review); backlog
  сокращён до `13`.
- **§3.2 решения D75–D81** (маппинг на ADR — §12).
- **§3.3 ADR-реестр:** указатель `ADR-084..090 — 12_… §12` + амендменты ADR-003 (Serverpod встроенный
  logging/slow-query как cloud-экспортёр), ADR-005 (аудит durable ≠ disposable-телеметрия — разграничение),
  ADR-010 (`ai_action_trace` = audit-class, не телеметрия; tier-rejection = SLI), ADR-045 (`ShellRuntimeState`
  кормится health-сигналами обсервабилити-сублоя).
- **§3.4 реестр инвариантов:** группа «Observability/SLO» = `INV-OBS-1..7`, канон `12_… §9.1`.
- **§8 Этап 0.5:** H7 (Observability contract) и H8 (Support bundle spec) — указатель на детальный дизайн 12;
  спайки **SP-27** (Этап 0.5→1, эпик utils) / **SP-28** (Этап 3.5, SLO-инструментовка, совмещаемо с
  SP-11/13/19) / **SP-29** (Этап 3.5, support-bundle редакция).
- **§12.3 UNVERIFIED:** **UV-8** (зрелость Dart OpenTelemetry SDK 2026: официального нет — Dartastic-донат на
  рассмотрении, Workiva traces=Beta/metrics=Alpha/logs=Unimplemented; R9 LIVE 2026-07-08; держатель — SP-27;
  митигация — `ObservabilitySink` без жёсткой зависимости, INV-OBS-7).
- **§13 провенанс:** строка фазы 12.

### 10.4 Статус внесения
Δ01-12 ✅ инлайн 01 · Δ02-10 ✅ инлайн 02 · 00-дельты ✅ · RUNBOOK F-12 ✅.

---

## 11. Обсуждение (развилки — закрыты решением, не вопросом)

- **F-12.1 — отдельный модуль `axioma_observability` (№17) vs сквозной сублой.** Соблазн: обсервабилити
  «большая», дать ей модуль. **Отклонено (D75):** обсервабилити зовёт КАЖДЫЙ слой → модуль на дне графа
  создал бы обратные рёбра (как было бы с authz, 00 §4.2). Решение — `obs/`-фасад в `axioma_utils` (zero-dep,
  дно) + грань `ObservabilitySink` в contracts. Rule of Three не сработал: один evaluator-паттерн повторно,
  wide-blast без выгоды (аналогия отклонённых `axioma_report` D49 / `axioma_orchestrator` D54). **16=16.**
- **F-12.2 — жёсткая привязка к OTel-SDK vs абстракция.** Соблазн: взять Dartastic и звать напрямую.
  **Отклонено (D77):** официального Dart OTel SDK НЕТ (R9 LIVE) — Dartastic на рассмотрении донатом, Workiva
  logs не реализованы; прямая зависимость = R-11-класс риск (молодая либа в критпути). Контракт
  `ObservabilitySink` + дефолт собственный лог-пайплайн; OTLP — целевой проводной формат, SDK за адаптером.
  Смена/созревание SDK не трогает ядро. UV-8/INV-OBS-7.
- **F-12.3 — аудит и телеметрия в одном сторе vs разграничение.** Соблазн: «логи — они и есть логи».
  **Отклонено (D80/INV-OBS-5):** аудит durable/юридический/append-only (финдоки ≥5 лет, D14), телеметрия
  disposable/bounded/evict — слить = либо потерять юр-запись при evict, либо утечь PII в диагностику. Три
  класса, линковка только по `correlation_id`. RV-9: весь audit-класс §2.1 (вкл. `authz_read_audit`) — вне
  bundle-allow-list'а (§8.3).
- **F-12.4 — телеметрия по умолчанию on vs opt-in.** Соблазн: собирать всё для качества. **Отклонено
  (D80/152-ФЗ):** standalone = «как 1С файловая» для ИП/микро; постоянная телеметрия без согласия — приватностный
  и юр-риск. Opt-in, согласие локально, disable → purge. Основной форензик standalone — user-initiated support
  bundle, не всегда-онлайн поток. INV-OBS-3/4.
- **F-12.5 — санитизация одним проходом vs двумя.** Один проход дешевле. **Отклонено (D80/R9):** app-generated
  события ловит проход на запись, но **library-generated** (сторонние пакеты логируют мимо схемы) — только
  проход на экспорт. Оба обязательны (INV-OBS-3), иначе PII утекает через зависимости. RV-9: вне-схемные
  library-события — drop by default, блэклист — defense-in-depth (§8.2). SP-29 доказывает property-тестом
  на реальном корпусе.
- **F-12.6 — SLO-числа сейчас vs калибровка спайком.** Соблазн: зафиксировать «99.9% и p99<Xмс» в доке.
  **Решение:** каталог SLI и *привязка* порогов — здесь (SP-11 p99<10мс, SP-13 p99<1мс — уже спроектированы);
  числовые *цели доступности* по контуру (in-venue vs cloud) — ops-конфиг, калибруется SP-28 на прогретых
  прототипах, не хардкод в модуле (INV-OBS-6).
- **F-12.7 — клиентская телеметрия vs publisher-мониторинг RegCloud.** **Решение (D81):** `axioma_regcloud` =
  publisher-инфра вне 16 модулей (D60) → его source-freshness/agreement-rate/SLA-мониторинг (X8) — **отдельный
  телеметрический домен сервиса-издателя**, НЕ клиентский PII и НЕ в клиентском support bundle. Клиент видит
  только `contentStaleness` (health-сигнал §7), не publisher-внутренности.
- **F-12.8 — full-fanout research vs verify-claims.** **Решение (F-12 директива):** тема инженерно-инфраструктурная,
  каноны SLO/error-budget (SRE) и offline-first телеметрии зрелы; критичный внешний факт один — состояние
  Dart OTel 2026. Лёгкий verify-claims (2 LIVE-запроса Perplexity + adversarial), не полный U-fanout. R9.

---

## 12. Новые ADR (проекты)

| ADR | Название | Решение | Блокирует |
|:--|:--|:--|:--|
| **ADR-084** | Observability as Cross-Cutting Sublayer (16=16) | обсервабилити = `obs/`-сублой `axioma_utils` (zero-dep, дно графа) + грань `ObservabilitySink`/`TelemetryContext` в `contracts/`; НЕ модуль №17; local-синк = `axioma_data`, экспортёр = продукт, SLO-конфиг = ops | H7; эпик utils (Этап 1) |
| **ADR-085** | Correlation Context via Command-Bus Envelope | RV-9: root `correlation_id` (128-бит ULID-backed; OTLP-wire — 32-hex trace_id) минтится фабрикой конвертов на каждой точке инициации (UI/scheduler/sync-received/AI/import) + read-path PEP; `causation_id` в envelope (03 §7.1); протаскивается в sync/fiscal/print/KOT/MCP; = `authz_trace_ref`-линковка `sys_audit_record`/`authz_read_audit`/telemetry-span; конверт без id отклоняется bus'ом (fail-closed, анти-hand-rolled) | INV-OBS-1/5; P1 (command handler) |
| **ADR-086** | Vendor-Abstracted OTLP Telemetry (no hard OTel-Dart dep) | целевой проводной формат = OTLP; SDK за `ObservabilitySink`; официального Dart OTel нет (R9) → дефолт собственный лог-пайплайн + опц. OTLP-экспортёр (Dartastic/Workiva); логи OTel не реализованы → своя лог-линия, корреляция по trace_id | UV-8; SP-27 |
| **ADR-087** | Per-Contour Telemetry Topology | логическая модель телеметрии идентична на 3 контурах (D28-аналогия); standalone=local ring-buffer+support bundle (нет облака, opt-in upload); local=LAN-агрегация на authority-узел (D17); cloud=OTLP+Serverpod logging; ветвление — `ShellCapabilities` | §4; M3.9 (standalone), M2.1 (sync) |
| **ADR-088** | SLO & Error-Budget Policy | каталог SLI критических путей (§5.1); error budget + burn-rate-алерты детерминированно из измеренных SLI; пороги латентности — SP-11 (tax p99<10мс)/SP-13 (PDP p99<1мс) — спайк-цели, алерт-пороги = sustained-window + headroom (RV-9); числовые цели доступности и нечисловые пороги — ops-конфиг, калибрует SP-28 | INV-OBS-6; SP-28; Этап 3.5 |
| **ADR-089** | Support Bundle & Telemetry Privacy (152-ФЗ) | телеметрия opt-in (standalone), согласие локально, disable→purge; 2-проходная санитизация allow-list-first (вне-схемные library-события → drop, RV-9); support bundle = allow-list включаемого (`obs_*`+manifest), окно+редакция, user-initiated, at-rest SQLCipher; весь audit-класс §2.1 вне bundle (RV-9) | H8; INV-OBS-3/4; SP-29; M3.11 (ToS) |
| **ADR-090** | Health-as-Product Signals + RegCloud Source Monitoring | health-сигналы (`connected`/`syncBacklog`/`contentStaleness`/disk/license) из обсервабилити-сублоя → `ShellRuntimeState` (04 §2.1) → capability-banner (04 §2.3); RegCloud source-freshness/agreement-rate/SLA (X8) = отдельный publisher-домен, не клиентский PII | §7/§8; 04 §2.1/§2.3; X8 |

Амендменты существующих: **ADR-003** (Dual Backend: встроенные Serverpod logging/slow-query/migrations —
cloud-экспортёр телеметрии; standalone/local — свой синк); **ADR-005** (Finance Immutability: аудит durable/
append-only ≠ disposable-телеметрия — разграничение классов INV-OBS-5); **ADR-010** (AI Write Tiers:
`ai_action_trace` = audit-class не телеметрия; tier-gate-rejection-rate = SLI §5.1); **ADR-045** (Shell
Capability: `ShellRuntimeState` кормится health-сигналами обсервабилити-сублоя §7). Регистрируются в 00 §3.3
приписыванием к указателю, не правкой оригинальных строк.

## 13. Провенанс

| Блок | Основа |
|:--|:--|
| D75–D81, ADR-084..090, SP-27/28/29, INV-OBS-1..7, Δ01-12/Δ02-10 | `12_Observability_SLO.md` (Фаза 12); `research/R9_observability_2026.md` (2 запроса Perplexity LIVE 2026-07-08 — состояние OpenTelemetry Dart 2026 / offline-first-телеметрия-паттерны + adversarial-пасс); anchor-факты — `05-Projects/03-Packages/AxiomaErpSdk/plans/erp/legacy/axioma-plan-v2.md` §4.2 (H7/H8, список сигналов), 03 §7.1 (command-bus single write-path, `sys_audit_record`), 06 §6.5/§3.3 (`authz_read_audit`, obligation `auditRead`, sensitivity), 04 §2.1/§2.3 (`ShellRuntimeState`, capability-banner), 01 §9.1 (I2 append-only), 09 §10 (`ai_action_trace`, SP-19), 10 §8/X8 (staleness, source-monitoring), 00 §5 (три контура), §8 (SP-11/SP-13) |
| Состояние OTel Dart 2026 (§0-врезка, D77, UV-8) | R9: Perplexity LIVE 2026-07-08 — «Dart = последний топ-15 язык без офиц. OTel SDK»; `dartastic_opentelemetry` (донат, traces/metrics ✓, logs coming, OTLP gRPC+HTTP); Workiva `opentelemetry` 0.18.11 (traces Beta/metrics Alpha/logs Unimplemented); нет офиц. Serverpod-OTel интеграции |
| Offline-first телеметрия (§2.2, §4, §8) | R9: Perplexity LIVE 2026-07-08 — collect/local-store/export-разделение, ring-buffer+квоты+evict, store-and-forward (backoff/jitter/idempotency/offset), support bundle (окно+manifest+редакция), opt-in+consent+DO_NOT_TRACK, 2-проходная санитизация, encrypt-at-rest, non-blocking hot-path |
| Correlation через фабрику конвертов + command-bus (§3) | 03 §7.1 (единый write-path, аудит command-bus→`sys_audit_record`; `correlation_id`-маркер внесён PF-1) + 06 §6.5 (read-audit) + 03 §7 (write-deny аудит, RV-2 N2) (PF-1: было «06 §188»; RV-9: write-deny разведён в 03 §7, не 06 §6.5) + R9 (W3C traceparent/baggage propagation) |
| Три контура (§4) | 00 §5 (standalone/local/cloud, D28) + D17 (authority-узел AiResto) + ADR-003 (Serverpod logging) + 04 §2 (`ShellCapabilities`) |
| SLO/каталог (§5) | v2 §4.2 (список сигналов: backlog-depth, oldest-unsynced, printer-lag, disk, migration, license, AI-audit) + 00 §8 (SP-11/SP-13/SP-19-пороги) + H6 (fiscal recovery) + операторский канон (error-budget/burn-rate SRE) |
| Приватность 152-ФЗ (§8) | R9 (opt-in/консент/санитизация/PII-исключение) + D14 (данные в РФ) + 09 §8 (контент документа = untrusted) + 06 §3.3 (sensitivity/маскирование) |
