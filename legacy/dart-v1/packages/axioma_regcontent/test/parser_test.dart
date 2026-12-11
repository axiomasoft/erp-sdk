import 'dart:convert';
import 'dart:typed_data';
import 'package:axioma_contracts/axioma_contracts.dart';
import 'package:axioma_regcontent/axioma_regcontent.dart';
import 'package:axioma_utils/axioma_utils.dart';
import 'package:test/test.dart';

final class Reader implements ArchiveReader {
  Reader(this.entries);
  final List<ArchiveEntry> entries;
  @override
  Stream<ArchiveEntry> read() => Stream.fromIterable(entries);
}

const path = 'dictionaries/currencies.jsonl';
Map<String, Object?> currency() => {
  'id': 'rub',
  'created_at': 0,
  'code': 'RUB',
  'numeric_code': '643',
  'minor_exponent': 2,
  'rounding_mode_amount': 'halfEven',
  'rounding_mode_price': 'halfEven',
  'override_source': null,
};
List<ArchiveEntry> pack({
  String? row,
  String filePath = path,
  Map<String, Object?> overrides = const {},
  List<int>? payload,
}) {
  final bytes = Uint8List.fromList(
    payload ?? utf8.encode('${row ?? jsonEncode(currency())}\n'),
  );
  final manifest = {
    'package_id': 'synthetic',
    'version': '2026.09.1',
    'channel': 'stable',
    'created_at': '2026-09-01T00:00:00Z',
    'content_schema_version': 2,
    'min_sdk_version': '0.1.0',
    'supersedes': <String>[],
    'scope': {'federal': true, 'regions': <String>[]},
    'item_counts': {filePath: 1},
    'sha256': {filePath: sha256Hex(bytes)},
    ...overrides,
  };
  return [
    ArchiveEntry(
      'manifest.json',
      utf8.encode(jsonEncode(manifest)),
      archiveBytes: 10,
    ),
    ArchiveEntry(filePath, bytes, archiveBytes: 10),
  ];
}

ParserLimits budget({
  int archive = 100000,
  int decoded = 100000,
  int files = 10,
  int lines = 10,
  int bytes = 10000,
  int depth = 20,
}) => ParserLimits(
  archiveBytes: archive,
  uncompressedBytes: decoded,
  files: files,
  lines: lines,
  lineBytes: bytes,
  jsonDepth: depth,
);
ContentPackParser parser({ParserLimits? limits, String sdk = '0.1.0'}) =>
    ContentPackParser(
      limits: limits ?? budget(),
      contentSchemaVersion: 2,
      sdkVersion: sdk,
    );
void main() {
  test('valid untrusted fixture, N/N-1, detached bytes and manifest', () async {
    final result = (await parser().parse(Reader(pack()))).getOrThrow();
    expect(result, isNot(isA<VerifiedPack>()));
    final data = result.entries[path]!.bytes;
    data[0] = 0;
    expect(result.entries[path]!.bytes[0], isNot(0));
    expect(result.entries.clear, throwsUnsupportedError);
    expect(
      (await parser().parse(
        Reader(pack(overrides: {'content_schema_version': 1})),
      )).isOk,
      isTrue,
    );
    expect(
      (await parser(sdk: '0.1.0-beta').parse(Reader(pack()))).isErr,
      isTrue,
    );
  });
  final malformed = <String, List<ArchiveEntry> Function()>{
    'duplicate entry': () => [...pack(), pack().last],
    'missing manifest': () => [pack().last],
    'zip slip': () => [...pack(), ArchiveEntry('../evil', [], archiveBytes: 0)],
    'absolute path': () => [
      ...pack(),
      ArchiveEntry('/evil', [], archiveBytes: 0),
    ],
    'windows path': () => [
      ...pack(),
      ArchiveEntry(r'rules\evil', [], archiveBytes: 0),
    ],
    'symlink': () => [
      pack().first,
      ArchiveEntry(path, pack().last.bytes, archiveBytes: 1, isSymlink: true),
    ],
    'code file': () => [
      ...pack(),
      ArchiveEntry('rules/eval.dart', [], archiveBytes: 1),
    ],
    'unknown manifest key': () => pack(overrides: {'eval': 'run()'}),
    'bad schema': () => pack(overrides: {'content_schema_version': 3}),
    'zero schema': () => pack(overrides: {'content_schema_version': 0}),
    'SDK future': () => pack(overrides: {'min_sdk_version': '9.0.0'}),
    'unknown channel': () => pack(overrides: {'channel': 'dev'}),
    'invalid hash': () => pack(
      overrides: {
        'sha256': {path: '0' * 64},
      },
    ),
    'missing hash': () => pack(overrides: {'sha256': <String, String>{}}),
    'extra hash': () => pack(
      overrides: {
        'sha256': {path: '0' * 64, 'other': '0' * 64},
      },
    ),
    'wrong count': () => pack(
      overrides: {
        'item_counts': {path: 2},
      },
    ),
    'missing count': () => pack(overrides: {'item_counts': <String, int>{}}),
    'unknown row field': () =>
        pack(row: jsonEncode({...currency(), 'script': 'eval'})),
    'invalid row type': () =>
        pack(row: jsonEncode({...currency(), 'minor_exponent': 'two'})),
    'missing row field': () => pack(row: jsonEncode({'id': 'rub'})),
    'duplicate JSON key': () => pack(row: '{"id":"rub","id":"evil"}'),
    'escaped duplicate key': () => pack(row: r'{"id":"rub","\u0069d":"evil"}'),
    'invalid JSON': () => pack(row: '{'),
    'blank JSONL row': () => pack(row: '\n'),
    'invalid UTF8': () => pack(payload: [255]),
    'negative encoded size': () => [
      pack().first,
      ArchiveEntry(path, pack().last.bytes, archiveBytes: -1),
    ],
  };
  for (final e in malformed.entries) {
    test('reject ${e.key}', () async {
      final result = await parser().parse(Reader(e.value()));
      expect(result.failureOrNull, isA<ContentPackRejected>());
    });
  }
  final limits = {
    'encoded': budget(archive: 19),
    'decoded': budget(decoded: 10),
    'files': budget(files: 1),
    'lines': budget(lines: 1),
    'line bytes': budget(bytes: 10),
    'depth': budget(depth: 1),
  };
  for (final e in limits.entries) {
    test('reject resource limit ${e.key}', () async {
      var entries = pack();
      if (e.key == 'lines') {
        entries = pack(
          row: '${jsonEncode(currency())}\n${jsonEncode(currency())}',
          overrides: {
            'item_counts': {path: 2},
          },
        );
      }
      expect(
        (await parser(limits: e.value).parse(Reader(entries))).failureOrNull,
        isA<ContentPackRejected>(),
      );
    });
  }
  test(
    'tax rule payload and nested schema validation before trust or writes',
    () async {
      final payload = <String, Object?>{
        'id': 'rule',
        'created_at': 0,
        'valid_from': '2026-01-01',
        'valid_to': null,
        'recorded_at': 0,
        'superseded_by_id': null,
        'superseded_at': null,
        'rule_key': 'rate',
        'tax_code': 'test',
        'regime_code': null,
        'rule_kind': 'rate',
        'jurisdiction_id': 'zone',
        'applicability': <String, Object?>{},
        'date_basis': 'accrual',
        'value_nano': 104000000,
        'schedule_id': null,
        'formula': null,
        'rounding': {
          'unit': 'minor',
          'mode': 'half_even',
          'scope': 'per_document',
        },
        'priority': 0,
        'legal_source_id': 'law',
        'freeze_until': null,
        'content_package_id': null,
      };
      final envelope = {
        'rule_key': 'rate',
        'op': 'append',
        'supersedes': <String>[],
        'payload': payload,
        'valid_from': '2026-01-01',
        'valid_to': null,
        'legal_source': 'law',
        'jurisdiction': 'zone',
      };
      Future<bool> accepted(Map<String, Object?> row) async =>
          (await parser().parse(
            Reader(pack(row: jsonEncode(row), filePath: 'rules/federal.jsonl')),
          )).isOk;
      expect(await accepted(envelope), isTrue);
      for (final change in <Map<String, Object?>>[
        {'eval': 'execute()'},
        {'value_nano': 1000000001},
        {'date_basis': 'unknown'},
        {
          'applicability': {'predicate': 'execute()'},
        },
        {'applicability': '{"payer_kind":["ip"],"payer_kind":["person"]}'},
        {
          'rounding': {
            'unit': 'unknown',
            'mode': 'half_even',
            'scope': 'per_document',
          },
        },
        {
          'formula': {'op': 'eval', 'code': 'execute()'},
        },
        {'superseded_by_id': 'retired', 'superseded_at': 1},
        {'legal_source_id': 'another-law'},
        {'valid_to': '2025-01-01'},
      ]) {
        expect(
          await accepted({
            ...envelope,
            'payload': {...payload, ...change},
          }),
          isFalse,
          reason: change.toString(),
        );
      }
      final deadline = {
        'id': 'deadline',
        'created_at': 0,
        'valid_from': '2026-01-01',
        'valid_to': null,
        'recorded_at': 0,
        'superseded_by_id': null,
        'superseded_at': null,
        'rule_key': 'due',
        'tax_code': 'test',
        'kind': 'payment',
        'formula': {'day': 25},
        'shift_policy': 'next_workday',
      };
      expect(
        await accepted({...envelope, 'rule_key': 'due', 'payload': deadline}),
        isTrue,
      );
    },
  );
  test('RuleChange strict interval, legal source and append/supersede', () {
    final row = {
      'rule_key': 'rate',
      'op': 'append',
      'supersedes': <String>[],
      'payload': <String, Object?>{},
      'valid_from': '2026-01-01',
      'valid_to': null,
      'legal_source': 'law',
      'jurisdiction': 'zone',
    };
    expect(RuleChange.fromJson(row).operation, 'append');
    for (final change in [
      {'op': 'update'},
      {'op': 'supersede'},
      {'valid_to': '2025-01-01'},
      {'legal_source': ''},
      {'jurisdiction': ''},
    ]) {
      expect(() => RuleChange.fromJson({...row, ...change}), throwsA(anything));
    }
  });
}
