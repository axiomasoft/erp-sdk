part of '../db/axioma_database.dart';

/// Org-scoped data facet; the tenant cannot change after repository
/// construction.
final class OrgDataAccess extends DataAccess {
  OrgDataAccess._(this.database, this.orgId, [this._readAuthorization]);
  final RepositoryReadAuthorization? _readAuthorization;

  /// Creates the facet installed in authenticated application contexts.
  /// The original facet remains a trusted host storage capability.
  OrgDataAccess authorized(RepositoryReadAuthorization authorization) {
    if (authorization.subject.orgId != orgId.value.toString()) {
      throw ArgumentError('Foreign repository principal');
    }
    return OrgDataAccess._(database, orgId, authorization);
  }

  Future<void> _authorize(
    String table,
    Map<String, Object?> row, {
    required bool audit,
  }) async {
    final auth = _readAuthorization;
    if (auth == null) return;
    final type = table == 'party_party' ? 'party.party' : 'doc.document';
    final resource = ResourceRef(
      type,
      row['id']! as String,
      row['org_id']! as String,
      {
        ...row,
        'state': row['status'],
        'amount_minor': row['total_minor'],
      },
    );
    final decision = auth.authz.can(
      auth.subject,
      '$type.read',
      resource,
      auth.context,
    );
    if (decision.effect != Effect.allow ||
        decision.obligations.any((o) => o is! AuditReadObligation)) {
      throw _RepositoryDenied('$type.read');
    }
    if (audit && decision.obligations.any((o) => o is AuditReadObligation)) {
      await auth.auditRead(resource);
    }
  }

  /// Composed storage facade owning this operation.
  final AxiomaDatabase database;

  /// Organization permanently owning this record or data facet.
  final OrgId orgId;

  /// Trusted host tax storage, unavailable on an end-user authorized facet.
  TaxCalculationStorage get taxCalculations {
    if (_readAuthorization != null) {
      throw StateError('Tax calculation storage requires a trusted host facet');
    }
    return TaxCalculationStorage._(this);
  }

  /// Disposable tax accumulators, restricted to the trusted host facet.
  TaxPayerStateStorage get taxPayerStates {
    if (_readAuthorization != null) {
      throw StateError('Payer state storage requires a trusted host facet');
    }
    return TaxPayerStateStorage._(this);
  }

  /// Fixed financial host capability; never installed on end-user facets.
  FinanceStorage get finance {
    if (_readAuthorization != null) {
      throw StateError('Finance requires a trusted host facet');
    }
    return FinanceStorage._(this);
  }

  /// Host-only durable synchronization queue.
  SyncStorage get sync {
    if (_readAuthorization != null) {
      throw StateError('Sync requires a trusted host facet');
    }
    return SyncStorage._(this);
  }

  /// Host-only persisted work queues; owners retain their domain state
  /// machines.
  Future<RuntimeAuthority> claimAuthority(
    String resource,
    String nodeId, {
    required UlidGenerator ids,
  }) {
    if (_readAuthorization != null) {
      throw StateError('Authority requires a trusted host facet');
    }
    return _claimAuthority(this, resource, nodeId, ids);
  }

  /// Host-only persisted work queues; owners retain their domain state
  /// machines.
  DurableJobStorage jobs(DurableQueueKind kind, {required UlidGenerator ids}) {
    if (_readAuthorization != null) {
      throw StateError('Work queues require a trusted host facet');
    }
    return DurableJobStorage._(this, kind, ids);
  }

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
        if (_readAuthorization != null) {
          await database._db._dialectAdapter.bindUser(
            _readAuthorization.subject.id,
          );
        }
        return body();
      });
}

/// Trusted read PEP inputs and durable audit callback for a repository facet.
final class RepositoryReadAuthorization {
  /// Requires the sole PDP and an audit implementation that completes durably.
  const RepositoryReadAuthorization({
    required this.authz,
    required this.subject,
    required this.context,
    required this.auditRead,
  });

  /// Shared policy decision point.
  final Authz authz;

  /// Authenticated human whose rights apply, including AI delegation.
  final Subject subject;

  /// Verified entry-point attributes.
  final AuthzContext context;

  /// Persists sensitive-read evidence before the result leaves the repository.
  final Future<void> Function(ResourceRef resource) auditRead;
}

final class _RepositoryDenied implements Exception {
  const _RepositoryDenied(this.action);
  final String action;
}
