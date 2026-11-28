---
type: roadmap
project: AxiomaErpSdk
created: 2026-06-11
updated: 2026-07-07
---

# Technical Roadmap — AxiomaErpSdk

> [!warning] Канон этапов переехал в plans/erp (2026-07-07)
> Действующая карта — [MASTER PLAN v3](https://github.com/axiomasoft/erp-sdk/blob/73cf647462003aee38d9df15b08326fa71d16c4b/plans/erp/00_MASTER_PLAN_V3.md) §8–9: Фазы 0/0.5, Этапы 1/1.5/2/2.5/3/3.5/**X (Regulatory
> Cloud)**/4, 16 модулей, эпики TAX/AZ, критпуть `utils→events→core→data→tax→finance`.
> Риски/открытые вопросы — 00 §12. Этот файл — обзор верхнего уровня 4 этапов v1;
> при конфликте канон — 00.

> Результаты этапов реализации SDK и условия внешней приёмки собраны в [финальном handoff ERP-IMPL](https://github.com/axiomasoft/erp-sdk/blob/73cf647462003aee38d9df15b08326fa71d16c4b/plans/archive/ERP-IMPL/handoff.md).

## Этап 1 — Core Foundation

Минимальное работоспособное ядро (не «почти платформа», а масштабируемый каркас):

| Блок | Состав | Done-критерий |
|:---|:---|:---|
| Context + DI | `AxiomaContext`, lifecycle | Пример-модуль регистрируется и живёт |
| Event bus | `axioma_events` + системные события | Подписка/публикация между двумя модулями |
| Plugin API | `module.json`, PluginRegistry, шаблон модуля | Модуль генерируется AI-агентом по шаблону за один проход |
| Data layer | schema API, CRUD, миграции, изоляция namespace | Запрет raw SQL ловится линтером |
| Финансовый слой | Ledger, JournalEntry, Reversal, AuditTrail, Money | Инвариант-тесты §3 Test Strategy зелёные |
| UI-kit v1 | токены, CoreResponsiveGrid, 5–7 бизнес-виджетов | Экран собирается без ручной верстки |
| MCP core | AxiomaMcpServer, реестр tools, tier-политика | Tool с tier 0/1 исполняется с проверкой прав и аудитом |
| AI Assistant (контракты) | InputChannel, SpeechProvider, LLMProvider, IntentRouter | Контракты заложены; реализации провайдеров (SpeechKit/GigaChat/YandexGPT) — этап 2 ([[ADR-012 AI Interaction and Provider Strategy]]) |

**Формальные требования к первой реализации** (выход этапа): приватный SDK-репозиторий; стандарт модуля + пример; базовый data layer; финансовое ядро с инвариантами; UI-контракт и grid; MCP-инфраструктура; два продуктовых контура (каркасы [[AiFina]] и [[AiResto]]); инструкции для AI-агентов в каждом репо.

## Этап 2 — AiResto MVP

Первый отраслевой продукт (подробный roadmap — `07_Product_Roadmap (AiResto)`):
POS, столы и заказы, кухня (KDS), меню и модификаторы, складские движения (списание), фискальный контур (`axioma_fiscal`), офлайн-синхронизация, базовый AI-помощник (Tier 0 + Tier 2 операционные действия).

Ядро в этом этапе дозревает: `axioma_receipt`, `axioma_fiscal`, `axioma_sync` проходят обкатку реальным железом.

## Этап 3 — AiFina MVP

Управленческий продукт (подробный roadmap — `07_Product_Roadmap (AiFina)`):
консолидация данных (приём очереди AiResto), dashboard собственника, финансовый контур (P&L, Cash Flow, план/факт), отчёты и отклонения, AI-аналитика (Tier 0, draft-write Tier 1 для черновиков проводок).

Ядро дозревает: multi-tenant data layer, Serverpod-контур, банковские импорт-адаптеры.

## Этап 4 — Platform Expansion

- Маркетплейс модулей (модерация через AI code-review, [[Development_Process (AxiomaErpSdk)]])
- White-label варианты продуктов
- Новые отраслевые продукты на ядре (ритейл, услуги — кандидаты)
- Конструктор интерфейсов (UI factory: JSON-схема → нативное дерево, fallback-компоненты)
- Расширенный AI-оркестратор (композиция tools, сценарные агенты)

## Зависимости и риски этапов

- Этап 2 блокируется research'ем фискального контура (драйверы ККТ под Linux — [[ADR-011 Hardware via FFI]])
- Этап 3 блокируется контрактом очереди, который фиксируется в этапе 2
- Решение Serverpod ([[ADR-003 Dual Backend Serverpod-Shelf]]) должно быть принято до начала этапа 3; fallback — Shelf-облако
