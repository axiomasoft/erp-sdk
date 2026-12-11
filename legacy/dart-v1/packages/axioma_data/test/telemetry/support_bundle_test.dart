import 'dart:convert';
import 'dart:io';

import 'package:axioma_data/axioma_data.dart';
import 'package:axioma_utils/axioma_utils.dart';
import 'package:sqlite3/sqlite3.dart' as sqlite;
import 'package:test/test.dart';

final class BundleConsent extends TelemetryConsent {
  @override
  Future<bool> read() async => true;
  @override
  Future<void> write({required bool allowed}) async {}
}

void main() {
  const org = '01ARZ3NDEKTSV4RRFFQ69G5FAV';
  final clock = FixedClock(DateTime.utc(2026, 9, 28));
  final ids = UuidV7UlidGenerator(clock);
  final policy = TelemetryPolicy({
    'sync.health': {'count': TelemetryField(TelemetryFieldKind.count)},
    'print.health': {'count': TelemetryField(TelemetryFieldKind.count)},
  });
  TelemetryEvent event(String code, Map<String, Object> fields) =>
      TelemetryEvent(
        signal: TelemetrySignal.metric,
        level: TelemetryLevel.info,
        code: code,
        context: TelemetryContext(correlationId: ids.next()),
        occurredAt: clock.nowUtc(),
        fields: fields,
      );
  List<int> bundle(TelemetryRingBuffer sink, {Set<String>? codes}) =>
      sink.supportBundle(
        from: clock.nowUtc().subtract(const Duration(hours: 1)),
        until: clock.nowUtc(),
        appVersion: '0.1.0',
        selectedCodes: codes,
      );
  test(
    'air-gap tar.gz opens with standard tar and exposes only safe entries',
    () async {
      final sink = await TelemetryRingBuffer.memory(
        orgId: org,
        policy: policy,
        consent: BundleConsent(),
        clock: clock,
        ids: ids,
      );
      addTearDown(sink.close);
      sink.record(event('sync.health', {'count': 5}));
      final directory = Directory.systemTemp.createTempSync('support-archive-');
      addTearDown(() => directory.deleteSync(recursive: true));
      final archive = File('${directory.path}/support.tar.gz')
        ..writeAsBytesSync(
          sink.supportArchive(
            from: clock.nowUtc().subtract(const Duration(hours: 1)),
            until: clock.nowUtc(),
            appVersion: '0.1.0',
            selectedCodes: {'sync.health'},
          ),
        );
      final listing = await Process.run('tar', ['-tzf', archive.path]);
      expect(listing.exitCode, 0);
      expect((listing.stdout as String).trim().split('\n'), [
        'manifest.json',
        'obs_event.json',
      ]);
      final manifest = await Process.run('tar', [
        '-xOzf',
        archive.path,
        'manifest.json',
      ]);
      final events = await Process.run('tar', [
        '-xOzf',
        archive.path,
        'obs_event.json',
      ]);
      expect(manifest.exitCode, 0);
      expect(events.exitCode, 0);
      final metadata =
          ((jsonDecode(manifest.stdout as String) as Map)['entries'] as List)
                  .single
              as Map;
      final bytes = utf8.encode(events.stdout as String);
      expect(metadata['length'], bytes.length);
      expect(metadata['sha256'], sha256Hex(bytes));
    },
  );
  test(
    'selected components and manifest lengths/digests match exact payload',
    () async {
      final sink = await TelemetryRingBuffer.memory(
        orgId: org,
        policy: policy,
        consent: BundleConsent(),
        clock: clock,
        ids: ids,
      );
      addTearDown(sink.close);
      sink
        ..record(event('sync.health', {'count': 2}))
        ..record(event('print.health', {'count': 1}));
      final result =
          jsonDecode(
                utf8.decode(gzip.decode(bundle(sink, codes: {'sync.health'}))),
              )
              as Map;
      final manifest = result['manifest'] as Map;
      final entries = manifest['entries'] as List;
      final metadata = entries.single as Map;
      final payload = utf8.encode(CanonicalJson.canonicalize(result['events']));
      expect(metadata['count'], 1);
      expect(metadata['length'], payload.length);
      expect(metadata['sha256'], sha256Hex(payload));
      expect(manifest['omittedCount'], 1);
      expect(manifest['selectedCodes'], ['sync.health']);
      expect(() => bundle(sink, codes: {'audit_record'}), throwsArgumentError);
      await sink.setEnabled(allowed: false);
      expect(() => bundle(sink), throwsStateError);
      sink.close();
      expect(() => bundle(sink), throwsStateError);
    },
  );
  test(
    'both passes reject a generated corpus and count library omissions',
    () async {
      final dir = Directory.systemTemp.createTempSync('support-corpus-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final path = '${dir.path}/test.telemetry.sqlite';
      final sink = await TelemetryRingBuffer.open(
        path: path,
        contour: TelemetryContour.local,
        orgId: org,
        policy: policy,
        consent: BundleConsent(),
        clock: clock,
        ids: ids,
      );
      addTearDown(sink.close);
      final canaries = [
        for (var i = 0; i < 100; i++)
          'person$i@example.com /home/person$i 7701234567 Bearer token-$i amount=152340.00',
      ];
      for (final text in canaries) {
        sink
          ..record(event('sync.health', {'count': text}))
          ..record(event('dependency.free_text', {'message': text}))
          ..record(event('sync.health', {'count': 1, 'document': text}));
      }
      sink
        ..record(event('sync.health', {'count': 3}))
        ..flush();
      final raw = sqlite.sqlite3.open(path);
      addTearDown(raw.close);
      final existing =
          raw.select('SELECT payload FROM obs_event').single['payload']
              as String;
      for (var i = 0; i < canaries.length; i++) {
        final row = jsonDecode(existing) as Map;
        row['fields'] = {'count': canaries[i]};
        raw.execute('INSERT INTO obs_event VALUES (?,?,?,?,?,?,?)', [
          'tampered-$i',
          org,
          clock.nowUtc().millisecondsSinceEpoch,
          'metric',
          1,
          jsonEncode(row),
          utf8.encode(jsonEncode(row)).length,
        ]);
      }
      final result = utf8.decode(gzip.decode(bundle(sink)));
      for (final text in canaries) {
        expect(result, isNot(contains(text)));
      }
      expect(result, isNot(contains('152340')));
      final decoded = jsonDecode(result) as Map;
      expect(decoded['events'], hasLength(1));
      expect((decoded['manifest'] as Map)['omittedCount'], 100);
      expect((decoded['manifest'] as Map)['droppedCount'], 300);
      expect((decoded['manifest'] as Map)['components'], ['obs_event']);
    },
  );
  test(
    'locked persistence fails export and recovers after fault',
    () async {
      final dir = Directory.systemTemp.createTempSync('support-fault-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final path = '${dir.path}/test.telemetry.sqlite';
      final sink = await TelemetryRingBuffer.open(
        path: path,
        contour: TelemetryContour.local,
        orgId: org,
        policy: policy,
        consent: BundleConsent(),
        clock: clock,
        ids: ids,
        capacity: 4,
        maxBytes: 1024,
      );
      addTearDown(sink.close);
      final lock = sqlite.sqlite3.open(path)..execute('BEGIN EXCLUSIVE');
      sink.record(event('sync.health', {'count': 1}));
      expect(() => bundle(sink), throwsStateError);
      lock
        ..execute('ROLLBACK')
        ..close();
      for (var i = 0; i < 1000; i++) {
        sink.record(event('sync.health', {'count': i}));
      }
      final decoded = jsonDecode(utf8.decode(gzip.decode(bundle(sink)))) as Map;
      expect((decoded['events'] as List).length, lessThanOrEqualTo(4));
      expect(sink.dropped, greaterThan(0));
    },
  );
  test('failed opt-out purge cannot resurrect old rows on opt-in', () async {
    final dir = Directory.systemTemp.createTempSync('support-purge-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final path = '${dir.path}/test.telemetry.sqlite';
    final sink = await TelemetryRingBuffer.open(
      path: path,
      contour: TelemetryContour.local,
      orgId: org,
      policy: policy,
      consent: BundleConsent(),
      clock: clock,
      ids: ids,
    );
    addTearDown(sink.close);
    sink
      ..record(event('sync.health', {'count': 42}))
      ..flush();
    final lock = sqlite.sqlite3.open(path)..execute('BEGIN EXCLUSIVE');
    await sink.setEnabled(allowed: false);
    expect(() => bundle(sink), throwsStateError);
    await expectLater(sink.setEnabled(allowed: true), throwsStateError);
    expect(sink.enabled, false);
    lock
      ..execute('ROLLBACK')
      ..close();
    await sink.setEnabled(allowed: true);
    expect(sink.export(), isEmpty);
  });
}
