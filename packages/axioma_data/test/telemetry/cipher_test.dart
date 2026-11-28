import 'dart:io';
import 'dart:typed_data';

import 'package:axioma_data/axioma_data.dart';
import 'package:axioma_utils/axioma_utils.dart';
import 'package:sqlite3/sqlite3.dart' as sqlite;
import 'package:test/test.dart';

final class CipherConsent extends TelemetryConsent {
  @override
  Future<bool> read() async => true;
  @override
  Future<void> write({required bool allowed}) async {}
}

void main() {
  test(
    'SQLCipher persists encrypted telemetry; wrong key never erases data',
    () async {
      final probe = sqlite.sqlite3.openInMemory();
      try {
        expect(probe.select('PRAGMA cipher_version'), isNotEmpty);
      } finally {
        probe.close();
      }
      final directory = await Directory.systemTemp.createTemp('axioma-cipher-');
      addTearDown(() => directory.delete(recursive: true));
      final path = '${directory.path}/sink.telemetry.sqlite';
      final key = Uint8List.fromList(List.generate(32, (index) => index + 1));
      final clock = FixedClock(DateTime.utc(2026, 9, 27));
      final ids = UuidV7UlidGenerator(clock);
      final policy = TelemetryPolicy({
        'sync.health': {
          'pending': TelemetryField(TelemetryFieldKind.count),
        },
      });
      Future<TelemetryRingBuffer> open(Uint8List key) =>
          TelemetryRingBuffer.open(
            path: path,
            contour: TelemetryContour.standalone,
            orgId: '01ARZ3NDEKTSV4RRFFQ69G5FAV',
            policy: policy,
            consent: CipherConsent(),
            clock: clock,
            ids: ids,
            encryptionKey: key,
          );
      final first = await open(key);
      first
        ..record(
          TelemetryEvent(
            signal: TelemetrySignal.metric,
            level: TelemetryLevel.info,
            code: 'sync.health',
            context: TelemetryContext(correlationId: ids.next()),
            occurredAt: clock.nowUtc(),
            fields: const {'pending': 7},
          ),
        )
        ..flush();
      expect(first.export().length, 1);
      first.close();
      final ciphertext = await File(path).readAsBytes();
      expect(
        String.fromCharCodes(ciphertext.take(16)),
        isNot('SQLite format 3\u0000'),
      );
      final wrong = Uint8List.fromList(List.filled(32, 255));
      await expectLater(open(wrong), throwsStateError);
      expect(await File(path).readAsBytes(), ciphertext);
      final restored = await open(key);
      expect(restored.export().single.fields, {'pending': 7});
      restored.close();
    },
    skip: Platform.environment['AXIOMA_CIPHER_TEST'] != '1'
        ? 'Run tool/it8_cipher_probe.py with the isolated SQLCipher backend'
        : false,
  );
}
