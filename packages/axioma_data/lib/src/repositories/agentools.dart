part of '../db/axioma_database.dart';

/// Exception thrown when a commit or plugin execution violates the durable
/// `plg_module_epoch` fence or kill switch.
final class ModuleEpochFenceException implements Exception {
  /// Creates a stale epoch / kill-switched fence exception.
  const ModuleEpochFenceException({
    required this.moduleId,
    required this.expectedEpoch,
    required this.actualEpoch,
    required this.killSwitched,
    this.reason,
  });

  /// Conflicting module identifier.
  final String moduleId;

  /// Caller's bound expected epoch.
  final int expectedEpoch;

  /// Current durable epoch in `plg_module_epoch`.
  final int actualEpoch;

  /// True when module was explicitly kill-switched.
  final bool killSwitched;

  /// Optional non-sensitive reason code.
  final String? reason;

  @override
  String toString() =>
      'ModuleEpochFenceException($moduleId expected=$expectedEpoch '
      'actual=$actualEpoch killSwitched=$killSwitched)';
}

/// Active transactional SQL capability bound to a single tenant [OrgId].
final class AgentoolsSqlSession {
  AgentoolsSqlSession._(this._db, this.orgId);

  final StorageDatabase _db;

  /// Immutable tenant bound to this transaction.
  final OrgId orgId;

  /// True when backed by PostgreSQL (`$1, $2` parameters + FORCE RLS).
  bool get isPostgres => _db.executor.dialect == SqlDialect.postgres;

  static List<Variable<Object>> _bindVariables(List<Object?> params) => [
    for (final value in params) _toVariable(value),
  ];

  static Variable<Object> _toVariable(Object? value) => switch (value) {
    null => const Variable<String>(null),
    final String s => Variable<String>(s),
    final int i => Variable<int>(i),
    final bool b => Variable<bool>(b),
    final Uint8List bytes => Variable<Uint8List>(bytes),
    final BigInt big => Variable<BigInt>(big),
    _ => Variable<String>(value.toString()),
  };

  /// Executes a parameterized `SELECT` statement returning unmodifiable row
  /// maps.
  Future<List<Map<String, Object?>>> query(
    String sql, [
    List<Object?> params = const [],
  ]) async {
    final rows = await _db
        .customSelect(sql, variables: _bindVariables(params))
        .get();
    return [
      for (final row in rows) Map<String, Object?>.unmodifiable(row.data),
    ];
  }

  /// Executes a parameterized DML statement (`INSERT`, `UPDATE`, `DELETE`)
  /// returning affected row count.
  Future<int> execute(
    String sql, [
    List<Object?> params = const [],
  ]) => _db.customUpdate(sql, variables: _bindVariables(params));

  /// Canonical step 1 lock in TX2: acquires period lock for
  /// `(orgId, scopeKey)`.
  Future<void> acquirePeriodLock(String scopeKey) async {
    if (isPostgres) {
      await _db
          .customSelect(
            r'SELECT pg_advisory_xact_lock($1::int4, $2::int4)',
            variables: [
              Variable<int>(fnv1a32('agt_period')),
              Variable<int>(fnv1a32('${orgId.value}\x1f$scopeKey')),
            ],
          )
          .get();
    } else if (_db._catalog.containsKey('core_organization')) {
      await _db.customStatement(
        'UPDATE core_organization SET period_locked_until = '
        'period_locked_until WHERE id = ?',
        [orgId.value.toString()],
      );
    }
  }

  /// Canonical step 2 lock in TX2: verifies `plg_module_epoch` is not
  /// kill-switched and matches [expectedEpoch] (when table exists).
  Future<int> checkAndLockModuleEpoch(
    String moduleId, {
    int? expectedEpoch,
  }) async {
    if (!_db._catalog.containsKey('plg_module_epoch')) {
      if (expectedEpoch != null && expectedEpoch != 0) {
        throw ModuleEpochFenceException(
          moduleId: moduleId,
          expectedEpoch: expectedEpoch,
          actualEpoch: 0,
          killSwitched: false,
          reason: 'plg_module_epoch table not installed',
        );
      }
      return 0;
    }
    final orgStr = orgId.value.toString();
    final rows = await query(
      isPostgres
          ? 'SELECT epoch, kill_switched, reason FROM plg_module_epoch '
                r'WHERE org_id = $1 AND module_id = $2 FOR UPDATE'
          : 'SELECT epoch, kill_switched, reason FROM plg_module_epoch '
                'WHERE org_id = ? AND module_id = ?',
      [orgStr, moduleId],
    );
    if (rows.isEmpty) {
      if (expectedEpoch != null && expectedEpoch != 0) {
        throw ModuleEpochFenceException(
          moduleId: moduleId,
          expectedEpoch: expectedEpoch,
          actualEpoch: 0,
          killSwitched: false,
          reason: 'module epoch row absent',
        );
      }
      return 0;
    }
    final row = rows.single;
    final actual = (row['epoch'] as int?) ?? 0;
    final rawKill = row['kill_switched'];
    final killSwitched = rawKill == true || rawKill == 1;
    final reason = row['reason'] as String?;
    if (killSwitched || (expectedEpoch != null && actual != expectedEpoch)) {
      throw ModuleEpochFenceException(
        moduleId: moduleId,
        expectedEpoch: expectedEpoch ?? actual,
        actualEpoch: actual,
        killSwitched: killSwitched,
        reason: reason,
      );
    }
    return actual;
  }

  /// Records a durable command completion receipt when `cmd_receipt` is
  /// composed.
  Future<void> recordCommandReceipt({
    required String commandId,
    required String commandKey,
    required String idempotencyKey,
    required String fingerprint,
    required String resultJson,
    required int createdAt,
  }) async {
    if (!_db._catalog.containsKey('cmd_receipt')) return;
    final orgStr = orgId.value.toString();
    if (isPostgres) {
      await execute(
        'INSERT INTO cmd_receipt '
        '(id, org_id, created_at, command_key, idempotency_key, fingerprint, '
        'receipt_version, state, result) '
        r'VALUES ($1, $2, $3, $4, $5, $6, 1, $7, $8) '
        'ON CONFLICT DO NOTHING',
        [
          commandId,
          orgStr,
          createdAt,
          commandKey,
          idempotencyKey,
          fingerprint,
          'completed',
          resultJson,
        ],
      );
    } else {
      await execute(
        'INSERT OR IGNORE INTO cmd_receipt '
        '(id, org_id, created_at, command_key, idempotency_key, fingerprint, '
        'receipt_version, state, result) '
        'VALUES (?, ?, ?, ?, ?, ?, 1, ?, ?)',
        [
          commandId,
          orgStr,
          createdAt,
          commandKey,
          idempotencyKey,
          fingerprint,
          'completed',
          resultJson,
        ],
      );
    }
  }
}

/// Scoped tenant persistence capability consumed by `axioma_agentools` and
/// `KillSwitchSnapshot` without exposing Drift outside `axioma_data`.
final class AgentoolsStorage implements PluginEpochPort {
  AgentoolsStorage._(this._access);

  final OrgDataAccess _access;

  StorageDatabase get _db => _access.database._db;

  /// Bound organization id.
  OrgId get orgId => _access.orgId;

  /// True when backed by PostgreSQL.
  bool get isPostgres => _db.executor.dialect == SqlDialect.postgres;

  /// Executes [body] inside an immediate transaction with PostgreSQL RLS
  /// session context (`bindOrg`) or SQLite write reservation.
  Future<T> runImmediateTransaction<T>(
    Future<T> Function(AgentoolsSqlSession session) body,
  ) => _access.transaction(() async {
    if (isPostgres) {
      await _db
          .customSelect(
            r'SELECT pg_advisory_xact_lock($1::int4, $2::int4)',
            variables: [
              Variable<int>(fnv1a32('agt')),
              Variable<int>(fnv1a32(orgId.value.toString())),
            ],
          )
          .get();
    } else {
      if (_db._catalog.containsKey('core_organization')) {
        await _db.customStatement(
          'UPDATE core_organization '
          'SET period_locked_until = period_locked_until WHERE id = ?',
          [orgId.value.toString()],
        );
      } else if (_db._catalog.containsKey('agt_events')) {
        await _db.customStatement(
          'UPDATE agt_events SET id = id WHERE 0 = 1',
        );
      }
    }
    return body(AgentoolsSqlSession._(_db, orgId));
  });

  @override
  Future<PluginEpochRecord> readEpoch({
    required String orgId,
    required String moduleId,
  }) => _runForOrg(orgId, (tx) async {
    if (!_db._catalog.containsKey('plg_module_epoch')) {
      return PluginEpochRecord(
        orgId: orgId,
        moduleId: moduleId,
        epoch: 0,
        killSwitched: false,
      );
    }
    final rows = await tx.query(
      isPostgres
          ? 'SELECT epoch, kill_switched, reason FROM plg_module_epoch '
                r'WHERE org_id = $1 AND module_id = $2'
          : 'SELECT epoch, kill_switched, reason FROM plg_module_epoch '
                'WHERE org_id = ? AND module_id = ?',
      [orgId, moduleId],
    );
    if (rows.isEmpty) {
      return PluginEpochRecord(
        orgId: orgId,
        moduleId: moduleId,
        epoch: 0,
        killSwitched: false,
      );
    }
    final row = rows.single;
    final rawKill = row['kill_switched'];
    return PluginEpochRecord(
      orgId: orgId,
      moduleId: moduleId,
      epoch: (row['epoch'] as int?) ?? 0,
      killSwitched: rawKill == true || rawKill == 1,
      reason: row['reason'] as String?,
    );
  });

  @override
  Future<PluginEpochRecord> bumpEpoch({
    required String orgId,
    required String moduleId,
    bool killSwitched = false,
    String? reason,
  }) => _runForOrg(orgId, (tx) async {
    final now = DateTime.now().toUtc().millisecondsSinceEpoch;
    final id = UuidV7UlidGenerator(const SystemClock()).next().toString();
    if (!_db._catalog.containsKey('plg_module_epoch')) {
      return PluginEpochRecord(
        orgId: orgId,
        moduleId: moduleId,
        epoch: 1,
        killSwitched: killSwitched,
        reason: reason,
      );
    }
    if (isPostgres) {
      await tx.execute(
        'INSERT INTO plg_module_epoch '
        '(id, org_id, module_id, epoch, kill_switched, reason, updated_at, '
        'created_at) '
        r'VALUES ($1, $2, $3, 1, $4, $5, $6, $7) '
        'ON CONFLICT (org_id, module_id) DO UPDATE SET '
        'epoch = plg_module_epoch.epoch + 1, '
        'kill_switched = EXCLUDED.kill_switched OR '
        'plg_module_epoch.kill_switched, '
        'reason = COALESCE(EXCLUDED.reason, plg_module_epoch.reason), '
        'updated_at = EXCLUDED.updated_at',
        [id, orgId, moduleId, killSwitched, reason, now, now],
      );
    } else {
      await tx.execute(
        'INSERT INTO plg_module_epoch '
        '(id, org_id, module_id, epoch, kill_switched, reason, updated_at, '
        'created_at) '
        'VALUES (?, ?, ?, 1, ?, ?, ?, ?) '
        'ON CONFLICT (org_id, module_id) DO UPDATE SET '
        'epoch = plg_module_epoch.epoch + 1, '
        'kill_switched = CASE WHEN excluded.kill_switched != 0 '
        'THEN 1 ELSE plg_module_epoch.kill_switched END, '
        'reason = COALESCE(excluded.reason, plg_module_epoch.reason), '
        'updated_at = excluded.updated_at',
        [id, orgId, moduleId, if (killSwitched) 1 else 0, reason, now, now],
      );
    }
    final rows = await tx.query(
      isPostgres
          ? 'SELECT epoch, kill_switched, reason FROM plg_module_epoch '
                r'WHERE org_id = $1 AND module_id = $2'
          : 'SELECT epoch, kill_switched, reason FROM plg_module_epoch '
                'WHERE org_id = ? AND module_id = ?',
      [orgId, moduleId],
    );
    final row = rows.single;
    final rawKill = row['kill_switched'];
    return PluginEpochRecord(
      orgId: orgId,
      moduleId: moduleId,
      epoch: (row['epoch'] as int?) ?? 1,
      killSwitched: rawKill == true || rawKill == 1,
      reason: row['reason'] as String?,
    );
  });

  @override
  Future<int> parkJobs({
    required String orgId,
    required String moduleId,
    required String parkState,
  }) => _runForOrg(orgId, (tx) async {
    var parked = 0;
    if (_db._catalog.containsKey('agt_scenario_runs')) {
      parked += await tx.execute(
        isPostgres
            ? r'UPDATE agt_scenario_runs SET status = $1 '
                  r'WHERE org_id = $2 AND module_id = $3 '
                  "AND status IN ('queued', 'running', 'leased')"
            : 'UPDATE agt_scenario_runs SET status = ? '
                  'WHERE org_id = ? AND module_id = ? '
                  "AND status IN ('queued', 'running', 'leased')",
        [parkState, orgId, moduleId],
      );
    }
    if (_db._catalog.containsKey('job_queue')) {
      parked += await tx.execute(
        isPostgres
            ? r'UPDATE job_queue SET status = $1 '
                  r'WHERE org_id = $2 '
                  "AND status IN ('pending', 'queued', 'leased') "
                  r'AND payload LIKE $3'
            : 'UPDATE job_queue SET status = ? '
                  'WHERE org_id = ? '
                  "AND status IN ('pending', 'queued', 'leased') "
                  'AND payload LIKE ?',
        [parkState, orgId, '%$moduleId%'],
      );
    }
    return parked;
  });

  Future<T> _runForOrg<T>(
    String requestedOrgId,
    Future<T> Function(AgentoolsSqlSession tx) action,
  ) {
    if (requestedOrgId != orgId.value.toString()) {
      throw ArgumentError('AgentoolsStorage org mismatch: $requestedOrgId');
    }
    return runImmediateTransaction(action);
  }
}
