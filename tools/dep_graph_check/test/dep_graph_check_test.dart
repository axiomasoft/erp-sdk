import 'dart:io';

import 'package:dep_graph_check/dep_graph_check.dart';
import 'package:test/test.dart';

void main() {
  late Directory root;

  void write(String name, List<String> deps) {
    final group =
        {
          'axioma_contracts',
          'axioma_ir',
          'axioma_query_dsl',
          'axioma_module_api',
          'axioma_dev_runtime',
          'axioma_cli',
          'axioma_dev_mcp',
          'axioma_dev_sdk',
        }.contains(name)
        ? 'contracts'
        : 'packages';
    final file = File('${root.path}/$group/$name/pubspec.yaml');
    file.parent.createSync(recursive: true);
    file.writeAsStringSync(
      'name: $name\ndependencies:\n'
      '${deps.map((d) => '  $d: any\n').join()}',
    );
  }

  setUp(() {
    root = Directory.systemTemp.createTempSync('axioma-depgraph-');
    for (final name in kAllowedDirect.keys) {
      write(name, kAllowedDirect[name]!.toList());
    }
  });
  tearDown(() => root.deleteSync(recursive: true));

  test('direct and transitive canonical dependencies pass', () {
    write('axioma_data', ['axioma_core', 'axioma_utils']);
    write('axioma_contracts', ['freezed_annotation', 'decimal', 'meta']);
    expect(checkWorkspace(root), isEmpty);
  });
  test('upward dependency fails with its owner and target', () {
    write('axioma_utils', ['axioma_core']);
    final result = checkWorkspace(root);
    expect(result, hasLength(1));
    expect(result.single.toString(), contains('axioma_utils'));
    expect(result.single.toString(), contains('axioma_core'));
  });
  test('contracts forbid unrelated third-party dependencies', () {
    write('axioma_contracts', ['http']);
    expect(checkWorkspace(root).single.message, contains('http'));
  });
  test('integration bridge is excluded from the core matrix and count', () {
    final file = File('${root.path}/packages/agentools_bridge/pubspec.yaml');
    file.parent.createSync();
    file.writeAsStringSync(
      'name: agentools_bridge\ndependencies:\n  agentools: any\n',
    );
    expect(checkWorkspace(root), isEmpty);
  });
  test('missing core package fails the counter', () {
    Directory('${root.path}/packages/axioma_utils').deleteSync(recursive: true);
    expect(
      checkWorkspace(root).map((v) => v.message),
      contains(contains('found 16')),
    );
  });
  test('extra core package fails the counter and matrix', () {
    write('axioma_extra', []);
    expect(
      checkWorkspace(root).map((v) => v.message),
      contains(contains('found 18')),
    );
  });
  test('same count with wrong package identity cannot pass', () {
    Directory('${root.path}/packages/axioma_utils').deleteSync(recursive: true);
    write('axioma_extra', []);
    expect(checkWorkspace(root), isNotEmpty);
  });
  test('cycles in the matrix are rejected', () {
    expect(
      () => transitiveClosure({
        'a': {'b'},
        'b': {'a'},
      }),
      throwsStateError,
    );
  });
}
