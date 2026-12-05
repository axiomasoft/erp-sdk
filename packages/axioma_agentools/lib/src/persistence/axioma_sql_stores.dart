import 'dart:async';

import 'package:agentools/agentools.dart' as agt;
import 'package:axioma_data/axioma_data.dart';
import 'package:axioma_utils/axioma_utils.dart';

/// Translates `agentools` `@param` SQL queries against [AgentoolsStorage] /
/// [AgentoolsSqlSession] into canonical `agt_*` tables across SQLite STRICT
/// and PostgreSQL 19 `FORCE RLS`.
final class AxiomaSqlExecutor implements agt.ImmediateTransactionalSqlExecutor {
  /// Creates an executor backed by a tenant-bound [AgentoolsStorage].
  AxiomaSqlExecutor(this._storage, {UlidGenerator? ids})
    : _ids = ids ?? UuidV7UlidGenerator(const SystemClock());

  final AgentoolsStorage _storage;
  final UlidGenerator _ids;
  int _globalSeq = 0;

  /// SQL dialect matching the underlying [AgentoolsStorage] connection.
  agt.SqlDialect get dialect => _storage.isPostgres
      ? agt.SqlDialect.postgres19Rls
      : agt.SqlDialect.sqliteStrict;

  /// Wraps an already active [AgentoolsSqlSession] as an ambient `ambientTx`
  /// [agt.SqlExecutor] for 2-TX L3 co-commits.
  agt.SqlExecutor sessionAdapter(AgentoolsSqlSession session) =>
      _SessionSqlAdapter(this, session);

  @override
  Future<agt.SqlQueryResult> execute(
    String sql,
    Map<String, Object?> params,
  ) => _storage.runImmediateTransaction(
    (session) => _executeOnSession(session, sql, params),
  );

  @override
  Future<T> transaction<T>(
    Future<T> Function(agt.SqlExecutor session) body,
  ) => immediateTransaction(body);

  @override
  Future<T> immediateTransaction<T>(
    Future<T> Function(agt.SqlExecutor session) body,
  ) => _storage.runImmediateTransaction(
    (session) => body(sessionAdapter(session)),
  );

  Future<agt.SqlQueryResult> _executeOnSession(
    AgentoolsSqlSession session,
    String sql,
    Map<String, Object?> params,
  ) async {
    final prepared = _rewriteSql(
      sql,
      params,
      isPostgres: session.isPostgres,
    );
    final upper = prepared.sql.trimLeft().toUpperCase();
    final hasReturning = RegExp(
      r'\bRETURNING\b',
      caseSensitive: false,
    ).hasMatch(prepared.sql);
    if (upper.startsWith('SELECT') || hasReturning) {
      final rows = await session.query(prepared.sql, prepared.args);
      return agt.SqlQueryResult(rows: rows, affectedRows: rows.length);
    }
    final affected = await session.execute(prepared.sql, prepared.args);
    return agt.SqlQueryResult(rows: const [], affectedRows: affected);
  }

  ({String sql, List<Object?> args}) _rewriteSql(
    String rawSql,
    Map<String, Object?> params, {
    required bool isPostgres,
  }) {
    var sql = rawSql
        .replaceAll('agentools_event_streams', 'agt_event_streams')
        .replaceAll('agentools_events', 'agt_events')
        .replaceAll('agentools_idempotency_leases', 'agt_idempotency_records')
        .replaceAll('confirmation_consumed_tokens', 'agt_confirmation_tokens')
        .replaceAll("decode(@token_digest, 'hex')", '@token_digest')
        .replaceAll("encode(token_digest, 'hex')", 'token_digest');

    if (!isPostgres) {
      sql = sql.replaceAll(
        RegExp(r'\s+FOR\s+UPDATE\b', caseSensitive: false),
        '',
      );
    }

    // Rewrite RETURNING tenant_id occurrences before global tenant_id -> org_id
    // so SqlIdempotencyStore still receives `tenant_id` key in rows.
    final returningMatch = RegExp(
      r'\bRETURNING\b(.*)$',
      caseSensitive: false,
      dotAll: true,
    ).firstMatch(sql);
    if (returningMatch != null) {
      final head = sql.substring(0, returningMatch.start);
      final tail = returningMatch
          .group(1)!
          .replaceAll(RegExp(r'(?<!@)\btenant_id\b'), 'org_id AS tenant_id');
      final normalizedHead = head.replaceAll(
        RegExp(r'(?<!@)\btenant_id\b'),
        'org_id',
      );
      sql = '${normalizedHead}RETURNING$tail';
    } else {
      sql = sql.replaceAll(RegExp(r'(?<!@)\btenant_id\b'), 'org_id');
    }

    final mergedParams = Map<String, Object?>.of(params);

    // Ensure non-null `id` (and `global_position` for `agt_events`) are always
    // populated on INSERT statements emitted by agentools SQL templates.
    final insertRegex = RegExp(
      r'(INSERT(?:\s+OR\s+IGNORE)?\s+INTO\s+(agt_[a-z_]+)\s*\()'
      r'([^)]+)(\)\s*VALUES\s*\()([^)]+)(\))',
      caseSensitive: false,
      dotAll: true,
    );
    sql = sql.replaceFirstMapped(insertRegex, (m) {
      final table = m.group(2)!;
      var cols = m.group(3)!;
      var vals = m.group(5)!;
      if (!RegExp(r'\bid\b').hasMatch(cols)) {
        mergedParams['__axioma_id'] = _ids.next().toString();
        cols = 'id, $cols';
        vals = '@__axioma_id, $vals';
      }
      if (table == 'agt_events' &&
          !RegExp(r'\bglobal_position\b').hasMatch(cols)) {
        _globalSeq++;
        mergedParams['__axioma_gpos'] =
            DateTime.now().microsecondsSinceEpoch + _globalSeq;
        cols = '$cols, global_position';
        vals = '$vals, @__axioma_gpos';
      }
      return '${m.group(1)}$cols${m.group(4)}$vals${m.group(6)}';
    });

    // Replace @name placeholders (outside single-quoted literals) with $n or ?.
    final args = <Object?>[];
    final out = StringBuffer();
    var i = 0;
    var inSingleQuote = false;
    while (i < sql.length) {
      final ch = sql[i];
      if (ch == "'") {
        inSingleQuote = !inSingleQuote;
        out.write(ch);
        i++;
        continue;
      }
      if (!inSingleQuote && ch == '@') {
        final match = RegExp(
          '^@([a-zA-Z_][a-zA-Z0-9_]*)',
        ).firstMatch(sql.substring(i));
        if (match != null) {
          final key = match.group(1)!;
          if (!mergedParams.containsKey(key)) {
            throw StateError('Missing SQL parameter @$key for query');
          }
          args.add(mergedParams[key]);
          out.write(isPostgres ? '\$${args.length}' : '?');
          i += match.group(0)!.length;
          continue;
        }
      }
      out.write(ch);
      i++;
    }
    return (sql: out.toString(), args: args);
  }
}

final class _SessionSqlAdapter implements agt.SqlExecutor {
  const _SessionSqlAdapter(this._owner, this._session);

  final AxiomaSqlExecutor _owner;
  final AgentoolsSqlSession _session;

  @override
  Future<agt.SqlQueryResult> execute(
    String sql,
    Map<String, Object?> params,
  ) => _owner._executeOnSession(_session, sql, params);
}

/// Facade bundling AgenTools L3 `SqlEventStore`, `SqlIdempotencyStore`, and
/// `SqlConfirmationTokenStore` wired to [AxiomaSqlExecutor].
final class AxiomaSqlStores {
  /// Constructs all three L3 persistence stores backed by [storage].
  AxiomaSqlStores(
    AgentoolsStorage storage, {
    agt.DeduplicationPolicy? policy,
    agt.Canonicalizer? canonicalizer,
  }) : executor = AxiomaSqlExecutor(storage) {
    final effectivePolicy =
        policy ??
        agt.DeduplicationPolicy(
          retention: const Duration(hours: 25),
          confirmationLifetime: const Duration(hours: 1),
          clientRetryWindow: const Duration(hours: 24),
        );
    eventStore = agt.SqlEventStore(executor, canonicalizer: canonicalizer);
    idempotencyStore = agt.SqlIdempotencyStore(
      executor,
      effectivePolicy,
      dialect: executor.dialect,
      // Keep portable ON CONFLICT DO NOTHING + SELECT path compatible with
      // both PG 16-19 SchemaTables without requiring PG-only bytea casts.
      usePg19OnConflictDoSelect: false,
    );
    confirmationTokenStore = agt.SqlConfirmationTokenStore(
      executor,
      dialect: executor.dialect,
      usePg19OnConflictDoSelect: false,
    );
  }

  /// Underlying transactional executor supporting `ambientTx`.
  final AxiomaSqlExecutor executor;

  /// Append-only hash-chained `EventStore` stored in `agt_events`.
  late final agt.SqlEventStore eventStore;

  /// Lease-based `IdempotencyStore` stored in `agt_idempotency_records`.
  late final agt.SqlIdempotencyStore idempotencyStore;

  /// Single-use confirmation token store backed by `agt_confirmation_tokens`.
  late final agt.SqlConfirmationTokenStore confirmationTokenStore;
}
