import 'package:axioma_data/axioma_data.dart';
import 'package:axioma_regcontent/src/format/rule_change.dart';
import 'package:axioma_regcontent/src/validate/strict_json.dart';
import 'package:axioma_tax/axioma_tax.dart';

/// Strict portable row validation; full dry-run references/non-overlap in P7.6.
final class PayloadValidator {
  /// Builds the finite current field/type registry from owning schema modules.
  PayloadValidator()
    : _tables = {
        for (final module in [
          RefTaxSchemaModule(),
          TaxSchemaModule(),
          CoreSchemaModule(),
        ])
          for (final t in module.tables) t.name: t,
      };
  final Map<String, SchemaTable> _tables;

  /// Rejects unknown payload fields/types before a future write adapter is
  /// called.
  void validate(String path, Object? input, {required int jsonDepth}) {
    if (path.startsWith('rules/')) {
      final change = RuleChange.fromJson(input);
      final payload = change.payload;
      final table = payload.containsKey('date_basis')
          ? 'tax_rule'
          : 'tax_deadline_rule';
      _row(table, payload, jsonDepth: jsonDepth);
      if (payload['rule_key'] != change.ruleKey ||
          (table == 'tax_rule' &&
              (payload['jurisdiction_id'] != change.jurisdiction ||
                  payload['legal_source_id'] != change.legalSource)) ||
          payload['valid_from'] != change.validFrom.toString() ||
          payload['valid_to'] != change.validTo?.toString()) {
        throw const FormatException('Rule envelope/payload mismatch');
      }
      if (table == 'tax_rule') {
        final rule = decodeTaxRule(payload);
        if (rule.valueNano != null &&
            (rule.valueNano! < 0 || rule.valueNano! > 1000000000)) {
          throw const FormatException('Rate out of range');
        }
      }
      return;
    }
    final table = switch (path) {
      'dictionaries/jurisdictions-delta.jsonl' => 'ref_jurisdiction',
      'dictionaries/activity-sets.jsonl' => 'ref_activity_set',
      'dictionaries/params.jsonl' => 'ref_index_coefficient',
      'dictionaries/currencies.jsonl' => 'ref_currency',
      'dictionaries/identifier-schemes.jsonl' => 'party_identifier_scheme',
      'dictionaries/industry-schemes.jsonl' => 'ref_industry_scheme',
      'dictionaries/party-status-kinds.jsonl' => 'ref_party_status_kind',
      _ =>
        path.startsWith('dictionaries/calendar-')
            ? 'ref_production_calendar'
            : null,
    };
    if (table != null) {
      _row(
        table,
        contentObject(
          input,
          _tables[table]?.columns.map((c) => c.name).toSet() ??
              {
                'id',
                'created_at',
                'scheme_key',
                'name_i18n',
                'pattern',
                'checksum_kind',
                'normalize_kind',
                'country_jurisdiction_id',
              },
        ),
        jsonDepth: jsonDepth,
      );
      return;
    }
    if (path == 'dictionaries/coa-template.jsonl') {
      final row = contentObject(input, {
        'code',
        'kind',
        'currency',
        'name_i18n',
        'parent_path',
        'opened_on',
        'closed_on',
      });
      for (final key in ['code', 'kind', 'currency', 'parent_path']) {
        contentString(row, key);
      }
      if (row['name_i18n'] is! Map && row['name_i18n'] is! String) {
        throw const FormatException('COA name type');
      }
      final from = BusinessDate.parse(contentString(row, 'opened_on'));
      if (row['closed_on'] != null &&
          from.compareTo(BusinessDate.parse(contentString(row, 'closed_on'))) >=
              0) {
        throw const FormatException('COA interval');
      }
      return;
    }
    if (path.startsWith('golden/')) {
      final row = contentObject(input, {
        'id',
        'facts',
        'expected',
        'ruleset_knowledge_at',
      });
      contentString(row, 'id');
      taxFactsFromSnapshot((row['facts']! as Map).cast<String, Object?>());
      if (row['expected'] is! Map<String, Object?>) {
        throw const FormatException('Golden expected object required');
      }
      DateTime.parse(contentString(row, 'ruleset_knowledge_at'));
      return;
    }
    if (path == 'provenance.jsonl') {
      final row = contentObject(input, {
        'rule_version_id',
        'eo_number',
        'reviewer',
        'timestamps',
        'confidence',
      });
      for (final key in ['rule_version_id', 'eo_number', 'reviewer']) {
        contentString(row, key);
      }
      final confidence = row['confidence'];
      if (confidence is! num ||
          !confidence.isFinite ||
          confidence < 0 ||
          confidence > 1) {
        throw const FormatException('Provenance confidence');
      }
      final timestamps = row['timestamps'];
      if (timestamps is! Map || timestamps.isEmpty) {
        throw const FormatException('Provenance timestamps');
      }
      for (final value in timestamps.values) {
        if (value is! String) {
          throw const FormatException('Provenance timestamp type');
        }
        DateTime.parse(value);
      }
      return;
    }
    throw const FormatException('Unsupported payload path');
  }

  void _row(String name, Map<String, Object?> row, {required int jsonDepth}) {
    final table = _tables[name];
    if (table == null) {
      throw const FormatException('Unsupported dictionary row schema');
    }
    if (row.keys.any((key) => !table.columns.any((c) => c.name == key))) {
      throw const FormatException('Unknown payload field');
    }
    for (final c in table.columns) {
      final v = row[c.name];
      if (v == null) {
        if (!c.nullable && c.defaultValue == null) {
          throw FormatException('Required payload field ${c.name}');
        }
        continue;
      }
      final jsonField = const {
        'applicability',
        'formula',
        'rounding',
        'name_i18n',
        'attrs',
      }.contains(c.name);
      if (jsonField && v is String) strictJson(v, jsonDepth);
      if (!(jsonField
          ? (v is Map || v is List || v is String)
          : switch (c.type) {
              StorageType.text => v is String,
              StorageType.int64 => v is int,
              StorageType.boolean => v is bool,
              StorageType.blob => false,
            })) {
        throw FormatException('Payload type ${c.name}');
      }
    }
    if (table.temporalKey.isNotEmpty) {
      final record = TaxTemporalCodec(name).decode(row);
      final from = BusinessDate.parse(record.validFrom);
      if (record.validTo != null &&
          from.compareTo(BusinessDate.parse(record.validTo!)) >= 0) {
        throw const FormatException('Invalid payload interval');
      }
      if (record.supersededById != null || record.supersededAt != null) {
        throw const FormatException('Pack cannot mutate historical retirement');
      }
    }
  }
}
