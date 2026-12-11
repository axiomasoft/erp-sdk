import 'dart:io';
import 'dart:isolate';

import 'package:axioma_fiscal/src/adapters/ru_ffd/drivers/atol/native_session.dart';
import 'package:test/test.dart';

// Exercise the native trust boundary with a compiled synthetic ABI, without
// replacing the separate official-library or hardware acceptance tests.
void main() {
  late Directory directory;
  late String library;
  late String wrongVersion;
  Matcher failure(String code) => throwsA(
    isA<AtolNativeFailure>().having((error) => error.code, 'code', code),
  );

  setUpAll(() async {
    directory = await Directory.systemTemp.createTemp('atol-synthetic-abi-');
    library = '${directory.path}/fixture.so';
    wrongVersion = '${directory.path}/wrong-version.so';
    final package = await Isolate.resolvePackageUri(
      Uri.parse('package:axioma_fiscal/axioma_fiscal.dart'),
    );
    final source = package!.resolve('../test/fixtures/synthetic_atol.c');
    for (final output in [library, wrongVersion]) {
      final result = await Process.run('cc', [
        '-shared',
        '-fPIC',
        '-Wall',
        '-Wextra',
        '-Werror',
        if (output == wrongVersion) '-DWRONG_VERSION',
        source.toFilePath(),
        '-o',
        output,
      ]);
      expect(result.exitCode, 0, reason: '${result.stderr}');
    }
  });
  tearDownAll(() => directory.delete(recursive: true));

  Future<AtolNativeSession> session({
    Map<String, Object?> settings = const {'fixture': true},
    Duration deadline = const Duration(seconds: 5),
  }) => AtolNativeSession.create(
    libraryPath: library,
    settings: settings,
    deadline: deadline,
  );

  test('configuration and startup errors remain finite', () async {
    await expectLater(
      AtolNativeSession.create(libraryPath: 'relative', settings: {}),
      throwsArgumentError,
    );
    await expectLater(
      AtolNativeSession.create(
        libraryPath: library,
        settings: {},
        deadline: Duration.zero,
      ),
      throwsArgumentError,
    );
    await expectLater(
      session(settings: {'large': 'x' * 65536}),
      throwsArgumentError,
    );
    await expectLater(
      AtolNativeSession.create(libraryPath: wrongVersion, settings: {}),
      failure('native_build_mismatch'),
    );
    await expectLater(
      session(settings: {'badSettings': true}),
      failure('native_settings_invalid'),
    );
    final unconfigured = await session(settings: {});
    addTearDown(unconfigured.dispose);
    expect(await unconfigured.version(), '10.10.9.0');
    await expectLater(
      unconfigured.connect(),
      failure('native_settings_unconfigured'),
    );
    expect(
      const AtolNativeFailure('safe').toString(),
      'AtolNativeFailure(safe)',
    );
  });

  test(
    'connection, UTF-32, resize, marking, disposal and error isolation',
    () async {
      final native = await session();
      addTearDown(native.dispose);
      await expectLater(
        native.execute({'type': 'read'}),
        failure('native_not_connected'),
      );
      await native.connect();
      expect(await native.execute({'type': 'read', 'operator': 'Кассир 🌍'}), {
        'value': 'Касса 🌍',
      });
      expect(await native.execute({'type': 'large'}), {'value': 'x' * 5000});
      expect(await native.execute({'type': 'validateMarks'}), {
        'items': <Object?>[],
      });
      await expectLater(
        native.execute({'type': 'scalar'}),
        failure('native_response_invalid'),
      );
      await expectLater(
        native.execute({'type': 'malformed'}),
        throwsFormatException,
      );
      await expectLater(
        native.execute({'type': 'uncertain'}),
        failure('native_command_uncertain'),
      );
      for (final type in [
        'zeroSize',
        'hugeSize',
        'badRune',
        'unterminated',
        'growing',
      ]) {
        await expectLater(
          native.execute({'type': type}),
          failure('native_response_invalid'),
        );
      }
      await expectLater(
        native.execute({'type': 'large', 'value': 'x' * 262144}),
        throwsArgumentError,
      );
      // A rejected response must leave the established session usable.
      expect(await native.version(), '10.10.9.0');
      await native.disconnect();
      await expectLater(
        native.execute({'type': 'read'}),
        failure('native_not_connected'),
      );
      await native.dispose();
      await native.dispose();
      await expectLater(
        native.version(),
        failure('native_session_unavailable'),
      );
    },
  );

  test('open and close failures never expose vendor details', () async {
    final open = await session(settings: {'openFails': true});
    addTearDown(open.dispose);
    await expectLater(open.connect(), failure('native_connect_failed'));
    final close = await session(settings: {'closeFails': true});
    addTearDown(close.dispose);
    await close.connect();
    await expectLater(close.disconnect(), failure('native_disconnect_failed'));
  });

  test(
    'bounded queue and deadline fail all pending calls without retry',
    () async {
      final native = await session(deadline: const Duration(milliseconds: 100));
      addTearDown(native.dispose);
      await native.connect();
      final futures = <Future<void>>[];
      for (var i = 0; i < 32; i++) {
        futures.add(
          expectLater(
            native.execute({'type': 'delay'}),
            failure(i == 0 ? 'native_deadline' : 'native_session_lost'),
          ),
        );
      }
      await expectLater(native.version(), failure('native_queue_full'));
      await Future.wait(futures);
      await expectLater(
        native.connect(),
        failure('native_session_unavailable'),
      );
    },
  );
}
