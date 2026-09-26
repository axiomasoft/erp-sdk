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

final class FakeAuthz extends Authz {
  FakeAuthz({this.decision = const AuthzDecision.allow(), this.trace});

  AuthzDecision decision;
  final List<String>? trace;

  @override
  Future<AuthzDecision> can({
    required Initiator initiator,
    required String ability,
    required OrgId orgId,
    required Object? resource,
  }) async {
    trace?.add('authz');
    return decision;
  }
}

final class RecordingDenySink implements AuthzDenySink {
  final List<CommandContext> records = [];

  @override
  Future<void> record(
    CommandContext context,
    AuthzDecision decision,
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
