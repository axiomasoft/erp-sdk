---
type: risk-register
project: AxiomaErpSdk
status: superseded
tags: [axioma, risk, raid, implementation]
created: 2026-06-22
updated: 2026-07-07
---

# Risk Register — AxiomaErpSdk

> [!warning] Канон рисков переехал в plans/erp (2026-07-07)
> Действующий реестр — [[00_MASTER_PLAN_V3|MASTER PLAN v3]] §12.1
> (`05-Projects/03-Packages/AxiomaErpSdk/plans/erp/00_MASTER_PLAN_V3.md`): R-1..R-8 действуют с правками (⚠️ номер R-3
> переиспользован — «MCP SDK незрел» снят, теперь R-3 = Drift+PostgreSQL), добавлены
> R-9..R-15 (content-ops, юр. ответственность, регуляторный lag, ресурс, ключи подписи).
> Открытые вопросы — 00 §12.2, реестр [UNVERIFIED] — 00 §12.3. Этот файл — исторический слой.

> Единый источник истины по техническим/поставочным рискам ядра и экосистемы.
> Опирается на [[Master_Implementation_Plan (AxiomaErpSdk)]] (карта работ, этапы,
> митигации) и [[Technical_Roadmap (AxiomaErpSdk)]]. Открытые вопросы — §7 плана.

| # | Риск | Вер. | Влияние | Митигация |
|:---|:---|:---:|:---:|:---|
| R-1 | АТОЛ FFI под Linux + CI без железа | Сред. | Крит. | Драйвер бесплатен; ранний FFI-spike Э2; свой мини-эмулятор протокола ФФД для CI |
| R-2 | Serverpod молодой | Сред. | Высок. | За адаптером; fallback Shelf-облако ([[ADR-003 Dual Backend Serverpod-Shelf]]) |
| R-3 | ~~MCP SDK Dart незрел~~ | — | — | **Снят:** mcp_dart 2.2.0 prod-ready |
| R-4 | ФФД-даты | Низк. | Сред. | Формат 1.2 стабилен; сверка тегов при кодировании [[axioma_fiscal]] |
| R-5 | Offline-конфликты параллельных касс | Сред. | Высок. | Конфликт-тесты Э2; manual policy для спорных ([[ADR-007 Offline-First Sync]]) |
| R-6 | Scope creep AiFina (регуляторная отчётность) | Сред. | Сред. | Граница в AGENTS.md: налоги/зарплата вне скоупа |
| R-7 | **Bus factor = 1** (1 разработчик) | Выс. | Высок. | AI-генерация по шаблону; docs-or-it-didn't-happen; second maintainer — открытый вопрос |
| R-8 | Российские LLM: качество tool-use | Низк. | Сред. | function-calling подтверждён у GigaChat/YandexGPT; fallback intent-классификатор = точка расширения ([[ADR-012 AI Interaction and Provider Strategy]]) |

## Связи

- [[Master_Implementation_Plan (AxiomaErpSdk)]] — карта работ, спайки риска (SP-1..9), этапы
- [[Technical_Roadmap (AxiomaErpSdk)]] — 4 этапа, критпуть экосистемы
