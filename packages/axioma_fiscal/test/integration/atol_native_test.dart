import 'dart:io';

import 'package:axioma_fiscal/src/adapters/ru_ffd/drivers/atol/native_session.dart';
import 'package:test/test.dart';

void main() {
  final library = Platform.environment['ATOL_DTO_LIBRARY'];
  test(
    'official ABI: isolated handle/version/dispose without device I/O',
    () async {
      final session = await AtolNativeSession.create(
        libraryPath: library!,
        settings: const {},
      );
      expect(await session.version(), '10.10.9.0');
      await expectLater(session.connect(), throwsA(isA<AtolNativeFailure>()));
      await session.dispose();
      await session.dispose();
      await expectLater(session.version(), throwsA(isA<AtolNativeFailure>()));
    },
    skip: library == null
        ? 'Set ATOL_DTO_LIBRARY for no-device native smoke'
        : false,
  );
}
