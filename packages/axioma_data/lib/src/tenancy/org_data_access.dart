part of '../db/axioma_database.dart';

/// Trusted host capability. Never install this object in an end-user context.
final class OrgDataAccess extends _TenantDataAccess {
  OrgDataAccess._(super.database, super.orgId) : super._();

  /// Composed database available only to trusted host code.
  AxiomaDatabase get database => _database;

  /// A distinct runtime object with no route back to this host capability.
  AuthorizedDataAccess authorized(RepositoryReadAuthorization authorization) {
    if (authorization.subject.orgId != orgId.value.toString()) {
      throw ArgumentError('Foreign repository principal');
    }
    return AuthorizedDataAccess._(_database, orgId, authorization);
  }

  /// Host tax calculation storage.
  TaxCalculationStorage get taxCalculations => TaxCalculationStorage._(this);

  /// Disposable host tax accumulators.
  TaxPayerStateStorage get taxPayerStates => TaxPayerStateStorage._(this);

  /// Financial posting storage, confined to trusted command handlers.
  FinanceStorage get finance => FinanceStorage._(this);

  /// Host synchronization queue.
  SyncStorage get sync => SyncStorage._(this);

  /// Claims the host's fenced runtime authority.
  Future<RuntimeAuthority> claimAuthority(
    String resource,
    String nodeId, {
    required UlidGenerator ids,
  }) => createRuntimeAuthority(
    _DriftWorkPersistence(this),
    resource,
    nodeId,
    ids,
  );

  /// Host work queues. Their owners retain the domain state machines.
  DurableJobStorage jobs(DurableQueueKind kind, {required UlidGenerator ids}) =>
      createDurableJobStorage(_DriftWorkPersistence(this), kind, ids);
}

/// Authenticated tenant reads. Neither this runtime type nor its repositories
/// expose the database, host storage, tenant rebinding, or direct mutations.
final class AuthorizedDataAccess extends _TenantDataAccess {
  AuthorizedDataAccess._(
    super.database,
    super.orgId,
    RepositoryReadAuthorization super.authorization,
  ) : super._();
}

abstract base class _TenantDataAccess extends DataAccess {
  _TenantDataAccess._(
    AxiomaDatabase database,
    this.orgId, [
    RepositoryReadAuthorization? authorization,
  ]) : _database = database,
       _readAuthorization = authorization;
  final AxiomaDatabase _database;
  final RepositoryReadAuthorization? _readAuthorization;

  /// Organization permanently owning the facet and its repositories.
  final OrgId orgId;

  /// Party repository bound to the same organization and authorization.
  late final PartyRepository parties = PartyRepository._(this);

  /// Document repository bound to the same organization and authorization.
  late final DocumentRepository documents = DocumentRepository._(this);

  @override
  R repository<R extends Object>() {
    if (R == PartyRepository) return parties as R;
    if (R == DocumentRepository) return documents as R;
    throw StateError('Unregistered repository contract: $R');
  }

  void _requireHostWrite(String action) {
    if (_readAuthorization != null) throw _RepositoryDenied(action);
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

  @override
  Future<T> transaction<T>(Future<T> Function() body) =>
      _database._db.transaction(() async {
        await _database._db._dialectAdapter.bindOrg(orgId);
        if (_readAuthorization case final authorization?) {
          await _database._db._dialectAdapter.bindUser(
            authorization.subject.id,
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
