---
type: reference
project: AxiomaErpSdk
tags: [axioma, references, stack, dart]
created: 2026-06-13
updated: 2026-06-13
---

# Tech Reference — AxiomaErpSdk

> Аналитический контекст для AI-агентов и разработчика: внешние референсы, что брать и что не брать. Читается до написания кода. Принятые решения по стеку отражены в [ADR](../adr/), фактические версии пакетов — в [pubspec.lock](../../pubspec.lock).

## 1. Monorepo & DevOps

- **Melos** (https://melos.invertase.dev) — единственный зрелый инструмент Dart-монорепо. v7.8: конфиг **в `pubspec.yaml`** (не `melos.yaml`), на pub workspaces. Брать как оркестратор; именованные скрипты (`analyze`, `test`, `format`, `build`) — в Фазе 0. Референс-монорепо: `firebase/flutterfire` (~30 пакетов).
- **Pub Workspaces** (Dart 3.5+) — основа (`resolution: workspace`), Melos поверх.

## 2. Flutter Architecture & State

- **Flutter official recommendations** (https://docs.flutter.dev/app-architecture/recommendations) — Repository pattern, MVVM, иммутабельные модели, go_router. Базовый стандарт.
- **Riverpod 3.2** (https://riverpod.dev) — де-факто стандарт 2026, compile-time safety, `@riverpod` codegen. `AxiomaContext` = `ProviderContainer` со scope организации; per-module `ProviderScope` override. 3.x: offline-persistence, automatic retry (exp-backoff), pause/resume.
- **VGV / very_good_analysis** — взять lint + иммутабельные модели + слои `data/domain/presentation`. Не брать: монолитную структуру папок (у Axioma каждый модуль = пакет). `freezed` — только для domain-entity (build_runner время при 50+ сущностях).

## 3. Offline-First & Sync

- **Flutter Offline-First** (https://docs.flutter.dev/app-architecture/design-patterns/offline-first) — UI всегда читает из локальной БД, не из API (инвариант ADR-007).
- **GeekyAnts Blueprint** — UUID v7 PK (не auto-increment), `sync_status` enum в каждой строке, outbox table, exp-backoff (1s→30s, jitter ±20%). Для финансов — **manual conflict resolution** (не LWW).
- **Synquill** (Drift+REST sync, 2025) — изучить outbox-паттерн, не брать как dependency (молод).
- Поле `sync_status` (`pending_create/update/delete / synced / conflict`) в базовой модели [[axioma_data]].

## 4. ORM (Drift)

- **Drift** (https://drift.simonbinder.eu) — единственный зрелый Dart ORM. Compile-time SQL validation, реактивные `watch`, `MigrationStrategy`. Одна SQLite-база на приложение, таблицы prefix-изолированы по модулю (`resto_orders`, `fin_ledger_entries`). `NamespaceIsolator` добавляет `WHERE org_id=?` через `Selectable<T>`. Запрет raw SQL — lint-правило (блок `customSelect`/`execute` без обёртки). ⚠️ `sqlite3_flutter_libs` EOL → sqlite3 v3.

## 5. POS-референсы

- **evan361425/flutter-pos-system** — изучить UX (приём заказа, меню с модификаторами) + Bluetooth-принтер. Не копировать архитектуру (нет offline/fiscal/KDS, Android-only).
- **elrizwiraswara/flutter_pos** — паттерн `localDataSource + remoteDataSource + Repository`. Заменить sqflite→Drift, Firestore→Serverpod.

## 6. Двойная запись и финансы

- **Firefly III** (https://github.com/firefly-iii/firefly-iii) — изучить **модель данных** (транзакции, счета, бюджеты), концепцию «транзакция = движение между двумя счетами», API импорта CSV. Схема БД: `database/migrations`. PHP — только паттерны, не код.
- **GnuCash** — академический референс `Chart of Accounts`: иерархия счетов, типы (актив: дебет↑; пассив: кредит↑), Reconciliation для импорта выписок.
- **Akaunting** (Laravel+Vue) — multi-company (= multi-tenant), плагинная архитектура (регистрация меню/маршрутов/виджетов) → референс для [[axioma_plugins]].

## 7. MCP / AI в Dart

- **mcp_dart 2.2.0** (https://pub.dev/packages/mcp_dart) — основная зависимость [[axioma_mcp]]. Full MCP protocol (spec 2025-11-25), tool calling, stdio+HTTP, OAuth2/PKCE. До Фазы 1.9 — PoC tool с `TierPolicy`.
- **dart_mcp 0.4.1** (Dart team) — экспериментальный, без auth, отстаёт по spec. Не брать как основу.
- **dart mcp-server** (встроенный) — devtool для Cursor/Claude в IDE, НЕ продуктовый `axioma_mcp`. Разграничить.
- Tier-политика — оригинальное решение Axioma ([[ADR-010 AI Write Tiers]]), open-source аналога нет.

## 8. Backend

- **Serverpod 3** (https://serverpod.dev) — для AiFina cloud (Этап 3): full-stack Dart, WebSocket, auth, built-in web server. Multi-tenant не из коробки (`TenantIsolator` вручную). За адаптером (ADR-003).
- **Shelf** — embedded HTTP для `axioma_mcp` endpoint в AiResto; fallback-backend локальной синхронизации.

## 9. Фискализация РФ

- **АТОЛ libfptr10** (https://integration.atol.ru) — драйвер бесплатен (deb/rpm x64/arm), платны прошивки/лицензии ККТ. Есть Python-пример (`libfptr10.py`) → снять сигнатуры для FFI. Headless CI-эмулятора нет → свой мини-эмулятор протокола.
- **ФФД 1.2** (первоисточник https://www.nalog.gov.ru — раздел ККТ) — скачать актуальный PDF, зафиксировать версию. Для ККТ существуют только 1.05/1.1/1.2. Не полагаться на третьесторонние разборы.
- **esc_pos_utils_plus** — основа [[axioma_receipt]] (оригинал `esc_pos_utils` стагнирует). Кириллица CP866/CP1251. Linux USB — `flutter_libserialport`/`flusbserial` (не `usb_serial`).

## 10. UI / Design Tokens

- **ThemeExtension** (https://api.flutter.dev/flutter/material/ThemeExtension-class.html) — `AxiomaTokens extends ThemeExtension<AxiomaTokens>`. Токены: цвета, отступы (4px сетка), radii, типографика. Никаких захардкоженных цветов в виджетах.
- **very_good_analysis** — строжайший lint; блокирует `double` для денег (ADR-008 через lint). Точечные `// ignore:` — только с комментарием-обоснованием.

## 11. AI-провайдеры РФ (новое, 2026-06)

- **GigaChat** (Сбер, https://developers.sber.ru) — function calling (`functions`+`function_call:"auto"` → `function_call{name,arguments}`). OAuth, REST, РФ без VPN. Lite 0.065 / Pro 0.5 / Max 0.65 ₽ за 1k токенов; минималка 600 ₽/мес.
- **YandexGPT** (Yandex AI Studio, https://ai.api.cloud.yandex.net) — function call (`toolCallList`). IAM-токен + `x-folder-id`. Lite ~208 / Pro ~1248 ₽ за 1M токенов.
- **Адаптация:** единый `LLMProvider` нормализует `function_call` (Сбер) и `toolCallList` (Яндекс) к OpenAI-подобному контракту → [[ADR-012 AI Interaction and Provider Strategy]].
- **Yandex SpeechKit STT v3** (https://yandex.cloud/docs/speechkit) — ASR. gRPC streaming (`Recognizer/RecognizeStreaming`, 0.21 ₽/сек) для голосовых команд; async (0.013 ₽/сек) для файлов. Нет офиц. Dart SDK → gRPC из proto.

---

*Создан 2026-06-13. Обновлять по мере появления новых референсов и смены версий стека.*
