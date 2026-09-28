---
type: blueprint
plan: ERP-IMPL
verified: 2026-07-12
canon:
  - "02 §2.2 — состав axioma_contracts, грани context/, правило extends-эволюции"
  - "02 §3.3–3.4 — public API surface, аннотации, dart_apitool-гейт"
  - "02 §7.3 — error handling: Result/Failure/InvariantViolation"
  - "02 §8.4 — SyncableEntity поднят в contracts"
  - "02 Δ02-2 (ретро-дельта Фазы 07) — LocaleContext {uiLanguage, formatLocale, jurisdiction}"
  - "02 ретро-дельта Фазы 06 — грань Authz: can(subject, action, resource, context) → Decision"
consumers: "P1.3 (scaffold), P4.3 (axioma_core: context-impl + PEP), все PEP-мосты (command-bus, MCP tier-gate, UI composition-gate, RLS, read-audit)"
---

# BP: `axioma_contracts` — грани AxiomaContext + Result/Failure

Пакет — дно графа зависимостей. **Инварианты:** zero-Flutter, zero-Drift, ни одного импорта
из `packages/` (линт `axioma_contracts_isolated`, P2.9). Deps — только `meta`.
Пометка `[заготовка — расширяется эпиком X]` = канон сигнатур не даёт; контракт минимальный,
расширять ТОЛЬКО методами с дефолтной реализацией (см. §8).

## 1. Дерево пакета (до файла)

```text
contracts/axioma_contracts/
├── pubspec.yaml
├── README.md                       # 1 экран: ответственность, поверхность, владелец-слой
├── lib/
│   ├── axioma_contracts.dart       # ЕДИНСТВЕННЫЙ публичный баррел
│   └── src/
│       ├── values/                 # Money, Ulid, DateRange, Quantity — ДРУГОЙ blueprint (Δ02-1); в P1.3 — .gitkeep
│       ├── result/
│       │   ├── result.dart         # sealed Result<T>: Ok/Err (+Future-расширения)
│       │   ├── failure.dart        # sealed Failure-таксономия §7.3
│       │   ├── failure_codes.dart  # стабильные машинные codes (RFC 9457 REST / MCP / UI)
│       │   └── invariant_violation.dart
│       ├── context/
│       │   ├── axioma_context.dart # корневой интерфейс (9 граней)
│       │   ├── data_access.dart
│       │   ├── event_bus.dart
│       │   ├── router_registry.dart
│       │   ├── ui_registry.dart
│       │   ├── mcp_registry.dart
│       │   ├── command_bus.dart
│       │   ├── session.dart
│       │   ├── locale_context.dart
│       │   ├── scheduler.dart
│       │   └── authz.dart
│       ├── dto/                    # DocumentDto, JournalEntryDto, PartyDto… — эпик data/finance; .gitkeep
│       ├── events/
│       │   └── domain_event.dart   # базовый DomainEvent + EventEnvelope (минимум здесь; реестр — axioma_events)
│       ├── sync/
│       │   └── syncable_entity.dart
│       └── api/                    # DTO REST v1 — генерируются из openapi.yaml (эпик REST); .gitkeep
└── test/
    └── unit/
        ├── result_test.dart
        ├── failure_codes_test.dart
        ├── locale_context_test.dart
        └── context_smoke_test.dart
```

`pubspec.yaml`:

```yaml
name: axioma_contracts
description: Axioma ERP developer kit — root interfaces, Result/Failure, value contracts.
version: 0.1.0
publish_to: none          # снять при экспорте контрактов (§6.2 канона)
environment:
  sdk: ^3.12.0
resolution: workspace
dependencies:
  meta: ^1.16.0
```

Баррел `lib/axioma_contracts.dart` (баррел = контракт, §3.3; всё вне — src-private):

```dart
export 'src/context/axioma_context.dart';
export 'src/context/authz.dart';
export 'src/context/command_bus.dart';
export 'src/context/data_access.dart';
export 'src/context/event_bus.dart';
export 'src/context/locale_context.dart';
export 'src/context/mcp_registry.dart';
export 'src/context/router_registry.dart';
export 'src/context/scheduler.dart';
export 'src/context/session.dart';
export 'src/context/ui_registry.dart';
export 'src/events/domain_event.dart';
export 'src/result/failure.dart';
export 'src/result/failure_codes.dart';
export 'src/result/invariant_violation.dart';
export 'src/result/result.dart';
export 'src/sync/syncable_entity.dart';
// values/, dto/, api/ — экспорты добавляют их blueprints/эпики.
```

Примечание по идентификаторам: до наполнения `values/` id везде `String` (ULID-строка);
замена `String → Ulid` — при интеграции values-blueprint (пакет 0.x, допустимо).

## 2. Result<T> — `src/result/result.dart`

```dart
import 'failure.dart';

/// §7.3: typed-исход бизнес-операции. Публичные методы application-слоя
/// возвращают Future<Result<T>>.
sealed class Result<T> {
  const Result();
  const factory Result.ok(T value) = Ok<T>;
  const factory Result.err(Failure failure) = Err<T>;

  bool get isOk => this is Ok<T>;
  bool get isErr => this is Err<T>;
  T? get valueOrNull => switch (this) { Ok(:final value) => value, Err() => null };
  Failure? get failureOrNull =>
      switch (this) { Ok() => null, Err(:final failure) => failure };

  R fold<R>(R Function(T value) onOk, R Function(Failure failure) onErr) =>
      switch (this) {
        Ok(:final value) => onOk(value),
        Err(:final failure) => onErr(failure),
      };

  Result<R> map<R>(R Function(T value) f) => switch (this) {
        Ok(:final value) => Ok(f(value)),
        Err(:final failure) => Err<R>(failure),
      };

  Result<R> andThen<R>(Result<R> Function(T value) f) => switch (this) {
        Ok(:final value) => f(value),
        Err(:final failure) => Err<R>(failure),
      };

  /// Только на внешней границе (main, тесты, скрипты). В application-слое запрещён.
  T getOrThrow() => switch (this) {
        Ok(:final value) => value,
        Err(:final failure) => throw StateError('Result.getOrThrow on Err: $failure'),
      };
}

final class Ok<T> extends Result<T> {
  const Ok(this.value);
  final T value;
}

final class Err<T> extends Result<T> {
  const Err(this.failure);
  final Failure failure;
}

extension FutureResultX<T> on Future<Result<T>> {
  Future<Result<R>> mapOk<R>(R Function(T value) f) async => (await this).map(f);
  Future<Result<R>> andThenAsync<R>(Future<Result<R>> Function(T value) f) async =>
      switch (await this) {
        Ok(:final value) => await f(value),
        Err(:final failure) => Err<R>(failure),
      };
}
```

**Конвенции §7.3 — где Result, где throw (норматив для всех потребителей):**

| Ситуация | Механизм |
|:---|:---|
| Ожидаемый бизнес-отказ (вызывающий обязан обработать) | `Result<T>` c `Failure` |
| Нарушение инварианта («не должно случиться»: Σд≠Σк, пересечение темпоральных интервалов) | `throw InvariantViolation` — НЕ ловить, НЕ маппить в Failure |
| Инфраструктурный сбой (обрыв PG, файл занят) | исключение внутри infrastructure; на границе application → `Err(InfraFailure(retryable: …))` |
| Ошибка программиста (контракт API: отрицательный Money) | `throw ArgumentError` / `StateError` |
| `catch (e)` без `on`-клаузы | запрещён (линт `avoid_catches_without_on_clauses`) |

## 3. Failure-таксономия — `src/result/failure.dart` + codes

```dart
// failure_codes.dart
/// Стабильные машинные коды: одна таксономия на REST (RFC 9457 `type`),
/// MCP-ошибки и UI. Переименование кода = breaking контракта всех поверхностей.
abstract final class FailureCodes {
  static const validation = 'validation_failed';
  static const notFound = 'not_found';
  static const permission = 'permission_denied';
  static const periodClosed = 'period_closed';
  static const conflict = 'conflict';
  static const contentPackRejected = 'content_pack_rejected';
  static const pluginIncompatible = 'plugin_incompatible';
  static const infra = 'infra_failure';

  static const List<String> all = [validation, notFound, permission, periodClosed,
      conflict, contentPackRejected, pluginIncompatible, infra];
}
```

```dart
// failure.dart
import 'package:meta/meta.dart';
import 'failure_codes.dart';

/// §7.3. Корень sealed → exhaustive switch по категориям.
/// Ветви `base` (не final) → уточнение подклассами в пакетах ядра/плагинах = minor.
/// Новая ветвь КОРНЯ ломает exhaustive switch потребителей = major.
sealed class Failure {
  const Failure({required this.code, required this.message, this.details = const {}});

  /// Код из [FailureCodes]; у подклассов ветви — код ветви (стабилен).
  final String code;

  /// Диагностика для разработчика (EN). Локализация — на UI-слое по [code].
  final String message;

  /// JSON-сериализуемые детали (уходят в RFC 9457 / MCP как есть).
  final Map<String, Object?> details;

  @override
  String toString() => '$runtimeType($code): $message';
}

base class ValidationFailure extends Failure {
  ValidationFailure({required super.message, this.violations = const [], super.details})
      : super(code: FailureCodes.validation);
  final List<FieldViolation> violations;
}

@immutable
final class FieldViolation {
  const FieldViolation({required this.field, required this.rule, this.message});
  final String field;    // путь: 'lines[2].amount'
  final String rule;     // машинный код правила: 'required', 'positive_money'
  final String? message;
}

base class NotFoundFailure extends Failure {
  NotFoundFailure({required this.entityType, required this.entityId, super.details})
      : super(code: FailureCodes.notFound,
              message: '$entityType $entityId not found');
  final String entityType; // 'fin.journal_entry'
  final String entityId;   // ULID
}

base class PermissionFailure extends Failure {
  PermissionFailure({required super.message, this.action, this.resource, super.details})
      : super(code: FailureCodes.permission);
  final String? action;
  final String? resource;
}

base class PeriodClosedFailure extends Failure {
  PeriodClosedFailure({required super.message, required this.period, super.details})
      : super(code: FailureCodes.periodClosed);
  final String period; // ISO: '2026-06'
}

base class ConflictFailure extends Failure {
  ConflictFailure({required super.message, this.expectedVersion, this.actualVersion,
      super.details})
      : super(code: FailureCodes.conflict);
  final Object? expectedVersion;
  final Object? actualVersion;
}

base class ContentPackRejected extends Failure {
  ContentPackRejected({required super.message, required this.packId, this.reasonCode,
      super.details})
      : super(code: FailureCodes.contentPackRejected);
  final String packId;
  final String? reasonCode; // 'signature_invalid' | 'lane_incompatible' | …
}

base class PluginIncompatible extends Failure {
  PluginIncompatible({required super.message, required this.pluginKey,
      this.requiredHost, super.details})
      : super(code: FailureCodes.pluginIncompatible);
  final String pluginKey;
  final String? requiredHost; // диапазон host из манифеста (engines-паттерн)
}

base class InfraFailure extends Failure {
  InfraFailure({required super.message, required this.retryable, this.cause,
      super.details})
      : super(code: FailureCodes.infra);
  final bool retryable; // §7.3: обязателен
  final Object? cause;  // исходное исключение; НЕ сериализуется наружу
}
```

```dart
// invariant_violation.dart
/// §7.3: баг, а не бизнес-исход. Бросать, не ловить: падение процесса лучше
/// тихой порчи финансовых данных.
final class InvariantViolation extends Error {
  InvariantViolation(this.message, {this.context = const {}});
  final String message;
  final Map<String, Object?> context;
  @override
  String toString() => 'InvariantViolation: $message $context';
}
```

## 4. Грани контекста — `src/context/`

Все грани — `abstract base class`: `implements` вне библиотеки запрещён компилятором,
реализация только `extends` (§2.2/§3.4). Реализации: `axioma_core` (kernelBootstrap),
`FakeAxiomaContext` (`axioma_dev_runtime`). Тестовые дублёры — Fake из dev_runtime,
НЕ mockito/mocktail-`implements`.

```dart
// locale_context.dart  (Δ02-2)
import 'package:meta/meta.dart';

@immutable
final class LocaleContext {
  const LocaleContext({required this.uiLanguage, required this.formatLocale,
      required this.jurisdiction});

  final String uiLanguage;   // язык UI, BCP-47: 'ru'
  final String formatLocale; // форматирование чисел/дат, BCP-47: 'ru-RU'
  final String jurisdiction; // ISO 3166-1 alpha-2: 'RU' (lane/TUF per-страна, налоговый контент)

  LocaleContext copyWith({String? uiLanguage, String? formatLocale, String? jurisdiction}) =>
      LocaleContext(
        uiLanguage: uiLanguage ?? this.uiLanguage,
        formatLocale: formatLocale ?? this.formatLocale,
        jurisdiction: jurisdiction ?? this.jurisdiction,
      );

  @override
  bool operator ==(Object other) =>
      other is LocaleContext && other.uiLanguage == uiLanguage &&
      other.formatLocale == formatLocale && other.jurisdiction == jurisdiction;
  @override
  int get hashCode => Object.hash(uiLanguage, formatLocale, jurisdiction);
  @override
  String toString() => 'LocaleContext($uiLanguage, $formatLocale, $jurisdiction)';
}
```

```dart
// session.dart
/// Текущая сессия: субъект для PDP + LocaleContext (Δ02-2).
abstract base class Session {
  const Session();
  bool get isAuthenticated;
  /// Субъект PDP; неаутентифицированный — [AuthzSubject.anonymous].
  AuthzSubject get subject;
  LocaleContext get locale;
  // [заготовка — расширяется эпиками core/authz: device, org unit, delegation]
}
```

```dart
// authz.dart  (грань PDP — 06 §5.1; реализация ТОЛЬКО в axioma_authz, D42)
/// Свойства PDP: deny-overrides, тотальность (всегда allow|deny, «не знаю» не бывает).
/// Потребители (UI composition-gate, command-bus, MCP tier-gate, RLS-генерация,
/// read-audit) зовут ЭТУ грань, не пакет axioma_authz — цикла нет.
abstract base class Authz {
  const Authz();

  Future<AuthzDecision> can(AuthzSubject subject, String action, ResourceRef resource,
      {Map<String, Object?> context = const {}});

  Future<List<AuthzDecision>> canBatch(List<AuthzQuery> queries);

  /// Трассировка решения (админ-UI, аудит). [заготовка — эпик authz, 06 §5.2]
  Future<AuthzExplanation> explain(AuthzQuery query);

  /// Эффективные ability субъекта — для composition-gate меню/слотов.
  Future<Set<String>> effectiveAbilities(AuthzSubject subject, {ResourceRef? resource});
}

enum SubjectKind { user, aiAgent, system, anonymous }

@immutable
final class AuthzSubject {
  const AuthzSubject({required this.subjectId, this.kind = SubjectKind.user,
      this.attributes = const {}});
  static const anonymous =
      AuthzSubject(subjectId: 'anonymous', kind: SubjectKind.anonymous);
  final String subjectId;                // ULID пользователя / ключ AI-агента
  final SubjectKind kind;
  final Map<String, Object?> attributes; // ABAC-атрибуты
}

@immutable
final class ResourceRef {
  const ResourceRef({required this.entityType, this.entityId, this.attributes = const {}});
  final String entityType; // 'fin.journal_entry'
  final String? entityId;  // null = type-level проверка
  final Map<String, Object?> attributes;
}

@immutable
final class AuthzQuery {
  const AuthzQuery({required this.subject, required this.action, required this.resource,
      this.context = const {}});
  final AuthzSubject subject;
  final String action;
  final ResourceRef resource;
  final Map<String, Object?> context;
}

sealed class AuthzDecision {
  const AuthzDecision();
  bool get isAllowed => this is AuthzAllow;
}

final class AuthzAllow extends AuthzDecision {
  const AuthzAllow({this.obligations = const []});
  final List<String> obligations; // напр. 'read_audit' — obligation PEP обязан исполнить
}

final class AuthzDeny extends AuthzDecision {
  const AuthzDeny({required this.reasonCode});
  final String reasonCode;
}

@immutable
final class AuthzExplanation {
  const AuthzExplanation({required this.decision, required this.matchedPolicies});
  final AuthzDecision decision;
  final List<String> matchedPolicies; // [заготовка — типизируется эпиком authz]
}

/// Единый мост PEP → Result: deny всегда становится PermissionFailure
/// (code `permission_denied` на всех поверхностях).
extension AuthzDecisionX on AuthzDecision {
  Result<void> toResult({String? action, String? resource}) => switch (this) {
        AuthzAllow() => const Ok(null),
        AuthzDeny(:final reasonCode) => Err(PermissionFailure(
            message: 'denied: $reasonCode', action: action, resource: resource)),
      };
}
```

```dart
// event_bus.dart  +  events/domain_event.dart
/// Базовое домен-событие. Реестр типов/приоритеты — axioma_events.
abstract base class DomainEvent {
  const DomainEvent();
  /// Стабильный тип: 'fin.journal_entry.posted'.
  String get eventType;
  Map<String, Object?> toJson();
}

@immutable
final class EventEnvelope {
  const EventEnvelope({required this.eventId, required this.eventType,
      required this.occurredAt, required this.payload, this.meta = const {}});
  final String eventId;      // ULID
  final String eventType;
  final DateTime occurredAt; // UTC
  final Map<String, Object?> payload;
  final Map<String, Object?> meta; // correlation/causation/actor [заготовка — эпик events]
}

abstract base class EventBus {
  const EventBus();
  /// Ошибки подписчиков не пробиваются к публикатору.
  Future<void> publish(DomainEvent event);
  /// Типизированная подписка; отписка — cancel() подписки на Stream.
  Stream<E> on<E extends DomainEvent>();
  // [заготовка — эпик events: приоритеты, sync-фаза, подписка на envelope]
}
```

```dart
// data_access.dart
/// Доступ к данным. Реализация — axioma_data (типизированные репозитории).
/// Плагины видят только сущности, разрешённые манифестом (enforcement — PEP core).
abstract base class DataAccess {
  const DataAccess();
  /// Типизированный репозиторий по интерфейсу. Не зарегистрирован → StateError (баг сборки).
  R repository<R extends Object>();
  /// Транзакционная граница application-уровня (вложенный вызов — savepoint).
  Future<T> transaction<T>(Future<T> Function() body);
  // [заготовка — эпик data: TemporalRepository-доступ, грань SemanticQuery (Δ02-6)]
}
```

```dart
// command_bus.dart
/// Единственная write-поверхность (в т.ч. для AI — write только через command-bus).
/// PEP-middleware axioma_core зовёт Authz + audit + idempotency ДО хендлера.
abstract base class CommandBus {
  const CommandBus();
  Future<Result<R>> dispatch<R>(AxiomaCommand<R> command);
  void register<C extends AxiomaCommand<R>, R>(CommandHandler<C, R> handler);
}

abstract base class AxiomaCommand<R> {
  const AxiomaCommand();
  /// Стабильный ключ: 'fin.post_journal_entry' — идёт в audit, permission, MCP-схемы.
  String get commandKey;
  /// ULID; middleware отбрасывает дубли. Дефолт null = идемпотентность не требуется.
  String? get idempotencyKey => null;
  Map<String, Object?> toJson();
}

abstract base class CommandHandler<C extends AxiomaCommand<R>, R> {
  const CommandHandler();
  Future<Result<R>> handle(C command, AxiomaContext ctx);
}
```

```dart
// router_registry.dart  (реализация — axioma_router/go_router; zero-Flutter здесь)
abstract base class RouterRegistry {
  const RouterRegistry();
  void registerRoute(RouteSpec spec);
  /// Intent-навигация (semantic object+action, ретро-дельта Фазы 04). [заготовка]
  void registerIntent(NavIntentSpec spec);
}

@immutable
final class RouteSpec {
  const RouteSpec({required this.path, required this.screenId, this.anchor, this.permission});
  final String path;        // '/finance/journal'
  final String screenId;    // ID contribution; связывание с Widget — в axioma_ui
  final String? anchor;     // якорь меню (версионируемый каталог axioma_router)
  final String? permission; // ability; guard роутера зовёт Authz
}

@immutable
final class NavIntentSpec {
  const NavIntentSpec({required this.semanticObject, required this.action,
      required this.screenId});
  final String semanticObject; // 'JournalEntry'
  final String action;         // 'display' | 'edit' | …
  final String screenId;
}
```

```dart
// ui_registry.dart  (zero-Flutter: дескрипторы; builder'ы регистрирует axioma_ui по contributionId)
abstract base class UiRegistry {
  const UiRegistry();
  void contribute(UiContribution contribution);
  List<UiContribution> contributionsFor(String slotId);
  // [заготовка — эпик UI shell: типизация slots/dashboardWidgets/reports]
}

@immutable
final class UiContribution {
  const UiContribution({required this.contributionId, required this.slotId,
      this.order = 0, this.permission, this.payload = const {}});
  final String contributionId; // 'plugin_key.local_id'
  final String slotId;         // ExtensionSlot из каталога axioma_ui
  final int order;
  final String? permission;    // composition-gate зовёт Authz
  final Map<String, Object?> payload;
}
```

```dart
// mcp_registry.dart  (реализация — axioma_mcp; name+tier+permission+argsSchema
// обязательны — иначе ошибка загрузки модуля)
abstract base class McpRegistry {
  const McpRegistry();
  void registerTool(ToolSpec spec, ToolHandler handler);
}

typedef ToolHandler = Future<Result<Object?>> Function(Map<String, Object?> args);

enum ToolTier { read, act, admin } // [заготовка — канонизируется эпиком MCP/09]

@immutable
final class ToolSpec {
  const ToolSpec({required this.name, required this.tier, required this.permission,
      required this.argsSchema, this.description});
  final String name;                     // 'finance.post_entry'
  final ToolTier tier;                   // tier-gate зовёт Authz
  final String permission;               // ability
  final Map<String, Object?> argsSchema; // JSON Schema (lane aiToolSchemaVersion)
  final String? description;
}
```

```dart
// scheduler.dart  (ADR-003 amendment: in-process isolate/timer; сервер — своя impl)
abstract base class Scheduler {
  const Scheduler();
  void registerTask(TaskSpec spec, TaskHandler handler);
  /// Немедленный запуск зарегистрированной задачи («обновить сейчас»).
  Future<Result<void>> trigger(String taskKey);
  // [заготовка — эпик core: cron-выражения, backoff, single-flight]
}

typedef TaskHandler = Future<Result<void>> Function();

@immutable
final class TaskSpec {
  const TaskSpec({required this.taskKey, this.interval, this.runOnStart = false});
  final String taskKey;     // 'sync.push', 'regcontent.check'
  final Duration? interval; // null = только ручной trigger
  final bool runOnStart;
}
```

## 5. Корневой AxiomaContext — `src/context/axioma_context.dart`

```dart
/// Единственная точка доступа модуля/плагина к ядру. Zero-Flutter, zero-Drift.
/// Реализации: kernelBootstrap (axioma_core, P4.3), FakeAxiomaContext (axioma_dev_runtime).
abstract base class AxiomaContext {
  const AxiomaContext();
  DataAccess get data;
  EventBus get events;
  RouterRegistry get router;
  UiRegistry get ui;
  McpRegistry get mcp;
  CommandBus get commands;
  Session get session;          // несёт LocaleContext (Δ02-2)
  Scheduler get scheduler;
  Authz get authz;              // грань PDP (06 §5.1)
}
```

## 6. SyncableEntity — `src/sync/syncable_entity.dart` (§8.4)

```dart
/// Синхронизируемость доменной сущности. Тип живёт в contracts (решение §8.4-б):
/// пакеты-владельцы домена экспортируют адаптеры (finance/sync_adapters/) без
/// зависимости на axioma_sync; axioma_sync ре-экспортирует тип (§3.3) и получает
/// адаптеры на сборке продукта (<product>_sdk/modules.dart).
/// [заготовка — эпик sync: конфликт-метаданные, tombstones, контракт E-5]
abstract base class SyncableEntity<T extends Object> {
  const SyncableEntity();
  /// Стабильный тип сущности: 'fin.journal_entry'.
  String get entityType;
  /// Версия payload (lane syncProtocolVersion, N-1-политика).
  int get payloadVersion;
  String idOf(T entity); // ULID
  Map<String, Object?> toPayload(T entity); // JSON-сериализуемый без потерь
  /// Битый/чужой payload → Err(ValidationFailure), НЕ исключение.
  Result<T> fromPayload(Map<String, Object?> payload);
}
```

## 7. Тест-скелеты — `test/unit/`

```dart
// result_test.dart
void main() {
  group('Result', () {
    test('fold Ok → onOk', () => expect(const Ok(2).fold((v) => v * 2, (_) => -1), 4));
    test('fold Err → onErr, значение не трогается', () {
      final r = Err<int>(NotFoundFailure(entityType: 't', entityId: '1'));
      expect(r.fold((_) => fail('must not run'), (f) => f.code), FailureCodes.notFound);
    });
    test('map не вызывает f на Err', () { /* счётчик вызовов == 0 */ });
    test('andThen останавливает цепочку на первом Err', () { /* Ok→Err→(не вызвано) */ });
    test('getOrThrow на Err бросает StateError c failure в сообщении', () { /* … */ });
    test('exhaustive switch без default компилируется', () {
      String s(Result<int> r) => switch (r) { Ok() => 'ok', Err() => 'err' };
      expect(s(const Ok(1)), 'ok');
    });
  });
}

// failure_codes_test.dart — golden стабильности кодов (менять код = менять REST/MCP-контракт)
void main() {
  test('codes уникальны', () =>
      expect(FailureCodes.all.toSet().length, FailureCodes.all.length));
  test('golden: полный список стабилен', () => expect(FailureCodes.all, [
        'validation_failed', 'not_found', 'permission_denied', 'period_closed',
        'conflict', 'content_pack_rejected', 'plugin_incompatible', 'infra_failure',
      ]));
  test('каждая ветвь несёт свой код', () {
    expect(ValidationFailure(message: 'x').code, FailureCodes.validation);
    expect(InfraFailure(message: 'x', retryable: true).code, FailureCodes.infra);
    // … по одной проверке на все 8 ветвей
  });
  test('InvariantViolation — это Error, не Failure', () =>
      expect(InvariantViolation('x'), isA<Error>()));
}

// locale_context_test.dart — value-семантика
void main() {
  const a = LocaleContext(uiLanguage: 'ru', formatLocale: 'ru-RU', jurisdiction: 'RU');
  test('== по значению', () => expect(a,
      const LocaleContext(uiLanguage: 'ru', formatLocale: 'ru-RU', jurisdiction: 'RU')));
  test('copyWith меняет только указанное', () =>
      expect(a.copyWith(uiLanguage: 'en').formatLocale, 'ru-RU'));
}

// context_smoke_test.dart — компиляционный контракт extends-эволюции:
// минимальный _TestContext extends AxiomaContext (все 9 граней — _Test*-заглушки
// extends соответствующей грани). Тест: все геттеры не null; AuthzDecisionX.toResult
// маппит Deny → Err<void> c code permission_denied, Allow → Ok.
```

## 8. Правила эволюции (§2.2 / §3.3 / §3.4) — норматив пакета

1. **Баррел = контракт.** Всё вне баррела — src-private; строгий SemVer (contracts-группа).
2. **extends, не implements.** Все грани и реализуемые потребителями типы — `abstract base class`
   (компилятор запрещает `implements` извне). Тестовые дублёры — Fake из `axioma_dev_runtime`.
3. **Расширение = метод с дефолтной реализацией → minor.** Дефолт семантически честный
   (no-op / `Err(...)` / `null`), НЕ `throw UnimplementedError`. Абстрактный метод без тела
   в существующий класс = breaking = major.
4. **sealed-типы** (`Result`, `Failure`, `AuthzDecision`): новая ветвь корня ломает exhaustive
   switch потребителей = major. Уточнение через подкласс существующей `base`-ветви = minor.
5. **Аннотации обязательны:** `@experimental` — меняется без major; `@internal` — вне контракта
   (не экспортировать в баррел); `@visibleForTesting`; `@Deprecated('use X; removal in Y.0')` —
   живёт ≥1 minor до удаления в major; deprecation extension-точек — ≥2 major (урок Odoo).
6. **dart_apitool-гейт (§3.4/§6.1):** `extract` на релизе → `tools/api_baselines/`; в PR `diff`
   «declared bump ≥ inferred bump» — блокирующий для contracts.
7. **Изоляция:** ни одного импорта из `packages/` (линт `axioma_contracts_isolated`, P2.9);
   zero-Flutter, zero-Drift; deps — только `meta`.

## 9. Как использовать (привязка к items)

| Item | Что берёт отсюда |
|:---|:---|
| **P1.3** (scaffold 16+5) | Дерево §1 + pubspec + баррел. Код §2–§6 копируется как есть → пакет компилируется с первого дня. `values/`, `dto/`, `api/` — пустые с `.gitkeep` (наполняют values-blueprint и эпики data/REST). Тесты §7 — в `test/unit/` |
| **P4.3** (`axioma_core`) | Реализует `AxiomaContext` (kernelBootstrap), `session_impl` (Session+LocaleContext), CommandBus-impl, Scheduler-impl. PEP-middleware: `ctx.authz.can(...)` → `.toResult()` до хендлера; audit по `commandKey`; idempotency по `idempotencyKey` |
| **Все PEP-мосты** (command-bus middleware, MCP tier-gate, UI composition-gate, RLS-генерация, read-audit) | Зовут грань `Authz` (§4), не пакет `axioma_authz` — циклов нет. Deny → `PermissionFailure` c единым code `permission_denied` (REST RFC 9457 / MCP / UI). Obligations (`read_audit`) PEP обязан исполнить |
| **Эпик sync + finance** | `SyncableEntity` (§6): адаптеры в `finance/sync_adapters/`, регистрация в `<product>_sdk/modules.dart`; `axioma_sync` ре-экспортирует тип |
| **`axioma_dev_runtime`** | `FakeAxiomaContext extends AxiomaContext`, fake-грани — `extends` каждой грани §4 (структура заглушек — как в `context_smoke_test.dart`) |

**Не решает этот blueprint:** содержимое `values/` (Money по Δ02-1 — отдельный blueprint),
`dto/`, `api/` (генерация из openapi.yaml), реестр событий/приоритеты (axioma_events),
детали AuthzExplanation (эпик authz). Все такие места помечены `[заготовка]` — расширять
только по правилам §8.
