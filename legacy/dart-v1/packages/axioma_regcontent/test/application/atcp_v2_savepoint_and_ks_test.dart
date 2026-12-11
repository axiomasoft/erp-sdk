import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart' as zip;
import 'package:axioma_contracts/axioma_contracts.dart';
import 'package:axioma_core/axioma_core.dart';
import 'package:axioma_regcontent/axioma_regcontent.dart';
import 'package:axioma_tax/axioma_tax.dart';
import 'package:axioma_utils/axioma_utils.dart';
import 'package:test/test.dart';

import '../../../axioma_data/test/support/harness.dart' as data;
import '../integration/fixtures.dart';

final class _MockKsContext implements KsEvaluationContextPort {
  _MockKsContext({
    required this.cells,
    required this.rowsByCollection,
    this.baseRowsByCollection = const {},
    this.priznSvedByCollection = const {},
    this.baseSnapshotId,
    this.peerCells = const {},
    this.shiftedCells = const {},
    this.docflows = const {},
    this.catalog = const {},
    this.periodMaps = const {},
  });

  final Map<String, KsCellValue> cells;
  final Map<String, List<KsRow>> rowsByCollection;
  final Map<String, List<KsRow>> baseRowsByCollection;
  final Map<String, String> priznSvedByCollection;
  @override
  final String? baseSnapshotId;
  final Map<String, KsCellValue> peerCells;
  final Map<String, KsCellValue> shiftedCells;
  final Set<String> docflows;
  final Map<String, String> catalog;
  final Map<String, String> periodMaps;

  @override
  String? sectionPriznSved(String sectionOrCollection) =>
      priznSvedByCollection[sectionOrCollection];

  @override
  KsCellValue readCell(String section, String line, {String? snapshotId}) =>
      cells['$section:$line'] ?? KsCellValue.minor(0);

  @override
  Iterable<KsRow> iterRows(String collection, {String? snapshotId}) {
    final map = snapshotId != null && snapshotId == baseSnapshotId
        ? baseRowsByCollection
        : rowsByCollection;
    return map[collection] ?? const [];
  }

  @override
  BigInt sumRows(
    String collection,
    String field, {
    List<String>? whereKvoIn,
    List<String>? whereRateCodeIn,
    String? snapshotId,
  }) {
    var total = BigInt.zero;
    for (final row in iterRows(collection, snapshotId: snapshotId)) {
      if (whereKvoIn != null) {
        final kvo = row.fields['kvo'];
        if (kvo is! KsStringScalar || !whereKvoIn.contains(kvo.value)) {
          continue;
        }
      }
      if (whereRateCodeIn != null) {
        final rc = row.fields['rate_code'];
        if (rc is! KsStringScalar || !whereRateCodeIn.contains(rc.value)) {
          continue;
        }
      }
      final val = row.fields[field];
      if (val is KsMinorScalar) total += val.minor;
    }
    return total;
  }

  @override
  KsCellValue readShiftedPeriodCell({
    required KsPeriodGrain grain,
    required int offset,
    required String section,
    required String line,
  }) =>
      shiftedCells['${grain.wireName}:$offset:$section:$line'] ??
      KsCellValue.minor(0);

  @override
  String mapPeriodKey(String mapping, String input) =>
      periodMaps['$mapping:$input'] ?? input;

  @override
  KsCellValue readPeerCell({
    required String knd,
    required String periodKey,
    required String section,
    required String line,
  }) =>
      peerCells['$knd:$periodKey:$section:$line'] ?? KsCellValue.minor(0);

  @override
  bool checkDocflowExists({
    required String knd,
    required String periodKey,
    required List<String> states,
  }) => states.any((s) => docflows.contains('$knd:$periodKey:$s'));

  @override
  KsScalar lookupCatalogAttr(String catalog, String key, String attr) =>
      KsStringScalar(this.catalog['$catalog:$key:$attr'] ?? '');
}

List<int> _buildAtcpV2Zip({
  required String packId,
  required String version,
  required String jurisdictionId,
  String packKind = 'federal_base',
  String channel = 'stable',
  String minSdkVersion = '0.1.0',
  int ruleNumber = 1,
  int rateNano = 100000000,
  List<String> supersedes = const [],
  bool goldenFail = false,
  String? parentBasePackId,
  String? parentBaseVersionRange,
  String? targetRegionCode,
  List<String> populatedSlots = const [],
  Map<String, List<int>> extraFiles = const {},
  Map<String, Object?>? revocationAdvisory,
  bool injectTufRoleDigests = false,
  bool includeInvalidOneOfForm = false,
}) {
  final ruleId = data.id(200 + ruleNumber).toString();
  final facts = TaxFacts(
    orgId: 'synthetic',
    dates: const FactDates(docDate: BusinessDate(2026, 9, 29)),
    payerKind: 'ip',
    jurisdictionId: jurisdictionId,
    minorPerMajor: 100,
    lines: [const LineFacts(lineId: 'one', amount: Money(1000, 'RUB'))],
  );
  final expectedTax = goldenFail ? 999999 : (1000 * rateNano) ~/ 1000000000;

  final xsdBytes = utf8.encode(
    '<?xml version="1.0" encoding="UTF-8"?>\n'
    '<xs:schema xmlns:xs="http://www.w3.org/2001/XMLSchema"/>\n',
  );
  final xsdSha = sha256Hex(Uint8List.fromList(xsdBytes));

  final files = <String, List<int>>{
    'catalogs/coverage_registry.json': utf8.encode(
      jsonEncode({
        'schema': 'axioma.regcontent.coverage_registry.v1',
        'version': version,
        'entries': [
          {
            'taxSlot': 'usn.regional_reduced_rates_art346_20',
            'regionOrOktmo': targetRegionCode ?? '00',
            'state': 'VERIFIED_RATE_ACTIVE',
          },
        ],
      }),
    ),
    'tax_rules/federal.json': utf8.encode(
      jsonEncode({
        'rules': [
          {
            'rule_key': 'atcp_v2_rate',
            'op': supersedes.isEmpty ? 'append' : 'supersede',
            'supersedes': supersedes,
            'valid_from': '2026-09-01',
            'valid_to': null,
            'legal_source': 'law',
            'jurisdiction': jurisdictionId,
            'payload': {
              'id': ruleId,
              'created_at': 0,
              'recorded_at': 0,
              'valid_from': '2026-09-01',
              'valid_to': null,
              'superseded_by_id': null,
              'superseded_at': null,
              'rule_key': 'atcp_v2_rate',
              'tax_code': 'test',
              'regime_code': null,
              'rule_kind': 'rate',
              'jurisdiction_id': jurisdictionId,
              'applicability': '{}',
              'date_basis': 'accrual',
              'value_nano': rateNano,
              'schedule_id': null,
              'formula': null,
              'rounding':
                  '{"unit":"minor","mode":"half_even","scope":"per_document"}',
              'priority': 0,
              'legal_source_id': 'law',
              'freeze_until': null,
              'content_package_id': '$packId@$version',
            },
          },
        ],
      }),
    ),
    'forms/fns/1151001_5.10/mapping.json': utf8.encode(
      jsonEncode({
        'schema': 'axioma.regcontent.xsd_mapping.v2',
        'agency': 'fns',
        'formKnd': '1151001',
        'formatVersion': '5.10',
        'encoding': 'windows-1251',
        'externalEntitiesForbidden': true,
        'files': [
          {
            'fileRole': 'MAIN_DECL',
            'xsdPath': 'schemas/fns/main.xsd',
            'xsdSha256': xsdSha,
            'fileIdTemplate': 'NO_NDS_{inn}_{kpp}_{date}_{uuid}',
            'sections': [
              {
                'sectionId': 'S1',
                'xmlPath': '/Файл/Документ/НДС',
                'cells': [
                  {
                    'lineCode': '010',
                    'xmlTargetKind': 'attribute',
                    'xmlTarget': 'СумНДС',
                    'sourceKind': 'semantic_metric',
                    'sourceRef': 'vat_payable',
                    'unitScale': 'FULL_RUB_HALF_UP',
                  },
                ],
              },
            ],
          },
        ],
        if (includeInvalidOneOfForm)
          'sections': [
            {
              'sectionId': 'S_DUP',
              'xmlPath': '/Файл/Документ/Дубль',
              'cells': [
                {
                  'lineCode': '020',
                  'xmlTargetKind': 'attribute',
                  'xmlTarget': 'Дубль',
                  'sourceKind': 'constant',
                  'sourceRef': '0',
                  'unitScale': 'INT_EXACT',
                },
              ],
            },
          ],
        'ksRules': [
          {
            'ksId': 'KS-FORM-001',
            'normRef': 'SYNTH-1.0',
            'severity': 'critical_refusal',
            'when': {'op': 'const_bool', 'value': true},
            'assert': {
              'op': 'eq',
              'left': {'op': 'const_minor', 'value': '0'},
              'right': {'op': 'const_minor', 'value': '0'},
            },
            'toleranceMinor': '0',
            'messageRu': 'Form KS ok',
          },
        ],
      }),
    ),
    'schemas/fns/main.xsd': xsdBytes,
    'ks_rules/basic_ks.json': utf8.encode(
      jsonEncode({
        'schema': 'axioma.regcontent.ks_rules.v2',
        'formKnd': '1151001',
        'rules': [
          {
            'ksId': 'KS-SYNTH-001',
            'normRef': 'SYNTH-1.1',
            'severity': 'critical_refusal',
            'when': {'op': 'const_bool', 'value': true},
            'assert': {
              'op': 'eq',
              'left': {'op': 'const_minor', 'value': '100'},
              'right': {'op': 'const_minor', 'value': '100'},
            },
            'toleranceMinor': '0',
            'messageRu': 'Basic KS check',
          },
        ],
      }),
    ),
    'templates/typst/receipt.typ': utf8.encode('#set page(width: 210mm)\n'),
    'fonts/synth.ttf': Uint8List.fromList([0, 1, 0, 0, 0, 12]),
    'golden_tests/${goldenFail ? 'bad' : 'good'}.json': utf8.encode(
      jsonEncode({
        'cases': [
          {
            'id': 'atcp-v2-golden-1',
            'facts': factsSnapshot(facts),
            'expected': {'test': expectedTax},
            'ruleset_knowledge_at': '2026-09-27T00:00:00Z',
          },
        ],
      }),
    ),
    ...extraFiles,
  };

  String layerFor(String path) {
    if (path.startsWith('tax_rules/')) return 'L1_TAX_SCHEDULES';
    if (path.startsWith('catalogs/') || path.startsWith('calendars/')) {
      return 'L2_CATALOGS_CALENDARS';
    }
    if (path.startsWith('forms/') || path.startsWith('schemas/')) {
      return 'L3_FORMS_XSD';
    }
    if (path.startsWith('ks_rules/')) return 'L4_KS_AST';
    if (path.startsWith('golden_tests/')) return 'L5_GOLDEN_TESTS';
    return 'PRINT_ASSETS';
  }

  final fileList = <Map<String, Object?>>[
    for (final e in files.entries)
      if (!e.key.startsWith('tuf/') && !e.key.endsWith('.wasm'))
        {
          'path': e.key,
          'layer': layerFor(e.key),
          'sha256': sha256Hex(Uint8List.fromList(e.value)),
          'bytes': e.value.length,
        },
  ];

  final manifest = <String, Object?>{
    'schema': 'axioma.regcontent.atcp.manifest.v2',
    'contentPackVersion': 2,
    'packId': packId,
    'packKind': packKind,
    'jurisdiction': 'RU',
    'channel': channel,
    'version': version,
    'minSdkVersion': minSdkVersion,
    'publishedAt': '2026-09-01T00:00:00Z',
    'effectiveRange': {'validFrom': '2026-09-01', 'validTo': null},
    if (packKind == 'federal_base')
      'extensionSlots': [
        'usn.regional_reduced_rates_art346_20',
        'psn.regional_potential_income',
        'property_tax.regional_cadastre_rates',
      ]
    else ...{
      'parentBasePackId': parentBasePackId,
      'parentBaseVersionRange': parentBaseVersionRange,
      'targetRegionCode': targetRegionCode,
      'populatedSlots': populatedSlots,
    },
    'relocationQuarantineYears': 3,
    'parserLimits': {
      'maxCompressedBytes': 8388608,
      'maxUnpackedBytes': 33554432,
      'maxFiles': 256,
      'maxAstDepth': 24,
      'executableCodeForbiddenP9': true,
    },
    'revocationAdvisory': ?revocationAdvisory,
    'cleanRoomProvenance': {
      'govSourcesOnlyArt1259Gk': true,
      'shadowPolygonProfilesRun': 500,
      'hitlQueueTier': 'QUEUE_A_DUAL_AUDITOR',
    },
    'files': fileList,
    if (injectTufRoleDigests) 'tufRoleDigests': {'root': '0' * 64},
  };

  final manifestBytes = utf8.encode(jsonEncode(manifest));
  final archive = zip.Archive()
    ..addFile(
      zip.ArchiveFile('manifest.json', manifestBytes.length, manifestBytes),
    );
  for (final e in files.entries) {
    archive.addFile(zip.ArchiveFile(e.key, e.value.length, e.value));
  }
  return zip.ZipEncoder().encode(archive);
}

void main() {
  group('TufVerifierPort and security revocation', () {
    test(
      'verifyTargetMetadata and listSecurityRevokedTargets report validity '
      'and revocations',
      () async {
        final signed = SignedFixtures();
        await signed.init();
        final payload = utf8.encode('synthetic-atcp-v2-bytes');
        final digest = sha256Hex(Uint8List.fromList(payload));

        final targetsJson = await signed.sign(
          {
            ...signed.base('targets', 1),
            'targets': {
              'ru_base_good.atcp': {
                'length': payload.length,
                'hashes': {'sha256': digest},
                'custom': {
                  'jurisdiction': 'RU',
                  'channel': 'stable',
                  'valid_from': '2026-09-01',
                  'content_schema_version': 2,
                },
              },
              'ru_base_revoked.atcp': {
                'length': payload.length,
                'hashes': {'sha256': digest},
                'custom': {
                  'jurisdiction': 'RU',
                  'channel': 'stable',
                  'valid_from': '2026-09-01',
                  'content_schema_version': 2,
                  'security_revoked': true,
                  'revocation_reason': 'corrupted_ks_rule',
                },
              },
            },
          },
          ['old'],
        );

        final TufVerifierPort verifier = TufVerifier(
          jurisdiction: 'RU',
          channel: 'stable',
          bootstrapRoot: signed.root,
          acceptedMetadata: {'root': signed.root, 'targets': targetsJson},
        );

        final ok = await verifier.verifyTargetMetadata(
          channel: 'stable',
          targetKey: 'ru_base_good.atcp',
          expectedSha256Hex: digest,
          nowEpochMs: signed.now.millisecondsSinceEpoch,
        );
        expect(ok.isOk, isTrue);
        expect(ok.getOrThrow().isValid, isTrue);
        expect(ok.getOrThrow().isSecurityRevoked, isFalse);

        final revoked = await verifier.verifyTargetMetadata(
          channel: 'stable',
          targetKey: 'ru_base_revoked.atcp',
          expectedSha256Hex: digest,
          nowEpochMs: signed.now.millisecondsSinceEpoch,
        );
        expect(revoked.isOk, isTrue);
        expect(revoked.getOrThrow().isValid, isFalse);
        expect(revoked.getOrThrow().isSecurityRevoked, isTrue);
        expect(revoked.getOrThrow().revocationReason, 'corrupted_ks_rule');

        final revokedSet = await verifier.listSecurityRevokedTargets(
          channel: 'stable',
        );
        expect(revokedSet.getOrThrow(), {'ru_base_revoked.atcp'});
      },
    );
  });

  group('KsAstEvaluator total BigInt evaluation', () {
    const evaluator = KsAstEvaluator();

    test(
      'evaluates FULL_RUB_HALF_UP normalization, priznSved==0 base snapshot, '
      'mul_ratio rounding modes, row/group loops, and peer/period/catalog ops',
      () {
        final ctx = _MockKsContext(
          baseSnapshotId: 'snap-base-1',
          priznSvedByCollection: const {'s8': '0', 's9': '1'},
          cells: {
            // 12345 kopecks rounded FULL_RUB_HALF_UP -> 12300;
            // 12350 kopecks rounded FULL_RUB_HALF_UP -> 12400.
            'S3:010': KsCellValue.minor(
              12350,
              unitScale: KsUnitScale.fullRubHalfUp,
            ),
            'S3:020': KsCellValue.minor(12400),
            'S1:period': KsCellValue.string('2026-Q1'),
            'S1:kvo': KsCellValue.string('01'),
          },
          baseRowsByCollection: {
            's8': [
              KsRow(
                subjectKey: 's8:row-1',
                fields: {
                  'kvo': const KsStringScalar('01'),
                  'rate_code': const KsStringScalar('R1'),
                  'vat': KsMinorScalar(BigInt.from(5000)),
                  'base': KsMinorScalar(BigInt.from(25000)),
                },
              ),
              KsRow(
                subjectKey: 's8:row-2',
                fields: {
                  'kvo': const KsStringScalar('02'),
                  'rate_code': const KsStringScalar('R1'),
                  'vat': KsMinorScalar(BigInt.from(3000)),
                  'base': KsMinorScalar(BigInt.from(15000)),
                },
              ),
            ],
          },
          rowsByCollection: {
            // Current s8 is empty because priznSved == '0' points to base!
            's8': const [],
            's9': [
              KsRow(
                subjectKey: 's9:inv-A',
                fields: {
                  'grp': const KsStringScalar('G1'),
                  'amount': KsMinorScalar(BigInt.from(1000)),
                },
              ),
              KsRow(
                subjectKey: 's9:inv-B',
                fields: {
                  'grp': const KsStringScalar('G1'),
                  'amount': KsMinorScalar(BigInt.from(2000)),
                },
              ),
              KsRow(
                subjectKey: 's9:inv-C',
                fields: {
                  'grp': const KsStringScalar('G2'),
                  'amount': KsMinorScalar(BigInt.from(500)),
                },
              ),
            ],
          },
          shiftedCells: {
            'Q:1:S3:010': KsCellValue.minor(10000),
            'M:2:S3:010': KsCellValue.minor(9000),
          },
          periodMaps: {'month_to_quarter:2026-03': '2026-Q1'},
          peerCells: {'1151006:2026-Q1:S2:010': KsCellValue.minor(40000)},
          docflows: {'1151006:2026-Q1:ACCEPTED_BY_FNS'},
          catalog: {'kvo:01:kind': 'standard_sale'},
        );

        final ruleSet = KsRuleSet.fromJson({
          'schema': 'axioma.regcontent.ks_rules.v2',
          'formKnd': '1151001',
          'rules': [
            // 1. FULL_RUB_HALF_UP normalization + tolerance
            {
              'ksId': 'KS-SCALE-001',
              'normRef': 'N1',
              'severity': 'critical_refusal',
              'when': {'op': 'const_bool', 'value': true},
              'assert': {
                'op': 'eq',
                'left': {'op': 'cell', 'section': 'S3', 'line': '010'},
                'right': {'op': 'cell', 'section': 'S3', 'line': '020'},
              },
              'toleranceMinor': '0',
              'messageRu': 'Scale normalization matches',
            },
            // 2. priznSved == '0' resolves s8 from baseSnapshotId + filter
            {
              'ksId': 'KS-BASE-002',
              'normRef': 'N2',
              'severity': 'critical_refusal',
              'when': {'op': 'const_bool', 'value': true},
              'assert': {
                'op': 'eq',
                'left': {
                  'op': 'sum_rows',
                  'collection': 's8',
                  'field': 'vat',
                  'whereKvoIn': ['01'],
                  'whereRateCodeIn': ['R1'],
                },
                'right': {'op': 'const_minor', 'value': '5000'},
              },
              'toleranceMinor': '0',
              'messageRu': 'Base snapshot resolution matches',
            },
            // 3. mul_ratio + add + sub + abs + prev_period + period_shift
            {
              'ksId': 'KS-MATH-003',
              'normRef': 'N3',
              'severity': 'audit_risk_warning',
              'when': {
                'op': 'and',
                'args': [
                  {
                    'op': 'docflow_exists',
                    'knd': '1151006',
                    'periodKeyExpr': {'op': 'const_str', 'value': '2026-Q1'},
                    'states': ['ACCEPTED_BY_FNS'],
                  },
                  {
                    'op': 'in_set',
                    'expr': {
                      'op': 'catalog_lookup',
                      'catalog': 'kvo',
                      'keyExpr': {'op': 'cell', 'section': 'S1', 'line': 'kvo'},
                      'attr': 'kind',
                    },
                    'values': ['standard_sale', 'export'],
                  },
                ],
              },
              'assert': {
                'op': 'and',
                'args': [
                  {
                    'op': 'eq',
                    'left': {
                      'op': 'mul_ratio',
                      'arg': {'op': 'const_minor', 'value': '5'},
                      'num': 1,
                      'den': 2,
                      'rounding': 'HALF_UP',
                    },
                    'right': {'op': 'const_minor', 'value': '3'},
                  },
                  {
                    'op': 'eq',
                    'left': {
                      'op': 'mul_ratio',
                      'arg': {'op': 'const_minor', 'value': '5'},
                      'num': 1,
                      'den': 2,
                      'rounding': 'HALF_EVEN',
                    },
                    'right': {'op': 'const_minor', 'value': '2'},
                  },
                  {
                    'op': 'eq',
                    'left': {
                      'op': 'abs',
                      'arg': {
                        'op': 'sub',
                        'left': {
                          'op': 'period_shift',
                          'grain': 'M',
                          'offset': 2,
                          'section': 'S3',
                          'line': '010',
                        },
                        'right': {
                          'op': 'prev_period',
                          'offsetQuarters': 1,
                          'section': 'S3',
                          'line': '010',
                        },
                      },
                    },
                    'right': {'op': 'const_minor', 'value': '1000'},
                  },
                  {
                    'op': 'ge',
                    'left': {
                      'op': 'peer_cell',
                      'knd': '1151006',
                      'periodKeyExpr': {
                        'op': 'period_map',
                        'mapping': 'month_to_quarter',
                        'arg': {'op': 'const_str', 'value': '2026-03'},
                      },
                      'section': 'S2',
                      'line': '010',
                    },
                    'right': {
                      'op': 'add',
                      'left': {'op': 'const_minor', 'value': '20000'},
                      'right': {'op': 'const_minor', 'value': '20000'},
                    },
                  },
                ],
              },
              'toleranceMinor': '0',
              'messageRu': 'Math and cross-form checks pass',
            },
            // 4. for_each_row reports failing subjectKey
            {
              'ksId': 'KS-ROW-004',
              'normRef': 'N4',
              'severity': 'critical_refusal',
              'when': {'op': 'const_bool', 'value': true},
              'assert': {
                'op': 'for_each_row',
                'collection': 's9',
                'assert': {
                  'op': 'ge',
                  'left': {'op': 'row_field', 'field': 'amount'},
                  'right': {'op': 'const_minor', 'value': '1000'},
                },
              },
              'toleranceMinor': '0',
              'messageRu': 'Row amount below 1000',
            },
            // 5. for_each_group with group_sum reports failing group key
            {
              'ksId': 'KS-GRP-005',
              'normRef': 'N5',
              'severity': 'critical_refusal',
              'when': {'op': 'const_bool', 'value': true},
              'assert': {
                'op': 'for_each_group',
                'collection': 's9',
                'groupBy': ['grp'],
                'assert': {
                  'op': 'gt',
                  'left': {'op': 'group_sum', 'field': 'amount'},
                  'right': {'op': 'const_minor', 'value': '1000'},
                },
              },
              'toleranceMinor': '0',
              'messageRu': 'Group total must exceed 1000',
            },
          ],
        });

        final results = evaluator.evaluateRuleSet(ruleSet, ctx);
        expect(results.map((r) => (r.ksId, r.passed, r.subjectKey)), [
          ('KS-SCALE-001', true, null),
          ('KS-BASE-002', true, null),
          ('KS-MATH-003', true, null),
          ('KS-ROW-004', false, 's9:inv-C'),
          ('KS-GRP-005', false, 'G2'),
        ]);
      },
    );

    test('rejects AST nesting deeper than maxAstDepth (24)', () {
      var deep = <String, Object?>{'op': 'const_bool', 'value': true};
      for (var i = 0; i < 25; i++) {
        deep = {'op': 'not', 'arg': deep};
      }
      expect(
        () => KsRule.fromJson({
          'ksId': 'KS-DEEP-001',
          'normRef': 'N-DEEP',
          'severity': 'critical_refusal',
          'when': {'op': 'const_bool', 'value': true},
          'assert': deep,
          'toleranceMinor': '0',
          'messageRu': 'Too deep',
        }),
        throwsFormatException,
      );
    });

    test(
      'rejects suppressed section/collection (priznSved == 0) when '
      'baseSnapshotId is missing or empty (R3 Major)',
      () {
        for (final missingId in <String?>[null, '']) {
          final ctx = _MockKsContext(
            baseSnapshotId: missingId,
            priznSvedByCollection: const {'S1': '0', 's8': '0'},
            cells: {'S1:010': KsCellValue.minor(0)},
            rowsByCollection: {
              's8': [
                KsRow(
                  subjectKey: 's8:row-1',
                  fields: {
                    'grp': const KsStringScalar('G1'),
                    'vat': KsMinorScalar(BigInt.zero),
                  },
                ),
              ],
            },
          );

          final cellRule = KsRule.fromJson({
            'ksId': 'KS-SUPP-CELL',
            'normRef': 'R3-1',
            'severity': 'critical_refusal',
            'when': {'op': 'const_bool', 'value': true},
            'assert': {
              'op': 'eq',
              'left': {'op': 'cell', 'section': 'S1', 'line': '010'},
              'right': {'op': 'const_minor', 'value': '0'},
            },
            'toleranceMinor': '0',
            'messageRu': 'Suppressed cell requires baseSnapshotId',
          });
          expect(
            () => evaluator.evaluateRule(cellRule, ctx),
            throwsStateError,
          );

          final sumRule = KsRule.fromJson({
            'ksId': 'KS-SUPP-SUM',
            'normRef': 'R3-2',
            'severity': 'critical_refusal',
            'when': {'op': 'const_bool', 'value': true},
            'assert': {
              'op': 'eq',
              'left': {
                'op': 'sum_rows',
                'collection': 's8',
                'field': 'vat',
              },
              'right': {'op': 'const_minor', 'value': '0'},
            },
            'toleranceMinor': '0',
            'messageRu': 'Suppressed sum_rows requires baseSnapshotId',
          });
          expect(
            () => evaluator.evaluateRule(sumRule, ctx),
            throwsStateError,
          );

          final rowRule = KsRule.fromJson({
            'ksId': 'KS-SUPP-ROW',
            'normRef': 'R3-3',
            'severity': 'critical_refusal',
            'when': {'op': 'const_bool', 'value': true},
            'assert': {
              'op': 'for_each_row',
              'collection': 's8',
              'assert': {'op': 'const_bool', 'value': true},
            },
            'toleranceMinor': '0',
            'messageRu': 'Suppressed for_each_row requires baseSnapshotId',
          });
          expect(
            () => evaluator.evaluateRule(rowRule, ctx),
            throwsStateError,
          );

          final groupRule = KsRule.fromJson({
            'ksId': 'KS-SUPP-GRP',
            'normRef': 'R3-4',
            'severity': 'critical_refusal',
            'when': {'op': 'const_bool', 'value': true},
            'assert': {
              'op': 'for_each_group',
              'collection': 's8',
              'groupBy': ['grp'],
              'assert': {'op': 'const_bool', 'value': true},
            },
            'toleranceMinor': '0',
            'messageRu': 'Suppressed for_each_group requires baseSnapshotId',
          });
          expect(
            () => evaluator.evaluateRule(groupRule, ctx),
            throwsStateError,
          );
        }
      },
    );
  });

  group('.atcp v2 manifest & P9 static validation', () {
    test(
      'rejects tufRoleDigests, internal tuf/ paths, executable .wasm/.js, '
      'XXE DOCTYPE in .xsd, and files[]/sections oneOf violation',
      () async {
        final parser = ContentPackParser(
          limits: ParserLimits(
            archiveBytes: 1000000,
            uncompressedBytes: 2000000,
            files: 100,
            lines: 100,
            lineBytes: 100000,
            jsonDepth: 32,
          ),
          contentSchemaVersion: 2,
          sdkVersion: '0.1.0',
        );

        Future<Result<ParsedPack>> parseBytes(List<int> bytes) =>
            parser.parse(BoundedZipReader(bytes, parser.limits));

        // 1. tufRoleDigests forbidden inside manifest
        final withDigests = _buildAtcpV2Zip(
          packId: 'ru.base',
          version: '2026.1.0',
          jurisdictionId: 'j1',
          injectTufRoleDigests: true,
        );
        expect((await parseBytes(withDigests)).isErr, isTrue);

        // 2. Internal tuf/root.json forbidden (acyclic TUF)
        final withInternalTuf = _buildAtcpV2Zip(
          packId: 'ru.base',
          version: '2026.1.0',
          jurisdictionId: 'j1',
          extraFiles: {'tuf/root.json': utf8.encode('{}')},
        );
        expect((await parseBytes(withInternalTuf)).isErr, isTrue);

        // 3. Executable .wasm forbidden (Invariant P9)
        final withWasm = _buildAtcpV2Zip(
          packId: 'ru.base',
          version: '2026.1.0',
          jurisdictionId: 'j1',
          extraFiles: {
            'tax_rules/evil.wasm': [0, 97, 115, 109],
          },
        );
        expect((await parseBytes(withWasm)).isErr, isTrue);

        // 4. XXE <!DOCTYPE in .xsd rejected
        final withXxe = _buildAtcpV2Zip(
          packId: 'ru.base',
          version: '2026.1.0',
          jurisdictionId: 'j1',
          extraFiles: {
            'schemas/fns/main.xsd': utf8.encode(
              '<?xml version="1.0"?><!DOCTYPE foo [<!ENTITY x SYSTEM '
              '"file:///etc/passwd">]><xs:schema/>',
            ),
          },
        );
        expect((await parseBytes(withXxe)).isErr, isTrue);

        // 5. files[] + sections simultaneous oneOf violation rejected
        final withBothOneOf = _buildAtcpV2Zip(
          packId: 'ru.base',
          version: '2026.1.0',
          jurisdictionId: 'j1',
          includeInvalidOneOfForm: true,
        );
        expect((await parseBytes(withBothOneOf)).isErr, isTrue);
      },
    );
  });

  for (final pg in [false, true]) {
    group(
      'RegulatoryClient .atcp v2 version matrix, overlay & SAVEPOINT '
      'sp_atcp_golden (${pg ? 'PG' : 'SQLite'})',
      () {
        late Host host;
        late SignedFixtures signed;

        setUp(() async {
          signed = SignedFixtures();
          await signed.init();
          host = await Host.open(pg: pg);
        });

        tearDown(() => host.fixture.close());

        test(
          'applies valid v2 base pack, preserves active tax_rule on failing '
          'golden via SAVEPOINT sp_atcp_golden, and enforces 4-case version '
          'matrix + regional_overlay parentBaseVersionRange',
          () async {
            final client = host.client(signed);

            // Step 1: Apply valid v2 federal_base 2026.1.0 (10% rate).
            final v1Bytes = _buildAtcpV2Zip(
              packId: 'ru.federal.base',
              version: '2026.1.0',
              jurisdictionId: host.jurisdiction,
            );
            final c1 = await signed.candidate(v1Bytes);
            final ver1 = (await client.verifyCandidate(c1)).getOrThrow();
            final res1 = await client.applyWithOutcome(ver1);
            expect(res1.isOk, isTrue);
            expect(res1.getOrThrow(), ApplyOutcome.applied);

            // Verify active tax_rule resolves 10%.
            Future<int?> activeRate() async {
              final repos = TaxTemporalRepositories(
                database: host.db,
                clock: host.clock,
                ids: host.ids,
              );
              final resolver = TaxRuleResolver(
                port: TaxRuleReadRepository(repos),
                cache: LruRulesetCache(),
                engineVersion: '0.1.0',
                clock: host.clock,
              );
              final rs = await resolver.resolve(
                dates: const FactDates(docDate: BusinessDate(2026, 9, 29)),
                jurisdictionId: host.jurisdiction,
                context: TaxFacts(
                  orgId: 'synthetic',
                  dates: const FactDates(docDate: BusinessDate(2026, 9, 29)),
                  payerKind: 'ip',
                  jurisdictionId: host.jurisdiction,
                  minorPerMajor: 100,
                  lines: [
                    const LineFacts(lineId: 'one', amount: Money(1000, 'RUB')),
                  ],
                ),
              );
              return rs.rules
                  .singleWhere((r) => r.ruleKey == 'atcp_v2_rate')
                  .valueNano;
            }

            expect(await activeRate(), 100000000);

            // Step 2: Version matrix case 1 — same version + same digest
            // -> noop
            final c1Same = await signed.candidate(v1Bytes, version: 2);
            final ver1Same = (await client.verifyCandidate(
              c1Same,
            )).getOrThrow();
            final noopRes = await client.applyWithOutcome(ver1Same);
            expect(noopRes.isOk, isTrue);
            expect(noopRes.getOrThrow(), ApplyOutcome.noopAlreadyInstalled);

            // Step 3: Version matrix case 2 — same version + different digest
            // -> ManifestDigestConflict
            final v1Tampered = _buildAtcpV2Zip(
              packId: 'ru.federal.base',
              version: '2026.1.0',
              jurisdictionId: host.jurisdiction,
              rateNano: 120000000,
            );
            final c1Diff = await signed.candidate(v1Tampered, version: 3);
            final ver1Diff = (await client.verifyCandidate(
              c1Diff,
            )).getOrThrow();
            final conflictRes = await client.applyWithOutcome(ver1Diff);
            expect(conflictRes.isErr, isTrue);
            expect(
              (conflictRes.failureOrNull! as ContentPackRejected).reasonCode,
              'ManifestDigestConflict',
            );

            // Step 4: Version matrix case 3 — older version
            // -> DowngradeForbidden
            final v0Bytes = _buildAtcpV2Zip(
              packId: 'ru.federal.base',
              version: '2025.12.0',
              jurisdictionId: host.jurisdiction,
              ruleNumber: 2,
            );
            final c0 = await signed.candidate(v0Bytes, version: 4);
            final ver0 = (await client.verifyCandidate(c0)).getOrThrow();
            final downgradeRes = await client.applyWithOutcome(ver0);
            expect(downgradeRes.isErr, isTrue);
            expect(
              (downgradeRes.failureOrNull! as ContentPackRejected).reasonCode,
              'DowngradeForbidden',
            );

            // Step 5: Version matrix case 4 — minSdkVersion > current ->
            // MinSdkUnsupported
            final futureSdkBytes = _buildAtcpV2Zip(
              packId: 'ru.federal.base',
              version: '2026.3.0',
              jurisdictionId: host.jurisdiction,
              minSdkVersion: '9.0.0',
              ruleNumber: 3,
            );
            final cFuture = await signed.candidate(futureSdkBytes, version: 5);
            final verFuture = await client.verifyCandidate(cFuture);
            expect(verFuture.isErr, isTrue);
            expect(
              (verFuture.failureOrNull! as ContentPackRejected).reasonCode,
              'MinSdkUnsupported',
            );

            // Step 6: Failing golden test in 2026.2.0 triggers ROLLBACK TO
            // SAVEPOINT sp_atcp_golden and leaves v1 (10%) active with zero
            // downtime!
            host.clock.now = host.clock.now.add(const Duration(seconds: 10));
            final v2BadGolden = _buildAtcpV2Zip(
              packId: 'ru.federal.base',
              version: '2026.2.0',
              jurisdictionId: host.jurisdiction,
              ruleNumber: 4,
              rateNano: 200000000,
              supersedes: [data.id(201).toString()],
              goldenFail: true,
            );
            final cBad = await signed.candidate(v2BadGolden, version: 6);
            final verBad = (await client.verifyCandidate(cBad)).getOrThrow();
            final badRes = await client.applyWithOutcome(verBad);
            expect(badRes.isErr, isTrue);
            expect(
              (badRes.failureOrNull! as ContentPackRejected).reasonCode,
              'GoldenTestFailed',
            );
            // Active tax_rule MUST still be v1 (100000000) after rollback!
            expect(await activeRate(), 100000000);

            // Step 7: regional_overlay with incompatible parentBaseVersionRange
            // fails closed; compatible range succeeds.
            final badOverlay = _buildAtcpV2Zip(
              packId: 'ru.region.77',
              version: '2026.1.0',
              jurisdictionId: host.jurisdiction,
              packKind: 'regional_overlay',
              parentBasePackId: 'ru.federal.base',
              parentBaseVersionRange: '>=2027.0.0 <2028.0.0',
              targetRegionCode: '77',
              populatedSlots: const ['usn.regional_reduced_rates_art346_20'],
              ruleNumber: 5,
            );
            final cBadOv = await signed.candidate(badOverlay, version: 7);
            final verBadOv = (await client.verifyCandidate(
              cBadOv,
            )).getOrThrow();
            final badOvRes = await client.applyWithOutcome(verBadOv);
            expect(badOvRes.isErr, isTrue);

            host.clock.now = host.clock.now.add(const Duration(seconds: 10));
            final goodOverlay = _buildAtcpV2Zip(
              packId: 'ru.region.77',
              version: '2026.1.1',
              jurisdictionId: host.jurisdiction,
              packKind: 'regional_overlay',
              parentBasePackId: 'ru.federal.base',
              parentBaseVersionRange: '>=2026.1.0 <2027.0.0',
              targetRegionCode: '77',
              populatedSlots: const ['usn.regional_reduced_rates_art346_20'],
              ruleNumber: 6,
              supersedes: [data.id(201).toString()],
              rateNano: 150000000,
            );
            final cGoodOv = await signed.candidate(goodOverlay, version: 8);
            final verGoodOv = (await client.verifyCandidate(
              cGoodOv,
            )).getOrThrow();
            final goodOvRes = await client.applyWithOutcome(verGoodOv);
            expect(
              goodOvRes.isOk,
              isTrue,
              reason: '${goodOvRes.failureOrNull}',
            );
            expect(goodOvRes.getOrThrow(), ApplyOutcome.applied);
            expect(await activeRate(), 150000000);

            // Blocker #2 regression: v2 golden vector without `facts` MUST
            // evaluate actual KS rules via KsAstEvaluator and rollback
            // SAVEPOINT on mismatch; bare expectedPass without context is
            // rejected at parse time.
            final bareGoldenPack = _buildAtcpV2Zip(
              packId: 'ru.federal.ks.bare',
              version: '2026.1.0',
              jurisdictionId: host.jurisdiction,
              ruleNumber: 7,
              extraFiles: {
                'golden_tests/ks_bare.json': utf8.encode(
                  jsonEncode({
                    'cases': [
                      {'id': 'bare-1', 'expectedPass': true},
                    ],
                  }),
                ),
              },
            );
            final cBare = await signed.candidate(bareGoldenPack, version: 9);
            final verBare = await client.verifyCandidate(cBare);
            expect(verBare.isErr, isTrue);

            // Buggy KS rule (expects S1:010 == 999 while context provides 100)
            // paired with `expectedPass: true` MUST fail golden verification
            // and rollback SAVEPOINT without activating the pack.
            host.clock.now = host.clock.now.add(const Duration(seconds: 10));
            final buggyKsPack = _buildAtcpV2Zip(
              packId: 'ru.federal.base',
              version: '2026.3.0',
              jurisdictionId: host.jurisdiction,
              ruleNumber: 8,
              rateNano: 250000000,
              supersedes: [data.id(206).toString()],
              extraFiles: {
                'ks_rules/basic_ks.json': utf8.encode(
                  jsonEncode({
                    'schema': 'axioma.regcontent.ks_rules.v2',
                    'formKnd': '1151001',
                    'rules': [
                      {
                        'ksId': 'KS-BUGGY-001',
                        'normRef': 'BUG-1',
                        'severity': 'critical_refusal',
                        'when': {'op': 'const_bool', 'value': true},
                        'assert': {
                          'op': 'eq',
                          'left': {
                            'op': 'cell',
                            'section': 'S1',
                            'line': '010',
                          },
                          'right': {'op': 'const_minor', 'value': '999'},
                        },
                        'toleranceMinor': '0',
                        'messageRu': 'Buggy KS rule',
                      },
                    ],
                  }),
                ),
                'golden_tests/ks_only.json': utf8.encode(
                  jsonEncode({
                    'cases': [
                      {
                        'id': 'ks-golden-buggy',
                        'ksId': 'KS-BUGGY-001',
                        'expectedPass': true,
                        'context': {
                          'cells': {'S1:010': 100},
                        },
                      },
                    ],
                  }),
                ),
              },
            );
            final cBuggyKs = await signed.candidate(buggyKsPack, version: 10);
            final verBuggyKs = (await client.verifyCandidate(
              cBuggyKs,
            )).getOrThrow();
            final buggyKsRes = await client.applyWithOutcome(verBuggyKs);
            expect(buggyKsRes.isErr, isTrue);
            expect(
              (buggyKsRes.failureOrNull! as ContentPackRejected).reasonCode,
              'GoldenTestFailed',
            );
            // Prior active rate (150000000) MUST remain intact after rollback.
            expect(await activeRate(), 150000000);

            // Matching positive + negative KS golden vectors activate cleanly.
            host.clock.now = host.clock.now.add(const Duration(seconds: 10));
            final goodKsPack = _buildAtcpV2Zip(
              packId: 'ru.federal.base',
              version: '2026.3.1',
              jurisdictionId: host.jurisdiction,
              ruleNumber: 9,
              rateNano: 170000000,
              supersedes: [data.id(206).toString()],
              extraFiles: {
                'ks_rules/basic_ks.json': utf8.encode(
                  jsonEncode({
                    'schema': 'axioma.regcontent.ks_rules.v2',
                    'formKnd': '1151001',
                    'rules': [
                      {
                        'ksId': 'KS-GOOD-001',
                        'normRef': 'GOOD-1',
                        'severity': 'critical_refusal',
                        'when': {'op': 'const_bool', 'value': true},
                        'assert': {
                          'op': 'eq',
                          'left': {
                            'op': 'cell',
                            'section': 'S1',
                            'line': '010',
                          },
                          'right': {'op': 'const_minor', 'value': '100'},
                        },
                        'toleranceMinor': '0',
                        'messageRu': 'Good KS rule',
                      },
                    ],
                  }),
                ),
                'golden_tests/ks_vectors.json': utf8.encode(
                  jsonEncode({
                    'cases': [
                      {
                        'id': 'ks-golden-pass',
                        'ksId': 'KS-GOOD-001',
                        'expectedPass': true,
                        'context': {
                          'cells': {'S1:010': 100},
                        },
                      },
                      {
                        'id': 'ks-golden-fail-expected',
                        'ksId': 'KS-GOOD-001',
                        'expectedPass': false,
                        'expectedFailedKsIds': ['KS-GOOD-001'],
                        'context': {
                          'cells': {'S1:010': 42},
                        },
                      },
                    ],
                  }),
                ),
              },
            );
            final cGoodKs = await signed.candidate(goodKsPack, version: 11);
            final verGoodKs = (await client.verifyCandidate(
              cGoodKs,
            )).getOrThrow();
            final goodKsRes = await client.applyWithOutcome(verGoodKs);
            expect(
              goodKsRes.isOk,
              isTrue,
              reason: '${goodKsRes.failureOrNull}',
            );
            expect(await activeRate(), 170000000);

            // R2 Major #3: _GoldenKsContext.readCell MUST honor baseSnapshotId
            // when priznSved == '0'. Base cell has 10 while current cell has 0,
            // so `cell(S1:010) == 0` MUST fail golden verification even when
            // `expectedPass: true` is claimed.
            host.clock.now = host.clock.now.add(const Duration(seconds: 10));
            final baseSnapKsPack = _buildAtcpV2Zip(
              packId: 'ru.federal.base',
              version: '2026.3.2',
              jurisdictionId: host.jurisdiction,
              ruleNumber: 10,
              rateNano: 290000000,
              supersedes: [data.id(209).toString()],
              extraFiles: {
                'ks_rules/basic_ks.json': utf8.encode(
                  jsonEncode({
                    'schema': 'axioma.regcontent.ks_rules.v2',
                    'formKnd': '1151001',
                    'rules': [
                      {
                        'ksId': 'KS-BASE-SNAP-001',
                        'normRef': 'BASE-SNAP-1',
                        'severity': 'critical_refusal',
                        'when': {'op': 'const_bool', 'value': true},
                        'assert': {
                          'op': 'eq',
                          'left': {
                            'op': 'cell',
                            'section': 'S1',
                            'line': '010',
                          },
                          'right': {'op': 'const_minor', 'value': '0'},
                        },
                        'toleranceMinor': '0',
                        'messageRu': 'Cell must equal 0 in effective snapshot',
                      },
                    ],
                  }),
                ),
                'golden_tests/ks_base_snap.json': utf8.encode(
                  jsonEncode({
                    'cases': [
                      {
                        'id': 'ks-golden-base-snapshot-mismatch',
                        'ksId': 'KS-BASE-SNAP-001',
                        'expectedPass': true,
                        'context': {
                          'baseSnapshotId': 'snap-base-1',
                          'priznSved': {'S1': '0'},
                          'cells': {'S1:010': 0},
                          'baseCells': {'S1:010': 10},
                        },
                      },
                    ],
                  }),
                ),
              },
            );
            final cBaseSnap = await signed.candidate(
              baseSnapKsPack,
              version: 12,
            );
            final verBaseSnap = (await client.verifyCandidate(
              cBaseSnap,
            )).getOrThrow();
            final baseSnapRes = await client.applyWithOutcome(verBaseSnap);
            expect(baseSnapRes.isErr, isTrue);
            expect(
              (baseSnapRes.failureOrNull! as ContentPackRejected).reasonCode,
              'GoldenTestFailed',
            );
            expect(await activeRate(), 170000000);

            // R3 Major: suppressed section (`priznSved['S1'] == '0'`) WITHOUT
            // `baseSnapshotId` MUST fail closed and MUST NOT read current
            // `cells['S1:010'] == 0` to pass `cell(S1, 010) == 0`.
            host.clock.now = host.clock.now.add(const Duration(seconds: 10));
            final missingBaseSnapKsPack = _buildAtcpV2Zip(
              packId: 'ru.federal.base',
              version: '2026.3.3',
              jurisdictionId: host.jurisdiction,
              ruleNumber: 11,
              rateNano: 310000000,
              supersedes: [data.id(209).toString()],
              extraFiles: {
                'ks_rules/basic_ks.json': utf8.encode(
                  jsonEncode({
                    'schema': 'axioma.regcontent.ks_rules.v2',
                    'formKnd': '1151001',
                    'rules': [
                      {
                        'ksId': 'KS-BASE-SNAP-MISSING-001',
                        'normRef': 'BASE-SNAP-MISSING-1',
                        'severity': 'critical_refusal',
                        'when': {'op': 'const_bool', 'value': true},
                        'assert': {
                          'op': 'eq',
                          'left': {
                            'op': 'cell',
                            'section': 'S1',
                            'line': '010',
                          },
                          'right': {'op': 'const_minor', 'value': '0'},
                        },
                        'toleranceMinor': '0',
                        'messageRu':
                            'Suppressed section must fail without baseSnapshot',
                      },
                    ],
                  }),
                ),
                'golden_tests/ks_base_snap_missing.json': utf8.encode(
                  jsonEncode({
                    'cases': [
                      {
                        'id': 'ks-golden-suppressed-missing-base-snapshot',
                        'ksId': 'KS-BASE-SNAP-MISSING-001',
                        'expectedPass': true,
                        'context': {
                          'priznSved': {'S1': '0'},
                          'cells': {'S1:010': 0},
                        },
                      },
                    ],
                  }),
                ),
              },
            );
            final cMissingBaseSnap = await signed.candidate(
              missingBaseSnapKsPack,
              version: 13,
            );
            final verMissingBaseSnap = (await client.verifyCandidate(
              cMissingBaseSnap,
            )).getOrThrow();
            final missingBaseSnapRes = await client.applyWithOutcome(
              verMissingBaseSnap,
            );
            expect(missingBaseSnapRes.isErr, isTrue);
            expect(
              (missingBaseSnapRes.failureOrNull! as ContentPackRejected)
                  .reasonCode,
              'GoldenTestFailed',
            );
            expect(await activeRate(), 170000000);
          },
        );
      },
    );
  }

  group('KS AST O(N) & injective grouping regressions (Majors #9 & #10)', () {
    test(
      'for_each_group keeps ("a|b","c") and ("a","b|c") distinct (Major #9)',
      () {
        final ctx = _MockKsContext(
          cells: const {},
          rowsByCollection: {
            'ledger': [
              KsRow(
                subjectKey: 'r1',
                fields: {
                  'k1': const KsStringScalar('a|b'),
                  'k2': const KsStringScalar('c'),
                  'amt': KsMinorScalar(BigInt.from(10)),
                },
              ),
              KsRow(
                subjectKey: 'r2',
                fields: {
                  'k1': const KsStringScalar('a'),
                  'k2': const KsStringScalar('b|c'),
                  'amt': KsMinorScalar(BigInt.from(-10)),
                },
              ),
            ],
          },
        );
        final rule = KsRule.fromJson({
          'ksId': 'KS-PIPE-COLLISION',
          'normRef': 'N9',
          'severity': 'critical_refusal',
          'when': {'op': 'const_bool', 'value': true},
          'assert': {
            'op': 'for_each_group',
            'collection': 'ledger',
            'groupBy': ['k1', 'k2'],
            'assert': {
              'op': 'eq',
              'left': {'op': 'group_sum', 'field': 'amt'},
              'right': {'op': 'const_minor', 'value': '0'},
            },
          },
          'toleranceMinor': '0',
          'messageRu': 'Group sum must be zero',
        });
        final findings = const KsAstEvaluator().evaluateRule(rule, ctx);
        expect(findings, hasLength(2));
        expect(findings.every((f) => !f.passed), isTrue);
        expect(findings.map((f) => f.subjectKey).toSet(), hasLength(2));
      },
    );

    test(
      'for_each_group preserves insertion order without sorting (R2 Major #5)',
      () {
        final ctx = _MockKsContext(
          cells: const {},
          rowsByCollection: {
            'ledger': [
              KsRow(
                subjectKey: 'r1',
                fields: {
                  'grp': const KsStringScalar('z_first'),
                  'amt': KsMinorScalar(BigInt.from(1)),
                },
              ),
              KsRow(
                subjectKey: 'r2',
                fields: {
                  'grp': const KsStringScalar('a_second'),
                  'amt': KsMinorScalar(BigInt.from(2)),
                },
              ),
              KsRow(
                subjectKey: 'r3',
                fields: {
                  'grp': const KsStringScalar('m_third'),
                  'amt': KsMinorScalar(BigInt.from(3)),
                },
              ),
            ],
          },
        );
        final rule = KsRule.fromJson({
          'ksId': 'KS-INSERTION-ORDER',
          'normRef': 'N10',
          'severity': 'critical_refusal',
          'when': {'op': 'const_bool', 'value': true},
          'assert': {
            'op': 'for_each_group',
            'collection': 'ledger',
            'groupBy': ['grp'],
            'assert': {
              'op': 'eq',
              'left': {'op': 'group_sum', 'field': 'amt'},
              'right': {'op': 'const_minor', 'value': '0'},
            },
          },
          'toleranceMinor': '0',
          'messageRu': 'Group sum must be zero',
        });
        final findings = const KsAstEvaluator().evaluateRule(rule, ctx);
        expect(
          findings.map((f) => f.subjectKey).toList(),
          ['z_first', 'a_second', 'm_third'],
        );
      },
    );

    test(
      'rejects nested for_each_row / for_each_group in parser and evaluator '
      '(Major #10)',
      () {
        final nestedRowJson = {
          'ksId': 'KS-NESTED-ROW',
          'normRef': 'N10',
          'severity': 'critical_refusal',
          'when': {'op': 'const_bool', 'value': true},
          'assert': {
            'op': 'for_each_row',
            'collection': 's8',
            'assert': {
              'op': 'for_each_row',
              'collection': 's8',
              'assert': {'op': 'const_bool', 'value': true},
            },
          },
          'toleranceMinor': '0',
          'messageRu': 'Nested O(N^2) forbidden',
        };
        expect(() => KsRule.fromJson(nestedRowJson), throwsFormatException);

        final nestedGroupInRowJson = {
          'ksId': 'KS-NESTED-GRP',
          'normRef': 'N10',
          'severity': 'critical_refusal',
          'when': {'op': 'const_bool', 'value': true},
          'assert': {
            'op': 'for_each_row',
            'collection': 's8',
            'assert': {
              'op': 'and',
              'args': [
                {'op': 'const_bool', 'value': true},
                {
                  'op': 'for_each_group',
                  'collection': 's9',
                  'groupBy': ['grp'],
                  'assert': {'op': 'const_bool', 'value': true},
                },
              ],
            },
          },
          'toleranceMinor': '0',
          'messageRu': 'Nested group forbidden',
        };
        expect(
          () => KsRule.fromJson(nestedGroupInRowJson),
          throwsFormatException,
        );

        // Even a hand-constructed nested AST is rejected at evaluation time.
        final manualNested = KsRule(
          ksId: 'KS-MANUAL-NESTED',
          normRef: 'N10',
          severity: KsSeverity.criticalRefusal,
          when: const KsConstBool(true),
          assertion: const KsForEachRowExpr(
            collection: 's8',
            assertion: KsForEachRowExpr(
              collection: 's8',
              assertion: KsConstBool(true),
            ),
          ),
          toleranceMinor: BigInt.zero,
          messageRu: 'Manual nested',
        );
        final ctx = _MockKsContext(
          cells: const {},
          rowsByCollection: {
            's8': [
              KsRow(subjectKey: 'r1', fields: const {}),
            ],
          },
        );
        expect(
          () => const KsAstEvaluator().evaluateRule(manualNested, ctx),
          throwsStateError,
        );
      },
    );
  });
}
