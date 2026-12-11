import 'dart:async';
import 'package:drift/drift.dart';
import 'database.dart';
import 'dialect/tenant_dialect.dart';

/// Trusted org identity is supplied by the caller's authenticated context.
/// No mutable process-global "current org" and no caller-supplied org on writes.
class NamespaceIsolator {
  NamespaceIsolator(this._db);
  final NamespaceDatabase _db;
  static final Object _scopeKey = Object();

  Future<T> inOrg<T>(String orgId, Future<T> Function(TenantStore) action) {
    if (orgId.trim().isEmpty) throw ArgumentError.value(orgId, 'orgId');
    if (Zone.current[_scopeKey] != null) {
      throw StateError('Nested tenant scopes are not supported');
    }
    return runZoned(
      () => _db.transaction(() async {
        await TenantDialect(_db).setLocalOrg(orgId);
        final store = TenantStore._(_db, orgId);
        try {
          return await action(store);
        } finally {
          store._active = false;
        }
      }),
      zoneValues: {_scopeKey: true},
    );
  }
}

class TenantStore {
  TenantStore._(this._db, this._orgId);
  final NamespaceDatabase _db;
  final String _orgId;
  bool _active = true;
  void _checkActive() {
    if (!_active) throw StateError('Tenant scope has ended');
  }

  Future<void> addAccount(String id, String name) async {
    _checkActive();
    await _db
        .into(_db.accounts)
        .insert(AccountsCompanion.insert(orgId: _orgId, id: id, name: name));
  }

  Future<void> addDocument(String id, String accountId, int amountMinor) async {
    _checkActive();
    await _db
        .into(_db.documents)
        .insert(
          DocumentsCompanion.insert(
            orgId: _orgId,
            id: id,
            accountId: accountId,
            amountMinor: amountMinor,
          ),
        );
  }

  Future<List<Document>> documents({String? id}) {
    _checkActive();
    final query = _db.select(_db.documents)
      ..where((t) => t.orgId.equals(_orgId))
      ..orderBy([(t) => OrderingTerm(expression: t.id)]);
    if (id != null) query.where((t) => t.id.equals(id));
    return query.get();
  }

  Future<int> changeAmount(String id, int amountMinor) {
    _checkActive();
    return (_db.update(_db.documents)
          ..where((t) => t.orgId.equals(_orgId) & t.id.equals(id)))
        .write(DocumentsCompanion(amountMinor: Value(amountMinor)));
  }

  Future<int> removeDocument(String id) {
    _checkActive();
    return (_db.delete(
      _db.documents,
    )..where((t) => t.orgId.equals(_orgId) & t.id.equals(id))).go();
  }
}
