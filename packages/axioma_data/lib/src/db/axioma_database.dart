import 'dart:convert';
import 'dart:io';

import 'package:axioma_contracts/axioma_contracts.dart';
import 'package:axioma_core/axioma_core.dart' show guardInfra;
import 'package:axioma_data/src/db/connection/options.dart';
import 'package:axioma_data/src/migrations/migration_plan.dart';
import 'package:axioma_data/src/schema/ddl_policy.dart';
import 'package:axioma_data/src/schema/schema_module.dart';
import 'package:axioma_utils/axioma_utils.dart';
import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:drift_postgres/drift_postgres.dart';
import 'package:postgres/postgres.dart' as pg;
import 'package:sqlite3/sqlite3.dart' as sqlite;

part '../migrations/plugin_migrator.dart';
part '../repositories/repositories.dart';
part '../schema/drift_table.dart';
part '../tenancy/org_data_access.dart';
part 'connection/connect.dart';
part 'dialect/data_dialect.dart';

/// Composed storage facade. Drift objects never escape this library.
final class AxiomaDatabase {
  AxiomaDatabase._(this._db, this._lease);
  final _DriftDatabase _db;
  final _ExecutorLease _lease;
  bool _closed = false;

  /// Validates and composes the host's schema modules before opening storage.
  static Future<AxiomaDatabase> compose({
    required DataConnection connection,
    required Iterable<SchemaModule> modules,
    int schemaVersion = 1,
  }) async {
    final plan = MigrationPlan(modules, schemaVersion: schemaVersion);

    const DdlPolicy().validateComposition(plan.modules);
    final lease = await _connect(connection);
    final db = _DriftDatabase(
      lease.executor,
      plan,
      connection.runtimeRole,
      manageSchema: connection.manageSchema,
    );
    final facade = AxiomaDatabase._(db, lease);
    try {
      await db.dialectAdapter.ping();
      return facade;
    } catch (_) {
      await facade.close();
      rethrow;
    }
  }

  /// Creates a typed data facet permanently bound to an organization.
  OrgDataAccess forOrganization(OrgId orgId) => OrgDataAccess._(this, orgId);

  /// Independent plugin schema migrator; does not alter the core version lane.
  PluginMigrator pluginMigrator({
    required Clock clock,
    required Ulid Function() newId,
  }) => PluginMigrator._(this, clock, newId);

  /// Closes the executor before releasing its instance lock.
  Future<void> close() async {
    if (_closed) return;
    try {
      await _db.close();
    } finally {
      await _lease.release();
      _closed = true;
    }
  }
}

final class _DriftDatabase extends GeneratedDatabase {
  _DriftDatabase(
    super.executor,
    this.plan,
    this.runtimeRole, {
    required this.manageSchema,
  });
  final bool manageSchema;

  /// Optional restricted PostgreSQL role selected after schema setup.
  final String? runtimeRole;
  final MigrationPlan plan;
  late final _DataDialect dialectAdapter = _DataDialect(this);
  late final Map<String, _SchemaTable> catalog = {
    for (final module in plan.modules)
      for (final table in module.tables) table.name: _SchemaTable(this, table),
  };
  @override
  Iterable<TableInfo<Table, Object?>> get allTables => catalog.values;
  @override
  int get schemaVersion => plan.schemaVersion;
  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (_) => dialectAdapter.create(plan),
    onUpgrade: (_, from, to) => dialectAdapter.upgrade(plan, from, to),
    beforeOpen: (_) => dialectAdapter.beforeOpen(
      catalog.values,
      runtimeRole: runtimeRole,
      manageSchema: manageSchema,
    ),
  );
  _SchemaTable table(String name) =>
      catalog[name] ?? (throw StateError('Unknown table: $name'));
}

Future<Result<T>> _guard<T>(Future<T> Function() body) =>
    guardInfra(body, retryable: true);
