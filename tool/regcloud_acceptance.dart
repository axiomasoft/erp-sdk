// Receipt verification is an offline SDK tool, not a publisher or TUF verifier.
import 'dart:convert';
import 'dart:io';

// Workspace tool reuses the SDK hash implementation without a runtime API.
// ignore: depend_on_referenced_packages
import 'package:axioma_utils/axioma_utils.dart';

/// Raw evidence obligations. Values are names of executable checks in reports.
const requiredChecks = <String, List<String>>{
  'X1': [
    'immutable_targets',
    'country_channel_isolation',
    'stable_urgent_airgap',
  ],
  'X2': [
    'collect_normalize_filter_diff_extract_review_package_distribute',
    'append_only_snapshots',
    'legal_anchor_source_unit',
    'country_parameterized',
  ],
  'X3': [
    'pdp_audit',
    'accept_correct_reject',
    'deterministic_impact',
    'high_impact_human',
    'ensemble_disagreement_human',
    'corrections_to_eval',
  ],
  'X4': [
    'offline_root',
    'public_metadata_only',
    'threshold_gate',
    'rotation_revocation',
    'bootstrap_compromise_out_of_band',
  ],
  'X5': [
    'production_baseline',
    'expert_coverage',
    'legal_anchors',
    'sqlite_clean_apply_golden',
    'postgres_clean_apply_golden',
  ],
  'X6': ['packaged_golden', 'labelled_eval', 'per_field_agreement_monitoring'],
  'X7': [
    'lapse_stops_updates',
    'preserves_rules_and_replay',
    'staleness_banner',
    'overdue_urgent_dialog',
    'org_country_channel_region_entitlement',
  ],
  'X8': [
    'restore_drill',
    'key_revocation_drill',
    'source_monitoring',
    'delivery_sla',
    'cost_monitoring',
  ],
  'SP-21': [
    'actual_ed25519',
    'old_and_new_root_threshold',
    'sequential_root_chain',
    'rollback_rejected',
    'freeze_rejected',
    'mix_match_rejected',
    'restart_floors',
    'snapshot_targets_binding',
    'target_hash_length',
    'country_channel_isolation',
    'valid_apply',
    'golden_failure_atomic_rollback',
  ],
  'SP-22': [
    'marked_examples',
    'per_field_precision_recall',
    'high_impact_human',
    'ensemble_disagreement_human',
    'auto_approval_gate',
  ],
  'SP-23': [
    'source_outage_fallback',
    'real_revision_added_modified_repealed',
    'false_negative_sampling',
  ],
  'SP-31': [
    'authorized_split_sandbox',
    'reconciliation',
    'vendor_osno_usn_npd',
    'no_live_payout_claim',
  ],
};

/// Verifies a receipt against reviewed pins and local evidence bytes.
/// Throws [FormatException] on missing, unknown or inconsistent evidence.
void validateReceipt(File receiptFile, File policyFile, File contractFile) {
  final policy = _json(policyFile);
  _keys(policy, [
    'schema_version',
    'sdk_build',
    'contract_sha256',
    'donors',
    'expert_review_sha256',
    'authority_sha256',
  ]);
  _equal(
    policy['schema_version'],
    'regcloud-acceptance-policy/v1',
    'policy schema',
  );
  _commit(policy['sdk_build']);
  _equal(policy['contract_sha256'], _digest(contractFile), 'contract pin');
  final donors = _object(policy['donors']);
  _keys(donors, requiredChecks.keys.toList());
  final receipt = _json(receiptFile);
  _keys(receipt, [
    'schema_version',
    'contract_sha256',
    'sdk_build',
    'milestones',
  ]);
  _equal(receipt['schema_version'], 'regcloud-publisher-receipt/v1', 'schema');
  _equal(receipt['contract_sha256'], policy['contract_sha256'], 'contract');
  _equal(receipt['sdk_build'], policy['sdk_build'], 'stale SDK build');
  final milestones = _object(receipt['milestones']);
  _keys(milestones, requiredChecks.keys.toList());
  final base = receiptFile.parent;
  final reports = <String, Map<String, Object?>>{};
  for (final id in requiredChecks.keys) {
    final report = _json(_artifact(base, milestones[id]));
    _keys(report, [
      'schema_version',
      'milestone',
      'status',
      'producer',
      'sdk_build',
      'contract_sha256',
      'command',
      'environment',
      'exit_code',
      'checks',
      'raw',
      'limitations',
      'details',
    ]);
    _equal(report['schema_version'], 'regcloud-milestone/v1', '$id schema');
    _equal(report['milestone'], id, 'milestone');
    _equal(report['status'], 'PASS', '$id status');
    _equal(report['exit_code'], 0, '$id exit');
    _equal(report['sdk_build'], policy['sdk_build'], '$id SDK build');
    _equal(
      report['contract_sha256'],
      policy['contract_sha256'],
      '$id contract',
    );
    final producer = _object(report['producer']);
    _keys(producer, ['repo', 'plan', 'item', 'owner', 'commit', 'build']);
    producer.values.forEach(_text);
    _commit(producer['commit']);
    _equal(
      CanonicalJson.canonicalize(producer),
      CanonicalJson.canonicalize(donors[id]),
      '$id unknown/unpinned producer',
    );
    _text(report['command']);
    _oneOf(report['environment'], ['production', 'integration', 'sandbox']);
    if (id == 'SP-31') {
      _equal(report['environment'], 'sandbox', 'SP-31 sandbox');
    }
    _equal(report['limitations'], <Object?>[], '$id unresolved limitations');
    final checks = _object(report['checks']);
    _keys(checks, requiredChecks[id]!);
    for (final check in checks.entries) {
      _equal(check.value, true, '$id ${check.key}');
    }
    for (final raw in _list(report['raw'])) {
      _raw(base, raw);
    }
    final details = _object(report['details']);
    if (!['X5', 'SP-22', 'SP-31'].contains(id)) _keys(details, []);
    reports[id] = report;
  }
  _x5(base, _object(reports['X5']!['details']), policy);
  _eval(_object(reports['SP-22']!['details']));
  final split = _object(reports['SP-31']!['details']);
  _keys(split, ['authority']);
  final authorityFile = _artifact(base, split['authority']);
  _equal(
    _digest(authorityFile),
    policy['authority_sha256'],
    'sandbox authority pin',
  );
  final authority = _json(authorityFile);
  _keys(authority, [
    'schema_version',
    'owner',
    'scope',
    'producer',
    'approved',
  ]);
  _equal(
    authority['schema_version'],
    'regcloud-sandbox-authority/v1',
    'authority schema',
  );
  _text(authority['owner']);
  _equal(authority['scope'], 'SP-31:sandbox-only', 'authority scope');
  _equal(authority['approved'], true, 'authority approval');
  _equal(
    CanonicalJson.canonicalize(authority['producer']),
    CanonicalJson.canonicalize(donors['SP-31']),
    'authority producer',
  );
}

void _x5(Directory base, Map<String, Object?> x5, Map<String, Object?> policy) {
  _keys(x5, [
    'content_class',
    'package',
    'package_id',
    'version',
    'jurisdiction',
    'channel',
    'scope',
    'legal_anchors',
    'expert_review',
    'runs',
  ]);
  _equal(x5['content_class'], 'production', 'X5 synthetic/dev seed');
  final package = _artifact(base, x5['package']);
  _check(package.path.endsWith('.atcp'), 'X5 must reference .atcp');
  _text(x5['package_id']);
  _check(
    RegExp(r'^\d{4}\.(0[1-9]|1[0-2])\.[1-9]\d*$')
        .hasMatch(_text(x5['version'])),
    'CalVer',
  );
  _text(x5['jurisdiction']);
  _oneOf(x5['channel'], ['stable', 'urgent']);
  _list(x5['scope']).forEach(_text);
  for (final value in _list(x5['legal_anchors'])) {
    final anchor = _object(value);
    _keys(anchor, ['eo_number', 'unit', 'source']);
    _text(anchor['eo_number']);
    _text(anchor['unit']);
    _artifact(base, anchor['source']);
  }
  final reviewFile = _artifact(base, x5['expert_review']);
  _equal(
    _digest(reviewFile),
    policy['expert_review_sha256'],
    'expert review pin',
  );
  final review = _json(reviewFile);
  _keys(review, [
    'schema_version',
    'reviewer',
    'qualification',
    'independent',
    'reviewed_at',
    'decision',
    'package_sha256',
    'package_id',
    'version',
    'jurisdiction',
    'channel',
    'scope',
    'legal_anchors',
  ]);
  _equal(
    review['schema_version'],
    'regcloud-expert-review/v1',
    'expert schema',
  );
  _text(review['reviewer']);
  _text(review['qualification']);
  _equal(review['independent'], true, 'independent expert');
  final date = DateTime.tryParse(_text(review['reviewed_at']));
  _check(date != null && date.isUtc, 'review timestamp must include UTC');
  _equal(review['decision'], 'accepted', 'expert decision');
  _equal(review['package_sha256'], _digest(package), 'expert package');
  for (final key in [
    'package_id',
    'version',
    'jurisdiction',
    'channel',
    'scope',
    'legal_anchors',
  ]) {
    _equal(
      CanonicalJson.canonicalize(review[key]),
      CanonicalJson.canonicalize(x5[key]),
      'expert $key binding',
    );
  }
  final runs = _object(x5['runs']);
  _keys(runs, ['sqlite', 'postgres']);
  for (final engine in runs.keys) {
    final run = _json(_artifact(base, runs[engine]));
    _keys(run, [
      'schema_version',
      'engine',
      'package_sha256',
      'sdk_build',
      'consumer',
      'clean_database',
      'apply',
      'golden',
      'golden_cases',
      'command',
      'environment',
      'exit_code',
      'raw',
    ]);
    _equal(run['schema_version'], 'regcloud-x5-run/v1', 'run schema');
    _equal(run['engine'], engine, 'engine');
    _equal(run['package_sha256'], _digest(package), 'run package');
    _equal(run['sdk_build'], policy['sdk_build'], 'run SDK build');
    _equal(run['consumer'], 'axioma_regcontent:M3.7', 'consumer');
    _equal(run['clean_database'], true, 'clean database');
    _equal(run['apply'], 'PASS', 'apply');
    _equal(run['golden'], 'PASS', 'golden');
    _check(
      run['golden_cases'] is int && (run['golden_cases']! as int) > 0,
      'golden count',
    );
    _text(run['command']);
    _oneOf(run['environment'], ['integration', 'production']);
    _equal(run['exit_code'], 0, 'run exit');
    for (final raw in _list(run['raw'])) {
      _raw(base, raw);
    }
  }
}

void _eval(Map<String, Object?> details) {
  _keys(details, [
    'examples',
    'per_field',
    'auto_approve',
    'high_impact_recall',
  ]);
  final count = details['examples'];
  _check(
    count is int && count >= 200 && count <= 300,
    '200–300 marked examples',
  );
  final fields = _object(details['per_field']);
  _keys(fields, ['rate', 'threshold', 'date']);
  for (final field in fields.values) {
    final metrics = _object(field);
    _keys(metrics, ['precision', 'recall']);
    metrics.values.forEach(_ratio);
  }
  _ratio(details['high_impact_recall']);
  _check(details['auto_approve'] is bool, 'auto_approve boolean');
  if (details['auto_approve'] == true) {
    _check(
      (details['high_impact_recall']! as num) >= 0.99,
      'auto-approval recall',
    );
  }
}

void _ratio(Object? value) => _check(
  value is num && value.isFinite && value >= 0 && value <= 1,
  'ratio in [0,1]',
);

Map<String, Object?> _object(Object? value) {
  _check(value is Map<String, Object?>, 'expected object');
  return value! as Map<String, Object?>;
}

Map<String, Object?> _json(File file) =>
    _object(jsonDecode(file.readAsStringSync()));
List<Object?> _list(Object? value) {
  _check(value is List<Object?> && value.isNotEmpty, 'expected nonempty list');
  return value! as List<Object?>;
}

String _text(Object? value) {
  _check(
    value is String && value.trim().isNotEmpty,
    'expected nonempty string',
  );
  return value! as String;
}

void _commit(Object? value) => _check(
  RegExp(r'^[0-9a-f]{40}$').hasMatch(_text(value)),
  'expected pinned Git commit',
);
void _keys(Map<String, Object?> value, List<String> keys) => _check(
  value.length == keys.length && keys.every(value.containsKey),
  'missing/unknown fields: expected ${keys.join(",")}, got ${value.keys.join(",")}',
);
void _equal(Object? value, Object? expected, String label) => _check(
  CanonicalJson.canonicalize(value) == CanonicalJson.canonicalize(expected),
  label,
);
void _oneOf(Object? value, List<String> allowed) =>
    _check(allowed.contains(value), 'expected one of ${allowed.join(",")}');
void _check(bool value, String message) {
  if (!value) throw FormatException(message);
}

String _digest(File file) => sha256Hex(file.readAsBytesSync());
void _raw(Directory base, Object? value) {
  final file = _artifact(base, value);
  _check(
    ['.log', '.txt', '.json', '.jsonl', '.csv'].any(file.path.endsWith),
    'raw evidence must be machine-readable logs, not screenshots',
  );
}

File _artifact(Directory base, Object? value) {
  final ref = _object(value);
  _keys(ref, ['path', 'sha256', 'length']);
  final path = _text(ref['path']);
  _check(
    !path.startsWith('/') &&
        !path.contains(r'\') &&
        !path.contains(':') &&
        path.split('/').every((s) => s.isNotEmpty && s != '.' && s != '..'),
    'artifact must be a confined relative path',
  );
  final file = File('${base.path}/$path');
  final root = base.resolveSymbolicLinksSync();
  _check(
    file.resolveSymbolicLinksSync().startsWith(
      '$root${Platform.pathSeparator}',
    ),
    'artifact escapes evidence directory',
  );
  _check(
    ref['length'] is int &&
        file.lengthSync() > 0 &&
        file.lengthSync() == ref['length'],
    'artifact length',
  );
  _equal(_digest(file), ref['sha256'], 'artifact digest');
  return file;
}

/// CLI returns zero only for evidence consistency; it never closes a plan item.
void main(List<String> args) {
  try {
    final options = <String, String>{};
    for (var i = 0; i < args.length; i += 2) {
      if (i + 1 >= args.length ||
          !['--receipt', '--policy'].contains(args[i]) ||
          options.containsKey(args[i])) {
        throw const FormatException('usage: --receipt PATH [--policy PATH]');
      }
      options[args[i]] = args[i + 1];
    }
    if (!options.containsKey('--receipt')) {
      throw const FormatException('required --receipt');
    }
    validateReceipt(
      File(options['--receipt']!),
      File(
        options['--policy'] ??
            'plans/ERP-IMPL/artifacts/P7.5/acceptance-policy.json',
      ),
      File('docs/contracts/regcloud-acceptance.md'),
    );
    stdout.writeln(
      jsonEncode({
        'status': 'evidence-consistent',
        'production_acceptance':
            'requires owner and subject review; not granted by this tool',
      }),
    );
  } on Object catch (error) {
    // Do not echo receipt content, which may contain inappropriate secret data.
    stderr.writeln(
      jsonEncode({
        'status': 'rejected',
        'reason': error is FormatException
            ? error.message
            : 'unreadable or malformed evidence',
      }),
    );
    exitCode = 1;
  }
}
