---
type: adr
project: AxiomaErpSdk
status: accepted
created: 2026-06-11
updated: 2026-06-11
---

# ADR-003: Двухконтурный backend — Serverpod (cloud) + Shelf (local)

> Принят по результатам research R5 (2026-06, `Research_Stack`): Serverpod 3.x активен (auth переписан, migrations/ORM/future calls/WS зрелые), дуэт «тяжёлое ядро в облаке + тонкий локальный слой» признан оправданным. Vendor-риск Serverpod AB остаётся — fallback сохранён.

## Контекст

Продукты платформы живут в разных контурах исполнения: [[AiFina]] — облачный multi-tenant SaaS (offline не требуется), [[AiResto]] — локальный сервер в заведении со 100% функциональностью без интернета (offline-first неотменяем). Один фреймворк на оба контура — либо тяжёлый для POS-терминала, либо бедный для SaaS.

## Решение

- **Serverpod 3.x** — облачный контур (AiFina, приёмная сторона синхронизации): ORM, миграции, auth (3.x: JWT/sessions, 2FA, кастомные IdP), future calls, streaming/WS из коробки.
- **Shelf + SQLite (drift)** — локальный контур (AiResto): минимальный footprint, AOT-бинарь, нулевая инфраструктура на терминале.
- SDK абстрагирует ключевые сервисы (data layer, events, MCP) так, чтобы доменная логика исполнялась одинаково в обоих контурах — модуль не знает, под каким backend он работает.

Граничные условия (из R5):
- **Контракты между контурами — общие Dart-модели SDK** (`axioma_data`), НЕ Serverpod-codegen на обеих сторонах: протокол очереди не зависит от вендора.
- Serverpod = PostgreSQL-only; multi-tenancy нативной нет — tenant-изоляция строится в `axioma_data` (row-level scope), что и так инвариант ядра.
- Serverpod Cloud (private beta) в архитектуру **не закладывается** — деплой self-hosted (Docker).
- Serverpod Mini на POS (ради единого RPC) отклонён: слишком урезан (нет persistence/scheduling), статус в 3.x не подтверждён.

## Альтернативы

1. **Serverpod везде.** Отклонено: тяжёл и избыточен для офлайн-POS; зависимость от PostgreSQL на терминале.
2. **Shelf везде.** Fallback-вариант: если R5 покажет неприемлемый риск Serverpod (стагнация, breaking-нестабильность), облачный контур строится на Shelf + выбранные пакеты (ORM, auth) — дороже в сборке, но без vendor-риска.
3. **Dart Frog.** Отклонено: моложе Shelf, тот же минимализм без экосистемного выигрыша.

## Последствия

- (+) Каждый контур получает адекватный инструмент; POS не тянет облачные зависимости
- (−) Два серверных фреймворка = два набора инфраструктурных адаптеров в SDK
- (→) Граница абстракции data layer (общий PostgreSQL cloud / SQLite-PostgreSQL local) — в спеке `axioma_data`; очередь между контурами — [[ADR-007 Offline-First Sync]]
