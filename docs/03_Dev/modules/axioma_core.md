---
type: module-spec
project: AxiomaErpSdk
module: axioma_core
layer: Core
deps: []
created: 2026-06-11
updated: 2026-06-11
---

# axioma_core

**Ответственность:** контекст приложения, DI, жизненный цикл SDK и инфраструктура внешних API-клиентов. Нулевые зависимости — фундамент, от которого зависят все остальные модули.

## A. AxiomaContext

Единственная точка доступа модуля к подсистемам платформы (ТЗ §8.1). Модуль не импортирует внутренности ядра — только контекст.

```dart
abstract class AxiomaContext {
  AxiomaRouter get router;        // регистрация страниц / extension points
  UiRegistry get ui;              // реестр UI-слотов и виджетов
  DataLayer get data;             // schema API + репозитории
  EventBus get events;            // публикация / подписка
  AiToolRegistry get aiTools;     // регистрация MCP-tools модуля

  User get currentUser;           // текущий пользователь
  PermissionSet get permissions;  // права в текущем окружении
  Organization get organization;  // активная организация
  Workspace get workspace;        // рабочее окружение (точка / подразделение)
}
```

Контекст передаётся модулю один раз — в `register(context)` ([[axioma_plugins]]). Других каналов доступа к ядру нет; это и есть «официальный API» из ТЗ §8.2.

## B. DI и lifecycle

```dart
final locator = AxiomaLocator()                  // scoped сервис-локатор
  ..registerSingleton<Clock>(SystemClock())
  ..registerFactory<ReportBuilder>(() => ReportBuilder());

enum SdkLifecycle { boot, registerModules, migrate, ready, shutdown }
```

Порядок старта: `boot` (конфиг, окружение) → `registerModules` (PluginRegistry) → `migrate` (data layer) → `ready` (router/UI активны). Модули получают hooks `onBoot` / `onReady` / `onShutdown`; регистрация чего-либо после `ready` — ошибка.

## C. SDK Client Framework

Инфраструктура внешних API-клиентов (банки, ОФД, доставка, LLM-провайдеры): единый подход к аутентификации и rate limiting в обоих продуктах.

```dart
abstract class BaseAuthenticator {
  Future<Map<String, String>> getAuthHeaders();  // API Key / OAuth2
}

abstract class BaseSdkClient {
  final BaseAuthenticator authenticator;
  final RateLimiter rateLimiter;                 // token bucket, per-host
  BaseSdkClient(this.authenticator, {RateLimiter? limits})
      : rateLimiter = limits ?? RateLimiter.standard();

  Future<T> request<T>(SdkRequest req, T Function(Json) parse);
}
```

Retry/backoff и идемпотентность HTTP-запросов — в `BaseSdkClient`; наследники описывают только эндпоинты и парсинг.

## D. Окружение исполнения

```dart
final config = AxiomaConfig.fromEnvironment();  // local POS / cloud
context.workspace.mode;                         // OperationMode.offline | online
```

Ядро абстрагирует контур исполнения (ТЗ §6.3): одна доменная логика работает локально в заведении ([[AiResto]], POS/офлайн) и в облаке ([[AiFina]]). Режим определяет поведение [[axioma_data]] и [[axioma_sync]], не код модулей.

## Используют

Все модули SDK и оба продукта: [[AiFina]], [[AiResto]].
