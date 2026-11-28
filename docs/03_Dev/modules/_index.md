---
type: index
project: AxiomaErpSdk
created: 2026-06-11
updated: 2026-07-07
---

# modules/ — спецификации модулей AxiomaErpSdk

> **16 модулей**: 13 полных спек + 3 стаба (`axioma_tax`, `axioma_regcontent`, `axioma_authz`) —
> их канон в дизайн-программе plans/erp ([[00_MASTER_PLAN_V3|00 MASTER]] §4.1; спеки: 01 §3–4, 06).

| Слой | Модуль | Ответственность | AiFina | AiResto |
|:---|:---|:---|:---|:---|
| Core | [[axioma_core]] | AxiomaContext, DI, lifecycle, SDK Client Framework | ✅ | ✅ |
| Core | [[axioma_utils]] | Money, DatePeriod, Pagination, валидаторы РФ-реквизитов | ✅ | ✅ |
| Core | [[axioma_events]] | EventBus на Stream, системные события | ✅ | ✅ |
| Core | [[axioma_plugins]] | AxiomaPlugin, module.json, PluginRegistry, изоляция | ✅ | ✅ |
| Core | [[axioma_router]] | Роутер, extension points, тонкая адресация встраивания | ✅ | ✅ |
| Data | [[axioma_data]] | Schema API, репозитории, миграции, доменные модели, запрет raw SQL | ✅ | ✅ |
| Data | [[axioma_sync]] | SyncQueue, идемпотентность, ConflictResolver | ✅ (приём) | ✅ |
| Data | [[axioma_authz]] | №16 (stub): единый PDP, RBAC+ABAC+ReBAC, RLS из политик, INV-AZ-1..10 | ✅ | ✅ |
| Tax | [[axioma_tax]] | №14 (stub): темпоральный движок, `TaxRuleResolver`, `calculate()`, trace | ✅ | ✅ |
| Tax | [[axioma_regcontent]] | №15 (stub): .atcp-пакеты — verify (TUF), dry-run, применение, golden | ✅ | ✅ |
| Finance | [[axioma_finance]] | Двойная запись (multi-leg), иммутабельные проводки, сторно, AuditTrail; НДС — фасад над [[axioma_tax]] | ✅ | ✅ |
| Hardware | [[axioma_receipt]] | ESC/POS печать: чеки, кухонные талоны, денежный ящик | — | ✅ |
| Hardware | [[axioma_fiscal]] | ККТ: АТОЛ/Штрих-М/ПИРИТ через FFI, ФФД 1.2, X/Z-отчёты | — | ✅ |
| UI | [[axioma_ui]] | Дизайн-токены, CoreResponsiveGrid, бизнес-виджеты, UI Factory | ✅ | ✅ |
| AI | [[axioma_mcp]] | AxiomaMcpServer, типизированные tools, tier-политика, аудит | ✅ | ✅ |
| AI | [[axioma_assistant]] | Ввод text/voice, ASR, LLM-провайдеры, intent→MCP-tool (контракты Э1, реализации Э2) | ✅ | ✅ |

Граф зависимостей: `axioma_core` и `axioma_utils` — нулевой уровень; всё остальное зависит от них. Hardware-слой используется только локальным POS-контуром [[AiResto]]; [[AiFina]] получает его данные через [[axioma_sync]].

Канон графа — [[00_MASTER_PLAN_V3|00 MASTER]] §4.2 / `05-Projects/03-Packages/AxiomaErpSdk/plans/erp/02_Codebase_Architecture.md` §3.1. Критический путь Этапа 1: `utils → events → core → data → tax → finance`; `axioma_authz` — параллельная ветка после `data`, вне критпути. `axioma_fiscal` → tax+core (резолвер `regime_code`/ставки чека).
