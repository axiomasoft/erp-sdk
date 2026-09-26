import 'dart:typed_data';

import 'package:axioma_contracts/axioma_contracts.dart';
import 'package:axioma_core/axioma_core.dart';
import 'package:axioma_events/axioma_events.dart';

Ulid id(int suffix) {
  final bytes = Uint8List(16)..last = suffix;
  return Ulid.fromBytes(bytes);
}

OrgId get tenant => OrgId(id(1));

Initiator get actor => Initiator(
  actorKind: ActorKind.user,
  userId: id(2),
  sessionId: 'session-1',
);

const locale = LocaleContext(
  uiLanguage: 'ru',
  formatLocale: 'ru-RU',
  jurisdiction: 'RU',
);

CommandEnvelope<Object?> envelope({
  CorrelationId? correlationId,
  String? idempotencyKey,
  Object? payload = const {'value': 1},
}) => CommandEnvelope(
  commandId: id(3),
  commandKey: 'test.run',
  payload: payload,
  orgId: tenant,
  initiator: actor,
  correlationId: correlationId,
  idempotencyKey: idempotencyKey,
);

final class TestTrace extends DecisionTrace {
  TestTrace([String ref = 'trace-1'])
    : super(ref, [
        const TraceLine(step: 'source', kind: 'role', refId: 'test'),
      ], []);
  @override
  String hash() => 'test';
}

Decision testDecision({
  bool allowed = true,
  List<Obligation> obligations = const [],
}) => Decision(
  allowed ? Effect.allow : Effect.deny,
  allowed ? 'allow' : 'deny.no_ability',
  TestTrace(),
  obligations,
);

final class FakeAuthz implements Authz {
  FakeAuthz({Decision? decision, this.trace})
    : decision = decision ?? testDecision();
  Decision decision;
  final List<String>? trace;
  @override
  Decision can(
    Subject subject,
    String ability,
    ResourceRef resource,
    AuthzContext context,
  ) {
    trace?.add('authz');
    return decision;
  }

  @override
  List<Decision> canBatch(
    Subject subject,
    List<(String, ResourceRef)> pairs,
    AuthzContext context,
  ) => [for (final pair in pairs) can(subject, pair.$1, pair.$2, context)];
  @override
  Set<String> effectiveAbilities(Subject subject, AuthzContext context) => {};
  @override
  AuthzExplanation explain(String ref) => ExplanationNotFound(ref);
}

AuthzMiddleware testAuthzMiddleware(AuthzDenySink sink) => AuthzMiddleware(
  sink,
  resolve: (ctx) async => CommandAuthorization(
    Subject(actor.userId.toString(), tenant.value.toString(), const []),
    ResourceRef('test', null, tenant.value.toString()),
    AuthzContext(),
  ),
  recordDecision: (_, _) async {},
);

final class RecordingDenySink implements AuthzDenySink {
  final List<CommandContext> records = [];

  @override
  Future<void> record(
    CommandContext context,
    Decision decision,
  ) async => records.add(context);
}

final class MemoryIdempotencyStore implements IdempotencyStore {
  MemoryIdempotencyStore({this.trace});

  final List<String>? trace;
  final Map<String, StoredResult> values = {};

  String _key(String key, String commandKey, OrgId orgId) =>
      '$key|$commandKey|${orgId.value}';

  @override
  Future<StoredResult?> find(
    String key,
    String commandKey,
    OrgId orgId,
  ) async {
    trace?.add('idempotency');
    return values[_key(key, commandKey, orgId)];
  }

  @override
  Future<void> put(
    String key,
    String commandKey,
    OrgId orgId,
    StoredResult result,
  ) async => values[_key(key, commandKey, orgId)] = result;
}

final class RecordingAuditSink implements AuditSink {
  RecordingAuditSink({this.trace});

  final List<String>? trace;
  final List<AuditRecord> records = [];

  @override
  Future<void> record(AuditRecord record) async {
    trace?.add('audit');
    records.add(record);
  }
}

final class TestScheduler extends Scheduler {
  TestScheduler({this.trace});

  final List<String>? trace;
  final Map<String, ScheduledTask> tasks = {};

  @override
  Future<void> cancel(String key) async => tasks.remove(key);

  @override
  Future<void> register(ScheduledTask task) async => tasks[task.key] = task;

  @override
  Future<void> start() async => trace?.add('scheduler.start');

  @override
  Future<void> stop() async => trace?.add('scheduler.stop');
}

AxiomaContext testContext({
  required Authz authz,
  CommandBus commands = const UnusedCommandBus(),
  Scheduler scheduler = const UnusedScheduler(),
}) => AxiomaContextImpl(
  data: const UnusedDataAccess(),
  events: RecordingEventBus(),
  router: const UnusedRouterRegistry(),
  ui: const UnusedUiRegistry(),
  mcp: const UnusedMcpRegistry(),
  commands: commands,
  session: SessionImpl(
    isAuthenticated: true,
    orgId: tenant,
    initiator: actor,
    locale: locale,
  ),
  scheduler: scheduler,
  authz: authz,
);

final class UnusedCommandBus extends CommandBus {
  const UnusedCommandBus();

  @override
  Future<Result<R>> dispatch<P, R>(CommandEnvelope<P> envelope) =>
      throw UnimplementedError();
}

final class UnusedScheduler extends Scheduler {
  const UnusedScheduler();

  @override
  Future<void> cancel(String key) async {}

  @override
  Future<void> register(ScheduledTask task) async {}

  @override
  Future<void> start() async {}

  @override
  Future<void> stop() async {}
}

final class UnusedDataAccess extends DataAccess {
  const UnusedDataAccess();

  @override
  R repository<R extends Object>() => throw UnimplementedError();

  @override
  Future<T> transaction<T>(Future<T> Function() body) => body();
}

final class UnusedRouterRegistry extends RouterRegistry {
  const UnusedRouterRegistry();

  @override
  void registerRoute(Object route) {}
}

final class UnusedUiRegistry extends UiRegistry {
  const UnusedUiRegistry();

  @override
  void contribute(Object contribution) {}
}

final class UnusedMcpRegistry extends McpRegistry {
  const UnusedMcpRegistry();

  @override
  void registerTool(Object tool) {}
}
