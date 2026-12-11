import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:axioma_contracts/axioma_contracts.dart';
import 'package:axioma_core/axioma_core.dart'
    show AuditRecord, PluginEpochPort, PluginEpochRecord, mapInfraFailure;
import 'package:axioma_data/src/commands/command_persistence.dart';
import 'package:axioma_data/src/commands/command_store.dart';
import 'package:axioma_data/src/db/connection/options.dart';
import 'package:axioma_data/src/db/dialect/fnv1a.dart';
import 'package:axioma_data/src/etl/mode_migration.dart';
import 'package:axioma_data/src/ext/index_generator.dart';
import 'package:axioma_data/src/jobs/durable_jobs.dart';
import 'package:axioma_data/src/jobs/work_persistence.dart';
import 'package:axioma_data/src/migrations/deployment_persistence.dart';
import 'package:axioma_data/src/migrations/migration_plan.dart';
import 'package:axioma_data/src/migrations/plugin_migrator.dart';
import 'package:axioma_data/src/projections/projection_source.dart';
import 'package:axioma_data/src/reporting/reporting.dart';
import 'package:axioma_data/src/reporting/reporting_persistence.dart';
import 'package:axioma_data/src/rls/policy_sql.dart';
import 'package:axioma_data/src/schema/ddl_policy.dart';
import 'package:axioma_data/src/schema/modules/ref_schema.dart';
import 'package:axioma_data/src/schema/schema_module.dart';
import 'package:axioma_data/src/temporal/temporal_errors.dart';
import 'package:axioma_data/src/temporal/temporal_repository.dart';
import 'package:axioma_data/src/temporal/temporal_row.dart';
import 'package:axioma_utils/axioma_utils.dart';
import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:drift_postgres/drift_postgres.dart';
import 'package:postgres/postgres.dart' as pg;
import 'package:sqlite3/sqlite3.dart' as sqlite;

part '../commands/drift_command_persistence.dart';
part '../etl/mode_fence.dart';
part '../ext/ext_field_registry.dart';
part '../ext/settings_repository.dart';
part '../jobs/drift_work_persistence.dart';
part '../migrations/drift_deployment_persistence.dart';
part '../projections/projection_builder.dart';
part '../reporting/drift_reporting_persistence.dart';
part '../repositories/agentools.dart';
part '../repositories/finance.dart';
part '../repositories/regcontent.dart';
part '../repositories/repositories.dart';
part '../repositories/sync.dart';
part '../repositories/tax_calculations.dart';
part '../repositories/tax_content.dart';
part '../repositories/tax_payer_state.dart';
part '../rls/bootstrap_rls.dart';
part '../schema/drift_table.dart';
part '../temporal/drift_temporal_repository.dart';
part '../tenancy/org_data_access.dart';
part 'connection/connect.dart';
part 'dialect/data_dialect.dart';
part 'dialect/ext_dialect.dart';
part 'dialect/finance_dialect.dart';
part 'dialect/reporting_dialect.dart';
part 'dialect/tax_content_dialect.dart';
part 'dialect/temporal_dialect.dart';
part 'tenant_writer.dart';

/// Composed storage facade. Drift objects never escape this library.
final class AxiomaDatabase {
  AxiomaDatabase._(this._db, this._lease);
  final StorageDatabase _db;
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
    final db = StorageDatabase(
      lease.executor,
      plan,
      connection.runtimeRole,
      manageSchema: connection.manageSchema,
    );
    final facade = AxiomaDatabase._(db, lease);
    try {
      await db._dialectAdapter.ping();
      return facade;
    } catch (_) {
      await facade.close();
      rethrow;
    }
  }

  /// Captures the active executor profile for repeatable reporting benchmarks.
  /// This host diagnostic exposes no SQL execution capability or credentials.
  Future<Map<String, Object?>> reportingEnvironment() =>
      _DriftReportingPersistence(this).environment();

  /// Host-owned registry accepting versioned semantic content.
  MetricRegistry get metrics =>
      createMetricRegistry(_DriftReportingPersistence(this));

  /// Shared governed reporting endpoint for human and MCP clients.
  SemanticQuery reporting({
    required QueryAuthz authz,
    required Clock clock,
    required UlidGenerator ids,
    ReportingObligations? fulfill,
    ReportingLimits limits = const ReportingLimits(),
  }) => createSemanticQuery(
    _DriftReportingPersistence(this),
    authz,
    clock,
    ids,
    fulfill,
    limits,
  );

  /// Builds a disposable report through the same governed query endpoint.
  RollupBuilder reportingRollup({
    required SemanticQuery query,
    required SemanticRequest request,
    required ActorContext actor,
    required ProjectionSource source,
  }) => createRollupBuilder(
    _DriftReportingPersistence(this),
    query,
    request,
    actor,
    source,
  );

  /// Registry bound to a global deployment scope or one organization.
  ExtFieldRegistry extFields({
    required Clock clock,
    required UlidGenerator ids,
    OrgId? orgId,
  }) => ExtFieldRegistry._(this, clock, ids, orgId);

  /// Typed installation settings, with optional immutable organization
  /// overrides.
  SettingsRepository settings({
    required Iterable<SettingDefinition> definitions,
    required Clock clock,
    required UlidGenerator ids,
    OrgId? orgId,
  }) => SettingsRepository._(this, definitions, clock, ids, orgId);

  /// Creates a disposable, tenant-scoped projection with a pure JSON reducer.
  ProjectionBuilder projection({
    required OrgId orgId,
    required String key,
    required int version,
    required ProjectionSource source,
    required Object? Function() initial,
    required Object? Function(Object? state, Object? event) reduce,
    required Clock clock,
    required UlidGenerator ids,
  }) => ProjectionBuilder._(
    this,
    orgId,
    key,
    version,
    source,
    initial,
    reduce,
    clock,
    ids,
  );

  /// Creates a typed data facet permanently bound to an organization.
  OrgDataAccess forOrganization(OrgId orgId) => OrgDataAccess._(this, orgId);

  /// Scoped SQL & epoch-fencing storage capability for `axioma_agentools`.
  AgentoolsStorage agentools(OrgDataAccess access) {
    if (!identical(access.database, this)) {
      throw ArgumentError('Foreign OrgDataAccess capability');
    }
    return AgentoolsStorage._(access);
  }

  /// Host completion capability; schema must include CommandSchemaModule.
  /// Bind the returned object as BOTH IdempotencyStore and AuditSink.
  CommandStore commandStore({
    required Clock clock,
    required UlidGenerator ids,
  }) => createCommandStore(_DriftCommandPersistence(_db), clock, ids);

  /// Independent plugin schema migrator; does not alter the core version lane.
  PluginMigrator pluginMigrator({
    required Clock clock,
    required Ulid Function() newId,
  }) => createPluginMigrator(_DriftDeploymentPersistence(_db), clock, newId);

  /// Creates a typed temporal repository. Tenant tables require orgId; global
  /// tables reject it. The immutable scope applies to both reads and writes.
  TemporalRepository<T> temporal<T extends TemporalRow>({
    required TemporalCodec<T> codec,
    required Clock clock,
    required UlidGenerator ids,
    OrgId? orgId,
  }) => DriftTemporalRepository<T>(_db, codec, clock, ids, orgId);

  /// Composes temporal calls atomically, including global content updates.
  /// A temporal batch must address one business key; different keys belong
  /// in separate transactions to avoid cross-key advisory-lock deadlocks.
  Future<T> transaction<T>(Future<T> Function() body) => _db.transaction(body);

  /// Reads immutable global tax content without exposing tables or SQL.
  TaxContentReader taxContent() => TaxContentReader._(_db);

  /// Captures one repeatable content snapshot, including temporal repositories.
  /// Must be the outermost transaction; the callback must only read content.
  Future<T> taxContentSnapshot<T>(Future<T> Function() body) {
    // Drift exposes transaction identity only through resolvedEngine.
    // ignore: invalid_use_of_internal_member
    if (!identical(_db.resolvedEngine, _db)) {
      if (identical(Zone.current[_regcontentSnapshotKey], this)) {
        // The repository writer lock pins the staged golden content snapshot.
        return body();
      }
      throw StateError('Content snapshot requires an outer transaction');
    }
    return _db.transaction(() async {
      await _TaxContentDialect(_db).beginSnapshot();
      return body();
    });
  }

  /// Trusted deployment capability for global verified regulatory content.
  RegcontentStorage get regcontent => RegcontentStorage._(this);

  /// Host migration coordinator; requires a dedicated deployment connection.
  ModeMigration get modeMigration =>
      createModeMigration(_DriftDeploymentPersistence(_db), this);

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

/// Package-internal Drift engine; never exported by axioma_data.dart.
final class StorageDatabase extends GeneratedDatabase {
  /// Binds an executor to an already validated schema plan.
  StorageDatabase(
    super.executor,
    this.plan,
    this.runtimeRole, {
    required this.manageSchema,
  });

  /// Whether this host owns schema deployment.
  final bool manageSchema;

  /// Optional restricted PostgreSQL role selected after schema setup.
  final String? runtimeRole;

  /// Validated module composition and migration lane.
  final MigrationPlan plan;
  int? _pgMajorVersion;
  late final _DataDialect _dialectAdapter = _DataDialect(this);

  Future<int> _resolvePgMajorVersion() async {
    final cached = _pgMajorVersion;
    if (cached != null) return cached;
    try {
      final rows = await customSelect(
        "SELECT (current_setting('server_version_num')::int / 10000) AS major",
      ).get();
      if (rows.isNotEmpty) {
        final major = rows.single.data['major'];
        if (major is int && major > 0) {
          return _pgMajorVersion = major;
        }
      }
    } on Object {
      // Conservative fallback when probing server version is unavailable.
    }
    return _pgMajorVersion = 16;
  }
  late final Map<String, _SchemaTable> _catalog = {
    for (final module in plan.modules)
      for (final table in module.tables) table.name: _SchemaTable(this, table),
  };
  @override
  Iterable<TableInfo<Table, Object?>> get allTables => _catalog.values;
  @override
  int get schemaVersion => plan.schemaVersion;
  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (_) => _dialectAdapter.create(plan),
    onUpgrade: (_, from, to) => _dialectAdapter.upgrade(plan, from, to),
    beforeOpen: (_) async {
      if (manageSchema) {
        await RegcontentStorage._protect(this);
        await _ModeFence.protect(this);
      }
      await _dialectAdapter.beforeOpen(
        _catalog.values,
        runtimeRole: runtimeRole,
        manageSchema: manageSchema,
      );
    },
  );
  _SchemaTable _table(String name) =>
      _catalog[name] ?? (throw StateError('Unknown table: $name'));
}

Future<Result<T>> _guard<T>(Future<T> Function() body) async {
  try {
    return Result.ok(await body());
  } on _RepositoryDenied catch (error) {
    return Result.failure(
      PermissionFailure(
        message: 'Repository operation denied',
        action: error.action,
      ),
    );
  } on Exception catch (error) {
    return Result.failure(mapInfraFailure(error, retryable: true));
  }
}
