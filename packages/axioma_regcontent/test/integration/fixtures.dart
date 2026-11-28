import 'dart:convert';
import 'dart:typed_data';
import 'package:archive/archive.dart' as zip;
import 'package:axioma_data/axioma_data.dart';
import 'package:axioma_regcontent/axioma_regcontent.dart';
import 'package:axioma_tax/axioma_tax.dart';
import 'package:axioma_utils/axioma_utils.dart';
import 'package:cryptography_plus/cryptography_plus.dart';
import '../../../axioma_data/test/support/harness.dart' as data;
import '../../../axioma_tax/test/support/domain.dart' show TestClock, TestIds;
import '../../../axioma_tax/test/support/storage.dart' as tax;

String hex(List<int> bytes) =>
    bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

final class SignedFixtures {
  final algorithm = Ed25519();
  late SimpleKeyPair old;
  late SimpleKeyPair newer;
  late String root;
  final now = DateTime.utc(2026, 9, 28);
  Future<void> init() async {
    old = await algorithm.newKeyPairFromSeed(List.filled(32, 1));
    newer = await algorithm.newKeyPairFromSeed(List.filled(32, 2));
    root = await makeRoot(1, ['old']);
  }

  Future<String> sign(
    Map<String, Object?> signed,
    List<String> signers,
  ) async => jsonEncode({
    'signed': signed,
    'signatures': [
      for (final key in signers)
        {
          'keyid': key,
          'sig': hex(
            (await algorithm.sign(
              utf8.encode(tufCanonical(signed)),
              keyPair: key == 'old' ? old : newer,
            )).bytes,
          ),
        },
    ],
  });
  Map<String, Object?> base(String role, int version, {bool expired = false}) =>
      {
        '_type': role,
        'version': version,
        'spec_version': '1.0.31',
        'expires': expired ? '2026-09-01T00:00:00Z' : '2027-10-01T00:00:00Z',
      };
  Future<String> makeRoot(
    int version,
    List<String> signatures, {
    int threshold = 1,
  }) async => sign({
    ...base('root', version),
    'keys': {
      for (final key in ['old', 'new'])
        key: {
          'keytype': 'ed25519',
          'scheme': 'ed25519',
          'keyval': {
            'public': hex(
              (await (key == 'old' ? old : newer).extractPublicKey()).bytes,
            ),
          },
        },
    },
    'roles': {
      for (final role in ['root', 'targets', 'snapshot', 'timestamp'])
        role: {
          'keyids': version == 1 ? ['old'] : ['new'],
          'threshold': threshold,
        },
    },
  }, signatures);
  Map<String, Object?> binding(String raw, int version) => {
    'version': version,
    'length': utf8.encode(raw).length,
    'hashes': {'sha256': sha256Hex(utf8.encode(raw))},
  };
  Future<TufCandidate> candidate(
    List<int> target, {
    int version = 1,
    String channel = 'stable',
    String jurisdiction = 'RU',
    bool expired = false,
    List<String> roots = const [],
    String? snapshotTargets,
    String? badTargetDigest,
    int schemaVersion = 2,
  }) async {
    final signer = roots.isEmpty ? 'old' : 'new';
    final targets = await sign(
      {
        ...base('targets', version),
        'targets': {
          'fixture.atcp': {
            'length': target.length,
            'hashes': {
              'sha256':
                  badTargetDigest ?? sha256Hex(Uint8List.fromList(target)),
            },
            'custom': {
              'jurisdiction': jurisdiction,
              'channel': channel,
              'valid_from': '2026-09-01',
              'content_schema_version': schemaVersion,
            },
          },
        },
      },
      [signer],
    );
    final snapshot = await sign(
      {
        ...base('snapshot', version),
        'meta': {'targets.json': binding(snapshotTargets ?? targets, version)},
      },
      [signer],
    );
    final timestamp = await sign(
      {
        ...base('timestamp', version, expired: expired),
        'meta': {'snapshot.json': binding(snapshot, version)},
      },
      [signer],
    );
    return TufCandidate(
      targetPath: 'fixture.atcp',
      target: target,
      roots: roots,
      timestamp: timestamp,
      snapshot: snapshot,
      targets: targets,
    );
  }
}

final class Host {
  Host(this.fixture, this.db, this.jurisdiction);
  final data.Fixture fixture;
  final AxiomaDatabase db;
  final String jurisdiction;
  final clock = TestClock()..now = DateTime.utc(2026, 9, 28);
  final ids = TestIds()..counter = 200000;
  final cache = LruRulesetCache();
  bool isIdle = true;
  bool hasEntitlement = true;
  int notices = 0;
  RegulatoryClient client(SignedFixtures signed, {String channel = 'stable'}) =>
      RegulatoryClient(
        database: db,
        parser: ContentPackParser(
          limits: ParserLimits(
            archiveBytes: 1000000,
            uncompressedBytes: 1000000,
            files: 100,
            lines: 100,
            lineBytes: 100000,
            jsonDepth: 32,
          ),
          contentSchemaVersion: 2,
          sdkVersion: '0.1.0',
        ),
        verifier: TufVerifier(
          jurisdiction: 'RU',
          channel: channel,
          bootstrapRoot: signed.root,
        ),
        clock: clock,
        ids: ids,
        cache: cache,
        idle: () async => isIdle,
        entitled: (_) async => hasEntitlement,
        notify: (_) async {
          notices++;
        },
      );
  static List<SchemaModule> schema() => [
    ...tax.schema().where((s) => s.key != 'regc'),
    RegcSchemaModule(),
  ];
  static Future<Host> open({required bool pg}) async {
    final f = await (pg ? data.Fixture.postgres() : data.Fixture.sqlite());
    final db = await f.open(schema: schema());
    final content = tax.TaxFixture(f, db);
    final jurisdiction = await content.jurisdiction('RU');
    return Host(f, db, jurisdiction.id);
  }

  Future<List<int>> pack({
    String id = 'pack1',
    int number = 1,
    bool goldenFail = false,
    List<String> supersedes = const [],
    String? unknown,
    int schema = 2,
    String channel = 'stable',
  }) async {
    final ruleId = data.id(100 + number).toString();
    final payload = <String, Object?>{
      'id': ruleId,
      'created_at': 0,
      'recorded_at': 0,
      'valid_from': '2026-09-01',
      'valid_to': null,
      'superseded_by_id': null,
      'superseded_at': null,
      'rule_key': 'fixture_rate',
      'tax_code': 'test',
      'regime_code': null,
      'rule_kind': 'rate',
      'jurisdiction_id': jurisdiction,
      'applicability': '{}',
      'date_basis': 'accrual',
      'value_nano': 100000000,
      'schedule_id': null,
      'formula': null,
      'rounding': '{"unit":"minor","mode":"half_even","scope":"per_document"}',
      'priority': 0,
      'legal_source_id': 'law',
      'freeze_until': null,
      'content_package_id': id,
      ?unknown: 1,
    };
    final facts = TaxFacts(
      orgId: 'synthetic',
      dates: const FactDates(docDate: BusinessDate(2026, 9, 29)),
      payerKind: 'ip',
      jurisdictionId: jurisdiction,
      minorPerMajor: 100,
      lines: [const LineFacts(lineId: 'one', amount: Money(101, 'RUB'))],
    );
    final change = {
      'rule_key': 'fixture_rate',
      'op': supersedes.isEmpty ? 'append' : 'supersede',
      'supersedes': supersedes,
      'payload': payload,
      'valid_from': '2026-09-01',
      'valid_to': null,
      'legal_source': 'law',
      'jurisdiction': jurisdiction,
    };
    final files = <String, List<int>>{
      'rules/federal.jsonl': utf8.encode(
        '${jsonEncode(change)}\n',
      ),
      'golden/test.cases.jsonl': utf8.encode(
        '${jsonEncode({
          'id': 'fixture',
          'facts': factsSnapshot(facts),
          'expected': {'test': goldenFail ? 999 : 10},
          // Publisher time predates client receipt: golden still sees staged
          // content rather than silently resolving the previous version.
          'ruleset_knowledge_at': '2026-09-27T00:00:00Z',
        })}\n',
      ),
    };
    files['dictionaries/coa-template.jsonl'] = utf8.encode(
      '${jsonEncode({
        'code': 'fixture_account',
        'kind': 'asset',
        'currency': 'RUB',
        'name_i18n': {'en': 'Fixture'},
        'parent_path': 'assets',
        'opened_on': '2026-01-01',
        'closed_on': null,
      })}\n',
    );
    final manifest = {
      'package_id': id,
      'version': '2026.09.$number',
      'channel': channel,
      'created_at': '2026-09-01T00:00:00Z',
      'content_schema_version': schema,
      'min_sdk_version': '0.1.0',
      'supersedes': <String>[],
      'scope': {'federal': true, 'regions': <String>[]},
      'item_counts': {for (final k in files.keys) k: 1},
      'sha256': {
        for (final e in files.entries)
          e.key: sha256Hex(Uint8List.fromList(e.value)),
      },
    };
    final archive = zip.Archive()
      ..addFile(
        zip.ArchiveFile(
          'manifest.json',
          utf8.encode(jsonEncode(manifest)).length,
          utf8.encode(jsonEncode(manifest)),
        ),
      );
    for (final e in files.entries) {
      archive.addFile(zip.ArchiveFile(e.key, e.value.length, e.value));
    }
    return zip.ZipEncoder().encode(archive);
  }
}
