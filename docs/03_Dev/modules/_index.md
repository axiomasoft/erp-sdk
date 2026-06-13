---
type: index
project: AxiomaErpSdk
created: 2026-06-11
updated: 2026-06-13
---

# modules/ — спецификации модулей AxiomaErpSdk

| Слой | Модуль | Ответственность | AiFina | AiResto |
|:---|:---|:---|:---|:---|
| Core | [[axioma_core]] | AxiomaContext, DI, lifecycle, SDK Client Framework | ✅ | ✅ |
| Core | [[axioma_utils]] | Money, DatePeriod, Pagination, валидаторы РФ-реквизитов | ✅ | ✅ |
| Core | [[axioma_events]] | EventBus на Stream, системные события | ✅ | ✅ |
| Core | [[axioma_plugins]] | AxiomaPlugin, module.json, PluginRegistry, изоляция | ✅ | ✅ |
| Core | [[axioma_router]] | Роутер, extension points, тонкая адресация встраивания | ✅ | ✅ |
| Data | [[axioma_data]] | Schema API, репозитории, миграции, доменные модели, запрет raw SQL | ✅ | ✅ |
| Data | [[axioma_sync]] | SyncQueue, идемпотентность, ConflictResolver | ✅ (приём) | ✅ |
| Finance | [[axioma_finance]] | Двойная запись, иммутабельные проводки, сторно, НДС, AuditTrail | ✅ | ✅ |
| Hardware | [[axioma_receipt]] | ESC/POS печать: чеки, кухонные талоны, денежный ящик | — | ✅ |
| Hardware | [[axioma_fiscal]] | ККТ: АТОЛ/Штрих-М/ПИРИТ через FFI, ФФД 1.2, X/Z-отчёты | — | ✅ |
| UI | [[axioma_ui]] | Дизайн-токены, CoreResponsiveGrid, бизнес-виджеты, UI Factory | ✅ | ✅ |
| AI | [[axioma_mcp]] | AxiomaMcpServer, типизированные tools, tier-политика, аудит | ✅ | ✅ |
| AI | [[axioma_assistant]] | Ввод text/voice, ASR, LLM-провайдеры, intent→MCP-tool (контракты Э1, реализации Э2) | ✅ | ✅ |

Граф зависимостей: `axioma_core` и `axioma_utils` — нулевой уровень; всё остальное зависит от них. Hardware-слой используется только локальным POS-контуром [[AiResto]]; [[AiFina]] получает его данные через [[axioma_sync]].
