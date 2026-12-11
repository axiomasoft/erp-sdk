/// Composed storage, typed tenant repositories and forward-only migrations.
library;

export 'package:axioma_contracts/axioma_contracts.dart' show Pagination;

export 'src/commands/command_store.dart' show CommandStore;
export 'src/db/axioma_database.dart'
    show
        AgentoolsSqlSession,
        AgentoolsStorage,
        AuthorizedDataAccess,
        AuthzStorage,
        AuthzStorageAccess,
        AxiomaDatabase,
        DocumentRecord,
        DocumentRepository,
        ExtFieldDefinition,
        ExtFieldRegistry,
        FinanceStorage,
        GuardedReportingAccess,
        ModuleEpochFenceException,
        OrgDataAccess,
        PartyRecord,
        PartyRepository,
        PgTransactionContext,
        PgTransactionPrologue,
        ProjectionBuilder,
        ProjectionSnapshot,
        RegcontentStorage,
        RepositoryReadAuthorization,
        SettingDefinition,
        SettingType,
        SettingsRepository,
        SqliteMcCipherPrologue,
        SqlitePrologueFailure,
        StoredFinanceEntry,
        StoredSyncInbox,
        StoredSyncItem,
        StoredTaxCalculation,
        SyncStorage,
        TaxCalculationStorage,
        TaxContentReader,
        TaxPayerStateStorage,
        inspectPostgresCatalog,
        inspectSqliteCatalog,
        openDisposablePostgresParityDb,
        openEncryptedSqlite,
        verifyPostgresTemporalSemantics,
        verifySqliteTemporalSemantics;
export 'src/db/connection/options.dart';
export 'src/etl/mode_migration.dart'
    show
        CmdReceiptUpsertSql,
        MigrationReceipt,
        MigrationSnapshot,
        ModeMigration,
        ModeMigrationSchemaModule;
export 'src/ext/index_generator.dart';
export 'src/jobs/durable_jobs.dart'
    show
        DurableJob,
        DurableJobStorage,
        DurableQueueKind,
        ExternalAuthorityAnchor,
        ExternalAuthorityAnchorPort,
        RuntimeAuthority,
        RuntimeAuthoritySchemaModule,
        durableQueueTables;
export 'src/jobs/work_persistence.dart' show canonicalizeOrderedLockKeys;
export 'src/migrations/migration_plan.dart';
export 'src/migrations/plugin_migrator.dart'
    show PluginMigrator, PluginSchemaMigration;
export 'src/projections/projection_source.dart'
    show ProjectionEvent, ProjectionSource;
export 'src/reporting/reporting.dart'
    show
        ActorContext,
        MandatorySecurityRewriter,
        MetricRegistry,
        QueryCostGuard,
        QuerySecurityObligations,
        ReportingLimits,
        ReportingObligations,
        RollupBuilder,
        RollupSnapshot,
        SemanticOutcome,
        SemanticQuery,
        SemanticReject,
        SemanticRequest,
        SemanticResult,
        SemanticValidation,
        SensitiveSqlRewrite;
export 'src/rls/policy_sql.dart'
    show
        defaultAppRole,
        defaultGuardRole,
        directionScopePredicate,
        isSandboxAllowedTable,
        renderPairedForceRlsHelpers,
        renderPairedTableRls,
        renderRls,
        sandboxWritePredicate,
        sensitiveScopePredicate;
export 'src/schema/ddl_policy.dart';
export 'src/schema/modules/command_schema.dart' show CommandSchemaModule;
export 'src/schema/modules/core_schema.dart';
export 'src/schema/modules/cst_schema.dart';
export 'src/schema/modules/doc_schema.dart';
export 'src/schema/modules/ext_schema.dart';
export 'src/schema/modules/imp_schema.dart';
export 'src/schema/modules/plg_epoch_schema.dart';
export 'src/schema/modules/ref_schema.dart';
export 'src/schema/modules/rpt_schema.dart';
export 'src/schema/modules/sys_schema.dart';
export 'src/schema/schema_module.dart';
export 'src/telemetry/ring_buffer.dart';
export 'src/temporal/temporal_columns.dart' show Temporal, temporalColumns;
export 'src/temporal/temporal_errors.dart';
export 'src/temporal/temporal_repository.dart';
export 'src/temporal/temporal_row.dart';
