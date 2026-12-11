import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  test(
    'trina_grid and trina_grid_lean imports are allowed only in '
    'axioma_ui/lib/catalog/adapters/',
    () async {
      final temp = Directory.systemTemp.createTempSync('axioma-trina-lint-');
      addTearDown(() => temp.deleteSync(recursive: true));
      final plugin = Directory.current.path;

      File(p.join(temp.path, 'pubspec.yaml')).writeAsStringSync('''
name: axioma_ui
publish_to: none
environment:
  sdk: ^3.13.0
''');
      File(p.join(temp.path, 'analysis_options.yaml')).writeAsStringSync('''
plugins:
  axioma_lints:
    path: $plugin
''');
      const source = '''
// ignore_for_file: uri_does_not_exist
import 'package:trina_grid_lean/trina_grid_lean.dart';
import 'package:trina_grid/trina_grid.dart';
''';
      Directory(p.join(temp.path, 'lib/catalog/adapters')).createSync(
        recursive: true,
      );
      File(
        p.join(temp.path, 'lib/catalog/adapters/allowed.dart'),
      ).writeAsStringSync(source);
      File(p.join(temp.path, 'lib/forbidden.dart')).writeAsStringSync(source);

      final resolve = await Process.run(
        Platform.resolvedExecutable,
        ['pub', 'get', '--offline'],
        workingDirectory: temp.path,
      );
      expect(
        resolve.exitCode,
        0,
        reason: '${resolve.stdout}\n${resolve.stderr}',
      );

      final result = await Process.run(
        Platform.resolvedExecutable,
        ['analyze', '--format=machine', '.'],
        workingDirectory: temp.path,
      );
      final output = '${result.stdout}\n${result.stderr}';
      final trinaDiagnostics = output
          .split('\n')
          .where((line) => line.contains('AXIOMA_NO_DIRECT_TRINA_GRID'))
          .toList();
      expect(trinaDiagnostics, hasLength(2), reason: output);
      expect(
        trinaDiagnostics.every((d) => d.contains('/lib/forbidden.dart')),
        isTrue,
      );
    },
    timeout: const Timeout(Duration(minutes: 5)),
  );
}
