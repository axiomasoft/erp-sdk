/// Composed storage, typed tenant repositories and forward-only migrations.
library;

export 'package:axioma_contracts/axioma_contracts.dart' show Pagination;

export 'src/db/axioma_database.dart'
    show
        AxiomaDatabase,
        DocumentRecord,
        DocumentRepository,
        OrgDataAccess,
        PartyRecord,
        PartyRepository,
        PluginMigrator,
        PluginSchemaMigration;
export 'src/db/connection/options.dart';
export 'src/migrations/migration_plan.dart';
export 'src/schema/ddl_policy.dart';
export 'src/schema/modules/core_schema.dart';
export 'src/schema/modules/doc_schema.dart';
export 'src/schema/modules/ext_schema.dart';
export 'src/schema/modules/imp_schema.dart';
export 'src/schema/modules/ref_schema.dart';
export 'src/schema/modules/sys_schema.dart';
export 'src/schema/schema_module.dart';
