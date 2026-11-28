import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  test('raw SQL is allowed only under axioma_data/lib/src', () async {
    final temp = Directory.systemTemp.createTempSync('axioma-data-lint-');
    addTearDown(() => temp.deleteSync(recursive: true));
    final plugin = Directory.current.path;
    File(p.join(temp.path, 'pubspec.yaml')).writeAsStringSync('''
name: axioma_data
publish_to: none
environment:
  sdk: ^3.13.0
dependencies:
  drift: ^2.34.2
''');
    File(p.join(temp.path, 'analysis_options.yaml')).writeAsStringSync('''
plugins:
  axioma_lints:
    path: $plugin
''');
    const source = '''
import 'package:drift/drift.dart';
Future<void> runSql(GeneratedDatabase db) async {
  await db.customStatement('SELECT 1');
}
''';
    Directory(p.join(temp.path, 'lib/src')).createSync(recursive: true);
    File(p.join(temp.path, 'lib/src/allowed.dart')).writeAsStringSync(source);
    File(p.join(temp.path, 'lib/forbidden.dart')).writeAsStringSync(source);
    final resolve = await Process.run(
      Platform.resolvedExecutable,
      ['pub', 'get', '--offline'],
      workingDirectory: temp.path,
    );
    expect(resolve.exitCode, 0, reason: '${resolve.stdout}\n${resolve.stderr}');
    final result = await Process.run(
      Platform.resolvedExecutable,
      ['analyze', '--format=machine', '.'],
      workingDirectory: temp.path,
    );
    final output = '${result.stdout}\n${result.stderr}';
    expect(result.exitCode, 3, reason: output);
    final diagnostics = output
        .split('\n')
        .where((line) => RegExp(r'^(ERROR|WARNING|INFO)\|').hasMatch(line))
        .toList();
    expect(diagnostics, hasLength(1), reason: output);
    expect(diagnostics.single.split('|')[2], 'AXIOMA_NO_RAW_SQL');
    expect(diagnostics.single.split('|')[3], endsWith('/lib/forbidden.dart'));
  }, timeout: const Timeout(Duration(minutes: 5)));
}
