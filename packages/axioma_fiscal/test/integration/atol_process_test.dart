import 'dart:io';

import 'package:axioma_fiscal/src/adapters/ru_ffd/drivers/atol/native_session.dart';
import 'package:axioma_fiscal/src/adapters/ru_ffd/drivers/atol/process_session.dart';
import 'package:test/test.dart';

void main() {
  final library = Platform.environment['ATOL_DTO_LIBRARY'];
  final worker = Platform.environment['ATOL_WORKER_EXECUTABLE'];
  test(
    'real compiled worker loads SDK and disposes without device operations',
    () async {
      final session = await AtolProcessSession.create(
        executable: worker!,
        libraryPath: library!,
        settings: const {},
      );
      expect(await session.version(), '10.10.9.0');
      expect(await session.version(), '10.10.9.0');
      await session.dispose();
      await session.dispose();
      await expectLater(session.version(), throwsA(isA<AtolNativeFailure>()));
    },
    skip: library == null || worker == null
        ? 'Set ATOL_DTO_LIBRARY and ATOL_WORKER_EXECUTABLE for native smoke'
        : false,
  );

  test(
    'child SIGKILL fences the session and leaves the parent running',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'axioma-atol-fault-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final executable = File('${directory.path}/worker');
      await executable.writeAsString(
        '#!/usr/bin/env python3\n'
        '''
import json, os, signal, sys
for line in sys.stdin:
    sequence, operation, data = json.loads(line)
    if operation == 'initialize':
        print(json.dumps([sequence, True, '10.10.9.0']), flush=True)
    else:
        os.kill(os.getpid(), signal.SIGKILL)
''',
      );
      final permissions = await Process.run('chmod', ['700', executable.path]);
      expect(permissions.exitCode, 0);
      final session = await AtolProcessSession.create(
        executable: executable.path,
        libraryPath: '/unused-in-fault-fixture.so',
        settings: const {},
        deadline: const Duration(seconds: 3),
      );
      await expectLater(session.version(), throwsA(isA<AtolNativeFailure>()));
      await expectLater(session.version(), throwsA(isA<AtolNativeFailure>()));
      await session.dispose();
      expect(Platform.operatingSystem, 'linux');
    },
    skip: !Platform.isLinux,
  );
}
