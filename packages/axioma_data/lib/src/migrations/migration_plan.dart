import 'package:axioma_data/src/schema/schema_module.dart';

/// Deterministic topological module order × monotonic local revision order.
final class MigrationPlan {
  /// Validates dependencies and orders module revisions before storage opens.
  MigrationPlan(Iterable<SchemaModule> input, {required this.schemaVersion}) {
    if (schemaVersion < 1) throw ArgumentError('Invalid schemaVersion');
    final byKey = <String, SchemaModule>{};
    for (final module in input) {
      if (byKey.containsKey(module.key)) {
        throw StateError('Duplicate schema module');
      }
      byKey[module.key] = module;
    }
    final ordered = <SchemaModule>[];
    final visiting = <String>{};
    final done = <String>{};
    void visit(String key) {
      if (done.contains(key)) return;
      final module =
          byKey[key] ?? (throw StateError('Missing schema dependency: $key'));
      if (!visiting.add(key)) throw StateError('Schema dependency cycle');

      module.dependencies.toList()
        ..sort()
        ..forEach(visit);
      visiting.remove(key);
      done.add(key); // Dependency traversal is complete.
      final steps = module.migrations;
      var previousLocal = 0;
      var previousGlobal = 0;
      for (final step in steps) {
        if (step.moduleVersion <= previousLocal ||
            step.schemaVersion < previousGlobal ||
            step.schemaVersion < 1 ||
            step.schemaVersion > schemaVersion) {
          throw StateError('Invalid module revision order');
        }
        previousLocal = step.moduleVersion;
        previousGlobal = step.schemaVersion;
      }
      ordered.add(module);
    }

    (byKey.keys.toList()..sort()).forEach(visit);
    modules = List.unmodifiable(ordered);
  }

  /// Position on the single host schema version lane.
  final int schemaVersion;

  /// Modules in deterministic dependency order.
  late final List<SchemaModule> modules;

  /// Flattens selected revisions in module dependency and local revision order.
  List<SchemaChange> upgrades(int from, int to) => [
    for (final module in modules)
      for (final step in module.migrations)
        if (step.schemaVersion > from && step.schemaVersion <= to)
          ...step.changes,
  ];
}
