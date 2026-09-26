part of '../db/axioma_database.dart';

/// Org-scoped data facet; the tenant cannot change after repository
/// construction.
final class OrgDataAccess extends DataAccess {
  OrgDataAccess._(this.database, this.orgId);

  /// Composed storage facade owning this operation.
  final AxiomaDatabase database;

  /// Organization permanently owning this record or data facet.
  final OrgId orgId;

  /// Party repository bound to this organization.
  late final PartyRepository parties = PartyRepository._(this);

  /// Draft document repository bound to this organization.
  late final DocumentRepository documents = DocumentRepository._(this);
  @override
  R repository<R extends Object>() {
    if (R == PartyRepository) return parties as R;
    if (R == DocumentRepository) return documents as R;
    throw StateError('Unregistered repository contract: $R');
  }

  @override
  Future<T> transaction<T>(Future<T> Function() body) =>
      database._db.transaction(() async {
        await database._db._dialectAdapter.bindOrg(orgId);
        return body();
      });
}
