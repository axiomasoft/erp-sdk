import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';

final String _fixtures = p.join(Directory.current.path, 'test', 'fixtures');

Future<List<List<String>>> _diagnostics(String relative) async {
  final directory = p.join(_fixtures, relative);
  final resolve = await Process.run(
    Platform.resolvedExecutable,
    ['pub', 'get', '--offline'],
    workingDirectory: directory,
  );
  expect(resolve.exitCode, 0, reason: '${resolve.stdout}\n${resolve.stderr}');
  final result = await Process.run(
    Platform.resolvedExecutable,
    ['analyze', '--format=machine', '.'],
    workingDirectory: directory,
  );
  final output = '${result.stdout}\n${result.stderr}';
  expect([0, 3], contains(result.exitCode), reason: output);
  return output
      .split('\n')
      .where((line) => RegExp(r'^(ERROR|WARNING|INFO)\|').hasMatch(line))
      .map((line) => line.split('|'))
      .where((fields) => fields[2].startsWith('AXIOMA_'))
      .toList();
}

void main() {
  test('finance fixtures catch tax, dynamic and domain imports only', () async {
    final diagnostics = await _diagnostics('axioma_finance');
    expect(
      diagnostics.map((fields) => fields[2]),
      unorderedEquals([
        'AXIOMA_NO_DYNAMIC_PUBLIC',
        'AXIOMA_NO_DYNAMIC_PUBLIC',
        'AXIOMA_NO_DYNAMIC_PUBLIC',
        'AXIOMA_NO_DYNAMIC_PUBLIC',
        'AXIOMA_NO_DYNAMIC_PUBLIC',
        'AXIOMA_NO_DYNAMIC_PUBLIC',
        'AXIOMA_NO_DYNAMIC_PUBLIC',
        'AXIOMA_NO_DYNAMIC_PUBLIC',
        'AXIOMA_NO_DYNAMIC_PUBLIC',
        'AXIOMA_NO_TAX_LITERALS',
        'AXIOMA_NO_TAX_LITERALS',
        'AXIOMA_NO_FLUTTER_IN_DOMAIN',
      ]),
      reason: diagnostics.join('\n'),
    );
    final publicLeaks = diagnostics.where(
      (f) => f[2] == 'AXIOMA_NO_DYNAMIC_PUBLIC',
    );
    expect(
      publicLeaks.every((f) => f[3].endsWith('/axioma_finance.dart')),
      isTrue,
    );
    for (final name in [
      'BadGeneric',
      'BadInherited',
      'inferredDynamic',
      'BadAlias',
      'BadConstructor',
      'rawCollection',
    ]) {
      expect(
        publicLeaks.any((f) => f.last.contains(name)),
        isTrue,
        reason: name,
      );
    }
    expect(
      publicLeaks.any(
        (f) => f.last.contains('GoodApi') || f.last.contains('HiddenBad'),
      ),
      isFalse,
    );
    expect(
      diagnostics.where((fields) => fields[3].endsWith('/good.dart')),
      isEmpty,
    );
  }, timeout: const Timeout(Duration(minutes: 5)));

  test('contracts fixture catches concrete import and matrix edge', () async {
    final diagnostics = await _diagnostics('contracts/axioma_contracts');
    expect(
      diagnostics.map((fields) => fields[2]),
      unorderedEquals([
        'AXIOMA_CONTRACTS_ISOLATED',
        'AXIOMA_DEP_MATRIX',
      ]),
      reason: diagnostics.join('\n'),
    );
    expect(
      diagnostics.where((fields) => fields[3].endsWith('/good.dart')),
      isEmpty,
    );
  }, timeout: const Timeout(Duration(minutes: 5)));
}
