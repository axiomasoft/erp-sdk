import 'package:axioma_contracts/axioma_contracts.dart';
import 'package:axioma_data/axioma_data.dart';
import 'package:axioma_finance/src/application/context.dart';

/// Immutable source replication. Never calls Ledger.post, tax calculation,
/// document posting or a materialized projection writer.
final class FinanceJournalSyncAdapter extends SyncableEntity {
  /// Host maps the authenticated receiver context to its existing finance PEP.
  FinanceJournalSyncAdapter({
    required this.financeContext,
    required this.nodeId,
    required this.deviceId,
    required this.sessionId,
  }) {
    Ulid.parse(nodeId);
    Ulid.parse(deviceId);
    Ulid.parse(sessionId);
  }

  /// Fresh host principal/PDP; cannot be reconstructed from the payload.
  final FinanceContext Function(AxiomaContext) financeContext;

  /// Enrolled local authority node.
  final String nodeId;

  /// Enrolled local device.
  final String deviceId;

  /// Authenticated host session identity.
  final String sessionId;

  @override
  String get itemType => 'fin.journal_entry';
  @override
  int get schemaVersion => 1;
  @override
  ConflictPolicy get conflictPolicy => ConflictPolicy.appendOnly;

  @override
  Map<String, Object?> toSyncPayload(Object entity) {
    final entry = entity as StoredFinanceEntry;
    return {
      'header': entry.header,
      'lines': entry.lines,
      'groups': entry.groups,
    };
  }

  FinanceContext _context(AxiomaContext ctx) {
    final finance = financeContext(ctx);
    if (!identical(finance.access, ctx.data) ||
        !ctx.session.isAuthenticated ||
        ctx.session.orgId != finance.access.orgId) {
      throw StateError(
        'Finance sync requires the authenticated transaction facet',
      );
    }
    return finance;
  }

  /// Freezes exact committed bytes and source sequence for transactional
  /// enqueue.
  /// Call inside the same outer domain transaction as the original Ledger post.
  SyncInboundItem envelope(
    StoredFinanceEntry entry, {
    required Ulid wireId,
    required String correlationId,
    required DateTime createdAt,
  }) {
    final header = entry.header;
    final id = header['id']! as String;
    final org = header['org_id']! as String;
    return SyncInboundItem(
      id: wireId.toString(),
      orgId: org,
      idempotencyKey: '$itemType:$id',
      itemType: itemType,
      aggregateId: id,
      schemaVersion: schemaVersion,
      payload: toSyncPayload(entry),
      originNodeId: nodeId,
      originDeviceId: deviceId,
      originSessionId: sessionId,
      logicalVersion: header['sequence']! as int,
      entityUpdatedAt: DateTime.fromMicrosecondsSinceEpoch(
        header['created_at']! as int,
        isUtc: true,
      ),
      tombstone: false,
      correlationId: correlationId,
      createdAt: createdAt,
    );
  }

  @override
  Future<SyncInboundItem?> current(
    AxiomaContext ctx,
    String aggregateId,
  ) async {
    final finance = _context(ctx)..authorize('fin.entry.sync', id: aggregateId);
    final storage = (ctx.data as OrgDataAccess).finance;
    final entry = await storage.entry(aggregateId);
    return entry == null
        ? null
        : envelope(
            entry,
            wireId: Ulid.parse(aggregateId),
            correlationId: '00000000000000000000000000000000',
            createdAt: finance.clock.nowUtc(),
          );
  }

  @override
  Future<void> applyRemote(AxiomaContext ctx, SyncInboundItem item) async {
    final finance = _context(ctx);
    final storage = finance.access.finance;
    if (!storage.inTransaction ||
        item.orgId != storage.orgId.value.toString() ||
        item.itemType != itemType ||
        item.schemaVersion != schemaVersion ||
        item.tombstone ||
        item.payload.length != 3 ||
        !item.payload.keys.toSet().containsAll({'header', 'lines', 'groups'})) {
      throw ArgumentError('Invalid immutable finance envelope');
    }
    final header = Map<String, Object?>.from(item.payload['header']! as Map);
    if (header['id'] != item.aggregateId ||
        header['org_id'] != item.orgId ||
        header['sequence'] != item.logicalVersion) {
      throw ArgumentError('Finance source identity mismatch');
    }
    final lines = (item.payload['lines']! as List)
        .map((r) => Map<String, Object?>.from(r as Map))
        .toList();
    final groups = (item.payload['groups']! as List)
        .map((r) => Map<String, Object?>.from(r as Map))
        .toList();
    finance.authorize('fin.entry.sync', id: item.aggregateId, attrs: header);
    // Existing data owner validates tenant, balance, complete group range and
    // contiguous source prefix. Missing references/gaps roll back the inbox
    // too.
    await storage.append(header: header, lines: lines, groups: groups);
    finance.authorize('fin.entry.sync', id: item.aggregateId, attrs: header);
  }
}
