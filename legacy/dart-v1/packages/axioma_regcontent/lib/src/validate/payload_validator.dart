import 'dart:convert';
import 'package:axioma_data/axioma_data.dart';
import 'package:axioma_regcontent/src/format/manifest.dart';
import 'package:axioma_regcontent/src/format/rule_change.dart';
import 'package:axioma_regcontent/src/ks/ks_rule_ast.dart';
import 'package:axioma_regcontent/src/validate/strict_json.dart';
import 'package:axioma_tax/axioma_tax.dart';

/// Four deterministic territorial tax coverage states in
/// `catalogs/coverage_registry.json`.
const Set<String> kTerritoryTaxCoverageStates = {
  'VERIFIED_NOT_INTRODUCED',
  'VERIFIED_RATE_ACTIVE',
  'CONDITIONAL_EXEMPTION',
  'UNVERIFIED_NO_PACK_COVERAGE',
};

/// Strict portable row & `.atcp` v2 artifact validator.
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

  /// Rejects unknown v1 payload fields/types before a write adapter is called.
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
              const {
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
      final row = contentObject(input, const {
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
      final row = contentObject(input, const {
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
      final row = contentObject(input, const {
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

  /// Validates one `.atcp` v2 payload entry enforcing Invariant P9 (allowed
  /// non-executable extensions, no `tuf/`), XSD safety (no `DOCTYPE`/XXE/XSLT),
  /// multi-file vs single-file XSD mapping (`oneOf` `files[]` vs `sections`),
  /// `catalogs/coverage_registry.json`, `ks_rules/*.json` (`maxAstDepth <= 24`),
  /// and `golden_tests/*.json`.
  void validateV2Bytes(
    String path,
    List<int> bytes, {
    required int jsonDepth,
    int maxAstDepth = kMaxKsAstDepth,
  }) {
    validateAtcpV2PayloadPath(path);
    if (path.endsWith('.ttf') || path.endsWith('.otf')) {
      if (!path.startsWith('fonts/') || bytes.length < 4) {
        throw FormatException('Invalid font asset: $path');
      }
      return;
    }
    final text = utf8.decode(bytes);
    if (path.endsWith('.xsd')) {
      _validateXsd(path, text);
      return;
    }
    if (path.endsWith('.typ')) {
      if (!path.startsWith('templates/typst/')) {
        throw FormatException('Typst template outside templates/typst/: $path');
      }
      if (text.contains('@preview/') ||
          text.contains('http://') ||
          text.contains('https://')) {
        throw FormatException('External network/package import forbidden: $path');
      }
      return;
    }
    // Remaining `.json` files must be strict JSON within depth limit.
    final decoded = strictJson(text, jsonDepth);
    if (decoded is! Map<String, Object?>) {
      throw FormatException('.atcp v2 JSON artifact must be an object: $path');
    }
    if (path == 'catalogs/coverage_registry.json') {
      _validateCoverageRegistry(decoded);
      return;
    }
    if (RegExp(
      r'^forms/(fns|sfr|rosstat|cbr)/[A-Za-z0-9_.-]+/mapping\.json$',
    ).hasMatch(path)) {
      validateXsdMappingV2(decoded, maxAstDepth: maxAstDepth);
      return;
    }
    if (path.startsWith('ks_rules/')) {
      KsRuleSet.fromJson(decoded, maxDepth: maxAstDepth);
      return;
    }
    if (path.startsWith('golden_tests/')) {
      _validateGoldenV2(decoded);
      return;
    }
    // `tax_rules/*.json`, `catalogs/*.json`, `calendars/*.json`,
    // `forms/*/print_pdf417.json` validated as strict JSON above.
  }

  /// Strictly validates an `.atcp` v2 `forms/{agency}/{knd}_{vers}/mapping.json`
  /// document matching `atcp-v2-xsd-mapping.schema.json`, including `oneOf`
  /// (`files[]` multi-file vs single-file `sections`) and embedded `ksRules`.
  void validateXsdMappingV2(
    Map<String, Object?> json, {
    int maxAstDepth = kMaxKsAstDepth,
  }) {
    final m = contentObject(json, const {
      'schema',
      'agency',
      'formKnd',
      'formatVersion',
      'encoding',
      'externalEntitiesForbidden',
      'files',
      'xsdPath',
      'xsdSha256',
      'fileIdTemplate',
      'roundingPlugPolicy',
      'sections',
      'ksRules',
    });
    if (contentString(m, 'schema') != 'axioma.regcontent.xsd_mapping.v2') {
      throw const FormatException('Invalid xsd_mapping schema');
    }
    final agency = contentString(m, 'agency');
    if (!const {'fns', 'sfr', 'rosstat', 'cbr'}.contains(agency)) {
      throw FormatException('Invalid agency: $agency');
    }
    final formKnd = contentString(m, 'formKnd');
    if (!RegExp(r'^([0-9]{7}|ON_[A-Z0-9_]+|EFS_1)$').hasMatch(formKnd)) {
      throw FormatException('Invalid formKnd: $formKnd');
    }
    contentString(m, 'formatVersion');
    final encoding = contentString(m, 'encoding');
    if (!const {'windows-1251', 'UTF-8'}.contains(encoding)) {
      throw FormatException('Invalid encoding: $encoding');
    }
    if (m['externalEntitiesForbidden'] != true) {
      throw const FormatException('externalEntitiesForbidden must be true');
    }

    final hasFiles = m.containsKey('files');
    final hasSingleFields =
        m.containsKey('xsdPath') ||
        m.containsKey('xsdSha256') ||
        m.containsKey('fileIdTemplate') ||
        m.containsKey('sections');
    if (hasFiles == hasSingleFields) {
      throw const FormatException(
        'XSD mapping must declare strictly oneOf files[] or single-file '
        'sections/xsdPath/xsdSha256/fileIdTemplate',
      );
    }

    if (hasFiles) {
      final rawFiles = m['files'];
      if (rawFiles is! List || rawFiles.isEmpty || rawFiles.length > 16) {
        throw const FormatException('files[] must contain 1..16 file units');
      }
      for (final rawUnit in rawFiles) {
        if (rawUnit is! Map) {
          throw const FormatException('Invalid fileUnitMapping');
        }
        _validateFileUnit(rawUnit.cast<String, Object?>());
      }
    } else {
      _validateXsdPath(contentString(m, 'xsdPath'));
      _validateSha256(contentString(m, 'xsdSha256'));
      contentString(m, 'fileIdTemplate');
      _validateSections(m['sections']);
    }

    final rawKs = m['ksRules'];
    if (rawKs is! List || rawKs.isEmpty) {
      throw const FormatException('XSD mapping requires non-empty ksRules');
    }
    for (final rawRule in rawKs) {
      if (rawRule is! Map) throw const FormatException('Invalid ksRule entry');
      KsRule.fromJson(rawRule.cast<String, Object?>(), maxDepth: maxAstDepth);
    }
  }

  void _validateFileUnit(Map<String, Object?> unit) {
    final u = contentObject(unit, const {
      'fileRole',
      'xsdPath',
      'xsdSha256',
      'fileIdTemplate',
      'priznSvedSource',
      'emitWhenRowsNonEmpty',
      'sections',
    });
    final role = contentString(u, 'fileRole');
    if (!RegExp(r'^[A-Z][A-Z0-9_]{1,63}$').hasMatch(role)) {
      throw FormatException('Invalid fileRole: $role');
    }
    _validateXsdPath(contentString(u, 'xsdPath'));
    _validateSha256(contentString(u, 'xsdSha256'));
    contentString(u, 'fileIdTemplate');
    if (u['priznSvedSource'] != null && u['priznSvedSource'] is! String) {
      throw const FormatException('Invalid priznSvedSource');
    }
    if (u['emitWhenRowsNonEmpty'] != null &&
        u['emitWhenRowsNonEmpty'] is! bool) {
      throw const FormatException('Invalid emitWhenRowsNonEmpty');
    }
    _validateSections(u['sections']);
  }

  void _validateSections(Object? rawSections) {
    if (rawSections is! List || rawSections.isEmpty) {
      throw const FormatException('sections must be non-empty');
    }
    for (final rawSection in rawSections) {
      if (rawSection is! Map) {
        throw const FormatException('Invalid sectionMapping');
      }
      final s = contentObject(rawSection.cast<String, Object?>(), const {
        'sectionId',
        'xmlPath',
        'repeatOver',
        'cells',
      });
      contentString(s, 'sectionId');
      final xmlPath = contentString(s, 'xmlPath');
      if (!xmlPath.startsWith('/')) {
        throw FormatException('xmlPath must start with /: $xmlPath');
      }
      if (s['repeatOver'] != null && s['repeatOver'] is! String) {
        throw const FormatException('Invalid repeatOver');
      }
      final rawCells = s['cells'];
      if (rawCells is! List || rawCells.isEmpty) {
        throw const FormatException('section cells must be non-empty');
      }
      for (final rawCell in rawCells) {
        if (rawCell is! Map) throw const FormatException('Invalid cellMapping');
        final c = contentObject(rawCell.cast<String, Object?>(), const {
          'lineCode',
          'xmlTargetKind',
          'xmlTarget',
          'sourceKind',
          'sourceRef',
          'unitScale',
          'gnivcType',
        });
        contentString(c, 'lineCode');
        final kind = contentString(c, 'xmlTargetKind');
        if (!const {'attribute', 'element'}.contains(kind)) {
          throw FormatException('Invalid xmlTargetKind: $kind');
        }
        contentString(c, 'xmlTarget');
        final sourceKind = contentString(c, 'sourceKind');
        if (!const {
          'semantic_metric',
          'row_field',
          'org_attribute',
          'constant',
        }.contains(sourceKind)) {
          throw FormatException('Invalid sourceKind: $sourceKind');
        }
        contentString(c, 'sourceRef');
        KsUnitScale.parse(contentString(c, 'unitScale'));
      }
    }
  }

  void _validateXsdPath(String xsdPath) {
    if (!RegExp(
      r'^schemas/(fns|sfr|rosstat|cbr)/[A-Za-z0-9_.-]+\.xsd$',
    ).hasMatch(xsdPath)) {
      throw FormatException('Invalid xsdPath: $xsdPath');
    }
  }

  void _validateSha256(String sha) {
    if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(sha)) {
      throw FormatException('Invalid sha256: $sha');
    }
  }

  void _validateXsd(String path, String xml) {
    final lower = xml.toLowerCase();
    if (lower.contains('<!doctype') ||
        lower.contains('<!entity') ||
        RegExp(
          r'schemalocation\s*=\s*["\x27]https?://',
          caseSensitive: false,
        ).hasMatch(xml) ||
        lower.contains('<xsl:')) {
      throw FormatException(
        'XSD violates P9/XXE safety (DOCTYPE/ENTITY/external schemaLocation / '
        'XSLT forbidden): $path',
      );
    }
  }

  void _validateCoverageRegistry(Map<String, Object?> json) {
    final entries = json['entries'];
    if (entries is! List || entries.isEmpty) {
      throw const FormatException('coverage_registry.json requires entries[]');
    }
    for (final raw in entries) {
      if (raw is! Map) {
        throw const FormatException('Invalid coverage_registry entry');
      }
      final e = raw.cast<String, Object?>();
      final state = contentString(e, 'state');
      if (!kTerritoryTaxCoverageStates.contains(state)) {
        throw FormatException('Unknown TerritoryTaxCoverageState: $state');
      }
      contentString(e, 'taxSlot');
      contentString(e, 'regionOrOktmo');
    }
  }

  void _validateGoldenV2(Map<String, Object?> json) {
    final cases = json['cases'];
    if (cases is! List || cases.isEmpty) {
      throw const FormatException('golden_tests/*.json requires cases[]');
    }
    for (final raw in cases) {
      if (raw is! Map) throw const FormatException('Invalid v2 golden case');
      final c = raw.cast<String, Object?>();
      contentString(c, 'id');
      if (c.containsKey('facts')) {
        taxFactsFromSnapshot((c['facts']! as Map).cast<String, Object?>());
        if (c['expected'] is! Map<String, Object?>) {
          throw const FormatException('Golden expected object required');
        }
        DateTime.parse(contentString(c, 'ruleset_knowledge_at'));
      } else if (c.containsKey('expectedPass')) {
        if (c['expectedPass'] is! bool) {
          throw const FormatException('Golden expectedPass must be bool');
        }
        final ctx = c['context'];
        if (ctx is! Map) {
          throw const FormatException(
            'Golden KS case requires context object for KsAstEvaluator',
          );
        }
        if (c.containsKey('ksId') &&
            (c['ksId'] is! String || (c['ksId']! as String).isEmpty)) {
          throw const FormatException('Golden ksId must be non-empty string');
        }
        if (c.containsKey('formKnd') &&
            (c['formKnd'] is! String || (c['formKnd']! as String).isEmpty)) {
          throw const FormatException(
            'Golden formKnd must be non-empty string',
          );
        }
        if (c.containsKey('expectedFailedKsIds')) {
          final failedIds = c['expectedFailedKsIds'];
          if (failedIds is! List || failedIds.any((e) => e is! String)) {
            throw const FormatException(
              'Golden expectedFailedKsIds must be string list',
            );
          }
        }
      } else {
        throw const FormatException('Golden v2 case missing facts/expectedPass');
      }
    }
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
