---
type: blueprint
plan: ERP-IMPL
verified: 2026-07-12
items: [P4.2, P4.3]
canon:
  - "02 §2.4.2 — axioma_events (bus/envelope/registry/journal/testing)"
  - "02 §2.4.3 — axioma_core (context/di/lifecycle/commands/security/profiles/errors)"
  - "02 §2.2 — contracts: грани AxiomaContext (EventBus, CommandBus, Session, Authz, Scheduler), Result/Failure"
  - "02 §7.3 — error handling (Result + sealed Failure, InvariantViolation)"
  - "02 §7.4 — DI Riverpod 3, bootstrap_container, один контейнер на процесс"
  - "12 §3 / D76 / ADR-085 / RV-9 / INV-OBS-1 — correlation_id: фабрика конвертов, root-минт на инициации, PEP-минт на read-path, bus отклоняет конверт без id"
  - "D28 — deploy-профили standalone|localServer|cloud; D29 — ULID; D42/06 §1.1 — PDP в axioma_authz, в core только PEP"
---

# BLUEPRINT: `axioma_events` + `axioma_core` каркас

Транскрипция замороженного канона в код-уровень. Ничего не пересматривать. Контракты (интерфейсы)
живут в `contracts/axioma_contracts`, реализации — в `packages/`. Правило эволюции: реализация
контракта — **`extends` базовый класс, а не `implements`** (02 §2.2).

## 1. Дерево папок

```text
axioma_erp_sdk/
├── contracts/axioma_contracts/lib/src/          # дополняется items P4.2/P4.3 (пакет создан P1)
│   ├── context/
│   │   ├── event_bus.dart                       # abstract base class EventBus (грань)
│   │   ├── command_bus.dart                     # abstract base class CommandBus (грань)
│   │   ├── scheduler.dart                       # abstract base class Scheduler (грань)
│   │   └── session.dart                         # Session + LocaleContext (уже по P1; здесь Initiator)
│   ├── events/
│   │   ├── event_envelope.dart                  # EventEnvelope, EventType (dot-иерархия)
│   │   └── correlation.dart                     # CorrelationId (128-бит ULID-backed, RV-9)
│   └── commands/
│       └── command_envelope.dart                # CommandEnvelope, Initiator, ActorKind
├── packages/axioma_events/                      # item P4.2 (критпуть #2)
│   ├── lib/axioma_events.dart                   # единственный баррел
│   ├── lib/src/
│   │   ├── envelope/envelope_factory.dart       # ЕДИНСТВЕННАЯ фабрика конвертов (D76/RV-9)
│   │   ├── bus/event_bus_impl.dart              # sync in-process + async fan-out, приоритеты
│   │   ├── bus/subscription.dart
│   │   ├── registry/event_type_registry.dart    # единый реестр: webhooks-каталог + subscribedEvents + AsyncAPI
│   │   ├── journal/event_journal.dart           # lite, Этап 1.5 P2 — в P4.2 только интерфейс-стаб
│   │   └── testing/recording_event_bus.dart
│   └── test/unit/{envelope_factory,event_bus,event_type_registry}_test.dart
└── packages/axioma_core/                        # item P4.3 (критпуть #3)
    ├── lib/axioma_core.dart
    ├── lib/src/
    │   ├── context/axioma_context_impl.dart     # сборка граней из зарегистрированных сервисов
    │   ├── context/context_scope.dart           # per-org / per-session scope
    │   ├── di/providers.dart                    # корневые Riverpod-провайдеры
    │   ├── di/bootstrap_container.dart          # ProviderContainer без Flutter
    │   ├── lifecycle/kernel_bootstrap.dart      # FSM: config→db→migrations→plugins→projections→ready
    │   ├── lifecycle/shutdown.dart
    │   ├── commands/command_bus_impl.dart       # единый write-path UI/AI/API
    │   ├── commands/command_registry.dart       # команда ↔ MCP tool ↔ AXF action — ОДИН реестр
    │   ├── commands/middleware/{correlation,authz,idempotency,audit}_middleware.dart
    │   ├── security/manifest_permissions.dart   # стаб до P5 (plugins)
    │   ├── security/session_impl.dart
    │   ├── profiles/deploy_profile.dart         # standalone|localServer|cloud (D28)
    │   ├── profiles/scheduler/in_process_scheduler.dart
    │   └── errors/infra_failure_mapper.dart     # infra-исключение → InfraFailure (02 §7.3)
    └── test/unit/{command_bus,middleware_chain,kernel_bootstrap,deploy_profile}_test.dart
```

## 2. Конверты и корреляция (contracts)

```dart
// contracts/.../events/correlation.dart
/// 128-бит, ULID-backed (RV-9/ADR-023). На OTLP-wire — 32-hex trace_id
/// (traceparent-совместимо); span_id — ОТДЕЛЬНОЕ поле, не часть correlation_id.
final class CorrelationId {
  const CorrelationId._(this._bytes); // 16 байт
  factory CorrelationId.fromUlid(Ulid ulid) => CorrelationId._(ulid.bytes);
  factory CorrelationId.parse(String hex32); // десериализация с wire; кидает FormatException
  final Uint8List _bytes;
  String toOtlpTraceId(); // 32-hex lowercase
  Ulid toUlid();
}

// contracts/.../events/event_envelope.dart
/// Тип события — dot-иерархия: 'invoice.paid', 'doc.posted'. Wildcard-подписка: 'invoice.*'.
extension type const EventType(String value) {
  bool matchesPattern(String pattern); // 'invoice.paid' × 'invoice.*' → true; '*' — только последний сегмент
}

final class EventEnvelope {
  const EventEnvelope({
    required this.eventId,        // Ulid (D29)
    required this.type,           // EventType
    required this.payload,        // Map<String, Object?> — канонизуемый JSON
    required this.orgId,
    required this.occurredAt,     // из инжектируемого Clock (utils/time)
    required this.actor,          // Initiator
    required this.correlationId,  // non-nullable: без id конверт непредставим типом
    this.causationId,             // Ulid? — id команды/события-причины
  });
  final Ulid eventId;
  final EventType type;
  final Map<String, Object?> payload;
  final OrgId orgId;
  final DateTime occurredAt;
  final Initiator initiator; // поле называть initiator, тип ниже
  final CorrelationId correlationId;
  final Ulid? causationId;
}

// contracts/.../commands/command_envelope.dart  (12 §3.1 дословно)
enum ActorKind { user, system, ai, plugin, integration }

final class Initiator {
  const Initiator({required this.actorKind, this.userId, this.sessionId, this.pluginKey});
  final ActorKind actorKind;
  final Ulid? userId;      // из аутентифицированной сессии (INV-ASSIST-5)
  final String? sessionId;
  final String? pluginKey;
}

final class CommandEnvelope<P> {
  const CommandEnvelope({
    required this.commandId,      // Ulid (D29)
    required this.commandKey,     // dot-нейминг: 'finance.invoice.post'
    required this.payload,
    required this.correlationId,  // CorrelationId? — НАМЕРЕННО nullable:
                                  // конверт может прийти десериализованным с wire; bus отклоняет null (INV-OBS-1)
    required this.initiator,
    required this.orgId,
    required this.issuedAt,
    this.causationId,
    this.idempotencyKey,          // String? — ключ клиента для retry-safe write
  });
  /* поля соответственно */
}
```

### 2.1 Фабрика конвертов — `axioma_events/envelope/envelope_factory.dart`

Единственная фабрика (D76/RV-9). Root `correlation_id` минтится **каждой точкой инициации**:
UI/AXF, scheduler, sync-received, AI-executor, import-job, fiscal-recovery. Read-path (команды нет)
— PEP минтит сам через эту же фабрику. Ambient-корреляция — Zone (`obs/` сублой `axioma_utils`, Δ02-10).

```dart
final class EnvelopeFactory {
  EnvelopeFactory({required UlidGenerator ids, required Clock clock, required CorrelationContext obs});

  /// Root-минт. Звать ТОЛЬКО на точке инициации; результат сидируется в Zone (obs.bind).
  CorrelationId mintRoot() => CorrelationId.fromUlid(_ids.next());

  /// Корреляция: ambient из Zone; если Zone пуста — это точка инициации, минтим root.
  CorrelationId _resolve() => _obs.current ?? mintRoot();

  EventEnvelope event({
    required EventType type, required Map<String, Object?> payload,
    required OrgId orgId, required Initiator initiator, Ulid? causationId,
  }) => EventEnvelope(eventId: _ids.next(), occurredAt: _clock.now(),
        correlationId: _resolve(), /* … */);

  CommandEnvelope<P> command<P>({
    required String commandKey, required P payload, required OrgId orgId,
    required Initiator initiator, Ulid? causationId, String? idempotencyKey,
  }) => CommandEnvelope(commandId: _ids.next(), issuedAt: _clock.now(),
        correlationId: _resolve(), /* … */);
}
```

## 3. EventBus (P4.2)

### 3.1 Контракт (contracts) + реализация

```dart
// contracts/.../context/event_bus.dart
typedef EventHandler = Future<void> Function(EventEnvelope envelope);
enum DeliveryMode { sync, async } // sync: inline в publish по приоритету; async: fan-out microtask-очередью

abstract base class EventBus {
  /// pattern: точный тип 'invoice.paid' или wildcard 'invoice.*'.
  /// owner — идентичность подписчика (plugin key / модуль) для группового снятия при unload.
  Subscription subscribe(String pattern, EventHandler handler,
      {required Object owner, DeliveryMode mode = DeliveryMode.async, int priority = 0});
  Future<void> publish(EventEnvelope envelope);
  void unsubscribeAll(Object owner); // зовёт PluginRegistry.unload() (02 §2.4.4)
}

abstract interface class Subscription { void cancel(); }
```

```dart
// packages/axioma_events/lib/src/bus/event_bus_impl.dart
final class EventBusImpl extends EventBus {
  EventBusImpl({required EventTypeRegistry registry, required AxiomaLogger log});
  final List<_Sub> _subs = []; // _Sub{pattern, handler, owner, mode, priority}

  @override
  Future<void> publish(EventEnvelope e) async {
    // fail-closed по аналогии с командным гейтом: незарегистрированный тип = баг публикатора
    if (!_registry.isRegistered(e.type)) {
      throw StateError('event type not registered: ${e.type.value}');
    }
    final matched = _subs.where((s) => e.type.matchesPattern(s.pattern)).toList()
      ..sort((a, b) => b.priority.compareTo(a.priority)); // больший приоритет — раньше

    // 1) sync-подписчики: inline, упорядоченно; ошибка ОДНОГО не рвёт остальных
    for (final s in matched.where((s) => s.mode == DeliveryMode.sync)) {
      await _guarded(s, e);
    }
    // 2) async fan-out: не блокирует публикатора
    for (final s in matched.where((s) => s.mode == DeliveryMode.async)) {
      scheduleMicrotask(() => _guarded(s, e));
    }
  }

  /// Изоляция ошибки подписчика: try/catch per subscriber + структурный отчёт в лог.
  Future<void> _guarded(_Sub s, EventEnvelope e) async {
    try {
      await s.handler(e);
    } on Object catch (err, st) {   // avoid_catches_without_on_clauses — on Object допустим на границе изоляции
      _log.log('events.subscriber_failed', {
        'type': e.type.value, 'owner': '${s.owner}',
        'correlation_id': e.correlationId.toOtlpTraceId(),
        'error': '$err', 'stack': '$st',
      });
      // fan-out НЕ рвётся; rethrow запрещён
    }
  }

  @override
  void unsubscribeAll(Object owner) => _subs.removeWhere((s) => identical(s.owner, owner) || s.owner == owner);
}
```

### 3.2 EventTypeRegistry — единый реестр

Из ОДНОГО реестра генерятся: каталог webhooks (02 §5.6), `subscribedEvents`-валидация манифестов
плагинов, AsyncAPI-фрагмент доков (A4 §3.2).

```dart
final class EventTypeSpec {
  const EventTypeSpec({
    required this.type,               // EventType
    required this.ownerPackage,       // 'axioma_finance'
    required this.summary,
    required this.payloadJsonSchema,  // Map — одна схема на webhooks-каталог и AsyncAPI
    this.webhookExposed = false,      // попадает в каталог webhooks §5.6
  });
}

final class EventTypeRegistry {
  /// Конфликт type = ошибка регистрации (StateError) — реестр единый, дублей нет.
  void register(EventTypeSpec spec);
  bool isRegistered(EventType type);
  EventTypeSpec? spec(EventType type);
  Iterable<EventTypeSpec> get all;

  List<EventTypeSpec> webhookCatalog() => all.where((s) => s.webhookExposed).toList();

  /// subscribedEvents из манифеста плагина: каждый pattern обязан матчить ≥1 зарегистрированный тип.
  Result<void> validateSubscriptions(List<String> patterns) {
    final dead = patterns.where((p) => !all.any((s) => s.type.matchesPattern(p))).toList();
    return dead.isEmpty ? const Result.ok(null)
        : Result.failure(ValidationFailure(code: 'EVT_UNKNOWN_SUBSCRIPTION', details: {'patterns': dead}));
  }

  String asyncApiFragment(); // YAML: channels из all, message payload = payloadJsonSchema
}
```

`journal/` в P4.2 — только порт `EventJournal { Future<void> append(EventEnvelope) }` + no-op impl
(реализация — Этап 1.5 P2). `testing/recording_event_bus.dart` — `RecordingEventBus extends EventBus`,
копит `List<EventEnvelope> published`, доставку не делает.

## 4. Command bus (P4.3)

### 4.1 Единый реестр: команда ↔ MCP tool ↔ AXF action (A3 §4.2)

```dart
typedef CommandHandler<P, R> = Future<Result<R>> Function(CommandContext ctx, P payload);

final class CommandSpec<P, R> {
  const CommandSpec({
    required this.key,                // 'finance.invoice.post'
    required this.handler,
    required this.requiredAbility,    // ability каталога authz; PEP зовёт ctx.authz.can
    required this.payloadJsonSchema,  // ОДНА схема: валидация + MCP tool inputSchema + AXF-биндинг
    this.mcpTool,                     // McpToolBinding? {toolName, description} — экспорт в axioma_mcp
    this.axfAction,                   // AxfActionBinding? {actionId} — вызов из декларативных форм
  });
}

final class CommandRegistry {
  void register(CommandSpec spec);                  // конфликт key = StateError
  CommandSpec? spec(String key);
  Iterable<CommandSpec> get all;
  Iterable<CommandSpec> get mcpTools => all.where((s) => s.mcpTool != null);   // потребитель: axioma_mcp
  Iterable<CommandSpec> get axfActions => all.where((s) => s.axfAction != null); // потребитель: axioma_ui/axf
  void unregisterOwner(Object owner);               // contributions плагинов, unload
}
```

### 4.2 Middleware-цепочка — ПОРЯДОК НОРМАТИВЕН

`correlation → authz(PEP) → idempotency → audit → handler`

```dart
final class CommandContext {
  final CommandEnvelope<Object?> envelope;
  final CommandSpec spec;
  final AxiomaContext context;   // грани: authz, session, data…
}
typedef CommandNext<R> = Future<Result<R>> Function();

abstract base class CommandMiddleware {
  Future<Result<R>> invoke<R>(CommandContext ctx, CommandNext<R> next);
}

/// 1. Correlation-гейт (INV-OBS-1). Root-минт здесь НЕ происходит — root минтит фабрика
/// на точке инициации (12 §3.1); bus отклоняет конверт без id (fail-closed, анти-hand-rolled).
final class CorrelationMiddleware extends CommandMiddleware {
  @override
  Future<Result<R>> invoke<R>(CommandContext ctx, CommandNext<R> next) {
    final cid = ctx.envelope.correlationId;
    if (cid == null) {
      return Future.value(Result.failure(
          ValidationFailure(code: 'OBS_CORRELATION_MISSING'))); // INV-OBS-1
    }
    return _obs.bind(cid, next); // Zone-seed: все порождённые операции наследуют id
  }
}

/// 2. Authz — PEP. Модель прав НЕ в core: единый PDP в axioma_authz (D42/06 §1.1).
final class AuthzMiddleware extends CommandMiddleware {
  @override
  Future<Result<R>> invoke<R>(CommandContext ctx, CommandNext<R> next) async {
    final decision = await ctx.context.authz.can(
        initiator: ctx.envelope.initiator, ability: ctx.spec.requiredAbility,
        orgId: ctx.envelope.orgId, resource: ctx.envelope.payload);
    if (!decision.allowed) {
      await _denySink.record(ctx, decision); // write-deny аудит (03 §7, RV-2 N2) с correlation_id
      return Result.failure(PermissionFailure(code: 'AUTHZ_DENIED', trace: decision.traceRef));
    }
    return next();
  }
}

/// 3. Idempotency: retry-safe write. Store — порт; реализация в axioma_data.
abstract interface class IdempotencyStore {
  Future<StoredResult?> find(String key, String commandKey, OrgId org);
  Future<void> put(String key, String commandKey, OrgId org, StoredResult result);
}
final class IdempotencyMiddleware extends CommandMiddleware {
  @override
  Future<Result<R>> invoke<R>(CommandContext ctx, CommandNext<R> next) async {
    final key = ctx.envelope.idempotencyKey;
    if (key == null) return next();
    final hit = await _store.find(key, ctx.spec.key, ctx.envelope.orgId);
    if (hit != null) return hit.asResult<R>(); // повтор — handler НЕ зовётся
    final r = await next();
    if (r.isOk) await _store.put(key, ctx.spec.key, ctx.envelope.orgId, StoredResult.of(r));
    return r;
  }
}

/// 4. Audit: команда исполнилась (allow) → sys_audit_record с correlation_id (Δ01-12, 03 §7.1).
final class AuditMiddleware extends CommandMiddleware {
  @override
  Future<Result<R>> invoke<R>(CommandContext ctx, CommandNext<R> next) async {
    final r = await next(); // handler
    if (r.isOk) await _auditSink.record(AuditRecord(
        commandId: ctx.envelope.commandId, commandKey: ctx.spec.key,
        correlationId: ctx.envelope.correlationId!, initiator: ctx.envelope.initiator,
        orgId: ctx.envelope.orgId, at: _clock.now()));
    return r;
  }
}
```

### 4.3 CommandBusImpl — сборка цепочки

```dart
final class CommandBusImpl extends CommandBus {
  CommandBusImpl({required CommandRegistry registry, required List<CommandMiddleware> chain});
  // chain строится в di/providers.dart СТРОГО: [correlation, authz, idempotency, audit]

  @override
  Future<Result<R>> dispatch<P, R>(CommandEnvelope<P> envelope) {
    final spec = _registry.spec(envelope.commandKey);
    if (spec == null) {
      return Future.value(Result.failure(NotFoundFailure(code: 'CMD_UNKNOWN')));
    }
    final ctx = CommandContext(envelope: envelope, spec: spec, context: _axCtx);
    CommandNext<R> next = () => (spec as CommandSpec<P, R>).handler(ctx, envelope.payload);
    for (final mw in _chain.reversed) {
      final inner = next;
      next = () => mw.invoke<R>(ctx, inner);
    }
    return next();
  }
}
```

Публичные методы application-слоя возвращают `Future<Result<T>>`; infra-исключения внутри handler'ов
маппятся `errors/infra_failure_mapper.dart` → `InfraFailure(retryable:)`; нарушение инварианта —
`InvariantViolation extends Error`, НЕ ловить (02 §7.3).

## 5. kernel_bootstrap — FSM (P4.3)

```dart
enum KernelStage { initial, configLoaded, dbOpened, migrated, pluginsActivated, projectionsReady, ready, failed }

final class KernelStageEvent { final KernelStage stage; final Duration elapsed; final Failure? failure; }

final class KernelBootstrap {
  KernelBootstrap({required DeployProfile profile, required ProviderContainer container});
  Stream<KernelStageEvent> get stages;         // для splash/health (04 §2.1 ShellRuntimeState)
  Future<Result<AxiomaKernel>> run();          // переходы ТОЛЬКО вперёд; сбой стадии → failed
}

final class AxiomaKernel {
  final AxiomaContext context;                  // готовые грани
  final ProviderContainer container;
  Future<void> shutdown();                      // lifecycle/shutdown.dart: обратный порядок стадий
}
```

| Стадия | Что делает | Что ДОСТУПНО после неё |
|:--|:--|:--|
| `configLoaded` | чтение конфига, выбор `DeployProfile`, DI-overrides | profile, Clock, UlidGenerator, логгер, EnvelopeFactory |
| `dbOpened` | `AxiomaDatabase`-фабрика по диалекту профиля (axioma_data) | соединение БД; НЕ репозитории |
| `migrated` | единая цепочка миграций ядра (lane schemaVersion) | репозитории, IdempotencyStore, AuditSink |
| `pluginsActivated` | PluginRegistry.load() → contributions: commands→CommandRegistry, события→EventTypeRegistry | полный CommandRegistry/EventTypeRegistry; EventBus.publish разрешён |
| `projectionsReady` | ProjectionBuilder: watermark-чек, rebuild устаревших | read-model/отчёты |
| `ready` | сборка `AxiomaContextImpl` из граней, health=green | command dispatch, scheduler.start() |

Псевдокод `run()`:

```dart
for (final stage in _plan) {           // список (KernelStage, Future<Result<void>> Function())
  _emit(stage.begin);
  final r = await stage.exec();
  if (r.isFailure) { _emit(failed, failure: r.failure.tagged(stage)); return Result.failure(...); }
  _emit(stage.done);
}
```

До `ready` dispatch команд запрещён: `CommandBusImpl` получает `KernelStage`-гейт
(`StateError('kernel not ready')` — ошибка программиста, не Failure).

## 6. DI: Riverpod 3 (02 §7.4)

```dart
// di/providers.dart — корневые провайдеры ядра (публикуются баррелом)
final deployProfileProvider = Provider<DeployProfile>((_) => throw StateError('override per product'));
final clockProvider         = Provider<Clock>((_) => const SystemClock());
final ulidProvider          = Provider<UlidGenerator>((_) => UlidGenerator());
final envelopeFactoryProvider = Provider<EnvelopeFactory>((ref) => EnvelopeFactory(
      ids: ref.watch(ulidProvider), clock: ref.watch(clockProvider), obs: ref.watch(obsContextProvider)));
final eventTypeRegistryProvider = Provider<EventTypeRegistry>((_) => EventTypeRegistry());
final eventBusProvider    = Provider<EventBus>((ref) => EventBusImpl(
      registry: ref.watch(eventTypeRegistryProvider), log: ref.watch(loggerProvider)));
final commandRegistryProvider = Provider<CommandRegistry>((_) => CommandRegistry());
final commandBusProvider  = Provider<CommandBus>((ref) => CommandBusImpl(
      registry: ref.watch(commandRegistryProvider),
      chain: [ /* ПОРЯДОК НОРМАТИВЕН */
        CorrelationMiddleware(ref.watch(obsContextProvider)),
        AuthzMiddleware(ref.watch(authzProvider), ref.watch(denySinkProvider)),
        IdempotencyMiddleware(ref.watch(idempotencyStoreProvider)),
        AuditMiddleware(ref.watch(auditSinkProvider), ref.watch(clockProvider)),
      ]));
final axiomaContextProvider = Provider<AxiomaContext>((ref) => AxiomaContextImpl(ref)); // сборка граней

// di/bootstrap_container.dart — серверные процессы/standalone БЕЗ Flutter:
// ОДИН ProviderContainer на процесс; per-request scope НЕ плодим (сервисы stateless,
// org-scope — параметр Session/контекста).
ProviderContainer createBootstrapContainer({
  required DeployProfile profile,
  List<Override> productOverrides = const [],    // <product>_sdk/di.dart per DeployProfile
}) => ProviderContainer(overrides: [
      deployProfileProvider.overrideWithValue(profile), ...productOverrides]);
```

### 6.1 Per-org scope — эскиз (context/context_scope.dart)

```dart
final class ContextScope {
  const ContextScope.system() : orgId = null, sessionId = null;
  const ContextScope.org(this.orgId, {this.sessionId});
  final OrgId? orgId; final String? sessionId;
}
final contextScopeProvider = Provider<ContextScope>((_) => const ContextScope.system());

/// Долгоживущий tenant-scope (localServer/cloud multi-org): child-контейнер поверх root.
/// НЕ per-request: создаётся на организацию, кэшируется, dispose() при выгрузке tenant'а.
ProviderContainer orgScope(ProviderContainer root, OrgId org) => ProviderContainer(
    parent: root, overrides: [contextScopeProvider.overrideWithValue(ContextScope.org(org))]);
```

Репозитории читают `contextScopeProvider` → org-scope зашивается в data-слое (I8); в standalone
scope всегда одна org.

## 7. DeployProfile + Scheduler (D28)

```dart
enum DeployKind { standalone, localServer, cloud }
enum DbDialect { sqlite, postgres }

final class DeployProfile {                       // матрица возможностей — данные, не if-ы по коду
  const DeployProfile({required this.kind, required this.dialect, required this.multiOrg,
      required this.hasHttpSurface, required this.schedulerKind});
  static const standalone  = DeployProfile(kind: DeployKind.standalone,  dialect: DbDialect.sqlite,   multiOrg: false, hasHttpSurface: false, schedulerKind: SchedulerKind.inProcess);
  static const localServer = DeployProfile(kind: DeployKind.localServer, dialect: DbDialect.sqlite,   multiOrg: false, hasHttpSurface: true,  schedulerKind: SchedulerKind.shelf);
  static const cloud       = DeployProfile(kind: DeployKind.cloud,       dialect: DbDialect.postgres, multiOrg: true,  hasHttpSurface: true,  schedulerKind: SchedulerKind.serverpodFutureCalls);
}

// contracts/.../context/scheduler.dart — грань AxiomaContext
final class ScheduledTask {
  const ScheduledTask({required this.key, this.every, this.at, required this.run});
  final String key; final Duration? every; final DateTime? at;   // periodic XOR one-shot
  final Future<void> Function(TaskContext ctx) run;
}
final class TaskContext {
  final CorrelationId correlationId; // scheduler = точка инициации (D76): root минтится фабрикой на КАЖДЫЙ tick
  final OrgId? orgId; final Clock clock;
}
abstract base class Scheduler {
  Future<void> register(ScheduledTask task);   // конфликт key = StateError
  Future<void> cancel(String key);
  Future<void> start();                        // зовётся kernel'ом ПОСЛЕ ready
  Future<void> stop();                         // shutdown, обратный порядок
}
```

Реализации: `InProcessScheduler extends Scheduler` (standalone: isolate/timer; каждый tick —
`_obs.bind(factory.mintRoot(), () => task.run(ctx))`) — в core P4.3. Shelf-планировщик и
Serverpod future calls — адаптеры в `airesto_server`/`aifina_server` (вне P4.3, тот же контракт).

## 8. Тест-скелеты

```dart
// axioma_events/test/unit/event_bus_test.dart
group('EventBusImpl', () {
  test('sync-подписчики получают событие в порядке приоритета (desc)', () {});
  test('async-подписчики получают через fan-out, publish не блокируется', () {});
  test('исключение одного подписчика НЕ рвёт доставку остальным + пишется в лог', () {
    // sync-подписчик A кидает; B и async C всё равно получают; лог содержит events.subscriber_failed
  });
  test('wildcard invoice.* матчит invoice.paid, не матчит doc.posted', () {});
  test('unsubscribeAll(owner) снимает ВСЕ подписки owner-а, чужие не трогает', () {});
  test('publish незарегистрированного типа → StateError (fail-closed)', () {});
});

// axioma_events/test/unit/event_type_registry_test.dart
group('EventTypeRegistry', () {
  test('повторная регистрация типа → StateError', () {});
  test('webhookCatalog() отдаёт только webhookExposed', () {});
  test('validateSubscriptions: неизвестный pattern → ValidationFailure EVT_UNKNOWN_SUBSCRIPTION', () {});
});

// axioma_events/test/unit/envelope_factory_test.dart
group('EnvelopeFactory (D76/RV-9)', () {
  test('вне Zone минтится root; toOtlpTraceId() — 32-hex', () {});
  test('внутри obs.bind(root) конверт наследует ambient id, root не переминчивается', () {});
});

// axioma_core/test/unit/middleware_chain_test.dart
group('command middleware chain', () {
  test('порядок вызова: correlation → authz → idempotency → audit → handler (probe-mw пишет след)', () {});
  test('конверт без correlation_id → ValidationFailure OBS_CORRELATION_MISSING, handler не зван (INV-OBS-1)', () {});
  test('authz deny → PermissionFailure + deny-аудит с correlation_id, handler не зван', () {});
  test('idempotency: повтор ключа возвращает сохранённый результат, handler зван ровно 1 раз', () {});
  test('успех → sys_audit_record через AuditSink несёт correlation_id (Δ01-12)', () {});
  test('property: НЕТ исполненной команды без correlation_id (INV-OBS-1)', () {
    // генератор конвертов (с/без id) → для каждой записи AuditSink assert correlationId != null
  });
});

// axioma_core/test/unit/kernel_bootstrap_test.dart
group('KernelBootstrap FSM', () {
  test('стадии идут строго config→db→migrations→plugins→projections→ready', () {});
  test('сбой на migrations → failed, failure tagged stage=migrated, дальше не идёт', () {});
  test('dispatch до ready → StateError kernel not ready', () {});
  test('shutdown зовёт стадии в обратном порядке (scheduler.stop → … → db.close)', () {});
});
```

`RecordingEventBus` — использовать во ВСЕХ доменных тестах вместо real bus.

## 9. Как использовать (привязка к items)

| Item | Скоуп из этого blueprint | Порядок |
|:--|:--|:--|
| **P4.2** `axioma_events` | §1 (дерево events + contracts events/), §2 (CorrelationId, EventEnvelope, EnvelopeFactory), §3 (EventBusImpl, EventTypeRegistry, journal-стаб, RecordingEventBus), тесты §8 (events-группы) | 1) типы в contracts → 2) factory → 3) registry → 4) bus → 5) testing |
| **P4.3** `axioma_core` | §1 (дерево core + contracts commands/), §2 (CommandEnvelope/Initiator), §4 (CommandRegistry/middleware/CommandBusImpl), §5 (FSM), §6 (providers/bootstrap_container/ContextScope), §7 (DeployProfile/Scheduler), тесты §8 (core-группы) | 1) конверт/registry → 2) middleware строго §4.2 → 3) bus → 4) bootstrap FSM → 5) DI → 6) profiles/scheduler |

Правила исполнителю:
- Зависимости: `axioma_events` → contracts + utils; `axioma_core` → contracts + utils + events.
  Ни один contracts-пакет НЕ импортирует packages/ (линт `axioma_contracts_isolated`).
- Порты без реализаций в P4: `IdempotencyStore`, `AuditSink`, `AuthzDenySink`, `Authz`-грань,
  `EventJournal` — в P4 только интерфейс + in-memory fake в тестах; реализации — P5 (data/authz).
- Порядок middleware и стадий FSM — нормативен, менять нельзя (D76/INV-OBS-1, 02 §2.4.3).
- Модели-конверты — freezed 3.2.5 допустим (02 §7.5), но семантика полей — как в §2 дословно.
- Всё публичное — через единственный баррел `lib/axioma_<name>.dart` (export … show).
- Конфликт с каноном → НЕ решать самому: `05-Projects/03-Packages/AxiomaErpSdk/plans/ERP-IMPL/open-questions.md` + стоп (D2).
