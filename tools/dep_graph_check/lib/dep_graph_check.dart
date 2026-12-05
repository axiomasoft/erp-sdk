import 'dart:io';

import 'package:yaml/yaml.dart';

/// Canonical core count; P0.4 adds 17th core package `axioma_agentools`.
const expectedCorePackages = 17;

/// Direct edges in plans/erp/02_Codebase_Architecture.md §3.1.
const Map<String, Set<String>> kAllowedDirect = {
  'axioma_contracts': {},
  'axioma_ir': {'axioma_contracts'},
  'axioma_query_dsl': {'axioma_contracts', 'axioma_ir'},
  'axioma_module_api': {'axioma_contracts', 'axioma_ir', 'axioma_query_dsl'},
  'axioma_dev_runtime': {'axioma_contracts', 'axioma_module_api'},
  'axioma_cli': {'axioma_contracts', 'axioma_module_api'},
  'axioma_dev_mcp': {
    'axioma_contracts',
    'axioma_module_api',
    'axioma_ir',
    'axioma_query_dsl',
    'axioma_cli',
  },
  'axioma_dev_sdk': {
    'axioma_contracts',
    'axioma_module_api',
    'axioma_dev_runtime',
    'axioma_cli',
    'axioma_ir',
    'axioma_query_dsl',
    'axioma_dev_mcp',
  },
  'axioma_utils': {'axioma_contracts'},
  'axioma_events': {'axioma_utils'},
  'axioma_core': {'axioma_events', 'axioma_utils', 'axioma_module_api'},
  'axioma_plugins': {'axioma_core', 'axioma_module_api'},
  'axioma_router': {'axioma_core'},
  'axioma_data': {'axioma_core'},
  'axioma_sync': {'axioma_data'},
  'axioma_authz': {'axioma_data'},
  'axioma_tax': {'axioma_data'},
  'axioma_regcontent': {'axioma_tax', 'axioma_data'},
  'axioma_finance': {'axioma_tax', 'axioma_data'},
  'axioma_fiscal': {'axioma_tax', 'axioma_core'},
  'axioma_receipt': {'axioma_core', 'axioma_data'},
  'axioma_ui': {'axioma_router', 'axioma_core'},
  'axioma_agentools': {
    'axioma_core',
    'axioma_data',
    'axioma_authz',
    'axioma_utils',
  },
  'axioma_mcp': {'axioma_core', 'axioma_agentools'},
  'axioma_assistant': {
    'axioma_mcp',
    'axioma_core',
    'axioma_data',
    'axioma_agentools',
  },
};

/// Freezed runtime annotations implement the approved Freezed dependency.
const contractsThirdParty = {
  'meta',
  'freezed',
  'freezed_annotation',
  'decimal',
};

/// Computes the dependencies automatically allowed by §3.1.
Map<String, Set<String>> transitiveClosure(Map<String, Set<String>> direct) {
  final memo = <String, Set<String>>{};
  Set<String> visit(String pkg, Set<String> path) {
    if (memo.containsKey(pkg)) return memo[pkg]!;
    if (path.contains(pkg)) {
      throw StateError('Цикл в матрице §3.1: ${[...path, pkg].join(' -> ')}');
    }
    final out = <String>{...?direct[pkg]};
    for (final d in {...out}) {
      out.addAll(visit(d, {...path, pkg}));
    }
    return memo[pkg] = out;
  }

  for (final pkg in direct.keys) {
    visit(pkg, {});
  }
  return memo;
}

/// A dependency or topology violation.
class Violation {
  /// Creates a violation with its owning package.
  Violation(this.package, this.message);

  /// Package or workspace owning the violation.
  final String package;

  /// Human-readable reason.
  final String message;

  @override
  String toString() => '$package: $message';
}

/// Checks only core packages and public contracts, excluding integrations.
List<Violation> checkWorkspace(Directory root) {
  final allowed = transitiveClosure(kAllowedDirect);
  final violations = <Violation>[];
  final seen = <String>{};
  var coreCount = 0;
  for (final group in ['packages', 'contracts']) {
    final directory = Directory('${root.path}/$group');
    if (!directory.existsSync()) {
      violations.add(Violation('workspace', 'Missing $group directory'));
      continue;
    }
    final packages =
        directory
            .listSync(followLinks: false)
            .whereType<Directory>()
            .where(
              (dir) => dir.uri.pathSegments
                  .where((s) => s.isNotEmpty)
                  .last
                  .startsWith('axioma_'),
            )
            .toList()
          ..sort((a, b) => a.path.compareTo(b.path));
    if (group == 'packages') coreCount = packages.length;
    for (final package in packages) {
      final file = File('${package.path}/pubspec.yaml');
      if (!file.existsSync()) {
        violations.add(Violation(package.path, 'Missing pubspec.yaml'));
        continue;
      }
      final yaml = loadYaml(file.readAsStringSync());
      if (yaml is! YamlMap || yaml['name'] is! String) {
        violations.add(Violation(package.path, 'Missing package name'));
        continue;
      }
      final name = yaml['name'] as String;
      if (!seen.add(name)) violations.add(Violation(name, 'Duplicate package'));
      if (!allowed.containsKey(name)) {
        violations.add(Violation(name, 'Package absent from matrix §3.1'));
        continue;
      }
      final deps = yaml['dependencies'];
      if (deps == null) continue;
      if (deps is! YamlMap) {
        violations.add(Violation(name, 'dependencies must be a mapping'));
        continue;
      }
      for (final dep in deps.keys.cast<String>()) {
        if (dep.startsWith('axioma_') && !allowed[name]!.contains(dep)) {
          violations.add(Violation(name, 'Forbidden dependency: $dep (§3.1)'));
        } else if (name == 'axioma_contracts' &&
            !dep.startsWith('axioma_') &&
            !contractsThirdParty.contains(dep)) {
          violations.add(
            Violation(
              name,
              'Third-party dependency outside contracts allowlist: $dep',
            ),
          );
        }
      }
    }
  }
  if (coreCount != expectedCorePackages) {
    violations.add(
      Violation(
        'workspace',
        'Expected $expectedCorePackages core packages, found $coreCount '
            '(P1.10 owns changes)',
      ),
    );
  }
  for (final missing in kAllowedDirect.keys.toSet().difference(seen)) {
    violations.add(Violation(missing, 'Package required by §3.1 is missing'));
  }
  return violations;
}
