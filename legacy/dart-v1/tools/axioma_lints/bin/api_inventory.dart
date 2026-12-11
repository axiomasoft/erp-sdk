import 'dart:convert';
import 'dart:io';

import 'package:axioma_lints/src/api_inventory.dart';
import 'package:path/path.dart' as p;
import 'package:yaml/yaml.dart';

/// Check the host inventory; --write explicitly accepts a delta.
void main(List<String> args) {
  final root = p.normalize(
    p.join(File.fromUri(Platform.script).parent.path, '../../..'),
  );
  final packages = <String, String>{};
  for (final base in ['packages', 'contracts']) {
    for (final dir in Directory(
      p.join(root, base),
    ).listSync().whereType<Directory>()) {
      if (!p.basename(dir.path).startsWith('axioma_')) continue;
      final manifest =
          loadYaml(File(p.join(dir.path, 'pubspec.yaml')).readAsStringSync())
              as YamlMap;
      packages[manifest['name'] as String] = dir.path;
    }
  }
  if (packages.length != 25) throw StateError('Review SDK package inventory');
  final inventory = ApiInventory(packages);
  final baseline = Directory(p.join(root, 'tools/host_api_baselines'))
    ..createSync(recursive: true);
  final delta = <String>[];
  for (final name in packages.keys.toList()..sort()) {
    final lib = Directory(p.join(packages[name]!, 'lib'));
    final entries =
        lib
            .listSync(recursive: true)
            .whereType<File>()
            .where(
              (f) =>
                  f.path.endsWith('.dart') &&
                  !p.split(p.relative(f.path, from: lib.path)).contains('src'),
            )
            .toList()
          ..sort((a, b) => a.path.compareTo(b.path));
    final current = const JsonEncoder.withIndent('  ').convert({
      'package': name,
      'audience': packages[name]!.contains('/contracts/')
          ? 'module SDK'
          : 'trusted host',
      'entrypoints': {
        for (final entry in entries)
          p.relative(entry.path, from: lib.path): inventory.surface(entry.path),
      },
    });
    final file = File(p.join(baseline.path, '$name.json'));
    if (args.contains('--write')) {
      file.writeAsStringSync('$current\n');
    } else if (!file.existsSync() || file.readAsStringSync() != '$current\n') {
      delta.add(name);
      final output = File(p.join(root, 'build/host_api/$name.json'));
      output.parent.createSync(recursive: true);
      output.writeAsStringSync('$current\n');
    }
  }
  if (delta.isNotEmpty) {
    stderr.writeln(
      'API review required: ${delta.join(', ')}. Candidates: build/host_api/.',
    );
    exitCode = 1;
  } else {
    stdout.writeln(
      'Host/source export inventory: ${packages.length} packages PASS',
    );
  }
}
