part of '../db/axioma_database.dart';

final class _DriftCommandPersistence implements CommandPersistence {
  _DriftCommandPersistence(this._db);
  final StorageDatabase _db;
  @override
  bool get inTransaction => !identical(
    // Drift's transaction identity is the resolved engine.
    // ignore: invalid_use_of_internal_member
    _db.resolvedEngine,
    _db,
  );

  @override
  Future<T> transaction<T>(OrgId org, Future<T> Function() body) =>
      _db.transaction(() async {
        await _db._dialectAdapter.bindOrg(org);
        if (_db.executor.dialect == SqlDialect.sqlite) {
          await _db.customStatement(
            'UPDATE core_organization SET name=name WHERE id=?',
            [org.value.toString()],
          );
        } else {
          await _db._dialectAdapter.lockPlugin('commands:${org.value}');
        }
        return body();
      });

  @override
  Future<Map<String, Object?>?> receipt(
    OrgId org,
    String command,
    String key,
  ) =>
      (_db.select(_db._table('cmd_receipt'))..where(
            (t) =>
                t.columnsByName['org_id']!.equals(org.value.toString()) &
                t.columnsByName['command_key']!.equals(command) &
                t.columnsByName['idempotency_key']!.equals(key),
          ))
          .getSingleOrNull();

  @override
  Future<void> insert(Map<String, Object?> receipt) =>
      _db._dialectAdapter.insert(_db._table('cmd_receipt'), receipt);

  @override
  Future<void> complete(OrgId org, String id, String result) async {
    final table = _db._table('cmd_receipt');
    final count =
        await (_db.update(table)..where(
              (t) =>
                  t.columnsByName['org_id']!.equals(org.value.toString()) &
                  t.columnsByName['id']!.equals(id) &
                  t.columnsByName['state']!.equals('pending'),
            ))
            .write(
              _db._dialectAdapter._row(table, {
                'state': 'completed',
                'result': result,
              }),
            );
    if (count != 1) throw StateError('Command receipt completion conflict');
  }

  @override
  Future<void> audit(AuditRecord record, String id) =>
      _db._dialectAdapter.insert(_db._table('sys_audit_record'), {
        'id': id,
        'created_at': record.at.microsecondsSinceEpoch,
        'org_id': record.orgId.value.toString(),
        'actor_kind': record.initiator.actorKind.name,
        'actor_id':
            record.initiator.userId?.toString() ??
            record.initiator.pluginKey ??
            record.initiator.actorKind.name,
        'initiator_user_id': record.initiator.userId?.toString(),
        'action': record.commandKey,
        'object_type': 'command',
        'object_id': record.commandId.toString(),
        'old_json': null,
        'new_json': record.authzTrace == null
            ? null
            : CanonicalJson.canonicalize({
                'trace_ref': record.authzTrace!.ref,
                'warnings': record.authzTrace!.warnings,
                'lines': record.authzTrace!.lines
                    .map((line) => line.toJson())
                    .toList(),
              }),
        'reason': null,
        'correlation_id': record.correlationId.toOtlpTraceId(),
      });
}
