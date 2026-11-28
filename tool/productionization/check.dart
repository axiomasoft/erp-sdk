// Offline structural acceptance only. Donor authority/provenance needs review.
import 'dart:convert';
import 'dart:io';

import 'package:axioma_utils/axioma_utils.dart';

/// Observable assertions each donor must attest with hash-bound raw evidence.
const requiredAssertions = <String, Set<String>>{
  'R1': {'ip_policy', 'vlan', 'partition_recovery', 'single_authority'},
  'R2': {
    'durable_queue',
    'retry_no_duplicate',
    'diagnostics',
    'pos_nonblocking',
  },
  'R3': {'bump', 'serve', 'fire', 'hold', 'expeditor'},
  'R4': {'printer_heat_load', 'offline_recovery', 'no_data_loss'},
  'R5': {'ping', 'self_test', 'queue_inspect', 'printer_remap'},
  'F1': {
    'first_admin',
    'first_org',
    'first_storage',
    'first_backup',
    'restore',
  },
  'F2': {'allowed_activation', 'denied_activation', 'offline_policy'},
  'F3': {'ocr', 'review', 'post', 'archive', 'no_duplicate_post'},
  'F4': {'close', 'lock', 'reversal', 'denied_closed_period_write'},
  'F5': {'cloud_to_box', 'tenant_isolation', 'history_parity', 'tax_replay'},
  'SP-28': {
    'fault_injection',
    'recovery',
    'durable_audit_source',
    'warm_baseline',
  },
  'SP-29': {
    'write_pass',
    'export_pass',
    'library_corpus',
    'consent',
    'audit_excluded',
  },
};

/// Every critical path has a metric or explicit SP-28 calibration ownership.
const criticalPaths = {
  'fiscal',
  'sync',
  'pdp',
  'tax',
  'content',
  'print_kds',
  'command',
  'app_db',
  'license',
  'ai',
};

Map<String, Object?> _object(Object? value) {
  if (value is! Map<String, Object?>) {
    throw const FormatException('Expected evidence object');
  }
  return value;
}

void _keys(Map<String, Object?> value, Set<String> keys) {
  if (value.length != keys.length || !value.keys.toSet().containsAll(keys)) {
    throw const FormatException('Unknown or missing evidence fields');
  }
}

String _hash(Object? value, {int length = 64}) {
  if (value is! String || !RegExp('^[0-9a-f]{$length}\$').hasMatch(value)) {
    throw const FormatException('Invalid build/evidence digest');
  }
  return value;
}

DateTime _utc(Object? value) {
  if (value is! String || !value.endsWith('Z')) {
    throw const FormatException('UTC timestamp required');
  }
  return DateTime.parse(value);
}

num _number(Object? value) {
  if (value is! num || !value.isFinite || value < 0) {
    throw const FormatException('Nonnegative finite measurement required');
  }
  return value;
}

int _count(Object? value) {
  if (value is! int || value < 0) {
    throw const FormatException('Nonnegative integer required');
  }
  return value;
}

/// Local manifest-relative evidence loader, bounded and symlink-fenced.
final class EvidenceFiles {
  /// References never access files outside the manifest directory.
  EvidenceFiles(File manifest)
    : root = manifest.absolute.parent.resolveSymbolicLinksSync();

  /// Physical root of the reviewed evidence copy.
  final String root;

  /// Reads exact bytes only after checking a closed reference and its digest.
  List<int> read(Object? reference) {
    final ref = _object(reference);
    _keys(ref, {'path', 'sha256'});
    final path = ref['path'];
    if (path is! String ||
        path.length > 240 ||
        !RegExp(r'^[a-zA-Z0-9_./-]+$').hasMatch(path) ||
        path
            .split('/')
            .any((part) => part.isEmpty || part == '.' || part == '..')) {
      throw const FormatException('Unsafe evidence path');
    }
    final file = File('$root/$path');
    if (!file.resolveSymbolicLinksSync().startsWith('$root/') ||
        file.lengthSync() > 32 * 1024 * 1024) {
      throw const FormatException('Outside or oversized evidence');
    }
    final bytes = file.readAsBytesSync();
    if (sha256Hex(bytes) != _hash(ref['sha256'])) {
      throw const FormatException('Evidence digest mismatch');
    }
    return bytes;
  }
}

void _restore(Map<String, Object?> measurement) {
  _keys(measurement, {
    'backup_at',
    'last_committed_at',
    'fault_at',
    'restore_started_at',
    'restore_finished_at',
    'source_rows',
    'restored_rows',
    'source_sha256',
    'restored_sha256',
    'rpo_ms',
    'rto_ms',
  });
  final backup = _utc(measurement['backup_at']);
  final head = _utc(measurement['last_committed_at']);
  final fault = _utc(measurement['fault_at']);
  final start = _utc(measurement['restore_started_at']);
  final finish = _utc(measurement['restore_finished_at']);
  if (backup.isAfter(head) ||
      head.isAfter(fault) ||
      fault.isAfter(start) ||
      start.isAfter(finish) ||
      head.difference(backup).inMilliseconds != _count(measurement['rpo_ms']) ||
      finish.difference(start).inMilliseconds !=
          _count(measurement['rto_ms']) ||
      _count(measurement['source_rows']) == 0 ||
      measurement['source_rows'] != measurement['restored_rows'] ||
      _hash(measurement['source_sha256']) !=
          _hash(measurement['restored_sha256'])) {
    throw const FormatException('Restore timing/data parity mismatch');
  }
}

void _soak(Map<String, Object?> m) {
  _keys(m, {
    'started_at',
    'finished_at',
    'elapsed_ms',
    'samples',
    'max_gap_ms',
  });
  final wall = _utc(m['finished_at']).difference(_utc(m['started_at']));
  final elapsed = _count(m['elapsed_ms']);
  final gap = _count(m['max_gap_ms']);
  const minimum = 16 * 60 * 60 * 1000;
  if (wall.inMilliseconds < minimum ||
      elapsed < minimum ||
      (wall.inMilliseconds - elapsed).abs() > 60000 ||
      gap < 1 ||
      gap > 60000 ||
      _count(m['samples']) < (elapsed / gap).ceil() + 1) {
    throw const FormatException('Incomplete 16h continuous soak');
  }
}

void _sli(Map<String, Object?> measurement, EvidenceFiles files) {
  _keys(measurement, {'restore', 'paths'});
  _restore(_object(measurement['restore']));
  final paths = _object(measurement['paths']);
  _keys(paths, criticalPaths);
  for (final raw in paths.values) {
    final row = _object(raw);
    _keys(row, {
      'value',
      'unit',
      'threshold',
      'calibration_owner',
      'decision',
      'window_ms',
      'headroom',
      'runbook',
    });
    final value = _number(row['value']);
    if (!{'ms', 'count', 'ratio', 'days', 'bytes'}.contains(row['unit'])) {
      throw const FormatException('Unknown SLI unit');
    }
    if (row['threshold'] == null) {
      if (row['calibration_owner'] != 'SP-28' ||
          row['decision'] != null ||
          row['window_ms'] != null ||
          row['headroom'] != null ||
          row['runbook'] != null) {
        throw const FormatException('Uncalibrated SLI cannot enable alerts');
      }
    } else {
      if (value > _number(row['threshold']) ||
          row['calibration_owner'] != null ||
          _count(row['window_ms']) == 0 ||
          _number(row['headroom']) <= 0) {
        throw const FormatException('Failed/unreviewed SLI threshold');
      }
      // Owner decision and runbook are hash-bound artifacts, not prose claims.
      if (files.read(row['decision']).isEmpty ||
          files.read(row['runbook']).isEmpty) {
        throw const FormatException('Missing owner decision/runbook');
      }
    }
  }
}

void _redaction(Map<String, Object?> m) {
  _keys(m, {
    'corpus_cases',
    'write_leaks',
    'export_leaks',
    'unknown_events_kept',
    'audit_entries',
    'consent_denied_exports',
  });
  if (_count(m['corpus_cases']) == 0 ||
      m.entries
          .where((e) => e.key != 'corpus_cases')
          .any((e) => _count(e.value) != 0)) {
    throw const FormatException('PII/consent/audit redaction failure');
  }
}

/// Rejects missing/unknown/failed cases and synthetic-to-field promotion.
/// Hash checks prove consistency; an owner reviews donor authenticity/coverage.
void validateProductionization(File manifest) {
  if (manifest.lengthSync() > 1024 * 1024) {
    throw const FormatException('Oversized manifest');
  }
  final raw = _object(jsonDecode(manifest.readAsStringSync()));
  _keys(raw, {'schema_version', 'status', 'builds', 'milestones'});
  if (raw['schema_version'] != 'productionization-evidence/v1' ||
      raw['status'] != 'PASS') {
    throw const FormatException(
      'Productionization evidence pending or invalid',
    );
  }
  final files = EvidenceFiles(manifest);
  final builds = _object(raw['builds']);
  _keys(builds, {'airesto', 'aifina'});
  for (final entry in builds.entries) {
    final build = _object(entry.value);
    _keys(build, {'commit', 'artifact', 'environment', 'donor_acceptance'});
    _hash(build['commit'], length: 40);
    for (final field in ['artifact', 'environment', 'donor_acceptance']) {
      if (files.read(build[field]).isEmpty) {
        throw const FormatException('Empty build/environment/donor acceptance');
      }
    }
    final donor = _object(
      jsonDecode(utf8.decode(files.read(build['donor_acceptance']))),
    );
    _keys(donor, {
      'schema_version',
      'product',
      'status',
      'synthetic',
      'build_commit',
      'build_sha256',
      'environment_sha256',
      'review',
    });
    if (donor['schema_version'] != 'productionization-donor/v1' ||
        donor['product'] != entry.key ||
        donor['status'] != 'PASS' ||
        donor['synthetic'] != false ||
        donor['build_commit'] != build['commit'] ||
        donor['build_sha256'] != _object(build['artifact'])['sha256'] ||
        donor['environment_sha256'] !=
            _object(build['environment'])['sha256'] ||
        files.read(donor['review']).isEmpty) {
      throw const FormatException(
        'Product donor acceptance missing/inconsistent',
      );
    }
  }
  final cases = _object(raw['milestones']);
  _keys(cases, requiredAssertions.keys.toSet());
  for (final entry in cases.entries) {
    final row = _object(entry.value);
    _keys(row, {'status', 'product', 'evidence_class', 'synthetic', 'receipt'});
    final id = entry.key;
    final product = row['product'];
    if (row['status'] != 'PASS' ||
        row['synthetic'] != false ||
        !builds.containsKey(product) ||
        (id.startsWith('R') && product != 'airesto') ||
        (id.startsWith('F') && product != 'aifina') ||
        ((id == 'R2' || id == 'R4' || id == 'R5')
            ? row['evidence_class'] != 'hardware'
            : row['evidence_class'] != 'field')) {
      throw const FormatException('Unknown/failed/synthetic milestone');
    }
    final receipt = _object(
      jsonDecode(utf8.decode(files.read(row['receipt']))),
    );
    _keys(receipt, {
      'schema_version',
      'milestone',
      'build_commit',
      'build_sha256',
      'environment_sha256',
      'assertions',
      'measurements',
      'raw_logs',
    });
    final build = _object(builds[product]);
    if (receipt['schema_version'] != 'productionization-measurement/v1' ||
        receipt['milestone'] != id ||
        receipt['build_commit'] != build['commit'] ||
        receipt['build_sha256'] != _object(build['artifact'])['sha256'] ||
        receipt['environment_sha256'] !=
            _object(build['environment'])['sha256']) {
      throw const FormatException('Measurement build/environment pin mismatch');
    }
    final assertions = _object(receipt['assertions']);
    _keys(assertions, requiredAssertions[id]!);
    if (assertions.values.any((v) => v != true)) {
      throw const FormatException('Unmet milestone assertion');
    }
    final logs = receipt['raw_logs'];
    if (logs is! List<Object?> || logs.isEmpty) {
      throw const FormatException('Missing raw logs');
    }
    for (final log in logs) {
      if (files.read(log).isEmpty) throw const FormatException('Empty raw log');
    }
    final m = _object(receipt['measurements']);
    switch (id) {
      case 'R4':
        _soak(m);
      case 'F1':
        _restore(m);
      case 'SP-28':
        _sli(m, files);
      case 'SP-29':
        _redaction(m);
      default:
        _keys(m, {});
    }
  }
}

/// Offline gate. Never uploads, runs donor commands or changes product status.
void main(List<String> args) {
  if (args.length != 2 || args.first != '--manifest') {
    stderr.writeln(
      'Usage: dart run tool/productionization/check.dart --manifest evidence.json',
    );
    exitCode = 64;
    return;
  }
  try {
    validateProductionization(File(args[1]));
    stdout.writeln(
      'PASS: consistent field evidence; donor authenticity/coverage requires owner review',
    );
  } on Object {
    // Never echo untrusted logs, file paths, exception messages or secrets.
    stderr.writeln(
      'REJECTED: missing, inconsistent or failed productionization evidence',
    );
    exitCode = 1;
  }
}
