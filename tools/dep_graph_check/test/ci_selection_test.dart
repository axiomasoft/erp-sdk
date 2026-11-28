import 'dart:io';

import 'package:dep_graph_check/ci_selection.dart';
import 'package:test/test.dart';

void main() {
  test('real workspace expands prefix globs and includes consumers', () {
    final packages = workspacePackages(Directory.current.parent.parent);
    expect(packages, hasLength(25));
    expect(packages, contains('axioma_core'));
    expect(packages, contains('example_plugin'));
    expect(packages, isNot(contains('agentools_bridge')));
    final selected = affectedPackages(packages, [
      'packages/axioma_core/lib/axioma_core.dart',
    ]);
    expect(selected, isNotNull);
    expect(
      selected,
      containsAll(['axioma_mcp', 'axioma_assistant', 'schema_export']),
    );
  });
  const packages = <String, CiPackage>{
    'core': (path: 'packages/core', dependencies: {}),
    'data': (path: 'packages/data', dependencies: {'core'}),
    'mcp': (path: 'packages/mcp', dependencies: {'core'}),
    'assistant': (path: 'packages/assistant', dependencies: {'mcp', 'data'}),
    'example': (path: 'examples/example', dependencies: {'assistant'}),
    'unrelated': (path: 'packages/unrelated', dependencies: {}),
  };
  test('core change selects transitive consumers and examples', () {
    expect(affectedPackages(packages, ['packages/core/lib/source.dart']), {
      'core',
      'data',
      'mcp',
      'assistant',
      'example',
    });
    expect(affectedPackages(packages, ['packages/mcp/test/test.dart']), {
      'mcp',
      'assistant',
      'example',
    });
  });
  test('shared inputs and empty diff select the full workspace', () {
    for (final path in [
      'pubspec.lock',
      'pubspec.yaml',
      'analysis_options.yaml',
      '.github/workflows/ci.yaml',
      'tools/dep_graph_check/lib/ci_selection.dart',
    ]) {
      expect(affectedPackages(packages, [path]), isNull, reason: path);
    }
    expect(affectedPackages(packages, []), isNull);
  });
  test('selection flags are deterministic and cannot contain shell text', () {
    expect(melosSelection({'mcp', 'core'}), '--scope=core --scope=mcp');
    expect(melosSelection(null), '');
    expect(() => melosSelection({'bad name'}), throwsFormatException);
  });
}
