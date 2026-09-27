import 'dart:convert';
import 'dart:typed_data';

import 'package:axioma_tax/src/domain/model/rate_schedule.dart';
import 'package:axioma_tax/src/domain/model/tax_rule.dart';
import 'package:axioma_utils/axioma_utils.dart';

/// A self-contained immutable result of version resolution.
final class TaxRuleset {
  /// Sorts winners and validates materialized schedules in release builds too.
  TaxRuleset({
    required Iterable<TaxRule> rules,
    required Map<String, int> params,
    required DateTime knowledgeAt,
    required this.engineVersion,
  }) : rules = List.unmodifiable(
         rules.toList()..sort((a, b) => a.ruleKey.compareTo(b.ruleKey)),
       ),
       params = Map.unmodifiable(params),
       knowledgeAt = knowledgeAt.toUtc() {
    if (engineVersion.isEmpty) {
      throw ArgumentError('Engine version is required');
    }
    final keys = <String>{};
    for (final r in this.rules) {
      if (!keys.add(r.ruleKey)) {
        throw ArgumentError('Multiple winners for ${r.ruleKey}');
      }
      if (r.schedule != null) validateSchedule(r.schedule!);
    }
    rulesetHash = sha256Hex(
      Uint8List.fromList(
        utf8.encode(
          CanonicalJson.canonicalize({
            // Retirement metadata is written later; it must not alter the
            // digest of a version visible at an earlier knowledge instant.
            'rules': this.rules
                .map(
                  (r) => {
                    for (final entry in r.toJson().entries)
                      if (entry.key != 'superseded_by_id' &&
                          entry.key != 'superseded_at')
                        entry.key: entry.value,
                  },
                )
                .toList(),
            'params': this.params,
            'knowledge_at': this.knowledgeAt.microsecondsSinceEpoch,
            'engine_version': engineVersion,
          }),
        ),
      ),
    );
  }

  /// Winners in stable business-key order.
  final List<TaxRule> rules;

  /// Materialized formula operands by content key.
  final Map<String, int> params;

  /// Snapshot knowledge instant used for replay.
  final DateTime knowledgeAt;

  /// Engine semantic version.
  final String engineVersion;

  /// Canonical snapshot digest.
  late final String rulesetHash;
}
