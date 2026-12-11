import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:axioma_contracts/axioma_contracts.dart';
import 'package:axioma_module_api/axioma_module_api.dart';
import 'package:collection/collection.dart';
import 'package:crypto/crypto.dart';

/// Fake handler for declared commands; no financial or tax engine is emulated.
typedef FakeCommandHandler = Future<Result<Object?>> Function(Object? payload);

/// In-memory developer host with explicit tenant, permission and clock scope.
final class FakeAxiomaContext extends AxiomaContext
    implements ModuleRegistration {
  /// Defaults to a fixed UTC clock and deny-by-default authorization.
  FakeAxiomaContext({
    required this.manifest,
    required OrgId orgId,
    DateTime? now,
    Set<String> abilities = const {},
  }) : _now = now ?? DateTime.utc(2026),
       session = FakeSession(orgId, manifest.key) {
    if (!_now.isUtc) throw ArgumentError('Fake clock must be UTC');
    authz = FakeAuthz(this, abilities);
    data = FakeDataAccess(this);
    events = FakeEventBus(this);
    router = FakeRouterRegistry(this);
    ui = FakeUiRegistry(this);
    mcp = FakeMcpRegistry(this);
    commands = FakeCommandBus(this);
    scheduler = FakeScheduler(this);
  }

  /// Immutable permission and contribution envelope for this module.
  final PluginManifest manifest;
  @override
  final FakeSession session;
  @override
  late final FakeAuthz authz;
  @override
  late final FakeDataAccess data;
  @override
  late final FakeEventBus events;
  @override
  late final FakeRouterRegistry router;
  @override
  late final FakeUiRegistry ui;
  @override
  late final FakeMcpRegistry mcp;
  @override
  late final FakeCommandBus commands;
  @override
  late final FakeScheduler scheduler;
  DateTime _now;
  int _sequence = 0;
  bool _active = true;
  final Map<String, (ModuleBinding, Object)> _bindings = {};

  /// Current deterministic UTC instant.
  DateTime get now => _now;

  /// Revocation is terminal for this context; create a new host to re-enable.
  bool get active => _active;

  /// Immutable snapshot of all compiled registrations.
  List<ModuleBinding> get bindings =>
      List.unmodifiable(_bindings.values.map((v) => v.$1));

  /// Deterministic IDs, including the injected clock's timestamp.
  Ulid nextId() {
    final bytes = Uint8List(16);
    var timestamp = _now.millisecondsSinceEpoch;
    for (var i = 5; i >= 0; i--) {
      bytes[i] = timestamp & 255;
      timestamp >>= 8;
    }
    var sequence = ++_sequence;
    for (var i = 15; i >= 6; i--) {
      bytes[i] = sequence & 255;
      sequence >>= 8;
    }
    return Ulid.fromBytes(bytes);
  }

  /// Correlated invocation built without wall-clock or random dependencies.
  CommandEnvelope<Object?> command(
    String key,
    Object? payload, {
    OrgId? orgId,
  }) => CommandEnvelope(
    commandId: nextId(),
    commandKey: key,
    payload: payload,
    orgId: orgId ?? session.orgId,
    initiator: session.initiator,
    correlationId: CorrelationId.fromUlid(nextId()),
  );

  /// Correlated event for test fixtures.
  EventEnvelope event(
    String type, {
    OrgId? orgId,
    Map<String, Object?> payload = const {},
  }) => EventEnvelope(
    eventId: nextId(),
    type: EventType(type),
    payload: payload,
    orgId: orgId ?? session.orgId,
    occurredAt: now,
    initiator: session.initiator,
    correlationId: CorrelationId.fromUlid(nextId()),
  );

  /// Advances only logical time and runs due tasks after scheduler.start().
  Future<void> advance(Duration by) async {
    if (by.isNegative) throw ArgumentError('Cannot reverse fake time');
    _now = _now.add(by);
    await scheduler.tick();
    await events.drain();
  }

  /// Applies manifest scope on each use, including retained repository handles.
  void require(String capability, String key, {OrgId? orgId}) {
    if (!_active || (orgId != null && orgId != session.orgId)) _deny(key);
    final permissions = manifest.permissions;
    final values = switch (capability) {
      'subscribe' ||
      'emit' => (permissions['events'] as Map<String, Object?>?)?[capability],
      'entity' => permissions['entities'],
      'read' => permissions['reads'],
      'command' => permissions['writes_via_commands'],
      'tool' => permissions['tools'],
      _ => null,
    };
    if (values is! List<Object?> || !values.contains(key)) _deny(key);
  }

  void _live({OrgId? orgId}) {
    if (!_active || (orgId != null && orgId != session.orgId)) _deny('scope');
  }

  // Contract conformance expects PermissionFailure as the thrown denial object.
  // ignore: only_throw_errors
  Never _deny(String key) => throw PermissionFailure(
    message: 'Fake host denied capability',
    action: key,
  );

  @override
  void registerModuleBinding(ModuleBinding binding, {required Object owner}) {
    _live();
    final declared = manifest.contributions.where(
      (c) => '${c.kind.name}:${c.id}' == binding.key,
    );
    if (declared.length != 1 ||
        !const DeepCollectionEquality().equals(
          declared.single.document,
          binding.declaration.document,
        )) {
      _deny(binding.key);
    }
    if (binding.declaration.kind == ModuleContributionKind.commands &&
        binding.handler is! FakeCommandHandler) {
      throw StateError('Fake command requires a typed handler');
    }
    if (_bindings.containsKey(binding.key)) {
      throw StateError('Duplicate registration');
    }
    if (binding.declaration.mcpTier != null) {
      require('tool', binding.declaration.id!);
    }
    _bindings[binding.key] = (binding, owner);
  }

  @override
  void removeModuleBindings(Object owner) {
    _bindings.removeWhere((_, v) => identical(v.$2, owner));
    events.unsubscribeAll(owner);
    scheduler._tasks.removeWhere((_, v) => identical(v.owner, owner));
  }

  /// Immediately blocks retained handles and discards executable resources.
  /// Tenant data remains available for host-side inspection/export.
  Future<void> revoke() async {
    _active = false;
    _bindings.clear();
    for (final s in events._subscriptions) {
      s.cancel();
    }
    scheduler._tasks.clear();
    await scheduler.stop();
    await events.drain();
  }
}

/// Explicit authenticated fake session; no credential handling.
final class FakeSession extends Session {
  /// Binds organization and compiled plugin identity.
  FakeSession(this.orgId, String key)
    : initiator = Initiator(actorKind: ActorKind.plugin, pluginKey: key);
  @override
  final OrgId orgId;
  @override
  final Initiator initiator;
  @override
  bool get isAuthenticated => true;
  @override
  LocaleContext get locale => const LocaleContext(
    uiLanguage: 'ru',
    formatLocale: 'ru-RU',
    jurisdiction: 'RU',
  );
}

/// Repository bindings use a guarded store; arbitrary production repositories
/// must provide their own adapter, never a private-core import.
final class FakeDataAccess extends DataAccess {
  /// Creates the tenant-local repository facade.
  FakeDataAccess(this._context);
  final FakeAxiomaContext _context;
  final Map<Type, Object Function()> _factories = {};
  final Map<String, Map<String, Map<String, Object?>>> _rows = {};

  /// Registers a typed adapter factory for one declared entity/read capability.
  void bind<R extends Object>(
    String entity,
    R Function(FakeRepository store) factory, {
    bool readOnly = false,
  }) {
    _context.require(readOnly ? 'read' : 'entity', entity);
    if (_factories.containsKey(R)) {
      throw StateError('Duplicate repository binding');
    }
    final store = FakeRepository._(
      _context,
      entity,
      _rows.putIfAbsent(entity, () => {}),
      readOnly,
    );
    _factories[R] = () => factory(store);
  }

  @override
  R repository<R extends Object>() {
    _context._live();
    final factory = _factories[R];
    if (factory == null) _context._deny('repository:$R');
    return factory() as R;
  }

  /// Host-side immutable snapshot, available after revocation for D33 checks.
  Map<String, Object?> get snapshot => _freezeMap(_rows);
  @override
  Future<T> transaction<T>(Future<T> Function() body) async {
    _context._live();
    // Preserve store identity so retained adapters observe rollback.
    final saved = jsonDecode(jsonEncode(_rows)) as Map<String, Object?>;
    try {
      return await body();
    } on Object {
      for (final entry in _rows.entries) {
        entry.value.clear();
        final old = saved[entry.key] as Map<String, Object?>?;
        for (final row in (old ?? const <String, Object?>{}).entries) {
          entry.value[row.key] = _freezeMap(row.value! as Map<String, Object?>);
        }
      }
      rethrow;
    }
  }
}

/// Tenant-scoped JSON sample store with live capability checks.
final class FakeRepository {
  FakeRepository._(this._context, this.entity, this._rows, this.readOnly);
  final FakeAxiomaContext _context;
  final Map<String, Map<String, Object?>> _rows;

  /// Registered entity name.
  final String entity;

  /// Core reads cannot mutate sample data through repositories.
  final bool readOnly;

  /// Reads only within this host organization.
  Map<String, Object?>? read(String id, {OrgId? orgId}) {
    _context.require(readOnly ? 'read' : 'entity', entity, orgId: orgId);
    return _rows[id];
  }

  /// Writes only own declared entities; core writes use command dispatch.
  void write(String id, Map<String, Object?> row, {OrgId? orgId}) {
    _context.require('entity', entity, orgId: orgId);
    if (readOnly) _context._deny(entity);
    _rows[id] = _freezeMap(row);
  }
}

Map<String, Object?> _freezeMap(Map<String, Object?> map) =>
    Map.unmodifiable(map.map((key, value) => MapEntry(key, _freeze(value))));
Object? _freeze(Object? value) => switch (value) {
  Map<String, Object?>() => _freezeMap(value),
  List<Object?>() => List<Object?>.unmodifiable(value.map(_freeze)),
  _ => value,
};

/// Ordered event host; queued delivery checks cancellation and revocation.
final class FakeEventBus extends EventBus {
  /// Creates an event facade for one context.
  FakeEventBus(this._context);
  final FakeAxiomaContext _context;
  final List<_FakeSubscription> _subscriptions = [];
  final List<Future<void>> _pending = [];

  /// Count of live owned listeners.
  int get listenerCount => _subscriptions.where((s) => !s.cancelled).length;
  @override
  Subscription subscribe(
    String pattern,
    EventHandler handler, {
    required Object owner,
    DeliveryMode mode = DeliveryMode.async,
    int priority = 0,
  }) {
    _context.require('subscribe', pattern);
    if (!EventType.isValidPattern(pattern)) {
      throw const FormatException('Invalid event pattern');
    }
    final subscription = _FakeSubscription(
      pattern,
      handler,
      owner,
      mode,
      priority,
    );
    _subscriptions.add(subscription);
    return subscription;
  }

  @override
  Future<void> publish(EventEnvelope envelope) async {
    _context.require('emit', envelope.type.value, orgId: envelope.orgId);
    await deliver(envelope);
  }

  /// Host-side input fixture; plugin publish still requires emit permission.
  Future<void> deliver(EventEnvelope envelope) async {
    _context._live(orgId: envelope.orgId);
    if (!envelope.type.isValid || !envelope.occurredAt.isUtc) {
      throw const FormatException('Invalid event envelope');
    }
    final selected =
        _subscriptions
            .where(
              (s) => !s.cancelled && envelope.type.matchesPattern(s.pattern),
            )
            .toList()
          ..sort((a, b) => b.priority.compareTo(a.priority));
    for (final s in selected) {
      Future<void> invoke() async {
        if (!s.cancelled && _context.active) await s.handler(envelope);
      }

      if (s.mode == DeliveryMode.sync) {
        await invoke();
      } else {
        _pending.add(Future<void>.microtask(invoke));
      }
    }
  }

  /// Awaits deterministic asynchronous deliveries, preserving handler failures.
  Future<void> drain() async {
    while (_pending.isNotEmpty) {
      final pending = List<Future<void>>.of(_pending);
      _pending.clear();
      await Future.wait(pending);
    }
  }

  @override
  void unsubscribeAll(Object owner) {
    for (final s in _subscriptions.where((s) => identical(s.owner, owner))) {
      s.cancel();
    }
    _subscriptions.removeWhere((s) => s.cancelled);
  }
}

final class _FakeSubscription implements Subscription {
  _FakeSubscription(
    this.pattern,
    this.handler,
    this.owner,
    this.mode,
    this.priority,
  );
  final String pattern;
  final EventHandler handler;
  final Object owner;
  final DeliveryMode mode;
  final int priority;
  bool cancelled = false;
  @override
  void cancel() {
    cancelled = true;
  }
}

/// Opaque facets accept only normatively declared typed bindings.
final class FakeRouterRegistry extends RouterRegistry {
  /// Creates a route facade.
  FakeRouterRegistry(this._context);
  final FakeAxiomaContext _context;
  @override
  void registerRoute(Object route) {
    if (route is! ModuleBinding ||
        route.declaration.kind != ModuleContributionKind.screens) {
      _context._deny('route');
    }
    _context.registerModuleBinding(route, owner: route);
  }
}

/// Fake UI registry; rendering is delegated to an explicit owning-layer hook.
final class FakeUiRegistry extends UiRegistry {
  /// Creates a UI facade.
  FakeUiRegistry(this._context);
  final FakeAxiomaContext _context;
  @override
  void contribute(Object contribution) {
    if (contribution is! ModuleBinding ||
        contribution.declaration.kind == ModuleContributionKind.commands) {
      _context._deny('ui');
    }
    _context.registerModuleBinding(
      contribution,
      owner: contribution,
    );
  }
}

/// Fake MCP registry retains tier and permission from the manifest.
final class FakeMcpRegistry extends McpRegistry {
  /// Creates an MCP facade.
  FakeMcpRegistry(this._context);
  final FakeAxiomaContext _context;
  @override
  void registerTool(Object tool) {
    if (tool is! ModuleBinding || tool.declaration.mcpTier == null) {
      _context._deny('tool');
    }
    _context.registerModuleBinding(tool, owner: tool);
  }
}

/// Dispatches explicitly bound handlers after scope, correlation and PDP
/// checks.
final class FakeCommandBus extends CommandBus {
  /// Creates a command facade.
  FakeCommandBus(this._context);
  final FakeAxiomaContext _context;
  final Map<String, (String, FakeCommandHandler)> _core = {};

  /// Binds a declared external command to its required caller ability.
  void bind(String key, String ability, FakeCommandHandler handler) {
    _context.require('command', key);
    if (_core.containsKey(key)) throw StateError('Duplicate command');
    _core[key] = (ability, handler);
  }

  @override
  Future<Result<R>> dispatch<P, R>(CommandEnvelope<P> envelope) async {
    try {
      _context._live(orgId: envelope.orgId);
      if (envelope.correlationId == null ||
          envelope.initiator != _context.session.initiator) {
        _context._deny(envelope.commandKey);
      }
      final own = _context._bindings['commands:${envelope.commandKey}']?.$1;
      final (String, FakeCommandHandler) entry;
      if (own != null && own.handler is FakeCommandHandler) {
        entry = (
          own.declaration.permission!,
          own.handler as FakeCommandHandler,
        );
      } else {
        _context.require('command', envelope.commandKey);
        final external = _core[envelope.commandKey];
        if (external == null) _context._deny(envelope.commandKey);
        entry = external;
      }
      final subject = Subject(
        'fake-user',
        _context.session.orgId.toString(),
        const [],
      );
      final decision = _context.authz.can(
        subject,
        entry.$1,
        ResourceRef(envelope.commandKey, null, subject.orgId),
        AuthzContext(),
      );
      if (decision.effect != Effect.allow) _context._deny(entry.$1);
      return (await entry.$2(envelope.payload)).map((value) => value as R);
    } on PermissionFailure catch (failure) {
      return Result.err(failure);
    }
  }
}

/// Minimal deterministic PDP: no ABAC/financial behavior is claimed.
final class FakeAuthz implements Authz {
  /// Copies explicit grants; empty grants deny everything.
  FakeAuthz(this._context, Set<String> abilities)
    : _abilities = Set.of(abilities);
  final FakeAxiomaContext _context;
  final Set<String> _abilities;
  final Map<DecisionRef, DecisionTrace> _traces = {};
  int _sequence = 0;

  /// Removes a caller ability immediately.
  void revokeAbility(String ability) => _abilities.remove(ability);
  @override
  Decision can(
    Subject subject,
    AbilityKey action,
    ResourceRef resource,
    AuthzContext context,
  ) {
    final cross =
        subject.orgId != _context.session.orgId.toString() ||
        (resource.orgId != null && resource.orgId != subject.orgId);
    final allowed = !cross && _context.active && _abilities.contains(action);
    final reason = allowed
        ? 'allow'
        : cross
        ? 'deny.cross_org'
        : 'deny.no_ability';
    final trace = _FakeTrace('fake-${++_sequence}', [
      TraceLine(
        step: reason,
        kind: 'fake-grant',
        refId: action,
        outcome: allowed,
      ),
    ], const []);
    _traces[trace.ref] = trace;
    return Decision(allowed ? Effect.allow : Effect.deny, reason, trace);
  }

  @override
  List<Decision> canBatch(
    Subject subject,
    List<(AbilityKey, ResourceRef)> pairs,
    AuthzContext context,
  ) => [for (final pair in pairs) can(subject, pair.$1, pair.$2, context)];
  @override
  AuthzExplanation explain(DecisionRef ref) => switch (_traces[ref]) {
    final trace? => RecordedExplanation(trace, 'Recorded fake grant decision'),
    null => ExplanationNotFound(ref),
  };
  @override
  Set<AbilityKey> effectiveAbilities(Subject subject, AuthzContext context) =>
      Set.unmodifiable(
        _context.active && subject.orgId == _context.session.orgId.toString()
            ? _abilities
            : <String>{},
      );
}

final class _FakeTrace extends DecisionTrace {
  _FakeTrace(super.ref, super.lines, super.warnings);
  @override
  String hash() => sha256
      .convert(
        utf8.encode(
          jsonEncode({
            'lines': lines.map((l) => l.toJson()).toList(),
            'warnings': warnings,
          }),
        ),
      )
      .toString();
}

/// Manual scheduler; advance() drives execution without timers or sleeps.
final class FakeScheduler extends Scheduler {
  /// Creates a task facade.
  FakeScheduler(this._context);
  final FakeAxiomaContext _context;
  final Map<String, _FakeTask> _tasks = {};
  bool _running = false;

  /// Number of owned scheduled definitions.
  int get taskCount => _tasks.length;
  @override
  Future<void> register(ScheduledTask task) => registerOwned(task, owner: task);

  /// Explicit lifecycle owner for contract-test cleanup.
  Future<void> registerOwned(
    ScheduledTask task, {
    required Object owner,
  }) async {
    _context._live(orgId: task.orgId);
    if (!task.key.startsWith('${_context.manifest.key}.')) {
      _context._deny(task.key);
    }
    if ((task.every == null) == (task.at == null) ||
        (task.every != null && task.every! <= Duration.zero) ||
        (task.at != null && !task.at!.isUtc)) {
      throw const FormatException('Invalid schedule');
    }
    if (_tasks.containsKey(task.key)) throw StateError('Duplicate task');
    _tasks[task.key] = _FakeTask(
      task,
      owner,
      task.at ?? _context.now.add(task.every!),
    );
  }

  @override
  Future<void> cancel(String key) async {
    _tasks.remove(key);
  }

  @override
  Future<void> start() async {
    _context._live();
    _running = true;
  }

  @override
  Future<void> stop() async {
    _running = false;
  }

  /// Executes at most one catch-up invocation per logical advance.
  Future<void> tick() async {
    if (!_running || !_context.active) return;
    for (final entry in _tasks.entries.toList()) {
      final value = entry.value;
      if (!_tasks.containsKey(entry.key) || value.due.isAfter(_context.now)) {
        continue;
      }
      if (value.task.every == null) {
        _tasks.remove(entry.key);
      } else {
        value.due = _context.now.add(value.task.every!);
      }
      await value.task.run(
        TaskContext(
          correlationId: CorrelationId.fromUlid(_context.nextId()),
          tickAt: _context.now,
          orgId: _context.session.orgId,
        ),
      );
    }
  }
}

final class _FakeTask {
  _FakeTask(this.task, this.owner, this.due);
  final ScheduledTask task;
  final Object owner;
  DateTime due;
}
