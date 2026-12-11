import 'dart:convert';
import 'dart:io';

import 'package:axioma_agentools/axioma_agentools.dart';
import 'package:axioma_authz/axioma_authz.dart';
import 'package:axioma_data/axioma_data.dart';
import 'package:axioma_finance/axioma_finance.dart';
import 'package:axioma_fiscal/axioma_fiscal.dart';
import 'package:axioma_receipt/axioma_receipt.dart';
import 'package:axioma_regcontent/axioma_regcontent.dart';
import 'package:axioma_sync/axioma_sync.dart';
import 'package:axioma_tax/axioma_tax.dart';

List<SchemaModule> _sdkModules() => [
  RefTaxSchemaModule(),
  CoreSchemaModule(),
  DocSchemaModule(),
  SysSchemaModule(),
  ExtSchemaModule(),
  ImpSchemaModule(),
  RptSchemaModule(),
  CommandSchemaModule(),
  RuntimeAuthoritySchemaModule(),
  const ModeMigrationSchemaModule(),
  const CstSchemaModule(),
  TaxSchemaModule(),
  FinSchemaModule(),
  AuthzSchemaModule(),
  RegcSchemaModule(),
  SyncSchemaModule(),
  FiscalSchemaModule(),
  ReceiptSchemaModule(),
  const AgtSchemaModule(),
  const PlgEpochSchemaModule(),
];

Map<String, SchemaTable> _declaredTables(List<SchemaModule> modules) => {
  for (final module in modules)
    for (final table in module.tables) table.name: table,
};

/// Materializes the full SDK DDL twice on isolated SQLite (and PostgreSQL when
/// reachable) databases, verifying zero catalog drift, identical temporal
/// interval semantics, and deferred composite tenant foreign keys.
Future<void> main(List<String> args) async {
  var checkIdempotent = false;
  var mutateExpectedConstraint = false;
  for (final arg in args) {
    switch (arg) {
      case '--check-idempotent':
        checkIdempotent = true;
      case '--mutate-expected-constraint':
        mutateExpectedConstraint = true;
      default:
        stderr.writeln('Unknown flag: $arg');
        exitCode = 64;
        return;
    }
  }

  final modules = _sdkModules();
  final declared = _declaredTables(modules);
  final temporalTables = declared.values
      .where((t) => t.temporalKey.isNotEmpty)
      .toList();
  final expectedDeferClause = mutateExpectedConstraint
      ? 'DEFERRABLE INITIALLY MUTATED_CONSTRAINT'
      : 'DEFERRABLE INITIALLY DEFERRED';

  final dir = await Directory.systemTemp.createTemp('axioma_verify_parity_');
  try {
    final sqlitePath1 = '${dir.path}/run1.sqlite';
    final sqlitePath2 = '${dir.path}/run2.sqlite';

    Future<void> materializeSqlite(String path) async {
      final db = await AxiomaDatabase.compose(
        connection: SqliteFileConnection(path),
        modules: modules,
      );
      await db.close();
    }

    await materializeSqlite(sqlitePath1);
    final sqliteCatalog1 = inspectSqliteCatalog(sqlitePath1);
    if (checkIdempotent) {
      // Re-open the first DB and materialize a second independent DB.
      await materializeSqlite(sqlitePath1);
      final sqliteReopen = inspectSqliteCatalog(sqlitePath1);
      await materializeSqlite(sqlitePath2);
      final sqliteCatalog2 = inspectSqliteCatalog(sqlitePath2);
      if (jsonEncode(sqliteCatalog1) != jsonEncode(sqliteReopen)) {
        stderr.writeln('PARITY DRIFT: SQLite catalog changed on re-open');
        exitCode = 1;
        return;
      }
      if (jsonEncode(sqliteCatalog1) != jsonEncode(sqliteCatalog2)) {
        stderr.writeln(
          'PARITY DRIFT: SQLite catalogs differ across two fresh runs',
        );
        exitCode = 1;
        return;
      }
    }

    final sqliteTableMap = {
      for (final raw in sqliteCatalog1['tables']! as List)
        (raw as Map)['name']! as String: raw['sql']! as String,
    };
    final sqliteColumns = (sqliteCatalog1['columns']! as Map)
        .cast<String, List<Object?>>();
    final sqliteTriggers = {
      for (final raw in sqliteCatalog1['triggers']! as List)
        '${(raw as Map)['table']}.${raw['name']}': raw['sql']! as String,
    };

    for (final table in declared.values) {
      if (!sqliteTableMap.containsKey(table.name)) {
        stderr.writeln('MISSING SQLite table: ${table.name}');
        exitCode = 1;
        return;
      }
      final ddl = sqliteTableMap[table.name]!;
      if (!RegExp(r'\bSTRICT\s*$', caseSensitive: false).hasMatch(ddl)) {
        stderr.writeln('PARITY FAILURE: SQLite ${table.name} lacks STRICT');
        exitCode = 1;
        return;
      }
      final cols = {
        for (final c in sqliteColumns[table.name]!)
          (c! as Map)['name']! as String,
      };
      for (final col in table.columns) {
        if (!cols.contains(col.name)) {
          stderr.writeln('MISSING SQLite column: ${table.name}.${col.name}');
          exitCode = 1;
          return;
        }
      }
    }

    // Verify temporal constraints, triggers, and deferred tenant FKs on SQLite.
    for (final table in temporalTables) {
      final ddl = sqliteTableMap[table.name]!;
      if (!ddl.contains(expectedDeferClause)) {
        stderr.writeln(
          'PARITY FAILURE: SQLite ${table.name} lacks expected '
          '"$expectedDeferClause"',
        );
        exitCode = 1;
        return;
      }
      if (!sqliteTriggers.containsKey(
            '${table.name}.trg_${table.name}_no_overlap',
          ) ||
          !sqliteTriggers.containsKey(
            '${table.name}.trg_${table.name}_supersede_only',
          )) {
        stderr.writeln(
          'PARITY FAILURE: SQLite ${table.name} missing temporal triggers',
        );
        exitCode = 1;
        return;
      }
    }
    final extLinkDdl = sqliteTableMap['ext_identity_link']!;
    if (!extLinkDdl.contains(expectedDeferClause)) {
      stderr.writeln(
        'PARITY FAILURE: SQLite ext_identity_link lacks expected '
        '"$expectedDeferClause"',
      );
      exitCode = 1;
      return;
    }

    verifySqliteTemporalSemantics(sqlitePath1);

    // Mandatory dual-DB PostgreSQL parity & idempotency check (fail-closed).
    final env = Platform.environment;
    final pgHost = env['PGHOST'] ?? '127.0.0.1';
    final pgPort = int.tryParse(env['PGPORT'] ?? '') ?? 55452;
    final pgUser = env['PGUSER'] ?? 'axioma_test';
    final pgPassword = env['PGPASSWORD'] ?? 'axioma_local_test';

    ({PostgresConnection connection, Future<void> Function() dispose}) pgRun1;
    try {
      pgRun1 = await openDisposablePostgresParityDb(
        host: pgHost,
        port: pgPort,
        username: pgUser,
        password: pgPassword,
      );
    } on Object catch (error) {
      stderr.writeln(
        'PARITY FAILURE: PostgreSQL parity database unavailable '
        '($pgHost:$pgPort): $error',
      );
      exitCode = 1;
      return;
    }

    ({PostgresConnection connection, Future<void> Function() dispose})? pgRun2;
    try {
      Future<void> materializePg(PostgresConnection conn) async {
        final db = await AxiomaDatabase.compose(
          connection: conn,
          modules: modules,
        );
        await db.close();
      }

      await materializePg(pgRun1.connection);
      final pgCatalog1 = await inspectPostgresCatalog(pgRun1.connection);
      if (checkIdempotent) {
        await materializePg(pgRun1.connection);
        final pgReopen = await inspectPostgresCatalog(pgRun1.connection);
        if (jsonEncode(pgCatalog1) != jsonEncode(pgReopen)) {
          stderr.writeln('PARITY DRIFT: PG catalog changed on re-open');
          exitCode = 1;
          return;
        }
        pgRun2 = await openDisposablePostgresParityDb(
          host: pgHost,
          port: pgPort,
          username: pgUser,
          password: pgPassword,
        );
        await materializePg(pgRun2.connection);
        final pgCatalog2 = await inspectPostgresCatalog(pgRun2.connection);
        if (jsonEncode(pgCatalog1) != jsonEncode(pgCatalog2)) {
          stderr.writeln(
            'PARITY DRIFT: PG catalogs differ across two fresh runs',
          );
          exitCode = 1;
          return;
        }
      }

      final pgTables = Set<String>.from(pgCatalog1['tables']! as List);
      final pgColumns = (pgCatalog1['columns']! as Map)
          .cast<String, List<Object?>>();
      for (final table in declared.values) {
        if (!pgTables.contains(table.name)) {
          stderr.writeln('MISSING PG table: ${table.name}');
          exitCode = 1;
          return;
        }
        final cols = {
          for (final c in pgColumns[table.name]!)
            (c! as Map)['name']! as String,
        };
        for (final col in table.columns) {
          if (!cols.contains(col.name)) {
            stderr.writeln('MISSING PG column: ${table.name}.${col.name}');
            exitCode = 1;
            return;
          }
        }
      }

      final pgConstraints = (pgCatalog1['constraints']! as List)
          .cast<Map<String, Object?>>();
      final pgTriggers = {
        for (final raw in pgCatalog1['triggers']! as List)
          '${(raw as Map)['table']}.${raw['name']}': raw['def']! as String,
      };
      for (final table in temporalTables) {
        final hasExclude = pgConstraints.any(
          (c) =>
              c['table'] == table.name &&
              c['name'] == '${table.name}_no_overlap' &&
              c['type'] == 'x' &&
              (c['def']! as String).contains('axioma.parse_iso_date'),
        );
        final hasDeferredFk = pgConstraints.any(
          (c) =>
              c['table'] == table.name &&
              c['name'] == '${table.name}_temporal_fk' &&
              c['type'] == 'f' &&
              c['deferrable'] == true &&
              c['deferred'] == true &&
              !mutateExpectedConstraint,
        );
        if (!hasExclude ||
            !hasDeferredFk ||
            !pgTriggers.containsKey(
              '${table.name}.trg_${table.name}_supersede_only',
            )) {
          stderr.writeln(
            'PARITY FAILURE: PG ${table.name} missing bitemporal guard '
            '(exclude=$hasExclude deferredFk=$hasDeferredFk)',
          );
          exitCode = 1;
          return;
        }
      }
      final extDeferredFk = pgConstraints.any(
        (c) =>
            c['table'] == 'ext_identity_link' &&
            c['type'] == 'f' &&
            c['deferrable'] == true &&
            c['deferred'] == true &&
            (c['def']! as String).contains('superseded_by_link_id'),
      );
      if (!extDeferredFk) {
        stderr.writeln(
          'PARITY FAILURE: PG ext_identity_link missing deferred tenant FK',
        );
        exitCode = 1;
        return;
      }

      await verifyPostgresTemporalSemantics(pgRun1.connection);
      stdout.writeln(
        'PARITY OK: ${declared.length} SDK tables verified '
        '(SQLite STRICT + PostgreSQL, idempotent=$checkIdempotent)',
      );
    } finally {
      await pgRun2?.dispose();
      await pgRun1.dispose();
    }
  } finally {
    await dir.delete(recursive: true);
  }
}
