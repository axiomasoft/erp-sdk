// ILLUSTRATIVE DEV SEED — не является налоговым контентом.
// Internal test/demo entrypoint; never export from axioma_tax.dart.
import 'package:axioma_data/axioma_data.dart';
import 'package:axioma_tax/axioma_tax.dart';

/// Explicit caller profile; this loader has no production profile.
enum IllustrativeProfile {
  /// Unit and integration fixtures.
  test,

  /// Explicit developer demonstration.
  demo,
}

/// Loads illustrative rows only. Temporal writes always use supersede().
Future<Map<String, String>> loadIllustrativeSeed({
  required IllustrativeProfile profile,
  required Iterable<Map<String, Object?>> records,
  required TaxTemporalRepositories repositories,
  required Future<void> Function(SchemaSeed) insertReference,
  Map<String, String> priorSymbols = const {},
}) async {
  final symbols = Map<String, String>.of(priorSymbols);
  Object? bind(Object? value) {
    if (value is String && value.startsWith('@')) {
      return symbols[value.substring(1)] ??
          (throw FormatException('Unknown seed symbol $value'));
    }
    if (value is Map) {
      return value.map((k, v) => MapEntry(k, bind(v)));
    }
    if (value is List) return value.map(bind).toList();
    if (value is double) {
      throw const FormatException(
        'Seed must contain exact integer/string values',
      );
    }
    return value;
  }

  for (final record in records) {
    if ((record['legal_source'] as Map?)?['kind'] != 'illustrative') {
      throw const FormatException('Not illustrative seed');
    }
    final table = record['table']! as String;
    final symbol = record['rule_key']! as String;
    final payload = (bind(record['payload'])! as Map).cast<String, Object?>();
    if (record['op'] == 'reference') {
      await insertReference(SchemaSeed(table, payload));
      symbols[symbol] = payload['id']! as String;
    } else if (record['op'] == 'supersede') {
      final row = await repositories
          .table(table)
          .supersede(
            TaxTemporalRecord({
              'created_at': 0,
              ...payload,
              'valid_from': record['valid_from'],
              'valid_to': record['valid_to'],
            }),
            supersedes: (record['supersedes']! as List)
                .map((s) => symbols[s]!)
                .toList(),
          );
      symbols[symbol] = row.id;
    } else {
      throw const FormatException('Unknown illustrative seed operation');
    }
  }
  return symbols;
}
