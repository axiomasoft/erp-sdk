part of '../axioma_database.dart';

/// Internal executor lease: instance-lock outlives every database operation.
final class _ExecutorLease {
  _ExecutorLease(this.executor, this.release);
  final QueryExecutor executor;
  final Future<void> Function() release;
}

final _lockedFiles = <String>{};

/// Fail-closed infrastructure failure raised by [SqliteMcCipherPrologue].
final class SqlitePrologueFailure extends InfraFailure implements Exception {
  /// Creates a non-retryable fail-closed prologue failure.
  SqlitePrologueFailure(String message, {super.cause})
    : super(message: message, retryable: false);
}

/// 8-GUC transaction-local context bound at the start of every PostgreSQL
/// transaction (`Pool.runTx` / `Connection.runTx`).
final class PgTransactionContext {
  /// Constructs a validated 8-GUC context without hardcoded persona names.
  PgTransactionContext({
    required this.tenantId,
    required this.orgId,
    required this.actorId,
    required this.activePersona,
    this.visibleDirectionIds = const ['*'],
    this.readSensitive = false,
    this.sandbox = false,
    this.placementEpoch = 1,
    this.isWrite = false,
    this.statementTimeout = const Duration(milliseconds: 5000),
  }) {
    if (placementEpoch < 0) {
      throw ArgumentError.value(
        placementEpoch,
        'placementEpoch',
        'Must be non-negative',
      );
    }
    if (statementTimeout <= Duration.zero) {
      throw ArgumentError.value(
        statementTimeout,
        'statementTimeout',
        'Must be positive',
      );
    }
  }

  /// L1 tenant/account identifier (`axioma.tenant_id`).
  final String tenantId;

  /// L2 organization identifier (`axioma.org_id`).
  final String orgId;

  /// Authenticated actor identifier (`axioma.actor_id`).
  final String actorId;

  /// Active session persona key (`axioma.active_persona`).
  final String activePersona;

  /// Direction/subdivision IDs (`['*']` grants all directions).
  final List<String> visibleDirectionIds;

  /// Whether sensitive rows/columns may be read or written.
  final bool readSensitive;

  /// Whether the session is in sandbox mode (`axioma.sandbox`).
  final bool sandbox;

  /// Expected placement epoch (`axioma.placement_epoch`).
  final int placementEpoch;

  /// Acquires `pg_advisory_xact_lock_shared` for `org:<orgId>` on write TXs.
  final bool isWrite;

  /// Transaction-local `SET LOCAL statement_timeout` budget.
  final Duration statementTimeout;
}

/// 1-RTT 8-GUC transaction prologue (`set_config(..., true)`) with optional
/// shared org advisory lock and `SET LOCAL statement_timeout`.
abstract final class PgTransactionPrologue {
  /// Single-batch SQL setting all 8 transaction-local GUCs (`is_local = true`)
  /// and conditionally taking the shared org lock on write transactions.
  static const String batchSql =
      'SELECT '
      r"set_config('axioma.tenant_id', $1, true), "
      r"set_config('axioma.org_id', $2, true), "
      r"set_config('axioma.actor_id', $3, true), "
      r"set_config('axioma.active_persona', $4, true), "
      r"set_config('axioma.visible_direction_ids', $5, true), "
      r"set_config('axioma.read_sensitive', $6, true), "
      r"set_config('axioma.sandbox', $7, true), "
      r"set_config('axioma.placement_epoch', $8, true), "
      r'CASE WHEN $9::boolean THEN '
      r"pg_advisory_xact_lock_shared(hashtextextended('org:' || $2, 0)) END";

  /// Renders the transaction-local statement timeout statement.
  static String statementTimeoutSql(Duration timeout) {
    if (timeout <= Duration.zero) {
      throw ArgumentError.value(timeout, 'timeout', 'Must be positive');
    }
    return "SET LOCAL statement_timeout = '${timeout.inMilliseconds}ms'";
  }

  static String _pgLiteral(String value) {
    if (value.contains('\u0000')) {
      throw ArgumentError('PostgreSQL text literal cannot contain NUL bytes');
    }
    // Use PostgreSQL escape string syntax (`E'...'`) with `\\` and `''` so
    // literal boundaries and backslashes are invariant under both
    // `standard_conforming_strings = off` and `backslash_quote = off`.
    final escaped = value.replaceAll(r'\', r'\\').replaceAll("'", "''");
    return "E'$escaped'";
  }

  /// Renders a single-RTT simple-protocol SQL batch that sets
  /// `SET LOCAL statement_timeout` BEFORE binding all 8 transaction-local GUCs
  /// and (when `context.isWrite == true`) acquiring
  /// `pg_advisory_xact_lock_shared` on `org:<orgId>`.
  static String singleRttSql(PgTransactionContext context) {
    final tenantLit = _pgLiteral(context.tenantId);
    final orgLit = _pgLiteral(context.orgId);
    final actorLit = _pgLiteral(context.actorId);
    final personaLit = _pgLiteral(context.activePersona);
    final dirsLit = _pgLiteral(context.visibleDirectionIds.join(','));
    final readSensLit = context.readSensitive ? "'true'" : "'false'";
    final sandboxLit = context.sandbox ? "'true'" : "'false'";
    final epochLit = _pgLiteral(context.placementEpoch.toString());
    final lockExpr = context.isWrite
        ? "pg_advisory_xact_lock_shared(hashtextextended('org:' || $orgLit, 0))"
        : 'NULL';
    return '${statementTimeoutSql(context.statementTimeout)}; '
        'SELECT '
        "set_config('axioma.tenant_id', $tenantLit, true), "
        "set_config('axioma.org_id', $orgLit, true), "
        "set_config('axioma.actor_id', $actorLit, true), "
        "set_config('axioma.active_persona', $personaLit, true), "
        "set_config('axioma.visible_direction_ids', $dirsLit, true), "
        "set_config('axioma.read_sensitive', $readSensLit, true), "
        "set_config('axioma.sandbox', $sandboxLit, true), "
        "set_config('axioma.placement_epoch', $epochLit, true), "
        '$lockExpr';
  }

  /// Positional parameter list (`$1..$9`) corresponding to [batchSql].
  static List<Object> parameters(PgTransactionContext context) => [
    context.tenantId,
    context.orgId,
    context.actorId,
    context.activePersona,
    context.visibleDirectionIds.join(','),
    if (context.readSensitive) 'true' else 'false',
    if (context.sandbox) 'true' else 'false',
    context.placementEpoch.toString(),
    context.isWrite,
  ];

  static final Object _contextZoneKey = Object();
  static String? _lastCmdReceiptUpsertSql;
  static int _cmdReceiptUpsertCount = 0;

  /// Most recent rewritten `cmd_receipt` T14 upsert SQL executed on PostgreSQL,
  /// exposed for diagnostic/verification assertions.
  static String? get lastCmdReceiptUpsertSql => _lastCmdReceiptUpsertSql;

  /// Total count of `cmd_receipt` T14 upserts executed on PostgreSQL in this
  /// process, exposed for diagnostic/verification assertions.
  static int get cmdReceiptUpsertCount => _cmdReceiptUpsertCount;

  /// Active [PgTransactionContext] bound via [withContext], if any.
  static PgTransactionContext? get currentContext =>
      Zone.current[_contextZoneKey] as PgTransactionContext?;

  /// Executes [body] with [context] bound as the transaction prologue context
  /// for PostgreSQL transactions opened within this zone.
  static Future<T> withContext<T>(
    PgTransactionContext context,
    Future<T> Function() body,
  ) => runZoned(body, zoneValues: {_contextZoneKey: context});

  /// Applies `SET LOCAL statement_timeout` (bounding any advisory lock wait)
  /// and all 8 transaction-local GUCs + optional shared org lock in a single
  /// network round-trip (`1-RTT`) via the PostgreSQL simple query protocol.
  static Future<void> apply(
    pg.TxSession tx,
    PgTransactionContext context,
  ) async {
    await tx.execute(
      singleRttSql(context),
      queryMode: pg.QueryMode.simple,
    );
  }

  /// Opens a PostgreSQL transaction (`Pool.runTx` / `Connection.runTx`),
  /// binds `statement_timeout` and all 8 local GUCs, and executes [body].
  static Future<T> runTx<T>(
    pg.SessionExecutor session,
    PgTransactionContext context,
    Future<T> Function(pg.TxSession tx) body,
  ) => session.runTx((tx) async {
    await apply(tx, context);
    return body(tx);
  });
}

/// 3-barrier fail-closed crypto and hardening prologue for `sqlite3mc`
/// (`ChaCha20-Poly1305` + `pragma_cipher` + `sqlite_master` +
/// `pragma_foreign_keys == 1`).
final class SqliteMcCipherPrologue {
  /// Validates the 256-bit hex DEK and mandatory `chacha20` cipher.
  SqliteMcCipherPrologue({
    required this.hexKey,
    this.cipher = requiredCipher,
    this.busyTimeoutMs = 5000,
  }) {
    if (!RegExp(r'^[0-9a-fA-F]{64}$').hasMatch(hexKey)) {
      throw ArgumentError.value(
        '<redacted>',
        'hexKey',
        'Expected 64 hex characters (256-bit DEK)',
      );
    }
    if (cipher != requiredCipher) {
      throw ArgumentError.value(
        cipher,
        'cipher',
        'Only $requiredCipher cipher is permitted',
      );
    }
    if (busyTimeoutMs < 0) {
      throw ArgumentError.value(busyTimeoutMs, 'busyTimeoutMs');
    }
  }

  /// Mandatory `sqlite3mc` cipher identifier enforced by Barrier 1.
  static const String requiredCipher = 'chacha20';

  /// 64-char hexadecimal 256-bit database encryption key.
  final String hexKey;

  /// Expected `sqlite3mc` cipher identifier (`chacha20`).
  final String cipher;

  /// `PRAGMA busy_timeout` in milliseconds.
  final int busyTimeoutMs;

  /// Hardening pragmas applied between Barrier 2 and Barrier 3.
  List<String> get hardeningPragmas => [
    'PRAGMA trusted_schema = OFF',
    'PRAGMA cell_size_check = ON',
    'PRAGMA memory_security = ON',
    'PRAGMA temp_store = MEMORY',
    'PRAGMA journal_mode = WAL',
    'PRAGMA synchronous = NORMAL',
    'PRAGMA foreign_keys = ON',
    'PRAGMA defer_foreign_keys = OFF',
    'PRAGMA busy_timeout = $busyTimeoutMs',
  ];

  /// Executes all 3 fail-closed barriers directly on a live [sqlite.Database].
  void apply(sqlite.Database db) {
    applyWith(
      execute: db.execute,
      select: (sql) => db.select(sql).map(Map<String, Object?>.from).toList(),
    );
  }

  /// Executes the 3-barrier fail-closed sequence via injectable SQL callbacks.
  void applyWith({
    required void Function(String sql) execute,
    required List<Map<String, Object?>> Function(String sql) select,
  }) {
    execute("PRAGMA cipher = '$cipher'");
    execute("PRAGMA hexkey = '$hexKey'");

    // Barrier 1: verify sqlite3mc is linked and the requested cipher is active.
    final List<Map<String, Object?>> cipherRows;
    try {
      cipherRows = select('SELECT cipher FROM pragma_cipher');
    } on Object catch (error) {
      throw SqlitePrologueFailure(
        'sqlite3mc_cipher_unavailable',
        cause: error,
      );
    }
    final activeCipher = cipherRows.isEmpty
        ? null
        : cipherRows.first['cipher']?.toString().toLowerCase();
    if (activeCipher != requiredCipher) {
      throw SqlitePrologueFailure('sqlite3mc_cipher_unavailable');
    }

    // Barrier 2: verify page-1 Poly1305 MAC (or initialize encrypted header).
    try {
      select('SELECT count(*) FROM sqlite_master');
    } on Object catch (error) {
      throw SqlitePrologueFailure(
        'sqlite3mc_mac_verification_failed',
        cause: error,
      );
    }

    hardeningPragmas.forEach(execute);

    // Barrier 3: verify foreign_keys = ON (required for deferred FKs / seals).
    final List<Map<String, Object?>> fkRows;
    try {
      fkRows = select('SELECT foreign_keys FROM pragma_foreign_keys');
    } on Object catch (error) {
      throw SqlitePrologueFailure(
        'sqlite_foreign_keys_disabled',
        cause: error,
      );
    }
    final fkValue = fkRows.isEmpty ? null : fkRows.first['foreign_keys'];
    if (fkValue != 1) {
      throw SqlitePrologueFailure('sqlite_foreign_keys_disabled');
    }
  }

  /// Executes a write transaction strictly via `BEGIN IMMEDIATE` (Trap T08).
  static T runWriteImmediate<T>(
    sqlite.Database db,
    T Function(sqlite.Database db) body,
  ) {
    db.execute('BEGIN IMMEDIATE');
    try {
      final result = body(db);
      db.execute('COMMIT');
      return result;
    } catch (_) {
      db.execute('ROLLBACK');
      rethrow;
    }
  }
}

/// Opens a local SQLite database with the fail-closed [SqliteMcCipherPrologue].
Future<AxiomaDatabase> openEncryptedSqlite({
  required String path,
  required SqliteMcCipherPrologue prologue,
  required Iterable<SchemaModule> modules,
  int schemaVersion = 1,
}) async {
  final plan = MigrationPlan(modules, schemaVersion: schemaVersion);
  const DdlPolicy().validateComposition(plan.modules);
  final lease = await _file(path, setup: prologue.apply);
  final db = StorageDatabase(lease.executor, plan, null, manageSchema: true);
  final facade = AxiomaDatabase._(db, lease);
  try {
    await db._dialectAdapter.ping();
    return facade;
  } catch (_) {
    await facade.close();
    rethrow;
  }
}

/// Captures a deterministic structural catalog snapshot from a SQLite file for
/// schema parity and idempotency verification (`tools/schema_export`).
Map<String, Object?> inspectSqliteCatalog(String path) {
  final db = sqlite.sqlite3.open(path, mode: sqlite.OpenMode.readOnly);
  try {
    final tables = db
        .select(
          'SELECT name, sql FROM sqlite_master '
          "WHERE type = 'table' AND name NOT LIKE 'sqlite_%' "
          'ORDER BY name',
        )
        .map((r) => {'name': r['name'], 'sql': r['sql']})
        .toList();
    final indexes = db
        .select(
          'SELECT name, tbl_name, sql FROM sqlite_master '
          "WHERE type = 'index' AND sql IS NOT NULL "
          'ORDER BY tbl_name, name',
        )
        .map(
          (r) => {
            'name': r['name'],
            'table': r['tbl_name'],
            'sql': r['sql'],
          },
        )
        .toList();
    final triggers = db
        .select(
          'SELECT name, tbl_name, sql FROM sqlite_master '
          "WHERE type = 'trigger' "
          'ORDER BY tbl_name, name',
        )
        .map(
          (r) => {
            'name': r['name'],
            'table': r['tbl_name'],
            'sql': r['sql'],
          },
        )
        .toList();
    final columnsByTable = <String, List<Map<String, Object?>>>{};
    final foreignKeysByTable = <String, List<Map<String, Object?>>>{};
    for (final t in tables) {
      final name = t['name']! as String;
      columnsByTable[name] = db
          .select('PRAGMA table_info("$name")')
          .map(
            (r) => {
              'name': r['name'],
              'type': r['type'],
              'notnull': r['notnull'],
              'pk': r['pk'],
            },
          )
          .toList();
      foreignKeysByTable[name] = db
          .select('PRAGMA foreign_key_list("$name")')
          .map(
            (r) => {
              'id': r['id'],
              'seq': r['seq'],
              'table': r['table'],
              'from': r['from'],
              'to': r['to'],
            },
          )
          .toList();
    }
    return {
      'tables': tables,
      'columns': columnsByTable,
      'foreignKeys': foreignKeysByTable,
      'indexes': indexes,
      'triggers': triggers,
    };
  } finally {
    db.close();
  }
}

/// Captures a deterministic structural catalog snapshot from a PostgreSQL
/// database for schema parity and idempotency verification.
Future<Map<String, Object?>> inspectPostgresCatalog(
  PostgresConnection connection, {
  String schema = 'public',
}) async {
  final db = await pg.Connection.open(
    pg.Endpoint(
      host: connection.host,
      port: connection.port,
      database: connection.database,
      username: connection.username,
      password: connection.password,
    ),
    settings: pg.ConnectionSettings(
      sslMode: connection.requireTls ? pg.SslMode.require : pg.SslMode.disable,
    ),
  );
  try {
    final tableRows = await db.execute(
      pg.Sql.named(
        'SELECT table_name FROM information_schema.tables '
        "WHERE table_schema = @schema AND table_type = 'BASE TABLE' "
        'ORDER BY table_name',
      ),
      parameters: {'schema': schema},
    );
    final colRows = await db.execute(
      pg.Sql.named(
        'SELECT table_name, column_name, data_type, is_nullable '
        'FROM information_schema.columns '
        'WHERE table_schema = @schema '
        'ORDER BY table_name, ordinal_position',
      ),
      parameters: {'schema': schema},
    );
    final constraintRows = await db.execute(
      pg.Sql.named(
        'SELECT c.relname, con.conname, con.contype::text, '
        'con.condeferrable, con.condeferred, pg_get_constraintdef(con.oid) '
        'FROM pg_constraint con '
        'JOIN pg_class c ON c.oid = con.conrelid '
        'JOIN pg_namespace n ON n.oid = c.relnamespace '
        'WHERE n.nspname = @schema '
        'ORDER BY c.relname, con.conname',
      ),
      parameters: {'schema': schema},
    );
    final triggerRows = await db.execute(
      pg.Sql.named(
        'SELECT c.relname, t.tgname, pg_get_triggerdef(t.oid) '
        'FROM pg_trigger t '
        'JOIN pg_class c ON c.oid = t.tgrelid '
        'JOIN pg_namespace n ON n.oid = c.relnamespace '
        'WHERE n.nspname = @schema AND NOT t.tgisinternal '
        'ORDER BY c.relname, t.tgname',
      ),
      parameters: {'schema': schema},
    );
    final columnsByTable = <String, List<Map<String, Object?>>>{};
    for (final r in colRows) {
      final table = r[0]! as String;
      columnsByTable.putIfAbsent(table, () => []).add({
        'name': r[1],
        'type': r[2],
        'nullable': r[3] == 'YES',
      });
    }
    return {
      'tables': [for (final r in tableRows) r[0]],
      'columns': columnsByTable,
      'constraints': [
        for (final r in constraintRows)
          {
            'table': r[0],
            'name': r[1],
            'type': r[2],
            'deferrable': r[3],
            'deferred': r[4],
            'def': r[5],
          },
      ],
      'triggers': [
        for (final r in triggerRows) {'table': r[0], 'name': r[1], 'def': r[2]},
      ],
    };
  } finally {
    await db.close();
  }
}

/// Probes temporal overlap, sentinel ban, deferred FK, and supersede-only
/// semantics directly against a materialized SQLite database file.
void verifySqliteTemporalSemantics(String path) {
  final db = sqlite.sqlite3.open(path);
  try {
    db.execute('PRAGMA foreign_keys = ON');
    SqliteMcCipherPrologue.runWriteImmediate(db, (conn) {
      conn.execute(
        'INSERT INTO ref_jurisdiction '
        '(id, valid_from, valid_to, recorded_at, superseded_by_id, '
        'superseded_at, created_at, parent_id, kind, code, path, name_i18n) '
        "VALUES ('01ARZ3NDEKTSV4RRFFQ69G5001', '2026-01-01', NULL, 100, "
        "NULL, NULL, 100, NULL, 'country', 'XX', 'XX', '{}')",
      );
      var rejectedOverlap = false;
      try {
        conn.execute(
          'INSERT INTO ref_jurisdiction '
          '(id, valid_from, valid_to, recorded_at, superseded_by_id, '
          'superseded_at, created_at, parent_id, kind, code, path, name_i18n) '
          "VALUES ('01ARZ3NDEKTSV4RRFFQ69G5002', '2026-06-01', NULL, 101, "
          "NULL, NULL, 101, NULL, 'country', 'XX', 'XX', '{}')",
        );
      } on sqlite.SqliteException catch (e) {
        rejectedOverlap = e.message.contains('ERR_TEMPORAL_OVERLAP');
      }
      if (!rejectedOverlap) {
        throw StateError('SQLite failed to reject overlapping temporal slice');
      }
      var rejectedSentinel = false;
      try {
        conn.execute(
          'INSERT INTO ref_jurisdiction '
          '(id, valid_from, valid_to, recorded_at, superseded_by_id, '
          'superseded_at, created_at, parent_id, kind, code, path, name_i18n) '
          "VALUES ('01ARZ3NDEKTSV4RRFFQ69G5003', '2026-01-01', '9999-12-31', "
          "102, NULL, NULL, 102, NULL, 'country', 'YY', 'YY', '{}')",
        );
      } on sqlite.SqliteException {
        rejectedSentinel = true;
      }
      if (!rejectedSentinel) {
        throw StateError('SQLite failed to reject 9999-12-31 sentinel');
      }
      for (final outOfRange in const ['3000-01-01', '1899-12-31']) {
        var rejectedBound = false;
        try {
          conn.execute(
            'INSERT INTO ref_jurisdiction '
            '(id, valid_from, valid_to, recorded_at, superseded_by_id, '
            'superseded_at, created_at, parent_id, kind, code, path, '
            'name_i18n) '
            "VALUES ('01ARZ3NDEKTSV4RRFFQ69G5005', '2026-01-01', "
            "'$outOfRange', 103, NULL, NULL, 103, NULL, 'country', 'ZZ', "
            "'ZZ', '{}')",
          );
        } on sqlite.SqliteException {
          rejectedBound = true;
        }
        if (!rejectedBound) {
          throw StateError('SQLite failed to reject out-of-range $outOfRange');
        }
      }
      var rejectedStrictType = false;
      try {
        conn.execute(
          'INSERT INTO ref_jurisdiction '
          '(id, valid_from, valid_to, recorded_at, superseded_by_id, '
          'superseded_at, created_at, parent_id, kind, code, path, name_i18n) '
          "VALUES ('01ARZ3NDEKTSV4RRFFQ69G5006', '2026-01-01', NULL, "
          "'not-an-integer', NULL, NULL, 104, NULL, 'country', 'QQ', "
          "'QQ', '{}')",
        );
      } on sqlite.SqliteException {
        rejectedStrictType = true;
      }
      if (!rejectedStrictType) {
        throw StateError('SQLite table lacks STRICT type enforcement');
      }
      var rejectedBusinessUpdate = false;
      try {
        conn.execute(
          'UPDATE ref_jurisdiction '
          "SET name_i18n = '{\"mutated\":true}', "
          "superseded_by_id = '01ARZ3NDEKTSV4RRFFQ69G5004', "
          'superseded_at = 200 '
          "WHERE id = '01ARZ3NDEKTSV4RRFFQ69G5001'",
        );
      } on sqlite.SqliteException catch (e) {
        rejectedBusinessUpdate = e.message.contains(
          'ERR_TEMPORAL_UPDATE_FORBIDDEN',
        );
      }
      if (!rejectedBusinessUpdate) {
        throw StateError('SQLite failed to reject temporal business UPDATE');
      }
      // Canonical deferred-FK supersede order: UPDATE old -> INSERT new.
      conn
        ..execute(
          'UPDATE ref_jurisdiction '
          "SET superseded_by_id = '01ARZ3NDEKTSV4RRFFQ69G5004', "
          'superseded_at = 200 '
          "WHERE id = '01ARZ3NDEKTSV4RRFFQ69G5001'",
        )
        ..execute(
          'INSERT INTO ref_jurisdiction '
          '(id, valid_from, valid_to, recorded_at, superseded_by_id, '
          'superseded_at, created_at, parent_id, kind, code, path, name_i18n) '
          "VALUES ('01ARZ3NDEKTSV4RRFFQ69G5004', '2026-01-01', NULL, 200, "
          "NULL, NULL, 200, NULL, 'country', 'XX', 'XX', '{}')",
        );
    });
  } finally {
    db.close();
  }
}

/// Probes temporal overlap, sentinel ban, deferred FK, and supersede-only
/// semantics directly against a materialized PostgreSQL database.
Future<void> verifyPostgresTemporalSemantics(
  PostgresConnection connection,
) async {
  final db = await pg.Connection.open(
    pg.Endpoint(
      host: connection.host,
      port: connection.port,
      database: connection.database,
      username: connection.username,
      password: connection.password,
    ),
    settings: pg.ConnectionSettings(
      sslMode: connection.requireTls ? pg.SslMode.require : pg.SslMode.disable,
    ),
  );
  try {
    await db.runTx((tx) async {
      await tx.execute(
        'INSERT INTO ref_jurisdiction '
        '(id, valid_from, valid_to, recorded_at, superseded_by_id, '
        'superseded_at, created_at, parent_id, kind, code, path, name_i18n) '
        "VALUES ('01ARZ3NDEKTSV4RRFFQ69G5001', '2026-01-01', NULL, 100, "
        "NULL, NULL, 100, NULL, 'country', 'XX', 'XX', '{}')",
      );
      var rejectedOverlap = false;
      await tx.execute('SAVEPOINT sp_overlap');
      try {
        await tx.execute(
          'INSERT INTO ref_jurisdiction '
          '(id, valid_from, valid_to, recorded_at, superseded_by_id, '
          'superseded_at, created_at, parent_id, kind, code, path, name_i18n) '
          "VALUES ('01ARZ3NDEKTSV4RRFFQ69G5002', '2026-06-01', NULL, 101, "
          "NULL, NULL, 101, NULL, 'country', 'XX', 'XX', '{}')",
        );
      } on pg.ServerException catch (e) {
        rejectedOverlap = e.code == '23P01';
        await tx.execute('ROLLBACK TO SAVEPOINT sp_overlap');
      }
      if (!rejectedOverlap) {
        throw StateError('PostgreSQL failed to reject overlapping slice');
      }
      var rejectedSentinel = false;
      await tx.execute('SAVEPOINT sp_sentinel');
      try {
        await tx.execute(
          'INSERT INTO ref_jurisdiction '
          '(id, valid_from, valid_to, recorded_at, superseded_by_id, '
          'superseded_at, created_at, parent_id, kind, code, path, name_i18n) '
          "VALUES ('01ARZ3NDEKTSV4RRFFQ69G5003', '2026-01-01', '9999-12-31', "
          "102, NULL, NULL, 102, NULL, 'country', 'YY', 'YY', '{}')",
        );
      } on pg.ServerException {
        rejectedSentinel = true;
        await tx.execute('ROLLBACK TO SAVEPOINT sp_sentinel');
      }
      if (!rejectedSentinel) {
        throw StateError('PostgreSQL failed to reject 9999-12-31 sentinel');
      }
      for (final outOfRange in const ['3000-01-01', '1899-12-31']) {
        var rejectedBound = false;
        await tx.execute('SAVEPOINT sp_bound');
        try {
          await tx.execute(
            'INSERT INTO ref_jurisdiction '
            '(id, valid_from, valid_to, recorded_at, superseded_by_id, '
            'superseded_at, created_at, parent_id, kind, code, path, '
            'name_i18n) '
            "VALUES ('01ARZ3NDEKTSV4RRFFQ69G5005', '2026-01-01', "
            "'$outOfRange', 103, NULL, NULL, 103, NULL, 'country', 'ZZ', "
            "'ZZ', '{}')",
          );
        } on pg.ServerException {
          rejectedBound = true;
          await tx.execute('ROLLBACK TO SAVEPOINT sp_bound');
        }
        if (!rejectedBound) {
          throw StateError(
            'PostgreSQL failed to reject out-of-range $outOfRange',
          );
        }
      }
      var rejectedBusinessUpdate = false;
      await tx.execute('SAVEPOINT sp_update');
      try {
        await tx.execute(
          'UPDATE ref_jurisdiction '
          "SET name_i18n = '{\"mutated\":true}', "
          "superseded_by_id = '01ARZ3NDEKTSV4RRFFQ69G5004', "
          'superseded_at = 200 '
          "WHERE id = '01ARZ3NDEKTSV4RRFFQ69G5001'",
        );
      } on pg.ServerException catch (e) {
        rejectedBusinessUpdate = e.message.contains(
          'ERR_TEMPORAL_UPDATE_FORBIDDEN',
        );
        await tx.execute('ROLLBACK TO SAVEPOINT sp_update');
      }
      if (!rejectedBusinessUpdate) {
        throw StateError(
          'PostgreSQL failed to reject temporal business UPDATE',
        );
      }
      await tx.execute(
        'UPDATE ref_jurisdiction '
        "SET superseded_by_id = '01ARZ3NDEKTSV4RRFFQ69G5004', "
        'superseded_at = 200 '
        "WHERE id = '01ARZ3NDEKTSV4RRFFQ69G5001'",
      );
      await tx.execute(
        'INSERT INTO ref_jurisdiction '
        '(id, valid_from, valid_to, recorded_at, superseded_by_id, '
        'superseded_at, created_at, parent_id, kind, code, path, name_i18n) '
        "VALUES ('01ARZ3NDEKTSV4RRFFQ69G5004', '2026-01-01', NULL, 200, "
        "NULL, NULL, 200, NULL, 'country', 'XX', 'XX', '{}')",
      );
    });
  } finally {
    await db.close();
  }
}

/// Provisions and disposes a temporary PostgreSQL database for schema parity
/// verification. Fails closed (throws) when PostgreSQL is unreachable or
/// authentication fails.
Future<({PostgresConnection connection, Future<void> Function() dispose})>
openDisposablePostgresParityDb({
  required String host,
  required int port,
  required String username,
  required String password,
  String adminDatabase = 'axioma_data_test',
}) async {
  const settings = pg.ConnectionSettings(sslMode: pg.SslMode.disable);
  final admin = await pg.Connection.open(
    pg.Endpoint(
      host: host,
      port: port,
      database: adminDatabase,
      username: username,
      password: password,
    ),
    settings: settings,
  );
  final suffix = '${pid}_${DateTime.now().microsecondsSinceEpoch}';
  final dbName = 'axioma_parity_$suffix';
  final roleName = '${dbName}_runtime';
  try {
    await admin.execute('CREATE DATABASE "$dbName"');
    await admin.execute('CREATE ROLE "$roleName" NOLOGIN');
    final setup = await pg.Connection.open(
      pg.Endpoint(
        host: host,
        port: port,
        database: dbName,
        username: username,
        password: password,
      ),
      settings: settings,
    );
    try {
      await setup.execute(
        'GRANT USAGE, CREATE ON SCHEMA public TO "$roleName"',
      );
      await setup.execute(
        'ALTER DEFAULT PRIVILEGES GRANT SELECT, INSERT, UPDATE, DELETE, '
        'REFERENCES ON TABLES TO "$roleName"',
      );
    } finally {
      await setup.close();
    }
    return (
      connection: PostgresConnection(
        host: host,
        port: port,
        database: dbName,
        username: username,
        password: password,
        requireTls: false,
        manageSchema: true,
        runtimeRole: roleName,
      ),
      dispose: () async {
        try {
          await admin.execute('DROP DATABASE IF EXISTS "$dbName"');
          await admin.execute('DROP ROLE IF EXISTS "$roleName"');
        } finally {
          await admin.close();
        }
      },
    );
  } catch (_) {
    await admin.close();
    rethrow;
  }
}

Future<_ExecutorLease> _connect(DataConnection options) async {
  return switch (options) {
    MemoryConnection() => _ExecutorLease(
      NativeDatabase.memory(
        setup: _DataDialect.configureSqlite,
      ).interceptWith(_SqliteStrictInterceptor()),
      () async {},
    ),

    SqliteFileConnection(:final path) => _file(path),

    PostgresConnection() => await _openPostgresLease(options),
  };
}

Future<_ExecutorLease> _openPostgresLease(PostgresConnection options) async {
  final session = await pg.Connection.open(
    pg.Endpoint(
      host: options.host,
      port: options.port,
      database: options.database,
      username: options.username,
      password: options.password,
    ),
    settings: pg.ConnectionSettings(
      sslMode: options.requireTls ? pg.SslMode.require : pg.SslMode.disable,
    ),
  );
  return _ExecutorLease(
    PgDatabase.opened(
      session,
      enableMigrations: options.manageSchema,
    ).interceptWith(_PgPrologueInterceptor(session)),
    session.close,
  );
}

String _appendSqliteStrict(String statement) {
  final trimmed = statement.trimRight();
  final hasSemi = trimmed.endsWith(';');
  final body = hasSemi
      ? trimmed.substring(0, trimmed.length - 1).trimRight()
      : trimmed;
  if (!RegExp(r'^CREATE\s+TABLE\b', caseSensitive: false).hasMatch(body)) {
    return statement;
  }
  if (RegExp(r'\bAS\s+SELECT\b', caseSensitive: false).hasMatch(body) ||
      RegExp(r'\bSTRICT\s*$', caseSensitive: false).hasMatch(body) ||
      RegExp(
        r'^CREATE\s+TABLE\s+(?:IF\s+NOT\s+EXISTS\s+)?"?sqlite_',
        caseSensitive: false,
      ).hasMatch(body)) {
    return statement;
  }
  return '$body STRICT${hasSemi ? ';' : ''}';
}

const _p02AdditiveColumns = <String, Set<String>>{
  'sync_authority': {'writer_epoch', 'high_water_effect_seq'},
  'fiscal_job': {'attempt_count'},
  'receipt_print_job': {'attempt_count'},
  'ai_pending_action': {'attempt_count'},
  'mode_migration_run': {'placement_epoch', 'pii_vault_bundle'},
  'authz_role': {'default_persona'},
};

String _sqlColumnDef(SchemaColumn col, {required bool postgres}) {
  const DdlPolicy().identifier(col.name);
  final sqlType = switch (col.type) {
    StorageType.text => 'TEXT',
    StorageType.int64 => postgres ? 'BIGINT' : 'INTEGER',
    StorageType.boolean => postgres ? 'BOOLEAN' : 'INTEGER',
    StorageType.blob => postgres ? 'BYTEA' : 'BLOB',
  };
  final nullClause = col.nullable ? ' NULL' : ' NOT NULL';
  final def = col.defaultValue;
  final defaultClause = def == null
      ? ''
      : switch (col.type) {
          StorageType.text =>
            " DEFAULT '${(def as String).replaceAll("'", "''")}'",
          StorageType.int64 => ' DEFAULT ${def as int}',
          StorageType.boolean =>
            postgres
                ? ' DEFAULT ${(def as bool) ? 'TRUE' : 'FALSE'}'
                : ' DEFAULT ${(def as bool) ? 1 : 0}',
          StorageType.blob => '',
        };
  return '"${col.name}" $sqlType$nullClause$defaultClause';
}

Future<bool> _executorHasTable(
  QueryExecutor executor,
  String tableName, {
  required bool postgres,
}) async {
  final rows = await executor.runSelect(
    postgres
        ? 'SELECT 1 FROM information_schema.tables '
              r'WHERE table_schema = current_schema() AND table_name = $1'
        : "SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = ?",
    [tableName],
  );
  return rows.isNotEmpty;
}

Future<Set<String>> _executorTableColumns(
  QueryExecutor executor,
  String tableName, {
  required bool postgres,
}) async {
  const DdlPolicy().identifier(tableName);
  if (postgres) {
    final rows = await executor.runSelect(
      'SELECT column_name FROM information_schema.columns '
      r'WHERE table_schema = current_schema() AND table_name = $1',
      [tableName],
    );
    return {for (final r in rows) r['column_name']! as String};
  }
  final rows = await executor.runSelect('PRAGMA table_info("$tableName")', []);
  return {for (final r in rows) r['name']! as String};
}

/// Ensures pre-existing (`BASE_SHA`) databases receive additive P0.2 schema
/// tables/columns (`sys_runtime_lineage`, `sync_authority.writer_epoch`,
/// `*_job.attempt_count`, `mode_migration_run.placement_epoch`,
/// `authz_role.default_persona`) before `beforeOpen` validates/protects them.
Future<void> _ensureP02AdditiveSchema(
  StorageDatabase db,
  QueryExecutor executor,
  OpeningDetails details, {
  required bool postgres,
}) async {
  if (details.versionBefore == null || !db.manageSchema) return;
  final planned = details.hadUpgrade
      ? db.plan.upgrades(details.versionBefore!, details.versionNow)
      : const <SchemaChange>[];
  final plannedTables = <String>{
    for (final change in planned)
      if (change is CreateTable) change.table.name,
  };
  final plannedColumns = <String>{
    for (final change in planned)
      if (change is AddColumn) '${change.table}.${change.column.name}',
  };

  if (db._catalog.containsKey('sys_runtime_lineage') &&
      !plannedTables.contains('sys_runtime_lineage') &&
      !await _executorHasTable(
        executor,
        'sys_runtime_lineage',
        postgres: postgres,
      )) {
    final def = db._catalog['sys_runtime_lineage']!.definition;
    const sqliteFkClause =
        'CONSTRAINT "sys_runtime_lineage_fk_0" FOREIGN KEY ("org_id") '
        'REFERENCES "core_organization" ("id")';
    final colDefs = [
      for (final col in def.columns) _sqlColumnDef(col, postgres: postgres),
      'PRIMARY KEY ("id")',
      'UNIQUE ("org_id", "id")',
      if (!postgres) sqliteFkClause,
    ].join(', ');
    await executor.runCustom(
      'CREATE TABLE IF NOT EXISTS "sys_runtime_lineage" ($colDefs)'
      '${postgres ? '' : ' STRICT'}',
      const [],
    );
    await executor.runCustom(
      'CREATE UNIQUE INDEX IF NOT EXISTS "sys_runtime_lineage_org_idx" '
      'ON "sys_runtime_lineage" ("org_id")',
      const [],
    );
  }

  for (final entry in _p02AdditiveColumns.entries) {
    final tableName = entry.key;
    final schemaTable = db._catalog[tableName]?.definition;
    if (schemaTable == null) continue;
    if (!await _executorHasTable(executor, tableName, postgres: postgres)) {
      continue;
    }
    final existingCols = await _executorTableColumns(
      executor,
      tableName,
      postgres: postgres,
    );
    for (final col in schemaTable.columns) {
      if (!entry.value.contains(col.name)) continue;
      if (existingCols.contains(col.name)) continue;
      if (plannedColumns.contains('$tableName.${col.name}')) continue;
      await executor.runCustom(
        'ALTER TABLE "$tableName" ADD COLUMN '
        '${_sqlColumnDef(col, postgres: postgres)}',
        const [],
      );
    }
  }
}

String _makeIndexIdempotent(String sql) {
  if (RegExp(r'\bIF\s+NOT\s+EXISTS\b', caseSensitive: false).hasMatch(sql)) {
    return sql;
  }
  return sql.replaceFirstMapped(
    RegExp(r'^(CREATE\s+(?:UNIQUE\s+)?INDEX)\s+', caseSensitive: false),
    (m) => '${m[1]} IF NOT EXISTS ',
  );
}

String _makeTriggerIdempotent(String sql) {
  if (RegExp(r'\bIF\s+NOT\s+EXISTS\b', caseSensitive: false).hasMatch(sql)) {
    return sql;
  }
  return sql.replaceFirstMapped(
    RegExp(r'^(CREATE\s+TRIGGER)\s+', caseSensitive: false),
    (m) => '${m[1]} IF NOT EXISTS ',
  );
}

String _makeViewIdempotent(String sql) {
  if (RegExp(r'\bIF\s+NOT\s+EXISTS\b', caseSensitive: false).hasMatch(sql)) {
    return sql;
  }
  return sql.replaceFirstMapped(
    RegExp(
      r'^(CREATE\s+(?:TEMP(?:ORARY)?\s+)?VIEW)\s+',
      caseSensitive: false,
    ),
    (m) => '${m[1]} IF NOT EXISTS ',
  );
}

/// Rebuilds pre-existing (`BASE_SHA`) SQLite tables that lack `STRICT` (or
/// bitemporal sentinel-free constraints/triggers) into `STRICT` tables while
/// preserving all rows, indexes, foreign keys, and protection triggers.
Future<void> _ensureSqliteStrictTables(
  StorageDatabase db,
  QueryExecutor executor,
  OpeningDetails details,
) async {
  if (details.versionBefore == null || !db.manageSchema) return;
  final masterTables = await executor.runSelect(
    'SELECT name, sql FROM sqlite_master '
    "WHERE type = 'table' AND name NOT LIKE 'sqlite_%' "
    'ORDER BY name',
    const [],
  );
  final tablesToRebuild = <String>[];
  for (final row in masterTables) {
    final name = row['name']! as String;
    final sql = row['sql'] as String? ?? '';
    final entry = db._catalog[name];
    if (entry == null) continue;
    final hasStrict = RegExp(
      r'\bSTRICT\s*$',
      caseSensitive: false,
    ).hasMatch(sql.trimRight());
    final def = entry.definition;
    final needsTemporalConstraints =
        def.temporalKey.isNotEmpty &&
        !sql.contains('DEFERRABLE INITIALLY DEFERRED');
    final needsFinanceLineUpgrade =
        name == 'fin_journal_line' &&
        def.columns.any((c) => c.name == 'is_red_storno') &&
        sql.contains('CHECK (amount_minor > 0 AND base_amount_minor > 0)');
    final needsFinanceEntryUpgrade =
        name == 'fin_journal_entry' &&
        def.columns.any((c) => c.name == 'book_code') &&
        !sql.contains('UNIQUE ("org_id", "id", "book_code")');
    if (!hasStrict ||
        needsTemporalConstraints ||
        needsFinanceLineUpgrade ||
        needsFinanceEntryUpgrade) {
      tablesToRebuild.add(name);
    }
  }

  if (tablesToRebuild.isNotEmpty) {
    final rebuildSet = tablesToRebuild.toSet();
    final savedIndexes = <String, List<String>>{};
    for (final row in await executor.runSelect(
      'SELECT tbl_name, sql FROM sqlite_master '
      "WHERE type = 'index' AND sql IS NOT NULL "
      'ORDER BY tbl_name, name',
      const [],
    )) {
      final tbl = row['tbl_name']! as String;
      if (!rebuildSet.contains(tbl)) continue;
      savedIndexes.putIfAbsent(tbl, () => []).add(row['sql']! as String);
    }
    // Snapshot EVERY trigger and view in the database (ordered by rowid for
    // views so nested view dependencies recreate cleanly) so SQLite's
    // `ALTER TABLE ... RENAME TO` validation with `legacy_alter_table = OFF`
    // never fails on a temporarily dropped target table.
    final allSavedTriggers = <(String name, String tbl, String sql)>[];
    for (final row in await executor.runSelect(
      'SELECT name, tbl_name, sql FROM sqlite_master '
      "WHERE type = 'trigger' AND sql IS NOT NULL "
      'ORDER BY tbl_name, name',
      const [],
    )) {
      allSavedTriggers.add((
        row['name']! as String,
        row['tbl_name']! as String,
        row['sql']! as String,
      ));
    }
    final allSavedViews = <(String name, String sql)>[];
    for (final row in await executor.runSelect(
      'SELECT name, sql FROM sqlite_master '
      "WHERE type = 'view' AND sql IS NOT NULL "
      'ORDER BY rowid',
      const [],
    )) {
      allSavedViews.add((row['name']! as String, row['sql']! as String));
    }

    await executor.runCustom('PRAGMA foreign_keys = OFF', const []);
    await executor.runCustom('PRAGMA legacy_alter_table = OFF', const []);
    try {
      await executor.runCustom('BEGIN IMMEDIATE', const []);
      try {
        for (final (trgName, _, _) in allSavedTriggers) {
          await executor.runCustom(
            'DROP TRIGGER IF EXISTS "${trgName.replaceAll('"', '""')}"',
            const [],
          );
        }
        for (final (viewName, _) in allSavedViews.reversed) {
          await executor.runCustom(
            'DROP VIEW IF EXISTS "${viewName.replaceAll('"', '""')}"',
            const [],
          );
        }
        for (final tableName in tablesToRebuild) {
          const DdlPolicy().identifier(tableName);
          final schemaTable = db._catalog[tableName]!.definition;
          final existingCols = await _executorTableColumns(
            executor,
            tableName,
            postgres: false,
          );
          final tmpName = '__p02_strict_$tableName';
          final extDialect = _ExtDialect(db);
          final extCols = <String>[
            for (final extIdx in schemaTable.extIndexes)
              () {
                final isInt = const {
                  ExtValueType.int,
                  ExtValueType.money,
                  ExtValueType.bool,
                }.contains(extIdx.type);
                final sqlType = isInt ? 'INTEGER' : 'TEXT';
                final expr = extDialect.expression(extIdx);
                return '"${extIdx.columnName}" $sqlType '
                    'GENERATED ALWAYS AS ($expr) STORED';
              }(),
          ];
          final pkCols = schemaTable.primaryKey.map((c) => '"$c"').join(', ');
          final parts = <String>[
            for (final col in schemaTable.columns)
              _sqlColumnDef(col, postgres: false),
            ...extCols,
            'PRIMARY KEY ($pkCols)',
            ...db._dialectAdapter.constraints(schemaTable),
          ];
          await executor.runCustom('DROP TABLE IF EXISTS "$tmpName"', const []);
          await executor.runCustom(
            'CREATE TABLE "$tmpName" (${parts.join(', ')}) STRICT',
            const [],
          );
          final copyCols = <String>[];
          final selectCols = <String>[];
          for (final col in schemaTable.columns) {
            if (!existingCols.contains(col.name)) continue;
            copyCols.add('"${col.name}"');
            if (tableName == 'fin_journal_entry' &&
                col.name == 'posting_period' &&
                existingCols.contains('occurred_on')) {
              selectCols.add(
                'CASE WHEN "posting_period" = \'\' '
                'THEN substr("occurred_on", 1, 7) '
                'ELSE "posting_period" END',
              );
            } else if (tableName == 'fin_journal_line' &&
                col.name == 'line_no' &&
                existingCols.contains('org_id') &&
                existingCols.contains('entry_id')) {
              selectCols.add(
                'CASE WHEN EXISTS ( '
                'SELECT 1 FROM "$tableName" AS __l0 '
                'WHERE __l0."org_id" = "$tableName"."org_id" '
                'AND __l0."entry_id" = "$tableName"."entry_id" '
                'AND __l0."line_no" = 0 '
                ') THEN "line_no" + 1 ELSE "line_no" END',
              );
            } else {
              selectCols.add('"${col.name}"');
            }
          }
          if (copyCols.isNotEmpty) {
            await executor.runCustom(
              'INSERT INTO "$tmpName" (${copyCols.join(', ')}) '
              'SELECT ${selectCols.join(', ')} FROM "$tableName"',
              const [],
            );
          }
          await executor.runCustom('DROP TABLE "$tableName"', const []);
          await executor.runCustom(
            'ALTER TABLE "$tmpName" RENAME TO "$tableName"',
            const [],
          );
          final declaredIndexNames = {
            for (final idx in schemaTable.indexes) idx.name,
          };
          for (final idxSql in savedIndexes[tableName] ?? const <String>[]) {
            if (tableName == 'fin_journal_entry' &&
                !declaredIndexNames.contains('fin_entry_reversal') &&
                idxSql.contains('fin_entry_reversal')) {
              continue;
            }
            await executor.runCustom(_makeIndexIdempotent(idxSql), const []);
          }
          for (final index in schemaTable.indexes) {
            final whereClause = index.whereIsNull != null
                ? ' WHERE "${index.whereIsNull!}" IS NULL'
                : index.whereClause != null
                ? ' WHERE ${index.whereClause}'
                : '';
            await executor.runCustom(
              'CREATE ${index.unique ? 'UNIQUE ' : ''}INDEX IF NOT EXISTS '
              '"${index.name}" ON "$tableName" '
              '(${index.columns.map((c) => '"$c"').join(', ')})$whereClause',
              const [],
            );
          }
          for (final extIdx in schemaTable.extIndexes) {
            await executor.runCustom(
              'CREATE INDEX IF NOT EXISTS "${extIdx.indexName}" '
              'ON "$tableName" ("${extIdx.columnName}")',
              const [],
            );
          }
          if (schemaTable.temporalKey.isNotEmpty) {
            final keys = schemaTable.temporalKey.map((k) => '"$k"').join(', ');
            await executor.runCustom(
              'CREATE INDEX IF NOT EXISTS "${tableName}_key_valid" '
              'ON "$tableName" ($keys, "valid_from")',
              const [],
            );
            await executor.runCustom(
              'CREATE INDEX IF NOT EXISTS "${tableName}_current" '
              'ON "$tableName" ($keys, "valid_from") '
              'WHERE superseded_by_id IS NULL',
              const [],
            );
          }
        }
        // Recreate saved views (in creation order) before triggers so any
        // INSTEAD OF view triggers find their target views intact, then
        // recreate canonical bitemporal triggers and all saved triggers once
        // every rebuilt table is back under its final name.
        for (final (_, viewSql) in allSavedViews) {
          await executor.runCustom(_makeViewIdempotent(viewSql), const []);
        }
        final canonicalTemporalTriggers = <String>{};
        for (final tableName in tablesToRebuild) {
          final schemaTable = db._catalog[tableName]!.definition;
          if (schemaTable.temporalKey.isEmpty) continue;
          canonicalTemporalTriggers.addAll([
            'trg_${tableName}_no_overlap',
            'trg_${tableName}_supersede_only',
          ]);
          await executor.runCustom(
            const DdlPolicy().sqliteTemporalNoOverlapTriggerSql(schemaTable),
            const [],
          );
          await executor.runCustom(
            const DdlPolicy().sqliteTemporalSupersedeOnlyTriggerSql(
              schemaTable,
            ),
            const [],
          );
        }
        for (final (trgName, _, trgSql) in allSavedTriggers) {
          if (canonicalTemporalTriggers.contains(trgName)) continue;
          await executor.runCustom(_makeTriggerIdempotent(trgSql), const []);
        }
        final fkViolations = await executor.runSelect(
          'PRAGMA foreign_key_check',
          const [],
        );
        if (fkViolations.isNotEmpty) {
          throw StateError(
            'STRICT table upgrade violated foreign keys: $fkViolations',
          );
        }
        await executor.runCustom('COMMIT', const []);
      } catch (_) {
        await executor.runCustom('ROLLBACK', const []);
        rethrow;
      }
    } finally {
      await executor.runCustom('PRAGMA foreign_keys = ON', const []);
    }
  }

  // Ensure canonical bitemporal triggers exist even if tables already had
  // STRICT without triggers.
  for (final entry in db._catalog.values) {
    final schemaTable = entry.definition;
    if (schemaTable.temporalKey.isEmpty) continue;
    await executor.runCustom(
      const DdlPolicy().sqliteTemporalNoOverlapTriggerSql(schemaTable),
      const [],
    );
    await executor.runCustom(
      const DdlPolicy().sqliteTemporalSupersedeOnlyTriggerSql(schemaTable),
      const [],
    );
  }
}

final class _P02MigrationUser implements QueryExecutorUser {
  _P02MigrationUser(
    this._inner,
    this._interceptor, {
    required this.postgres,
  });
  final QueryExecutorUser _inner;
  final QueryInterceptor _interceptor;
  final bool postgres;

  @override
  int get schemaVersion => _inner.schemaVersion;

  @override
  Future<void> beforeOpen(
    QueryExecutor executor,
    OpeningDetails details,
  ) async {
    final intercepted = executor.interceptWith(_interceptor);
    await executor.ensureOpen(_inner);
    if (_inner case final StorageDatabase storage) {
      await _ensureP02AdditiveSchema(
        storage,
        intercepted,
        details,
        postgres: postgres,
      );
    }
    await _inner.beforeOpen(intercepted, details);
    if (!postgres) {
      if (_inner case final StorageDatabase storage) {
        await _ensureSqliteStrictTables(storage, intercepted, details);
      }
    }
  }
}

final class _SqliteStrictInterceptor extends QueryInterceptor {
  @override
  Future<bool> ensureOpen(QueryExecutor executor, QueryExecutorUser user) =>
      executor.ensureOpen(
        user is _P02MigrationUser
            ? user
            : _P02MigrationUser(user, this, postgres: false),
      );

  @override
  Future<void> runCustom(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) => executor.runCustom(_appendSqliteStrict(statement), args);
}

final class _PgPrologueInterceptor extends QueryInterceptor {
  _PgPrologueInterceptor(this._session);

  final pg.Connection _session;

  @override
  Future<bool> ensureOpen(
    QueryExecutor executor,
    QueryExecutorUser user,
  ) => executor.ensureOpen(
    user is _P02MigrationUser
        ? user
        : _P02MigrationUser(user, this, postgres: true),
  );

  @override
  Future<List<Map<String, Object?>>> runSelect(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) async {
    if (statement == r"SELECT set_config('axioma.org_id', $1, true)" &&
        args.length == 1 &&
        args.single is String) {
      final orgId = args.single! as String;
      final ambient = PgTransactionPrologue.currentContext;
      final ctx = (ambient != null && ambient.orgId == orgId)
          ? ambient
          : PgTransactionContext(
              tenantId: orgId,
              orgId: orgId,
              actorId: 'sys:host',
              activePersona: 'system_worker',
              isWrite: true,
            );
      final result = await _session.execute(
        PgTransactionPrologue.singleRttSql(ctx),
        queryMode: pg.QueryMode.simple,
      );
      return [for (final row in result) row.toColumnMap()];
    }
    if (statement == r"SELECT set_config('axioma.user_id', $1, true)" &&
        args.length == 1 &&
        args.single is String) {
      return executor.runSelect(
        r"SELECT set_config('axioma.actor_id', $1, true), "
        r"set_config('axioma.user_id', $1, true)",
        args,
      );
    }
    return executor.runSelect(statement, args);
  }
}

Future<_ExecutorLease> _file(
  String path, {
  void Function(sqlite.Database)? setup,
}) async {
  final file = File(path).absolute;
  await file.parent.create(recursive: true);
  final canonical = file.existsSync()
      ? await file.resolveSymbolicLinks()
      : '${await file.parent.resolveSymbolicLinks()}/${file.uri.pathSegments.last}';
  if (FileSystemEntity.isLinkSync(file.path) && !file.existsSync()) {
    throw StateError('Dangling database symlink');
  }
  await rejectNetworkFileSystem(canonical);
  if (!_lockedFiles.add(canonical)) {
    throw StateError('Database already open in this process');
  }
  RandomAccessFile? lock;
  try {
    lock = await File('$canonical.instance-lock').open(mode: FileMode.append);
    await lock.lock();
    final held = lock;
    return _ExecutorLease(
      NativeDatabase(
        File(canonical),
        setup: setup ?? _DataDialect.configureSqlite,
      ).interceptWith(_SqliteStrictInterceptor()),
      () async {
        try {
          await held.unlock();
        } finally {
          await held.close();
          _lockedFiles.remove(canonical);
        }
      },
    );
  } catch (_) {
    await lock?.close();
    _lockedFiles.remove(canonical);
    rethrow;
  }
}

/// Uses the actual mount containing the canonical path; unknown probes fail
/// closed.
Future<void> rejectNetworkFileSystem(String path, {String? mountInfo}) async {
  final mounts = mountInfo ?? await File('/proc/self/mountinfo').readAsString();
  String? selectedType;
  var longest = -1;
  for (final line in mounts.split('\n')) {
    final halves = line.split(' - ');
    if (halves.length != 2) continue;
    final fields = halves.first.split(' ');
    if (fields.length < 5) continue;
    final mount = fields[4].replaceAll(r'\040', ' ');
    if ((mount == '/' || path == mount || path.startsWith('$mount/')) &&
        mount.length > longest) {
      selectedType = halves.last.split(' ').first;
      longest = mount.length;
    }
  }
  if (selectedType == null) {
    throw StateError('Filesystem type cannot be verified');
  }
  if ({
    'nfs',
    'nfs4',
    'cifs',
    'smb3',
    '9p',
    'fuse.sshfs',
  }.contains(selectedType)) {
    throw StateError('SQLite requires a local filesystem');
  }
}
