import 'package:axioma_contracts/axioma_contracts.dart';
import 'package:axioma_data/axioma_data.dart';
import 'package:axioma_sync/axioma_sync.dart';
import 'package:axioma_utils/axioma_utils.dart';

String id(int n) => '01ARZ3NDEKTSV4RRFFQ69${n.toString().padLeft(5, '0')}';
final org = OrgId(Ulid.parse(id(1)));
const correlation = '0123456789abcdef0123456789abcdef';
final now = DateTime.utc(2026, 9, 27);
List<SchemaModule> schema() => [
  RefSchemaModule(
    seeds: [
      SchemaSeed('ref_currency', {
        'id': id(6),
        'created_at': 0,
        'code': 'RUB',
        'numeric_code': '643',
        'minor_exponent': 2,
        'rounding_mode_amount': 'halfEven',
        'rounding_mode_price': 'halfEven',
        'override_source': null,
      }),
      SchemaSeed('ref_jurisdiction', {
        'id': id(2),
        'created_at': 0,
        'parent_id': null,
        'kind': 'country',
        'code': 'RU',
        'path': 'RU',
        'name_i18n': '{"ru":"RU"}',
        'valid_from': 0,
        'valid_to': null,
        'recorded_at': 0,
        'superseded_by_id': null,
      }),
    ],
  ),
  CoreSchemaModule(
    seeds: [
      for (final n in [1, 3])
        SchemaSeed('core_organization', {
          'id': id(n),
          'created_at': 0,
          'name': 'test',
          'country_jurisdiction_id': id(2),
          'functional_currency': 'RUB',
          'self_party_id': null,
          'settings': '{}',
          'period_locked_until': null,
          'deleted_at': null,
        }),
    ],
  ),
  DocSchemaModule(),
  RuntimeAuthoritySchemaModule(),
  SyncSchemaModule(),
];

final class HostSession extends Session {
  HostSession(this.organization);
  final OrgId organization;
  bool active = true;
  @override
  bool get isAuthenticated => active;
  @override
  OrgId get orgId => organization;
  @override
  Initiator get initiator => Initiator(
    actorKind: ActorKind.integration,
    userId: Ulid.parse(id(4)),
    sessionId: id(5),
  );
  @override
  LocaleContext get locale => const LocaleContext(
    uiLanguage: 'ru',
    formatLocale: 'ru-RU',
    jurisdiction: 'RU',
  );
}

final class HostContext extends AxiomaContext {
  HostContext(this.data) : session = HostSession(data.orgId);
  @override
  final OrgDataAccess data;
  @override
  final HostSession session;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final class Strategy extends SyncStrategy {
  bool online = true;
  @override
  bool shouldSyncNow() => online;
}

final class Transport extends SyncTransport {
  int calls = 0;
  Future<SyncAck> Function(SyncEnvelope)? send;
  @override
  Future<bool> probe() async {
    calls++;
    return true;
  }

  @override
  Future<SyncAck> sendBatch(SyncEnvelope envelope) async {
    calls++;
    return send == null ? SyncAck({}) : send!(envelope);
  }
}

SyncInboundItem item(
  int n, {
  String type = 'test.document',
  int version = 1,
  int schemaVersion = 1,
  int? aggregate,
  int amount = 1,
  int organization = 1,
  String? key,
}) => SyncInboundItem(
  id: id(n),
  orgId: id(organization),
  idempotencyKey: key ?? id(n + 1000),
  itemType: type,
  aggregateId: id(aggregate ?? n + 2000),
  schemaVersion: schemaVersion,
  payload: {'amountMinor': amount},
  originNodeId: id(10),
  originDeviceId: id(11),
  originSessionId: id(12),
  logicalVersion: version,
  entityUpdatedAt: now,
  tombstone: false,
  correlationId: correlation,
  createdAt: now,
);

final class DocumentAdapter extends SyncableEntity {
  bool failAfterWrite = false;
  int applies = 0;
  @override
  String get itemType => 'test.document';
  @override
  int get schemaVersion => 1;
  @override
  ConflictPolicy get conflictPolicy => ConflictPolicy.appendOnly;
  @override
  Map<String, Object?> toSyncPayload(Object entity) =>
      (entity as SyncInboundItem).payload;
  @override
  Future<SyncInboundItem?> current(
    AxiomaContext ctx,
    String aggregateId,
  ) async {
    final record = (await (ctx.data as OrgDataAccess).documents.get(
      Ulid.parse(aggregateId),
    )).valueOrNull;
    if (record == null) return null;
    return item(
      900,
      aggregate: int.parse(aggregateId.substring(21)),
      amount: record.totalMinor,
    );
  }

  @override
  Future<void> applyRemote(AxiomaContext ctx, SyncInboundItem inbound) async {
    final result = await (ctx.data as OrgDataAccess).documents.createDraft(
      id: Ulid.parse(inbound.aggregateId),
      number: inbound.id,
      date: BusinessDate.ofUtc(now),
      currency: 'RUB',
      totalMinor: inbound.payload['amountMinor']! as int,
      totalTaxMinor: 0,
      createdAtEpoch: 0,
    );
    if (result is Err<DocumentRecord>) throw StateError('Document failed');
    if (failAfterWrite) throw StateError('Injected crash after domain write');
    applies++;
  }
}

final class _TestAnchorPort implements ExternalAuthorityAnchorPort {
  const _TestAnchorPort(this.orgId);
  final String orgId;
  @override
  Future<ExternalAuthorityAnchor> fetchAnchor(String requestedOrgId) async =>
      ExternalAuthorityAnchor(
        orgId: orgId,
        expectedWriterEpoch: 1,
        highWaterEffectSeq: 0,
      );
}

Future<SyncEngine> engine(
  AxiomaDatabase db, {
  DocumentAdapter? adapter,
  Strategy? strategy,
  Transport? transport,
  int protocol = 1,
  List<Map<String, Object?>>? conflicts,
  ObservabilitySink? observability,
}) async {
  final access = db.forOrganization(org);
  final ctx = HostContext(access);
  final clock = FixedClock(now);
  final ids = UuidV7UlidGenerator(clock);
  final authority = await access.claimAuthority(
    'venue',
    id(10),
    ids: ids,
    anchorPort: _TestAnchorPort(org.value.toString()),
    clock: clock,
  );
  await authority.recordLineage(
    id: ids.next().toString(),
    lineageId: ids.next().toString(),
    dbWriterEpoch: 1,
    lastExternalEffectSeq: 0,
    highWaterHlc: '2026-09-27T00:00:00Z#0',
    now: clock.nowUtc(),
  );
  final result = SyncEngine(
    storage: access.sync,
    context: () => ctx,
    authority: authority,
    clock: clock,
    ids: ids,
    nodeId: id(10),
    transport: transport ?? Transport(),
    strategy: strategy ?? Strategy(),
    protocolVersion: protocol,
    authenticatePeer: () => SyncPeer(
      orgId: id(1),
      nodeId: id(10),
      allowedOrigins: [id(10)],
      isActive: true,
    ),
    observability: observability,
    notifyConflict: (c) async {
      conflicts?.add(c);
    },
  );
  if (adapter != null) result.registerAdapter(adapter);
  return result;
}

String wire(List<SyncInboundItem> items, {int version = 1}) => SyncEnvelope(
  syncProtocolVersion: version,
  batchId: id(99),
  correlationId: correlation,
  orgId: items.first.orgId,
  originNodeId: id(10),
  items: items,
).encode();
