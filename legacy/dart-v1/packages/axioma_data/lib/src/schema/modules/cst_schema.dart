import 'dart:async';
import 'dart:collection';

import 'package:axioma_data/src/schema/schema_module.dart';
import 'package:postgres/postgres.dart' as pg;
import 'package:sqlite3/sqlite3.dart' as sqlite;

/// Zero-DDL custom entity and studio metadata schema (`cst_*`, `studio_*`).
final class CstSchemaModule extends SchemaModule {
  /// Declares the 8 tenant-scoped Zero-DDL constructor and Studio tables.
  const CstSchemaModule({this.installAt});

  /// Optional host schema version for forward-installing CST tables on an
  /// existing database.
  final int? installAt;

  @override
  String get key => 'cst';

  @override
  List<String> get dependencies => const ['core'];

  @override
  Set<String> get prefixes => const {'cst_', 'studio_'};

  @override
  List<SchemaMigration> get migrations => installAt == null
      ? const []
      : [
          SchemaMigration(
            schemaVersion: installAt!,
            moduleVersion: 1,
            changes: tables.map(CreateTable.new),
          ),
        ];

  @override
  List<SchemaTable> get tables => _tables;

  static final SchemaReference _orgRef = SchemaReference(
    table: 'core_organization',
    columns: ['org_id'],
    targetColumns: ['id'],
  );

  static final List<SchemaTable> _tables = List.unmodifiable([
    SchemaTable(
      name: 'cst_entity_defs',
      tenant: true,
      columns: const [
        SchemaColumn('id', StorageType.text),
        SchemaColumn('org_id', StorageType.text),
        SchemaColumn('entity_key', StorageType.text),
        SchemaColumn('title', StorageType.text),
        SchemaColumn('schema_json', StorageType.text),
        SchemaColumn('version', StorageType.int64, defaultValue: 1),
        SchemaColumn('is_active', StorageType.boolean, defaultValue: true),
        SchemaColumn('created_at', StorageType.int64),
        SchemaColumn('updated_at', StorageType.int64),
      ],
      references: [_orgRef],
      indexes: [
        SchemaIndex('cst_entity_defs_key_uq', [
          'org_id',
          'entity_key',
        ], unique: true),
      ],
    ),
    SchemaTable(
      name: 'cst_records',
      tenant: true,
      columns: const [
        SchemaColumn('id', StorageType.text),
        SchemaColumn('org_id', StorageType.text),
        SchemaColumn('entity_def_id', StorageType.text),
        SchemaColumn('record_number', StorageType.text, nullable: true),
        SchemaColumn('status', StorageType.text),
        SchemaColumn('is_sandbox', StorageType.boolean, defaultValue: false),
        SchemaColumn('data_json', StorageType.text),
        SchemaColumn('created_at', StorageType.int64),
        SchemaColumn('updated_at', StorageType.int64),
      ],
      references: [
        _orgRef,
        SchemaReference(
          table: 'cst_entity_defs',
          columns: ['org_id', 'entity_def_id'],
          targetColumns: ['org_id', 'id'],
        ),
      ],
      indexes: [
        SchemaIndex('cst_records_entity_sandbox_idx', [
          'org_id',
          'entity_def_id',
          'is_sandbox',
          'id',
        ]),
      ],
    ),
    SchemaTable(
      name: 'cst_lines',
      tenant: true,
      columns: const [
        SchemaColumn('id', StorageType.text),
        SchemaColumn('org_id', StorageType.text),
        SchemaColumn('record_id', StorageType.text),
        SchemaColumn('line_no', StorageType.int64),
        SchemaColumn('data_json', StorageType.text),
        SchemaColumn('created_at', StorageType.int64),
      ],
      references: [
        _orgRef,
        SchemaReference(
          table: 'cst_records',
          columns: ['org_id', 'record_id'],
          targetColumns: ['org_id', 'id'],
        ),
      ],
      indexes: [
        SchemaIndex('cst_lines_record_line_uq', [
          'org_id',
          'record_id',
          'line_no',
        ], unique: true),
      ],
    ),
    SchemaTable(
      name: 'cst_reg_movements',
      tenant: true,
      columns: const [
        SchemaColumn('id', StorageType.text),
        SchemaColumn('org_id', StorageType.text),
        SchemaColumn('record_id', StorageType.text),
        SchemaColumn('register_key', StorageType.text),
        SchemaColumn('direction', StorageType.text),
        SchemaColumn('amount_minor', StorageType.int64),
        SchemaColumn('qty_micro', StorageType.int64, defaultValue: 0),
        SchemaColumn('occurred_on', StorageType.text),
        SchemaColumn('is_sandbox', StorageType.boolean, defaultValue: false),
        SchemaColumn('payload_json', StorageType.text),
        SchemaColumn('created_at', StorageType.int64),
      ],
      references: [
        _orgRef,
        SchemaReference(
          table: 'cst_records',
          columns: ['org_id', 'record_id'],
          targetColumns: ['org_id', 'id'],
        ),
      ],
      indexes: [
        SchemaIndex('cst_reg_movements_reg_idx', [
          'org_id',
          'register_key',
          'is_sandbox',
          'occurred_on',
        ]),
      ],
    ),
    SchemaTable(
      name: 'cst_ref_edges',
      tenant: true,
      columns: const [
        SchemaColumn('id', StorageType.text),
        SchemaColumn('org_id', StorageType.text),
        SchemaColumn('source_record_id', StorageType.text),
        SchemaColumn('target_record_id', StorageType.text),
        SchemaColumn('edge_kind', StorageType.text),
        SchemaColumn('created_at', StorageType.int64),
      ],
      references: [
        _orgRef,
        SchemaReference(
          table: 'cst_records',
          columns: ['org_id', 'source_record_id'],
          targetColumns: ['org_id', 'id'],
        ),
        SchemaReference(
          table: 'cst_records',
          columns: ['org_id', 'target_record_id'],
          targetColumns: ['org_id', 'id'],
        ),
      ],
      indexes: [
        SchemaIndex('cst_ref_edges_src_idx', [
          'org_id',
          'source_record_id',
          'edge_kind',
        ]),
        SchemaIndex('cst_ref_edges_tgt_idx', [
          'org_id',
          'target_record_id',
          'edge_kind',
        ]),
      ],
    ),
    SchemaTable(
      name: 'studio_packages',
      tenant: true,
      columns: const [
        SchemaColumn('id', StorageType.text),
        SchemaColumn('org_id', StorageType.text),
        SchemaColumn('package_key', StorageType.text),
        SchemaColumn('title', StorageType.text),
        SchemaColumn('status', StorageType.text),
        SchemaColumn('active_revision_id', StorageType.text, nullable: true),
        SchemaColumn('created_at', StorageType.int64),
        SchemaColumn('updated_at', StorageType.int64),
      ],
      references: [_orgRef],
      indexes: [
        SchemaIndex('studio_packages_key_uq', [
          'org_id',
          'package_key',
        ], unique: true),
      ],
    ),
    SchemaTable(
      name: 'studio_revisions',
      tenant: true,
      columns: const [
        SchemaColumn('id', StorageType.text),
        SchemaColumn('org_id', StorageType.text),
        SchemaColumn('package_id', StorageType.text),
        SchemaColumn('revision_no', StorageType.int64),
        SchemaColumn('ir_bundle_json', StorageType.text),
        SchemaColumn('bundle_sha256', StorageType.text),
        SchemaColumn('published_at', StorageType.int64, nullable: true),
        SchemaColumn('created_at', StorageType.int64),
      ],
      references: [
        _orgRef,
        SchemaReference(
          table: 'studio_packages',
          columns: ['org_id', 'package_id'],
          targetColumns: ['org_id', 'id'],
        ),
      ],
      indexes: [
        SchemaIndex('studio_revisions_pkg_rev_uq', [
          'org_id',
          'package_id',
          'revision_no',
        ], unique: true),
      ],
    ),
    SchemaTable(
      name: 'studio_index_jobs',
      tenant: true,
      columns: const [
        SchemaColumn('id', StorageType.text),
        SchemaColumn('org_id', StorageType.text),
        SchemaColumn('entity_def_id', StorageType.text),
        SchemaColumn('index_name', StorageType.text),
        SchemaColumn('field_path', StorageType.text),
        SchemaColumn('value_type', StorageType.text),
        SchemaColumn('state', StorageType.text),
        SchemaColumn('ddl_sql', StorageType.text),
        SchemaColumn('error_detail', StorageType.text, nullable: true),
        SchemaColumn('created_at', StorageType.int64),
        SchemaColumn('updated_at', StorageType.int64),
      ],
      references: [
        _orgRef,
        SchemaReference(
          table: 'cst_entity_defs',
          columns: ['org_id', 'entity_def_id'],
          targetColumns: ['org_id', 'id'],
        ),
      ],
      indexes: [
        SchemaIndex('studio_index_jobs_name_uq', [
          'org_id',
          'index_name',
        ], unique: true),
        SchemaIndex('studio_index_jobs_global_name_uq', [
          'index_name',
        ], unique: true),
        SchemaIndex('studio_index_jobs_state_idx', [
          'org_id',
          'state',
          'created_at',
        ]),
      ],
    ),
  ]);
}

/// Validated specification for a partial JSON index on `cst_records`.
final class StudioIndexSpec {
  /// Validates identifiers, JSON path segments, and scalar type before DDL
  /// generation.
  StudioIndexSpec({
    required this.indexName,
    required this.entityDefId,
    required this.fieldPath,
    this.valueType = StorageType.text,
    this.unique = false,
  }) {
    if (indexName.length > 63 ||
        !RegExp(r'^(cst_idx_|studio_idx_)[a-z0-9_]+$').hasMatch(indexName)) {
      throw ArgumentError.value(
        indexName,
        'indexName',
        'Index name must use cst_idx_ or studio_idx_ prefix (<= 63 chars)',
      );
    }
    if (!RegExp(r'^[A-Za-z0-9_-]{1,64}$').hasMatch(entityDefId)) {
      throw ArgumentError.value(
        entityDefId,
        'entityDefId',
        'Unsafe entityDefId',
      );
    }
    if (!RegExp(
      r'^[a-zA-Z_][a-zA-Z0-9_]*(\.[a-zA-Z_][a-zA-Z0-9_]*)*$',
    ).hasMatch(fieldPath)) {
      throw ArgumentError.value(
        fieldPath,
        'fieldPath',
        'Unsafe JSON field path',
      );
    }
    if (valueType == StorageType.blob) {
      throw ArgumentError.value(
        valueType,
        'valueType',
        'Blob JSON fields cannot be indexed',
      );
    }
  }

  /// Partial index name (`cst_idx_*` or `studio_idx_*`).
  final String indexName;

  /// Target `cst_entity_defs.id` scoping the partial index predicate.
  final String entityDefId;

  /// Dot-separated JSON field path inside `cst_records.data_json`.
  final String fieldPath;

  /// Typed expression cast (`text`, `int64`, `boolean`).
  final StorageType valueType;

  /// Whether uniqueness is enforced per `(org_id, entity_def_id, field)`.
  final bool unique;
}

final class _InProcessIndexLock {
  bool _locked = false;
  final Queue<Completer<void>> _waiters = Queue<Completer<void>>();

  bool get isIdle => !_locked && _waiters.isEmpty;

  Future<void> acquire(Duration timeout, String indexName) async {
    if (!_locked) {
      _locked = true;
      return;
    }
    final waiter = Completer<void>();
    _waiters.addLast(waiter);
    try {
      await waiter.future.timeout(timeout);
    } on TimeoutException {
      if (!_waiters.remove(waiter)) {
        // Ownership was transferred right as the timeout fired; hand it off
        // cleanly before failing so queued waiters are never stranded.
        release();
      }
      throw StateError(
        'Studio index "$indexName" build is already in progress '
        '(in-process lock timeout after ${timeout.inMilliseconds}ms)',
      );
    }
  }

  void release() {
    while (_waiters.isNotEmpty) {
      final next = _waiters.removeFirst();
      if (!next.isCompleted) {
        next.complete();
        return;
      }
    }
    _locked = false;
  }
}

/// Safe planner and executor for partial JSON expression indexes on
/// `cst_records` across PostgreSQL 19 (`CREATE INDEX CONCURRENTLY` with
/// `SET lock_timeout = '2s'`) and SQLite (`json_extract`).
final class StudioIndexManager {
  /// Creates a Studio partial-index manager with a bounded PG lock timeout.
  const StudioIndexManager({
    this.lockTimeout = const Duration(seconds: 2),
  });

  /// Lock acquisition ceiling enforced before PG `CREATE INDEX CONCURRENTLY`.
  final Duration lockTimeout;

  /// Builds the PostgreSQL statements: `SET lock_timeout = '2s'` followed by
  /// `CREATE [UNIQUE] INDEX CONCURRENTLY ...`.
  List<String> buildPostgresStatements(StudioIndexSpec spec) {
    final segments = spec.fieldPath.split(',').join().split('.');
    final pgPath = '{${segments.join(',')}}';
    final rawExpr = "((\"data_json\"::jsonb) #>> '$pgPath')";
    final typedExpr = switch (spec.valueType) {
      StorageType.text => rawExpr,
      StorageType.int64 => '($rawExpr::bigint)',
      StorageType.boolean => '($rawExpr::boolean)',
      StorageType.blob => throw ArgumentError('Unsupported blob index'),
    };
    final timeoutLiteral = lockTimeout.inMilliseconds % 1000 == 0
        ? '${lockTimeout.inSeconds}s'
        : '${lockTimeout.inMilliseconds}ms';
    final uniqueSql = spec.unique ? 'UNIQUE ' : '';
    final createSql =
        'CREATE ${uniqueSql}INDEX CONCURRENTLY '
        '"${spec.indexName}" '
        'ON "cst_records" ("org_id", "entity_def_id", ($typedExpr)) '
        "WHERE \"entity_def_id\" = '${spec.entityDefId}'";
    return [
      "SET lock_timeout = '$timeoutLiteral'",
      createSql,
    ];
  }

  /// Builds the SQLite `CREATE [UNIQUE] INDEX IF NOT EXISTS` statement over
  /// `json_extract("data_json", '$.<fieldPath>')`.
  String buildSqliteStatement(StudioIndexSpec spec) {
    final uniqueSql = spec.unique ? 'UNIQUE ' : '';
    return 'CREATE ${uniqueSql}INDEX IF NOT EXISTS "${spec.indexName}" '
        'ON "cst_records" ("org_id", "entity_def_id", '
        "json_extract(\"data_json\", '\$.${spec.fieldPath}')) "
        "WHERE \"entity_def_id\" = '${spec.entityDefId}'";
  }

  /// Normalizes SQL keywords and whitespace outside single-quoted string
  /// literals while preserving exact character case inside `'...'` literals
  /// (critical for case-sensitive JSON paths and `entity_def_id` filters).
  static String _normalizeSqlPreservingLiterals(String sql) {
    final out = StringBuffer();
    var inSingleQuote = false;
    var lastWasSpace = true;
    for (var i = 0; i < sql.length; i++) {
      final ch = sql[i];
      if (inSingleQuote) {
        out.write(ch);
        if (ch == "'") {
          if (i + 1 < sql.length && sql[i + 1] == "'") {
            out.write("'");
            i++;
          } else {
            inSingleQuote = false;
          }
        }
        lastWasSpace = false;
        continue;
      }
      if (ch == "'") {
        inSingleQuote = true;
        out.write(ch);
        lastWasSpace = false;
        continue;
      }
      if (ch == ' ' || ch == '\t' || ch == '\n' || ch == '\r') {
        if (!lastWasSpace) {
          out.write(' ');
          lastWasSpace = true;
        }
        continue;
      }
      out.write(ch.toLowerCase());
      lastWasSpace = false;
    }
    return out.toString().trim();
  }

  static bool _postgresIndexMatchesSpec(
    String indexDef,
    StudioIndexSpec spec,
  ) {
    final normalized = _normalizeSqlPreservingLiterals(indexDef);
    final isUnique = normalized.startsWith('create unique index ');
    if (isUnique != spec.unique) return false;
    final segments = spec.fieldPath.split('.');
    final pgPath = '{${segments.join(',')}}';
    final entityFilter = spec.entityDefId;
    final matchesEntity =
        normalized.contains("entity_def_id = '$entityFilter'") ||
        normalized.contains('"entity_def_id" = \'$entityFilter\'');
    if (!normalized.contains('cst_records') ||
        !normalized.contains("#>> '$pgPath'") ||
        !matchesEntity) {
      return false;
    }
    return switch (spec.valueType) {
      StorageType.int64 => normalized.contains('::bigint'),
      StorageType.boolean => normalized.contains('::boolean'),
      StorageType.text =>
        !normalized.contains('::bigint') && !normalized.contains('::boolean'),
      StorageType.blob => false,
    };
  }

  static const String _advisoryLockKeyExpr =
      "hashtextextended('studio_index:' || "
      "COALESCE(current_schema(), 'public') || '.' || @name, 0)";

  static final Map<(int, String), _InProcessIndexLock> _inProcessLocks = {};

  Future<T> _withInProcessIndexLock<T>(
    pg.Session connection,
    String indexName,
    Future<T> Function() action,
  ) async {
    final lockKey = (identityHashCode(connection), indexName);
    final lock = _inProcessLocks.putIfAbsent(
      lockKey,
      _InProcessIndexLock.new,
    );
    try {
      await lock.acquire(lockTimeout, indexName);
    } on Object {
      if (lock.isIdle && identical(_inProcessLocks[lockKey], lock)) {
        _inProcessLocks.remove(lockKey);
      }
      rethrow;
    }
    try {
      return await action();
    } finally {
      lock.release();
      if (lock.isIdle && identical(_inProcessLocks[lockKey], lock)) {
        _inProcessLocks.remove(lockKey);
      }
    }
  }

  /// Executes `SET lock_timeout` and `CREATE INDEX CONCURRENTLY` on a direct
  /// (non-transactional) PostgreSQL session, serialized via both a
  /// per-connection in-process FIFO lock (covering concurrent calls sharing one
  /// [pg.Connection], where PostgreSQL advisory locks are re-entrant, without
  /// blocking independent connections or databases) and a session-level
  /// PostgreSQL advisory lock (covering separate sessions and processes) so
  /// concurrent Studio callers never race or mistake an in-flight build
  /// (`indisvalid = false`) for an abandoned index.
  /// Fails closed with [StateError] when an index named
  /// [StudioIndexSpec.indexName] already exists for a different entity, field
  /// path, type, or uniqueness specification.
  Future<void> executeOnPostgres(
    pg.Session directSession,
    StudioIndexSpec spec,
  ) async {
    if (directSession is pg.TxSession) {
      throw StateError(
        'CREATE INDEX CONCURRENTLY requires a direct non-transactional '
        'PostgreSQL session',
      );
    }
    if (directSession is pg.Pool) {
      return directSession.withConnection(
        (conn) => _withInProcessIndexLock(
          conn,
          spec.indexName,
          () => _executeOnDirectSession(conn, spec),
        ),
      );
    }
    return _withInProcessIndexLock(
      directSession,
      spec.indexName,
      () => _executeOnDirectSession(directSession, spec),
    );
  }

  Future<void> _executeOnDirectSession(
    pg.Session directSession,
    StudioIndexSpec spec,
  ) async {
    final statements = buildPostgresStatements(spec);
    await directSession.execute(statements.first);
    // Use non-blocking `pg_try_advisory_lock` polling instead of blocking
    // `pg_advisory_lock`: a blocked `pg_advisory_lock` holds an open virtual
    // transaction that deadlocks (40P01) against `CREATE INDEX CONCURRENTLY`'s
    // WaitForVirtualLocks phase on the lock holder.
    final waitWatch = Stopwatch()..start();
    var lockAcquired = false;
    while (!lockAcquired) {
      final lockResult = await directSession.execute(
        pg.Sql.named('SELECT pg_try_advisory_lock($_advisoryLockKeyExpr)'),
        parameters: {'name': spec.indexName},
      );
      if (lockResult.isNotEmpty && lockResult.first[0] == true) {
        lockAcquired = true;
        break;
      }
      if (waitWatch.elapsed >= lockTimeout) {
        throw StateError(
          'Studio index "${spec.indexName}" build is already in progress '
          '(advisory lock timeout after ${lockTimeout.inMilliseconds}ms)',
        );
      }
      final remaining = lockTimeout - waitWatch.elapsed;
      final backoff = remaining < const Duration(milliseconds: 25)
          ? remaining
          : const Duration(milliseconds: 25);
      if (backoff > Duration.zero) {
        await Future<void>.delayed(backoff);
      }
    }
    var succeeded = false;
    try {
      final existing = await directSession.execute(
        pg.Sql.named(
          'SELECT pg_get_indexdef(i.indexrelid) AS indexdef, i.indisvalid '
          'FROM pg_class c '
          'JOIN pg_namespace n ON n.oid = c.relnamespace '
          'JOIN pg_index i ON i.indexrelid = c.oid '
          'WHERE n.nspname = current_schema() AND c.relname = @name '
          "AND c.relkind IN ('i', 'I')",
        ),
        parameters: {'name': spec.indexName},
      );
      if (existing.isNotEmpty) {
        final indexDef = existing.first[0]! as String;
        final isValid = existing.first[1]! as bool;
        if (!_postgresIndexMatchesSpec(indexDef, spec)) {
          throw StateError(
            'Studio index "${spec.indexName}" already exists with an '
            'incompatible definition: $indexDef',
          );
        }
        if (isValid) {
          succeeded = true;
          return;
        }
        // Serialized under the per-index advisory lock, so an invalid entry
        // cannot belong to an in-flight Studio build; clean up leftover from
        // a failed/interrupted concurrent build before retrying creation.
        await directSession.execute(
          'DROP INDEX CONCURRENTLY IF EXISTS "${spec.indexName}"',
        );
      }
      for (final sql in statements) {
        await directSession.execute(sql);
      }
      final verified = await directSession.execute(
        pg.Sql.named(
          'SELECT i.indisvalid '
          'FROM pg_class c '
          'JOIN pg_namespace n ON n.oid = c.relnamespace '
          'JOIN pg_index i ON i.indexrelid = c.oid '
          'WHERE n.nspname = current_schema() AND c.relname = @name '
          "AND c.relkind IN ('i', 'I')",
        ),
        parameters: {'name': spec.indexName},
      );
      if (verified.isEmpty || verified.first[0] != true) {
        throw StateError(
          'Studio index "${spec.indexName}" is not valid (indisvalid = false)',
        );
      }
      succeeded = true;
    } finally {
      if (lockAcquired && directSession.isOpen) {
        try {
          await directSession.execute(
            pg.Sql.named('SELECT pg_advisory_unlock($_advisoryLockKeyExpr)'),
            parameters: {'name': spec.indexName},
          );
        } on Object {
          if (succeeded) rethrow;
        }
      }
    }
  }

  /// Executes `CREATE INDEX IF NOT EXISTS` on a live SQLite connection after
  /// verifying that any existing index with the same schema-global name matches
  /// [spec] identically.
  void executeOnSqlite(sqlite.Database db, StudioIndexSpec spec) {
    final existing = db.select(
      "SELECT sql FROM sqlite_master WHERE type = 'index' AND name = ?",
      [spec.indexName],
    );
    if (existing.isNotEmpty) {
      final existingSql = existing.first['sql'] as String? ?? '';
      final expectedSql = buildSqliteStatement(
        spec,
      ).replaceFirst('IF NOT EXISTS ', '');
      if (_normalizeSqlPreservingLiterals(existingSql) ==
          _normalizeSqlPreservingLiterals(expectedSql)) {
        return;
      }
      throw StateError(
        'Studio index "${spec.indexName}" already exists with an incompatible '
        'definition: $existingSql',
      );
    }
    db.execute(buildSqliteStatement(spec));
  }
}
