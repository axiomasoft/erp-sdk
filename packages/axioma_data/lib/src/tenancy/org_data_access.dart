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

  /// Executes an authorized read and fulfills `AuditReadObligation` strictly
  /// inside the same database transaction **before** returning [query]'s value.
  ///
  /// If writing to `authz_read_audit` or invoking `auditRead` fails, the whole
  /// transaction rolls back and zero rows escape.
  Future<Result<T>> readAudited<T>({
    required String action,
    required ResourceRef resource,
    required Future<T> Function() query,
    int count = 1,
  }) => _guard(
    () => transaction(() async {
      final auth = _readAuthorization!;
      final decision = auth.authz.can(
        auth.subject,
        action,
        resource,
        auth.context,
      );
      if (decision.effect != Effect.allow ||
          decision.obligations.any((o) => o is! AuditReadObligation)) {
        throw _RepositoryDenied(action);
      }
      final result = await query();
      if (decision.obligations.any((o) => o is AuditReadObligation)) {
        await _fulfillAuditReadInTx(auth, resource, count: count);
      }
      return result;
    }),
  );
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

  Future<void> _fulfillAuditReadInTx(
    RepositoryReadAuthorization auth,
    ResourceRef resource, {
    int count = 1,
  }) async {
    if (_database._db._catalog.containsKey('authz_read_audit')) {
      final clock = auth.clock ?? const SystemClock();
      final ids = auth.ids ?? UuidV7UlidGenerator(clock);
      final now = clock.nowUtc().millisecondsSinceEpoch;
      await _database._db._dialectAdapter.insert(
        _database._db._table('authz_read_audit'),
        {
          'id': ids.next().toString(),
          'created_at': now,
          'version': 1,
          'org_id': auth.subject.orgId,
          'user_id': auth.subject.id,
          'actor_kind': auth.context.actorKind,
          'initiator_user_id': auth.context.actorKind == 'ai'
              ? auth.subject.id
              : null,
          'resource_type': resource.type,
          'resource_id': resource.id ?? '*',
          'sensitivity':
              resource.attrs['sensitivity'] as String? ?? 'sensitive',
          'occurred_at': now,
          'channel': auth.context.channel,
          'count': count,
        },
      );
    }
    await auth.auditRead(resource);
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
    // Δ1: Execute AuditReadObligation synchronously INSIDE the active DB
    // transaction (`audit == false` phase in _TenantRepository) BEFORE rows
    // escape, so any `authz_read_audit` write error rolls back the entire
    // transaction with 0 rows returned.
    if (!audit && decision.obligations.any((o) => o is AuditReadObligation)) {
      await _fulfillAuditReadInTx(auth, resource);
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
    this.clock,
    this.ids,
  });

  /// Shared policy decision point.
  final Authz authz;

  /// Authenticated human whose rights apply, including AI delegation.
  final Subject subject;

  /// Verified entry-point attributes.
  final AuthzContext context;

  /// Persists sensitive-read evidence before the result leaves the repository.
  final Future<void> Function(ResourceRef resource) auditRead;

  /// Optional clock used when persisting `authz_read_audit` rows in-tx.
  final Clock? clock;

  /// Optional ULID generator used when persisting `authz_read_audit` in-tx.
  final UlidGenerator? ids;
}

/// Extension exposing index-guarded semantic reporting over the live schema
/// catalog (`QueryCostGuard` + `MandatorySecurityRewriter`).
extension GuardedReportingAccess on AxiomaDatabase {
  /// Returns a [SemanticQuery] wrapped with static [QueryCostGuard] backed by
  /// this database's declared [SchemaTable] indexes.
  SemanticQuery guardedReporting({
    required QueryAuthz authz,
    required Clock clock,
    required UlidGenerator ids,
    ReportingObligations? fulfill,
    ReportingLimits limits = const ReportingLimits(),
  }) {
    final inner = reporting(
      authz: authz,
      clock: clock,
      ids: ids,
      fulfill: fulfill,
      limits: limits,
    );
    final tables = <String, SchemaTable>{
      for (final entry in _db._catalog.entries)
        entry.key: entry.value.definition,
    };
    return _CatalogGuardedSemanticQuery(
      inner,
      _DriftReportingPersistence(this),
      QueryCostGuard(tables),
    );
  }
}

final class _CatalogGuardedSemanticQuery implements SemanticQuery {
  _CatalogGuardedSemanticQuery(this._inner, this._store, this._costGuard);
  final SemanticQuery _inner;
  final ReportingPersistence _store;
  final QueryCostGuard _costGuard;

  Future<SemanticReject?> _checkCost(SemanticRequest request) async {
    if (request.filters.isEmpty) return null;
    final models = <String, Map<String, Object?>>{};
    for (final row in await _store.definitions('rpt_semantic_model')) {
      final content =
          jsonDecode(row['content']! as String) as Map<String, Object?>;
      models[content['id']! as String] = content;
    }
    final dimsByKey = <String, Map<String, Object?>>{};
    for (final row in await _store.definitions('rpt_dimension')) {
      final content =
          jsonDecode(row['content']! as String) as Map<String, Object?>;
      final key = content['key']! as String;
      final prev = dimsByKey[key];
      if (prev == null ||
          (content['version']! as int) > (prev['version']! as int)) {
        dimsByKey[key] = content;
      }
    }
    for (final filter in request.filters) {
      final dimKey = filter['dimension'] as String?;
      if (dimKey == null) continue;
      final dim = dimsByKey[dimKey];
      if (dim == null) continue;
      final model = models[dim['modelId']];
      if (model == null) continue;
      final relation = model['relation']! as String;
      final col = dim['column']! as String;
      final reject = _costGuard.verifyRelationFilter(
        relation: relation,
        filterColumns: [col],
      );
      if (reject != null) return reject;
    }
    return null;
  }

  @override
  Future<Map<String, Object?>> describe() => _inner.describe();

  @override
  Future<SemanticValidation> validate(
    SemanticRequest request,
    ActorContext actor,
  ) async {
    final reject = await _checkCost(request);
    if (reject != null) return SemanticValidation(reject.reason);
    return _inner.validate(request, actor);
  }

  @override
  Future<SemanticOutcome> run(
    SemanticRequest request,
    ActorContext actor,
  ) async {
    final reject = await _checkCost(request);
    if (reject != null) return reject;
    return _inner.run(request, actor);
  }
}

final class _RepositoryDenied implements Exception {
  const _RepositoryDenied(this.action);
  final String action;
}
