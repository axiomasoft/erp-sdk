import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

void main() {
  final root = Directory('../..').absolute.path;
  Future<ProcessResult> verify(String path) => Process.run(
    Platform.resolvedExecutable,
    ['run', 'tool/platform_acceptance.dart', '--manifest', path],
    workingDirectory: root,
  );
  test(
    'pending inventory and renamed PASS without receipts are rejected',
    () async {
      final pending = await verify(
        'plans/archive/ERP-IMPL/artifacts/P7.8/evidence.json',
      );
      expect(pending.exitCode, 1);
      expect(pending.stderr, contains('REJECTED'));
      final temp = Directory.systemTemp.createTempSync('platform-evidence-');
      addTearDown(() => temp.deleteSync(recursive: true));
      final source =
          jsonDecode(
                File(
                  '$root/plans/archive/ERP-IMPL/artifacts/P7.8/evidence.json',
                ).readAsStringSync(),
              )
              as Map<String, Object?>;
      source['status'] = 'PASS';
      final file = File('${temp.path}/evidence.json')
        ..writeAsStringSync(jsonEncode(source));
      expect((await verify(file.path)).exitCode, 1);
      source['unknown'] = 'untrusted-secret';
      file.writeAsStringSync(jsonEncode(source));
      final bad = await verify(file.path);
      expect(bad.exitCode, 1);
      expect(bad.stderr, isNot(contains('untrusted-secret')));
    },
  );
}
