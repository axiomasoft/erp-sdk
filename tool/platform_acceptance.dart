// Structural consistency only; donor authenticity/coverage requires review.
import 'dart:convert';
import 'dart:io';

import 'productionization/check.dart';

/// External outcomes remain distinct from SDK developer-kit readiness.
const platformAssertions = <String, Set<String>>{
  'marketplace': {
    'moderation',
    'distribution',
    'source_build',
    'signature_verification',
  },
  'white_label': {'branding', 'tenant_isolation'},
  'tts': {'speech_output', 'permission_denied'},
  'orchestration': {'multi_agent', 'capability_intersection', 'audit'},
  'vertical_modules': {'salary', 'inventory', 'edo', 'integration'},
  'fns_ens': {'fns_exchange', 'ens_reconciliation', 'replay'},
  'vertical_3': {'approved_scope', 'delivered_vertical', 'integration'},
  'publisher_billing': {
    'agent_split',
    'entitlement',
    'settlement',
    'denied_activation',
  },
};

/// Rejects pending/missing/synthetic or unpinned external receipts.
void validatePlatformAcceptance(File manifest) {
  if (manifest.lengthSync() > 1024 * 1024) {
    throw const FormatException('Oversized manifest');
  }
  final document = _object(jsonDecode(manifest.readAsStringSync()));
  _keys(document, {
    'schema_version',
    'status',
    'productionization',
    'milestones',
  });
  if (document['schema_version'] != 'platform-expansion-evidence/v1' ||
      document['status'] != 'PASS') {
    throw const FormatException('External platform evidence pending');
  }
  final files = EvidenceFiles(manifest)..read(document['productionization']);
  final productionization = _object(document['productionization']);
  validateProductionization(File('${files.root}/${productionization['path']}'));
  final rows = _object(document['milestones']);
  _keys(rows, platformAssertions.keys.toSet());
  for (final entry in rows.entries) {
    final row = _object(entry.value);
    _keys(row, {'status', 'receipt'});
    if (row['status'] != 'PASS') {
      throw const FormatException('Unaccepted external outcome');
    }
    final receipt = _object(
      jsonDecode(utf8.decode(files.read(row['receipt']))),
    );
    _keys(receipt, {
      'schema_version',
      'milestone',
      'donor',
      'status',
      'synthetic',
      'evidence_class',
      'build',
      'assertions',
      'raw_logs',
      'review',
    });
    if (receipt['schema_version'] != 'platform-expansion-donor/v1' ||
        receipt['milestone'] != entry.key ||
        receipt['status'] != 'PASS' ||
        receipt['synthetic'] != false ||
        receipt['evidence_class'] != 'field' ||
        receipt['donor'] is! String ||
        (receipt['donor']! as String).trim().isEmpty ||
        (receipt['donor']! as String).startsWith('axioma_')) {
      throw const FormatException('Invalid/synthetic donor');
    }
    final build = _object(receipt['build']);
    _keys(build, {'commit', 'artifact', 'environment'});
    if (build['commit'] is! String ||
        !RegExp(r'^[0-9a-f]{40}$').hasMatch(build['commit']! as String)) {
      throw const FormatException('Missing build pin');
    }
    for (final key in ['artifact', 'environment']) {
      if (files.read(build[key]).isEmpty) {
        throw const FormatException('Empty build/environment');
      }
    }
    final assertions = _object(receipt['assertions']);
    _keys(assertions, platformAssertions[entry.key]!);
    if (assertions.values.any((value) => value != true)) {
      throw const FormatException('Unmet milestone assertion');
    }
    final logs = receipt['raw_logs'];
    if (logs is! List<Object?> || logs.isEmpty) {
      throw const FormatException('Missing raw logs');
    }
    for (final log in logs) {
      if (files.read(log).isEmpty) throw const FormatException('Empty raw log');
    }
    if (files.read(receipt['review']).isEmpty) {
      throw const FormatException('Missing donor review');
    }
  }
}

Map<String, Object?> _object(Object? value) {
  if (value is! Map<String, Object?>) {
    throw const FormatException('Expected object');
  }
  return value;
}

void _keys(Map<String, Object?> value, Set<String> expected) {
  if (value.length != expected.length || !expected.containsAll(value.keys)) {
    throw const FormatException('Unknown/missing fields');
  }
}

/// Offline verifier; never uploads, invokes donors or promotes SDK fixtures.
void main(List<String> arguments) {
  if (arguments.length != 2 || arguments.first != '--manifest') {
    stderr.writeln(
      'Usage: dart run tool/platform_acceptance.dart --manifest evidence.json',
    );
    exitCode = 64;
    return;
  }
  try {
    validatePlatformAcceptance(File(arguments[1]));
    stdout.writeln(
      'PASS: consistent external receipts; donor authenticity/coverage requires review',
    );
  } on Object {
    stderr.writeln(
      'REJECTED: pending, inconsistent or failed external platform evidence',
    );
    exitCode = 1;
  }
}
