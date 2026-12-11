import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:axioma_data/axioma_data.dart';
import 'package:axioma_utils/axioma_utils.dart';
import 'package:sqlite3/sqlite3.dart' as sqlite;
import 'package:test/test.dart';

final class Consent extends TelemetryConsent {
  bool allowed = false;
  @override
  Future<bool> read() async => allowed;
  @override
  Future<void> write({required bool allowed}) async {
    this.allowed = allowed;
  }
}

final class DelayedConsent extends TelemetryConsent {
  final started = Completer<void>();
  final release = Completer<void>();
  bool allowed = false;
  int writes = 0;
  @override
  Future<bool> read() async => allowed;
  @override
  Future<void> write({required bool allowed}) async {
    if (writes++ == 0) {
      started.complete();
      await release.future;
    }
    this.allowed = allowed;
  }
}

void main() {
  const org = '01ARZ3NDEKTSV4RRFFQ69G5FAV';
  final clock = FixedClock(DateTime.utc(2026, 9, 27));
  final ids = UuidV7UlidGenerator(clock);
  TelemetryPolicy policy() => TelemetryPolicy({
    'sync.backlog': {
      'depth': TelemetryField(TelemetryFieldKind.count),
      'online': TelemetryField(TelemetryFieldKind.flag),
    },
    'sync.error': {
      'reason': TelemetryField(
        TelemetryFieldKind.code,
        codes: ['timeout', 'offline'],
      ),
    },
  });
  TelemetryEvent event({
    String code = 'sync.backlog',
    Map<String, Object> fields = const {'depth': 2, 'online': true},
    TelemetryLevel level = TelemetryLevel.info,
    DateTime? at,
  }) => TelemetryEvent(
    signal: TelemetrySignal.metric,
    level: level,
    code: code,
    context: TelemetryContext(correlationId: ids.next()),
    occurredAt: at ?? clock.nowUtc(),
    fields: fields,
  );

  test(
    'opt-in, bounded priority quotas, retention and disable purge',
    () async {
      final consent = Consent();
      final sink = await TelemetryRingBuffer.memory(
        orgId: org,
        policy: policy(),
        consent: consent,
        clock: clock,
        ids: ids,
        capacity: 3,
        signalQuotas: {TelemetrySignal.metric: 2},
      );
      try {
        sink.record(event());
        expect(sink.export(), isEmpty);
        await sink.setEnabled(allowed: true);
        sink.record(
          event(
            code: 'sync.error',
            fields: {'reason': 'offline'},
            level: TelemetryLevel.error,
          ),
        );
        for (var i = 0; i < 50; i++) {
          sink.record(event(level: TelemetryLevel.debug));
        }
        final stored = sink.export();
        expect(stored.length, 2);
        expect(stored.any((e) => e.level == TelemetryLevel.error), true);
        expect(sink.dropped, greaterThan(0));
        sink.record(
          event(at: clock.nowUtc().subtract(const Duration(days: 8))),
        );
        expect(
          sink.export().every(
            (e) => !e.occurredAt.isBefore(
              clock.nowUtc().subtract(const Duration(days: 7)),
            ),
          ),
          true,
        );
        await sink.setEnabled(allowed: false);
        expect(consent.allowed, false);
        expect(sink.export(), isEmpty);
        await sink.setEnabled(allowed: true);
        expect(sink.export(), isEmpty);
        sink
          ..close()
          ..record(event());
        expect(sink.export(), isEmpty);
      } finally {
        sink.close();
      }
    },
  );

  test(
    'PII, document content, raw amounts and unknown library events dropped',
    () async {
      final consent = Consent()..allowed = true;
      final sink = await TelemetryRingBuffer.memory(
        orgId: org,
        policy: policy(),
        consent: consent,
        clock: clock,
        ids: ids,
      );
      try {
        for (final canary in [
          'alice@example.com',
          'Bearer secret-token',
          'ООО Ромашка',
          '/home/alice/customer.invoice',
          '7701234567',
          'posting failed for amount 152340.00',
        ]) {
          sink
            ..record(event(fields: {'depth': canary, 'online': true}))
            ..record(
              event(code: 'dependency.message', fields: {'message': canary}),
            )
            ..record(event(code: 'sync.error', fields: {'reason': canary}));
        }
        sink.record(
          event(fields: {'depth': 2, 'online': true, 'amountMinor': 152340}),
        );
        final bytes = (sink..record(event())).supportBundle(
          from: clock.nowUtc().subtract(const Duration(hours: 1)),
          until: clock.nowUtc(),
          appVersion: '0.1.0',
        );
        final json = jsonDecode(utf8.decode(gzip.decode(bytes))) as Map;
        expect((json['events'] as List).length, 1);
        final text = jsonEncode(json);
        expect(text.contains('alice'), false);
        expect(text.contains('152340'), false);
        expect((json['manifest'] as Map)['components'], ['obs_event']);
      } finally {
        sink.close();
      }
    },
  );

  test(
    'second pass rejects tampered library rows and foreign tenants',
    () async {
      final dir = await Directory.systemTemp.createTemp('it8-telemetry-');
      final path = '${dir.path}/runtime.telemetry.sqlite';
      final consent = Consent()..allowed = true;
      final sink = await TelemetryRingBuffer.open(
        path: path,
        contour: TelemetryContour.local,
        orgId: org,
        policy: policy(),
        consent: consent,
        clock: clock,
        ids: ids,
      );
      try {
        sink
          ..record(event())
          ..flush();
        final raw = sqlite.sqlite3.open(path);
        try {
          final row = raw.select('SELECT payload FROM obs_event').single;
          final json = jsonDecode(row['payload'] as String) as Map;
          json['fields'] = {'depth': 'alice@example.com'};
          raw.execute('UPDATE obs_event SET payload=?', [jsonEncode(json)]);
        } finally {
          raw.close();
        }
        expect(sink.export(), isEmpty);
      } finally {
        sink.close();
        await dir.delete(recursive: true);
      }
    },
  );

  test('a delayed enable cannot override a later disable', () async {
    final consent = DelayedConsent();
    final sink = await TelemetryRingBuffer.memory(
      orgId: org,
      policy: policy(),
      consent: consent,
      clock: clock,
      ids: ids,
    );
    try {
      final enabling = sink.setEnabled(allowed: true);
      await consent.started.future;
      final disabling = sink.setEnabled(allowed: false);
      sink.record(event());
      expect(sink.enabled, false);
      consent.release.complete();
      await Future.wait([enabling, disabling]);
      expect(consent.allowed, false);
      expect(sink.enabled, false);
      expect(sink.export(), isEmpty);
    } finally {
      sink.close();
    }
  });

  test('a dedicated file cannot be reopened by another tenant', () async {
    final dir = await Directory.systemTemp.createTemp('it8-owner-');
    final path = '${dir.path}/runtime.telemetry.sqlite';
    final consent = Consent()..allowed = true;
    final sink = await TelemetryRingBuffer.open(
      path: path,
      contour: TelemetryContour.local,
      orgId: org,
      policy: policy(),
      consent: consent,
      clock: clock,
      ids: ids,
    );
    sink.close();
    try {
      await expectLater(
        TelemetryRingBuffer.open(
          path: path,
          contour: TelemetryContour.local,
          orgId: '01ARZ3NDEKTSV4RRFFQ69G5FAW',
          policy: policy(),
          consent: consent,
          clock: clock,
          ids: ids,
        ),
        throwsStateError,
      );
      final reopened = await TelemetryRingBuffer.open(
        path: path,
        contour: TelemetryContour.local,
        orgId: org,
        policy: policy(),
        consent: consent,
        clock: clock,
        ids: ids,
      );
      reopened.close();
    } finally {
      await dir.delete(recursive: true);
    }
  });

  test(
    'only a verified owned disposable store can recover corrupt bytes',
    () async {
      final dir = await Directory.systemTemp.createTemp('it8-corrupt-');
      final path = '${dir.path}/runtime.telemetry.sqlite';
      final consent = Consent()..allowed = true;
      Future<TelemetryRingBuffer> open() => TelemetryRingBuffer.open(
        path: path,
        contour: TelemetryContour.local,
        orgId: org,
        policy: policy(),
        consent: consent,
        clock: clock,
        ids: ids,
      );
      try {
        await File(path).writeAsString('unknown foreign bytes');
        await expectLater(open(), throwsStateError);
        expect(await File(path).readAsString(), 'unknown foreign bytes');
        await File(path).delete();
        final first = await open();
        first
          ..record(event())
          ..close();
        await File(path).writeAsString('corrupt disposable bytes');
        final recovered = await open();
        expect(recovered.export(), isEmpty);
        recovered.record(event());
        expect(recovered.export(), hasLength(1));
        recovered.close();
      } finally {
        await dir.delete(recursive: true);
      }
    },
  );

  test(
    'DO_NOT_TRACK disables collection; unavailable cipher never opens '
    'plaintext',
    () async {
      final consent = Consent()..allowed = true;
      final sink = await TelemetryRingBuffer.memory(
        orgId: org,
        policy: policy(),
        consent: consent,
        clock: clock,
        ids: ids,
        doNotTrack: true,
      );
      await sink.setEnabled(allowed: true);
      sink.record(event());
      expect(sink.export(), isEmpty);
      expect(consent.allowed, false);
      sink.close();
      final dir = await Directory.systemTemp.createTemp('it8-cipher-');
      final path = '${dir.path}/standalone.telemetry.sqlite';
      try {
        await expectLater(
          TelemetryRingBuffer.open(
            path: path,
            contour: TelemetryContour.standalone,
            orgId: org,
            policy: policy(),
            consent: consent,
            clock: clock,
            ids: ids,
            encryptionKey: Uint8List(32),
          ),
          throwsA(isA<TelemetryCipherUnavailable>()),
        );
        expect(File(path).existsSync(), false);
      } finally {
        await dir.delete(recursive: true);
      }
    },
  );
}
