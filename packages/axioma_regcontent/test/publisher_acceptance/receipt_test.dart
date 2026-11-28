import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:axioma_utils/axioma_utils.dart';
import 'package:test/test.dart';

import '../../../../tool/regcloud_acceptance.dart' as acceptance;

// Synthetic bytes and private test pins exercise only the validator.
// They never assert real publisher acceptance.
Future<void> main() async {
  final library = await Isolate.resolvePackageUri(
    Uri.parse('package:axioma_regcontent/axioma_regcontent.dart'),
  );
  final repository = File.fromUri(library!).parent.parent.parent.parent;
  late _Specimen fixture;
  var resultExitCode = 0;
  setUp(() {
    fixture = _Specimen(repository);
  });
  tearDown(() {
    resultExitCode = 0;
    fixture.base.deleteSync(recursive: true);
  });

  void run() {
    final process = Process.runSync(Platform.resolvedExecutable, [
      'run',
      'tool/regcloud_acceptance.dart',
      '--receipt',
      fixture.receiptFile.path,
      '--policy',
      fixture.policyFile.path,
    ], workingDirectory: repository.path);
    resultExitCode = process.exitCode;
  }

  test(
    'complete specimen passes structural checks, not production acceptance',
    () {
      fixture.save();
      run();
      expect(resultExitCode, 0);
    },
  );
  final negatives = <String, void Function(_Specimen)>{
    'missing X5': (f) => f.reports.remove('X5'),
    'synthetic X5': (f) => f.x5['content_class'] = 'synthetic',
    'dev-seed X5': (f) => f.x5['content_class'] = 'dev-seed',
    'tampered digest': (f) => f.package['sha256'] = '0' * 64,
    'wrong length': (f) => f.package['length'] = 1,
    'failed SP': (f) => f.reports['SP-21']!['status'] = 'RED',
    'failed command': (f) => f.reports['X1']!['exit_code'] = 1,
    'unknown producer': (f) =>
        (f.reports['X2']!['producer']! as Map<String, Object?>)['repo'] =
            'unknown',
    'stale SDK': (f) => f.receipt['sdk_build'] = 'b' * 40,
    'stale nested SDK': (f) => f.runs['postgres']!['sdk_build'] = 'b' * 40,
    'no expert review': (f) => f.x5.remove('expert_review'),
    'expert not accepted': (f) => f.review['decision'] = 'pending',
    'expert scope mismatch': (f) => f.review['scope'] = ['other'],
    'untrusted expert pin': (f) => f.policy['expert_review_sha256'] = '0' * 64,
    'expert digest mismatch': (f) => f.review['package_sha256'] = '0' * 64,
    'missing postgres run': (f) => f.runs.remove('postgres'),
    'not clean DB': (f) => f.runs['sqlite']!['clean_database'] = false,
    'no golden cases': (f) => f.runs['sqlite']!['golden_cases'] = 0,
    'unknown schema': (f) => f.receipt['schema_version'] = 'future/v2',
    'unknown field': (f) => f.receipt['trust_me'] = true,
    'unknown milestone': (f) => f.reports['X9'] = f.reports['X1']!,
    'path traversal': (f) => f.package['path'] = '../outside.atcp',
    'absolute path': (f) => f.package['path'] = '/tmp/outside.atcp',
    'missing file': (f) => f.package['path'] = 'absent.atcp',
    'missing raw': (f) => f.reports['X1']!['raw'] = <Object?>[],
    'screenshot raw': (f) {
      f.reports['X1']!['raw'] = [f.write('screen.png', 'fake screenshot')];
    },
    'unresolved limitation': (f) =>
        f.reports['X1']!['limitations'] = ['pending'],
    'missing check': (f) =>
        (f.reports['SP-21']!['checks']! as Map<String, Object?>).remove(
          'actual_ed25519',
        ),
    'failed check': (f) =>
        (f.reports['X7']!['checks']!
                as Map<String, Object?>)['preserves_rules_and_replay'] =
            false,
    'too few eval examples': (f) => f.eval['examples'] = 199,
    'invalid precision': (f) =>
        ((f.eval['per_field']! as Map<String, Object?>)['rate']!
                as Map<String, Object?>)['precision'] =
            1.1,
    'auto approve low recall': (f) => f.eval['high_impact_recall'] = 0.98,
    'no sandbox authority': (f) => f.policy['authority_sha256'] = null,
    'live SP-31': (f) => f.reports['SP-31']!['environment'] = 'production',
    'contract mismatch': (f) => f.receipt['contract_sha256'] = '0' * 64,
  };
  for (final entry in negatives.entries) {
    test('${entry.key} exits nonzero', () {
      entry.value(fixture);
      fixture.save();
      run();
      expect(resultExitCode, 1);
    });
  }
  test('changed raw bytes invalidate evidence even with untouched reports', () {
    fixture.save();
    File('${fixture.base.path}/raw.log').writeAsStringSync('tampered');
    run();
    expect(resultExitCode, 1);
  });
  test('symlink escaping evidence directory rejected', () {
    Link(
      '${fixture.base.path}/escape.atcp',
    ).createSync('${repository.path}/docs/contracts/regcloud-acceptance.md');
    fixture.package['path'] = 'escape.atcp';
    fixture.save();
    run();
    expect(resultExitCode, 1);
  });
  test('low recall is permitted only with all-human approval', () {
    fixture.eval['auto_approve'] = false;
    fixture.eval['high_impact_recall'] = 0.8;
    fixture.save();
    run();
    expect(resultExitCode, 0);
  });
  test('missing receipt and malformed JSON fail closed', () {
    fixture.save();
    fixture.receiptFile.deleteSync();
    run();
    expect(resultExitCode, 1);
    fixture.receiptFile.writeAsStringSync('{');
    run();
    expect(resultExitCode, 1);
  });
}

class _Specimen {
  _Specimen(Directory repository) {
    final contract = sha256Hex(
      File(
        '${repository.path}/docs/contracts/regcloud-acceptance.md',
      ).readAsBytesSync(),
    );
    final producer = <String, Object?>{
      'repo': 'TEST-ONLY',
      'plan': 'TEST-ONLY',
      'item': 'TEST-ONLY',
      'owner': 'TEST-ONLY',
      'commit': 'a' * 40,
      'build': 'TEST-ONLY',
    };
    package = write(
      'synthetic.atcp',
      'SYNTHETIC: not a ZIP or a production pack',
    );
    final raw = write(
      'raw.log',
      'SYNTHETIC: unit-test evidence, no real execution',
    );
    final source = write('source.txt', 'SYNTHETIC: no legal content');
    x5 = {
      'content_class': 'production', // claimed value; test policy only
      'package': package, 'package_id': 'TEST-ONLY', 'version': '2026.09.1',
      'jurisdiction': 'ru', 'channel': 'stable', 'scope': ['federal'],
      'legal_anchors': [
        {'eo_number': 'TEST-ONLY', 'unit': 'TEST-ONLY', 'source': source},
      ],
      'expert_review': <String, Object?>{}, 'runs': <String, Object?>{},
    };
    review = {
      'schema_version': 'regcloud-expert-review/v1',
      'reviewer': 'TEST-ONLY',
      'qualification': 'TEST-ONLY',
      'independent': true,
      'reviewed_at': '2026-09-27T00:00:00Z',
      'decision': 'accepted',
      'package_sha256': package['sha256'],
      for (final key in [
        'package_id',
        'version',
        'jurisdiction',
        'channel',
        'scope',
        'legal_anchors',
      ])
        key: x5[key],
    };
    eval = {
      'examples': 250,
      'per_field': {
        for (final key in ['rate', 'threshold', 'date'])
          key: <String, Object?>{'precision': 0.9, 'recall': 0.9},
      },
      'auto_approve': true,
      'high_impact_recall': 0.99,
    };
    for (final engine in ['sqlite', 'postgres']) {
      runs[engine] = {
        'schema_version': 'regcloud-x5-run/v1',
        'engine': engine,
        'package_sha256': package['sha256'],
        'sdk_build': 'a' * 40,
        'consumer': 'axioma_regcontent:M3.7',
        'clean_database': true,
        'apply': 'PASS',
        'golden': 'PASS',
        'golden_cases': 1,
        'command': 'TEST-ONLY',
        'environment': 'integration',
        'exit_code': 0,
        'raw': [raw],
      };
    }
    final authority = write(
      'authority.json',
      jsonEncode({
        'schema_version': 'regcloud-sandbox-authority/v1',
        'owner': 'TEST-ONLY',
        'scope': 'SP-31:sandbox-only',
        'producer': producer,
        'approved': true,
      }),
    );
    policy = {
      'schema_version': 'regcloud-acceptance-policy/v1',
      'sdk_build': 'a' * 40,
      'contract_sha256': contract,
      'donors': {
        for (final id in acceptance.requiredChecks.keys)
          id: Map<String, Object?>.of(producer),
      },
      'expert_review_sha256': write(
        'expert.json',
        jsonEncode(review),
      )['sha256'],
      'authority_sha256': authority['sha256'],
    };
    for (final entry in acceptance.requiredChecks.entries) {
      reports[entry.key] = {
        'schema_version': 'regcloud-milestone/v1',
        'milestone': entry.key,
        'status': 'PASS',
        'producer': Map<String, Object?>.of(producer),
        'sdk_build': 'a' * 40,
        'contract_sha256': contract,
        'command': 'TEST-ONLY',
        'environment': entry.key == 'SP-31' ? 'sandbox' : 'integration',
        'exit_code': 0,
        'checks': {for (final check in entry.value) check: true},
        'raw': [raw],
        'limitations': <Object?>[],
        'details': switch (entry.key) {
          'X5' => x5,
          'SP-22' => eval,
          'SP-31' => {'authority': authority},
          _ => <String, Object?>{},
        },
      };
    }
    receipt = {
      'schema_version': 'regcloud-publisher-receipt/v1',
      'contract_sha256': contract,
      'sdk_build': 'a' * 40,
      'milestones': <String, Object?>{},
    };
  }
  final Directory base = Directory.systemTemp.createTempSync(
    'regcloud-specimen-',
  );
  late final Map<String, Object?> package;
  late final Map<String, Object?> policy;
  late final Map<String, Object?> receipt;
  late final Map<String, Object?> x5;
  late final Map<String, Object?> review;
  late final Map<String, Object?> eval;
  final reports = <String, Map<String, Object?>>{};
  final runs = <String, Map<String, Object?>>{};
  File get receiptFile => File('${base.path}/receipt.json');
  File get policyFile => File('${base.path}/policy.json');

  Map<String, Object?> write(String path, String text) {
    final file = File('${base.path}/$path')..writeAsStringSync(text);
    return {
      'path': path,
      'sha256': sha256Hex(file.readAsBytesSync()),
      'length': file.lengthSync(),
    };
  }

  void save() {
    if (x5.containsKey('expert_review')) {
      x5['expert_review'] = write('expert.json', jsonEncode(review));
    }
    x5['runs'] = {
      for (final entry in runs.entries)
        entry.key: write('${entry.key}.json', jsonEncode(entry.value)),
    };
    receipt['milestones'] = {
      for (final entry in reports.entries)
        entry.key: write('${entry.key}.json', jsonEncode(entry.value)),
    };
    receiptFile.writeAsStringSync(jsonEncode(receipt));
    policyFile.writeAsStringSync(jsonEncode(policy));
  }
}
