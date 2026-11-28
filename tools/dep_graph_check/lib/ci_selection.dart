import 'dart:io';

import 'package:yaml/yaml.dart';

/// Workspace package inputs used to select behavioral consumers.
typedef CiPackage = ({String path, Set<String> dependencies});

/// Reads exactly the declared workspace, including examples and test tools.
Map<String, CiPackage> workspacePackages(Directory root) {
  final manifest =
      loadYaml(File('${root.path}/pubspec.yaml').readAsStringSync()) as YamlMap;
  final packages = <String, CiPackage>{};
  for (final entry in (manifest['workspace'] as YamlList).cast<String>()) {
    final paths = _expand(root, entry);
    for (final path in paths) {
      final file = File('${root.path}/$path/pubspec.yaml');
      if (!file.existsSync()) continue;
      final yaml = loadYaml(file.readAsStringSync()) as YamlMap;
      final name = yaml['name'] as String;
      if (!RegExp(r'^[a-z][a-z0-9_]*$').hasMatch(name)) {
        throw FormatException('Invalid workspace package name: $name');
      }
      packages[name] = (
        path: path,
        dependencies: {
          for (final section in ['dependencies', 'dev_dependencies'])
            ...?((yaml[section] as YamlMap?)?.keys.cast<String>()),
        },
      );
    }
  }
  return packages;
}

Iterable<String> _expand(Directory root, String entry) sync* {
  if (!entry.contains('*')) {
    yield entry;
    return;
  }
  final slash = entry.lastIndexOf('/');
  final parent = slash < 0 ? '' : entry.substring(0, slash + 1);
  if (parent.contains('*')) {
    throw FormatException('Unsupported workspace parent glob: $entry');
  }
  final pattern = RegExp(
    '^${RegExp.escape(entry.substring(slash + 1)).replaceAll(r'\*', '.*')}\$',
  );
  for (final dir in Directory(
    '${root.path}/$parent',
  ).listSync(followLinks: false).whereType<Directory>()) {
    final name = dir.uri.pathSegments.where((s) => s.isNotEmpty).last;
    if (pattern.hasMatch(name)) yield '$parent$name';
  }
}

/// Null means full workspace. Shared or unknown inputs deliberately select all.
/// A package change includes the complete reverse dependency closure, including
/// dev dependencies and examples; an empty diff also uses the full run.
Set<String>? affectedPackages(
  Map<String, CiPackage> packages,
  Iterable<String> changedPaths,
) {
  final selected = <String>{};
  for (final path in changedPaths) {
    if (path.startsWith('tools/dep_graph_check/') ||
        path.startsWith('tools/axioma_lints')) {
      return null;
    }
    final owners = packages.entries.where(
      (entry) => path.startsWith('${entry.value.path}/'),
    );
    if (owners.isEmpty) return null;
    selected.addAll(owners.map((entry) => entry.key));
  }
  if (selected.isEmpty) return null;
  var grew = true;
  while (grew) {
    grew = false;
    for (final entry in packages.entries) {
      if (!selected.contains(entry.key) &&
          entry.value.dependencies.any(selected.contains)) {
        selected.add(entry.key);
        grew = true;
      }
    }
  }
  return selected;
}

/// Produces only validated Melos scope flags, or no flags for a full run.
String melosSelection(Set<String>? packages) {
  if (packages == null) return '';
  final names = packages.toList()..sort();
  if (names.any((name) => !RegExp(r'^[a-z][a-z0-9_]*$').hasMatch(name))) {
    throw const FormatException('Invalid package selection');
  }
  return names.map((name) => '--scope=$name').join(' ');
}
