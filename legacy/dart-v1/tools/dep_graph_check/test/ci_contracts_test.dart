import 'dart:io';

import 'package:dep_graph_check/ci_contracts.dart';
import 'package:test/test.dart';

void main() {
  final root = Directory.current.parent.parent;
  test('tag inventory parses multiline metadata, not comments or data', () {
    expect(
      declaredSuiteTags('''
@Tags([
  'property',
])
library;
const text = "tags: ['golden']";
// @Tags(['golden'])
void main() {
  test('case', () {}, tags: [
    if (pg) 'pg' else 'sqlite',
  ]);
}
'''),
      {'property', 'pg', 'sqlite'},
    );
  });
  test('CLI and IDE matrices stay in parity; changed edge fails', () {
    expect(checkLintMatrix(root), isEmpty);
    final source =
        File(
          '${root.path}/tools/axioma_lints/lib/src/dep_matrix.dart',
        ).readAsStringSync().replaceFirst(
          "'axioma_data': {'axioma_core'}",
          "'axioma_data': {'axioma_ui'}",
        );
    expect(checkLintMatrix(root, source: source).single.package, 'axioma_data');
    expect(checkLintMatrix(root, source: 'unsupported'), isNotEmpty);
  });
  test(
    'all tagged suites selected; removing finance catches lost FX suite',
    () {
      expect(checkTaggedLanes(root), isEmpty);
      final manifest = File(
        '${root.path}/pubspec.yaml',
      ).readAsStringSync().replaceFirst('--scope=axioma_finance ', '');
      final failures = checkTaggedLanes(root, manifest: manifest);
      expect(
        failures.any(
          (v) =>
              v.package == 'axioma_finance' &&
              v.message.contains('test:sqlite'),
        ),
        isTrue,
      );
    },
  );
}
