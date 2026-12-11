// Synthetic conformance fixtures exercise rejection logic.
// They never establish field acceptance.
import 'dart:convert';
import 'dart:io';

import 'package:axioma_utils/axioma_utils.dart';
import 'package:test/test.dart';

import '../../../../tool/productionization/check.dart';
import '../../../../tool/productionization/harness.dart';

void main() {
  late Directory dir;
  late File manifest;
  late Map<String, Object?> evidence;
  late Map<String, Map<String, Object?>> receipts;
  Map<String, Object?> put(String name, Object value) {
    final bytes = utf8.encode(jsonEncode(value));
    File('${dir.path}/$name').writeAsBytesSync(bytes);
    return {'path': name, 'sha256': sha256Hex(bytes)};
  }

  void save() {
    final cases = evidence['milestones']! as Map<String, Object?>;
    for (final entry in receipts.entries) {
      (cases[entry.key]! as Map<String, Object?>)['receipt'] = put(
        '${entry.key}.json',
        entry.value,
      );
    }
    manifest.writeAsStringSync(jsonEncode(evidence));
  }

  Map<String, Object?> restore() => {
    'backup_at': '2026-09-28T00:00:00Z',
    'last_committed_at': '2026-09-28T00:00:00Z',
    'fault_at': '2026-09-28T00:01:00Z',
    'restore_started_at': '2026-09-28T00:01:01Z',
    'restore_finished_at': '2026-09-28T00:01:03Z',
    'source_rows': 10,
    'restored_rows': 10,
    'source_sha256': 'a' * 64,
    'restored_sha256': 'a' * 64,
    'rpo_ms': 0,
    'rto_ms': 2000,
  };
  setUp(() {
    dir = Directory.systemTemp.createTempSync('productionization-test-');
    manifest = File('${dir.path}/evidence.json');
    final build = <String, Object?>{
      'commit': 'a' * 40,
      'artifact': put('build.json', {'fixture': 'SYNTHETIC conformance only'}),
      'environment': put('env.json', {'fixture': true}),
      'donor_acceptance': put('donor.json', {'fixture': true}),
    };
    final log = put('raw.json', {'fixture': 'SYNTHETIC conformance only'});
    receipts = {
      for (final id in requiredAssertions.keys)
        id: {
          'schema_version': 'productionization-measurement/v1',
          'milestone': id,
          'build_commit': build['commit'],
          'build_sha256': (build['artifact']! as Map)['sha256'],
          'environment_sha256': (build['environment']! as Map)['sha256'],
          'assertions': {
            for (final name in requiredAssertions[id]!) name: true,
          },
          'measurements': <String, Object?>{},
          'raw_logs': [log],
        },
    };
    receipts['R4']!['measurements'] = {
      'started_at': '2026-09-27T00:00:00Z',
      'finished_at': '2026-09-27T16:00:00Z',
      'elapsed_ms': 57600000,
      'samples': 57601,
      'max_gap_ms': 1000,
    };
    receipts['F1']!['measurements'] = restore();
    receipts['SP-28']!['measurements'] = {
      'restore': restore(),
      'paths': {
        for (final path in criticalPaths)
          path: {
            'value': 1,
            'unit': 'ms',
            'threshold': null,
            'calibration_owner': 'SP-28',
            'decision': null,
            'window_ms': null,
            'headroom': null,
            'runbook': null,
          },
      },
    };
    receipts['SP-29']!['measurements'] = {
      'corpus_cases': 100,
      'write_leaks': 0,
      'export_leaks': 0,
      'unknown_events_kept': 0,
      'audit_entries': 0,
      'consent_denied_exports': 0,
    };
    evidence = {
      'schema_version': 'productionization-evidence/v1',
      'status': 'PASS',
      'builds': {
        for (final product in ['airesto', 'aifina'])
          product: {
            ...build,
            'donor_acceptance': put('$product-donor.json', {
              'schema_version': 'productionization-donor/v1',
              'product': product,
              'status': 'PASS',
              'synthetic': false,
              'build_commit': build['commit'],
              'build_sha256': (build['artifact']! as Map)['sha256'],
              'environment_sha256': (build['environment']! as Map)['sha256'],
              'review': put('$product-review.json', {
                'fixture': 'Synthetic conformance only',
              }),
            }),
          },
      },
      'milestones': {
        for (final id in requiredAssertions.keys)
          id: {
            'status': 'PASS',
            'product': id.startsWith('R') ? 'airesto' : 'aifina',
            'evidence_class': {'R2', 'R4', 'R5'}.contains(id)
                ? 'hardware'
                : 'field',
            'synthetic': false,
            'receipt': <String, Object?>{},
          },
      },
    };
    save();
  });
  tearDown(() => dir.deleteSync(recursive: true));

  test(
    'well-formed conformance fixture parses; it proves no donor authenticity',
    () {
      expect(() => validateProductionization(manifest), returnsNormally);
    },
  );
  test('pending, missing and unknown milestones fail closed', () {
    evidence['status'] = 'pending';
    save();
    expect(() => validateProductionization(manifest), throwsFormatException);
    evidence['status'] = 'PASS';
    final cases = (evidence['milestones']! as Map)..remove('R1');
    receipts.remove('R1');
    save();
    expect(() => validateProductionization(manifest), throwsFormatException);
    cases['R99'] = <String, Object>{};
    save();
    expect(() => validateProductionization(manifest), throwsFormatException);
  });
  for (final mutation in [
    'synthetic',
    'hardware',
    'failed',
    'build',
    'short',
    'gap',
    'restore',
    'pii',
    'unknown_measurement',
    'sli',
    'alert',
  ]) {
    test('rejects $mutation evidence', () {
      final cases = evidence['milestones']! as Map;
      final soak = receipts['R4']!['measurements']! as Map;
      switch (mutation) {
        case 'synthetic':
          (cases['R4'] as Map)['synthetic'] = true;
        case 'hardware':
          (cases['R4'] as Map)['evidence_class'] = 'emulator';
        case 'failed':
          (cases['F4'] as Map)['status'] = 'FAIL';
        case 'build':
          receipts['F4']!['build_commit'] = 'b' * 40;
        case 'short':
          soak['elapsed_ms'] = 120000;
        case 'gap':
          soak['max_gap_ms'] = 120000;
        case 'restore':
          (receipts['F1']!['measurements']! as Map)['restored_rows'] = 9;
        case 'pii':
          (receipts['SP-29']!['measurements']! as Map)['export_leaks'] = 1;
        case 'unknown_measurement':
          (receipts['F4']!['measurements']! as Map)['unrecognized'] = 0;
        case 'sli':
          ((receipts['SP-28']!['measurements']! as Map)['paths'] as Map).remove(
            'tax',
          );
        case 'alert':
          final row =
              ((receipts['SP-28']!['measurements']! as Map)['paths']
                      as Map)['tax']
                  as Map;
          row['threshold'] = 10;
      }
      save();
      expect(() => validateProductionization(manifest), throwsFormatException);
    });
  }
  test('tampering, traversal and escaping symlinks are rejected', () {
    File('${dir.path}/raw.json').writeAsStringSync('tampered');
    expect(() => validateProductionization(manifest), throwsFormatException);
    final files = EvidenceFiles(manifest);
    expect(
      () => files.read({'path': '../outside', 'sha256': 'a' * 64}),
      throwsFormatException,
    );
    final outside = Directory.systemTemp.createTempSync('outside-');
    try {
      final file = File('${outside.path}/evidence')
        ..writeAsStringSync('private');
      Link('${dir.path}/escape').createSync(file.path);
      expect(
        () => files.read({
          'path': 'escape',
          'sha256': sha256Hex(file.readAsBytesSync()),
        }),
        throwsFormatException,
      );
    } finally {
      outside.deleteSync(recursive: true);
    }
  });
  test(
    'host probe drains streams, returns only JSON and rejects failure/free text',
    () async {
      final script = File('${dir.path}/probe.dart')
        ..writeAsStringSync(
          'import "dart:io"; void main() { '
          'stderr.writeln("Bearer private diagnostic"); '
          r'stdout.write("{\"completed\":true}"); }',
        );
      expect(await runProbe([Platform.resolvedExecutable, script.path]), {
        'completed': true,
      });
      script.writeAsStringSync('void main() { print("alice@example.com"); }');
      await expectLater(
        runProbe([Platform.resolvedExecutable, script.path]),
        throwsFormatException,
      );
      script.writeAsStringSync('import "dart:io"; void main() { exit(1); }');
      await expectLater(
        runProbe([Platform.resolvedExecutable, script.path]),
        throwsFormatException,
      );
    },
  );
  test(
    'short real collector writes times and never claims acceptance',
    () async {
      final log = File('${dir.path}/soak.jsonl');
      final result = await collectSoak(
        log: log,
        duration: const Duration(milliseconds: 25),
        interval: const Duration(milliseconds: 10),
        probe: () async => {
          'healthy': true,
          'printer_heat_load': false,
          'offline_recovered': false,
          'no_data_loss': true,
        },
      );
      expect(result['scope'], 'collector-only');
      expect(
        (result['measurements']! as Map)['elapsed_ms'],
        greaterThanOrEqualTo(25),
      );
      expect(log.existsSync(), true);
      expect(File('${log.path}.partial').existsSync(), false);
      expect(log.readAsLinesSync().last, contains('finish'));
    },
  );
  test(
    'failed collector preserves partial evidence and refuses reuse',
    () async {
      final log = File('${dir.path}/failed.jsonl');
      Future<Map<String, Object?>> run() => collectSoak(
        log: log,
        duration: const Duration(milliseconds: 1),
        interval: const Duration(milliseconds: 1),
        probe: () async => {'healthy': false},
      );
      await expectLater(run(), throwsFormatException);
      expect(log.existsSync(), false);
      expect(
        File('${log.path}.partial').readAsStringSync(),
        contains('failed'),
      );
      await expectLater(run(), throwsFormatException);
    },
  );
  test(
    'restore collector measures parity and rejects mismatching snapshot',
    () async {
      Future<Map<String, Object?>> probe(String step) async => switch (step) {
        'backup' ||
        'verify' => {'rows': 10, 'sha256': 'a' * 64, 'writers_fenced': true},
        _ => {'completed': true},
      };
      final result = await collectRestore(probe: probe);
      expect(result['rpo_ms'], 0);
      expect(result['restored_rows'], 10);
      await expectLater(
        collectRestore(
          probe: (step) async => step == 'verify'
              ? {'rows': 9, 'sha256': 'a' * 64, 'writers_fenced': true}
              : probe(step),
        ),
        throwsFormatException,
      );
    },
  );
}
