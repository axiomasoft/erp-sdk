import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';

final String _fixtures = p.normalize(
  p.join(Directory.current.path, '../axioma_lints_fixtures'),
);

Future<List<String>> _analyze(String target, {String? directory}) async {
  final result = await Process.run(Platform.resolvedExecutable, [
    'analyze',
    '--fatal-infos',
    '--format=machine',
    target,
  ], workingDirectory: directory ?? _fixtures);
  final output = '${result.stdout}\n${result.stderr}';
  expect([0, 2, 3], contains(result.exitCode), reason: output);
  return output
      .split('\n')
      .where((line) => RegExp(r'^(ERROR|WARNING|INFO)\|').hasMatch(line))
      .toList();
}

void main() {
  test('fixtures report every expected diagnostic and no extras', () async {
    final expected = <String>[];
    for (final file in Directory(
      p.join(_fixtures, 'test'),
    ).listSync(recursive: true).whereType<File>()) {
      if (!file.path.endsWith('.dart')) continue;
      final lines = file.readAsLinesSync();
      for (var i = 0; i < lines.length; i++) {
        final match = RegExp(
          r'// expect_lint: (axioma_\w+)',
        ).firstMatch(lines[i]);
        if (match != null) {
          expected.add('${file.path}|${i + 2}|${match[1]!.toUpperCase()}');
        }
      }
    }
    expect(expected, isNotEmpty);
    final actual = await _analyze('.');
    expect(
      actual.map((line) {
        final fields = line.split('|');
        return '${fields[3]}|${fields[4]}|${fields[2]}';
      }),
      unorderedEquals(expected),
      reason: actual.join('\n'),
    );
  }, timeout: const Timeout(Duration(minutes: 5)));

  test('canary requires a real native CLI diagnostic', () async {
    final actual = await _analyze('test/canary.dart');
    expect(actual, hasLength(1), reason: actual.join('\n'));
    expect(actual.single.split('|')[2], 'AXIOMA_NO_AUTOINCREMENT');
  }, timeout: const Timeout(Duration(minutes: 5)));

  test('root options inheritance enables the same canary', () async {
    final temp = Directory(p.join(_fixtures, 'test/root_options'))
      ..createSync();
    addTearDown(() => temp.deleteSync(recursive: true));
    File(p.join(temp.path, 'analysis_options.yaml')).writeAsStringSync(
      'include: ../../../../analysis_options.yaml\nlinter:\n  rules:\n    public_member_api_docs: false\n',
    );
    File(
      p.join(_fixtures, 'test/canary.dart'),
    ).copySync(p.join(temp.path, 'canary.dart'));
    final actual = await _analyze('test/root_options/canary.dart');
    expect(
      actual.where((line) => line.split('|')[2] == 'AXIOMA_NO_AUTOINCREMENT'),
      hasLength(1),
    );
  }, timeout: const Timeout(Duration(minutes: 5)));
}
