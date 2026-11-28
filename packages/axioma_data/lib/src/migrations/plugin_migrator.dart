import 'package:axioma_contracts/axioma_contracts.dart';
import 'package:axioma_core/axioma_core.dart' show guardInfra;
import 'package:axioma_data/src/migrations/deployment_persistence.dart';
import 'package:axioma_data/src/schema/ddl_policy.dart';
import 'package:axioma_data/src/schema/schema_module.dart';
import 'package:axioma_utils/axioma_utils.dart';

/// Internal host factory, excluded from the public barrel.
PluginMigrator createPluginMigrator(
  DeploymentPersistence store,
  Clock clock,
  Ulid Function() newId,
) => PluginMigrator._(store, clock, newId);

/// One declared plugin content revision: hash protects against replay
/// substitution.
final class PluginSchemaMigration {
  /// Declares immutable plugin DDL and its content digest.
  PluginSchemaMigration({
    required this.version,
    required this.hash,
    required Iterable<SchemaChange> changes,
  }) : changes = List.unmodifiable(changes);

  /// Contiguous revision in the independent plugin lane.
  final int version;

  /// SHA-256 content digest used to reject altered migration replay.
  final String hash;

  /// Immutable ordered forward-only operations.
  final List<SchemaChange> changes;
}

/// Independent forward-only migration chain inside the plugin's own namespace.
final class PluginMigrator {
  PluginMigrator._(this._store, this.clock, this.newId);

  final DeploymentPersistence _store;

  /// UTC clock used to timestamp successful migration records.
  final Clock clock;

  /// ULID source for migration history records.
  final Ulid Function() newId;

  /// Applies missing plugin revisions atomically, rejecting downgrade or
  /// altered replay.
  Future<Result<void>> apply(
    String pluginKey,
    Iterable<PluginSchemaMigration> input,
  ) async {
    final steps = input.toList();
    var last = 0;
    for (final step in steps) {
      if (step.version != last + 1 ||
          !RegExp(r'^[0-9a-f]{64}$').hasMatch(step.hash)) {
        return Result.failure(
          ValidationFailure(message: 'Invalid plugin migration chain'),
        );
      }
      for (final operation in step.changes) {
        const DdlPolicy().pluginChange(pluginKey, operation);
      }
      last = step.version;
    }
    return guardInfra(
      () => _store.transaction(() async {
        await _store.lockPlugin(pluginKey);
        final registered = await _store.rows('ext_plugin');
        final keys = registered
            .map((row) => row['plugin_key']! as String)
            .toList();
        if (!keys.contains(pluginKey)) {
          throw StateError('Plugin is not installed');
        }
        if (keys.any(
          (key) =>
              key != pluginKey &&
              (key.startsWith('${pluginKey}_') ||
                  pluginKey.startsWith('${key}_')),
        )) {
          throw StateError('Overlapping installed plugin namespaces');
        }
        final projected = Map<String, SchemaTable>.of(_store.tables);
        for (final step in steps) {
          for (final operation in step.changes) {
            const DdlPolicy().pluginChange(
              pluginKey,
              operation,
              knownPluginKeys: keys,
            );
            switch (operation) {
              case CreateExtIndex() ||
                  UpgradeExtRegistry() ||
                  UpgradeTaxReferences():
                throw StateError('Ext indexes require host deployment');
              case CreateTable(:final table):
                if (projected.containsKey(table.name)) {
                  throw StateError('Duplicate plugin table declaration');
                }
                projected[table.name] = table;
                const DdlPolicy().validateReferences(table, projected);
              case AddColumn(:final table, :final column):
                final previous =
                    projected[table] ??
                    (throw StateError('Missing plugin table declaration'));
                final updated = SchemaTable(
                  name: table,
                  columns: [...previous.columns, column],
                  primaryKey: previous.primaryKey,
                  tenant: previous.tenant,
                  temporalKey: previous.temporalKey,
                  references: previous.references,
                  indexes: previous.indexes,
                  exclusiveReferences: previous.exclusiveReferences,
                );
                const DdlPolicy().validateTable(updated, {'${pluginKey}_'});
                projected[table] = updated;
              case CreateIndex(:final table, :final index):
                final previous =
                    projected[table] ??
                    (throw StateError('Missing plugin table declaration'));
                final updated = SchemaTable(
                  name: table,
                  columns: previous.columns,
                  primaryKey: previous.primaryKey,
                  tenant: previous.tenant,
                  temporalKey: previous.temporalKey,
                  references: previous.references,
                  indexes: [...previous.indexes, index],
                  exclusiveReferences: previous.exclusiveReferences,
                );
                const DdlPolicy().validateTable(updated, {'${pluginKey}_'});
                projected[table] = updated;
            }
          }
        }

        final rows = await _store.pluginVersions(pluginKey);
        if (rows.length > steps.length) {
          throw StateError('Plugin schema downgrade forbidden');
        }
        for (var i = 0; i < rows.length; i++) {
          if (rows[i]['schema_version'] != steps[i].version ||
              rows[i]['migration_hash'] != steps[i].hash) {
            throw StateError('Plugin migration replay hash mismatch');
          }
        }
        for (final step in steps.skip(rows.length)) {
          for (final operation in step.changes) {
            await _store.change(operation);
          }
          final now = clock.nowUtc().millisecondsSinceEpoch;
          await _store.insert('ext_plugin_schema_version', {
            'id': newId().toString(),
            'created_at': now,
            'plugin_key': pluginKey,
            'schema_version': step.version,
            'applied_at': now,
            'migration_hash': step.hash,
          });
        }
      }),
      retryable: true,
    );
  }
}
