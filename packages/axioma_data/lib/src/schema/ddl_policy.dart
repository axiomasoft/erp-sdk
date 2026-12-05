import 'package:axioma_data/src/schema/schema_module.dart';
import 'package:axioma_data/src/temporal/temporal_columns.dart'
    show temporalColumns;

/// Fail-closed schema and namespace policy applied before opening any database.
final class DdlPolicy {
  /// Creates the fail-closed declarative DDL policy.
  const DdlPolicy();

  /// Rejects unsafe SQL identifiers before any interpolation.
  void identifier(String value) {
    if (value.length > 63 || !RegExp(r'^[a-z][a-z0-9_]*$').hasMatch(value)) {
      throw ArgumentError.value(value, 'identifier', 'Unsafe SQL identifier');
    }
  }

  /// Checks namespace ownership, primitives, keys and reference shape.
  void validateTable(SchemaTable table, Set<String> prefixes) {
    identifier(table.name);
    if (table.financePolicy != null &&
        (!table.tenant ||
            table.name !=
                switch (table.financePolicy!) {
                  FinanceTablePolicy.entry => 'fin_journal_entry',
                  FinanceTablePolicy.line => 'fin_journal_line',
                  FinanceTablePolicy.group => 'fin_posting_group',
                  FinanceTablePolicy.period => 'fin_period_close',
                })) {
      throw StateError('Invalid finance enforcement target');
    }
    final financePolicy = const {
      'fin_journal_entry': FinanceTablePolicy.entry,
      'fin_journal_line': FinanceTablePolicy.line,
      'fin_posting_group': FinanceTablePolicy.group,
      'fin_period_close': FinanceTablePolicy.period,
    }[table.name];
    if (financePolicy != null && financePolicy != table.financePolicy) {
      throw StateError('Financial append policy is required');
    }
    if (financePolicy != null) {
      final required = switch (financePolicy) {
        FinanceTablePolicy.entry => {
          'sequence': StorageType.int64,
          'group_count': StorageType.int64,
          'classification_version': StorageType.int64,
          'functional_currency': StorageType.text,
        },
        FinanceTablePolicy.line => {
          'side': StorageType.text,
          'amount_minor': StorageType.int64,
          'base_amount_minor': StorageType.int64,
          'entry_id': StorageType.text,
        },
        FinanceTablePolicy.group => {
          'entry_id': StorageType.text,
          'sequence': StorageType.int64,
          'effective_date': StorageType.text,
          'payload': StorageType.text,
        },
        FinanceTablePolicy.period => {
          'kind': StorageType.text,
          'period_end': StorageType.text,
        },
      };
      for (final field in required.entries) {
        if (!table.columns.any(
          (c) => c.name == field.key && c.type == field.value && !c.nullable,
        )) {
          throw StateError('Invalid financial enforcement field ${field.key}');
        }
      }
    }
    if (!prefixes.any(table.name.startsWith)) {
      throw StateError('Foreign table ${table.name}');
    }
    final names = <String>{};
    for (final column in table.columns) {
      identifier(column.name);
      if (!names.add(column.name)) throw StateError('Duplicate column');
      if (column.isUlid && column.type != StorageType.text) {
        throw StateError('ULID constraint requires text column ${column.name}');
      }
      final value = column.defaultValue;
      if (value != null &&
          !switch (column.type) {
            StorageType.text => value is String,
            StorageType.int64 => value is int,
            StorageType.boolean => value is bool,
            StorageType.blob => false,
          }) {
        throw StateError('Invalid column default');
      }
    }
    if (table.primaryKey.isEmpty || !names.containsAll(table.primaryKey)) {
      throw StateError('Missing primary key');
    }
    if (table.tenant &&
        !table.columns.any(
          (c) =>
              c.name == 'org_id' && c.type == StorageType.text && !c.nullable,
        )) {
      throw StateError('Tenant table requires non-null org_id');
    }
    if (table.tenant &&
        !table.references.any(
          (r) =>
              r.table == 'core_organization' &&
              r.columns.length == 1 &&
              r.columns.single == 'org_id' &&
              r.targetColumns.length == 1 &&
              r.targetColumns.single == 'id',
        )) {
      throw StateError('Tenant table requires organization foreign key');
    }
    if (table.temporalKey.isNotEmpty) {
      if (table.temporalKey.toSet().length != table.temporalKey.length ||
          !names.containsAll(table.temporalKey) ||
          (table.tenant && table.temporalKey.first != 'org_id') ||
          table.primaryKey.length != 1 ||
          table.primaryKey.single != 'id') {
        throw StateError('Invalid temporal key');
      }
      for (final expected in temporalColumns) {
        final actual = table.columns.where((c) => c.name == expected.name);
        if (actual.length != 1 ||
            actual.single.type != expected.type ||
            actual.single.nullable != expected.nullable ||
            actual.single.defaultValue != null) {
          throw StateError('Invalid temporal column ${expected.name}');
        }
      }
      for (final key in table.temporalKey) {
        final c = table.columns.firstWhere((c) => c.name == key);
        if (c.nullable ||
            ![StorageType.text, StorageType.int64].contains(c.type) ||
            temporalColumns.any((c) => c.name == key)) {
          throw StateError('Invalid temporal business key');
        }
      }
      for (final suffix in [
        '_key_valid',
        '_current',
        '_no_overlap',
        '_temporal_fk',
      ]) {
        identifier('${table.name}$suffix');
      }
      if (names.contains('validity')) {
        throw StateError('Reserved temporal column');
      }
    }
    for (final index in table.extIndexes) {
      if (index.entity != table.name ||
          !names.contains('ext') ||
          names.contains(index.columnName)) {
        throw StateError('Invalid extension index');
      }
      identifier(index.indexName);
    }
    for (final index in table.indexes) {
      identifier(index.name);
      if (index.columns.isEmpty || !names.containsAll(index.columns)) {
        throw StateError('Invalid index');
      }
      if (index.whereIsNull case final whereCol?) {
        identifier(whereCol);
        if (!names.contains(whereCol)) {
          throw StateError('Invalid index filter column $whereCol');
        }
      }
    }
    for (final ref in table.references) {
      identifier(ref.table);
      ref.targetColumns.forEach(identifier);
      if (ref.columns.isEmpty ||
          ref.columns.length != ref.targetColumns.length ||
          !names.containsAll(ref.columns)) {
        throw StateError('Invalid foreign key');
      }
    }
    if (table.exclusiveReferences.isNotEmpty &&
        (table.exclusiveReferences.length != 2 ||
            !names.containsAll(table.exclusiveReferences))) {
      throw StateError('Invalid exclusive references');
    }
  }

  /// Validates the complete composed catalog before opening storage.
  void validateComposition(Iterable<SchemaModule> modules) {
    final tables = <String, SchemaTable>{};

    final indexes = <String>{};
    for (final module in modules) {
      identifier(module.key);
      for (final prefix in module.prefixes) {
        identifier(prefix);
        if (prefix.startsWith('plg_')) {
          throw StateError('Plugins use independent migrations');
        }
      }
      for (final table in module.tables) {
        validateTable(table, module.prefixes);
        if (tables.containsKey(table.name)) {
          throw StateError('Duplicate table ${table.name}');
        }
        tables[table.name] = table;
        for (final index in [
          ...table.indexes.map((i) => i.name),
          ...table.extIndexes.map((i) => i.indexName),
        ]) {
          if (!indexes.add(index)) {
            throw StateError('Duplicate index $index');
          }
        }
      }
    }
    for (final module in modules) {
      for (final seed in module.seeds) {
        if (tables[seed.table]?.temporalKey.isNotEmpty ?? false) {
          throw StateError('Temporal content must use supersede');
        }
      }
      for (final step in module.migrations) {
        for (final change in step.changes) {
          final target = switch (change) {
            CreateTable(:final table) => table.name,
            CreateExtIndex(:final index) => index.entity,
            UpgradeExtRegistry() => 'ext_field_def',
            UpgradeTaxReferences() => 'ref_jurisdiction',
            AddColumn(:final table) || CreateIndex(:final table) => table,
          };
          identifier(target);
          if (!module.prefixes.any(target.startsWith)) {
            throw StateError('Migration targets another module namespace');
          }
          switch (change) {
            case UpgradeTaxReferences():
              if (!UpgradeTaxReferences.tables.every(tables.containsKey) ||
                  tables['ref_jurisdiction']!.temporalKey.isEmpty) {
                throw StateError('Missing tax reference declarations');
              }
            case UpgradeExtRegistry():
              if (tables['ext_field_def']?.temporalKey.isEmpty ?? true) {
                throw StateError('Missing versioned registry declaration');
              }
            case CreateExtIndex(:final index):
              identifier(index.indexName);
              identifier(index.columnName);
              if (!(tables[index.entity]?.extIndexes.any(
                    (i) =>
                        i.indexName == index.indexName && i.type == index.type,
                  ) ??
                  false)) {
                throw StateError('Ext index missing from complete schema');
              }
            case CreateTable(:final table):
              validateTable(table, module.prefixes);
              validateReferences(table, tables);
            case AddColumn(:final column):
              validateTable(
                SchemaTable(
                  name: target,
                  columns: [column],
                  primaryKey: [column.name],
                ),
                module.prefixes,
              );
            case CreateIndex(:final index):
              identifier(index.name);
              if (index.columns.isEmpty ||
                  !(tables[target]?.columns
                          .map((c) => c.name)
                          .toSet()
                          .containsAll(index.columns) ??
                      false)) {
                throw StateError('Invalid migration index');
              }
              if (index.whereIsNull case final whereCol?) {
                identifier(whereCol);
                if (!(tables[target]?.columns
                        .map((c) => c.name)
                        .toSet()
                        .contains(whereCol) ??
                    false)) {
                  throw StateError('Invalid migration index filter column');
                }
              }
          }
        }
      }
    }
    for (final table in tables.values) {
      validateReferences(table, tables);
    }
  }

  /// Applies the same tenant-reference rule to core and runtime plugin schemas.
  void validateReferences(SchemaTable table, Map<String, SchemaTable> tables) {
    for (final ref in table.references) {
      final target = tables[ref.table];
      if (target == null) {
        throw StateError('Missing referenced table ${ref.table}');
      }
      final sourceOrg = table.name == 'core_organization' ? 'id' : 'org_id';
      if (target.tenant &&
          ((!table.tenant && table.name != 'core_organization') ||
              !ref.columns.contains(sourceOrg) ||
              !ref.targetColumns.contains('org_id') ||
              ref.columns.indexOf(sourceOrg) !=
                  ref.targetColumns.indexOf('org_id'))) {
        throw StateError('Cross-org foreign key on ${table.name}');
      }
      if (!target.columns
          .map((c) => c.name)
          .toSet()
          .containsAll(ref.targetColumns)) {
        throw StateError('Missing reference columns');
      }
    }
  }

  /// Rejects core DDL and ambiguous or foreign plugin namespaces.
  void pluginChange(
    String pluginKey,
    SchemaChange change, {
    Iterable<String> knownPluginKeys = const [],
  }) {
    identifier(pluginKey);
    if (!RegExp(r'^plg_[a-z][a-z0-9_]*$').hasMatch(pluginKey)) {
      throw StateError('Invalid plugin namespace');
    }

    final table = switch (change) {
      CreateTable(:final table) => table.name,
      CreateExtIndex(:final index) => index.entity,
      UpgradeExtRegistry() => 'ext_field_def',
      UpgradeTaxReferences() => 'ref_jurisdiction',

      AddColumn(:final table) || CreateIndex(:final table) => table,
    };
    final owners =
        knownPluginKeys.where((key) => table.startsWith('${key}_')).toList()
          ..sort((a, b) => b.length.compareTo(a.length));
    if (owners.isNotEmpty && owners.first != pluginKey) {
      throw StateError('DDL targets another plugin owner');
    }
    if (!table.startsWith('${pluginKey}_')) {
      throw StateError('Runtime DDL on core forbidden');
    }
    switch (change) {
      case CreateExtIndex() || UpgradeExtRegistry() || UpgradeTaxReferences():
        throw StateError('Ext indexes belong to host deployments');
      case CreateTable(:final table):
        if (!table.tenant) {
          throw StateError('Plugin entity tables must be tenant scoped');
        }
        validateTable(table, {'${pluginKey}_'});
      case AddColumn(:final column):
        identifier(column.name);
      case CreateIndex(:final index):
        identifier(index.name);
        if (!index.name.startsWith('${pluginKey}_')) {
          throw StateError('Foreign index namespace');
        }
        index.columns.forEach(identifier);
        if (index.whereIsNull case final whereCol?) {
          identifier(whereCol);
        }
    }
  }
}
