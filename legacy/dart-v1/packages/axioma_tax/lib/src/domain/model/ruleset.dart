import 'dart:convert';
import 'dart:typed_data';

import 'package:axioma_tax/src/domain/model/activity_set.dart';
import 'package:axioma_tax/src/domain/model/formula.dart';
import 'package:axioma_tax/src/domain/model/rate_schedule.dart';
import 'package:axioma_tax/src/domain/model/tax_rule.dart';
import 'package:axioma_tax/src/domain/trace.dart';
import 'package:axioma_utils/axioma_utils.dart';

/// A self-contained immutable result of version resolution.
final class TaxRuleset {
  /// Sorts winners and validates materialized schedules in release builds too.
  TaxRuleset({
    required Iterable<TaxRule> rules,
    required Map<String, int> params,
    required DateTime knowledgeAt,
    required this.engineVersion,
    Iterable<String>? nanoParams,
    Map<String, Map<String, ActivitySet>> activitySetsByRule = const {},
  }) : rules = List.unmodifiable(
         rules.toList()..sort((a, b) => compareTaxKeys(a.ruleKey, b.ruleKey)),
       ),
       params = Map.unmodifiable(params),
       activitySetsByRule = Map.unmodifiable({
         for (final e in activitySetsByRule.entries)
           e.key: Map<String, ActivitySet>.unmodifiable(e.value),
       }),
       knowledgeAt = knowledgeAt.toUtc() {
    this.nanoParams = Set.unmodifiable(
      nanoParams ??
          this.rules
              .expand((r) => r.formula ?? const <FormulaStep>[])
              .whereType<MultiplyParam>()
              .map((s) => s.paramRef),
    );
    if (this.nanoParams.any((key) => !params.containsKey(key))) {
      throw StateError('Missing nano parameter');
    }
    if (engineVersion.isEmpty) {
      throw ArgumentError('Engine version is required');
    }
    final keys = <String>{};
    for (final r in this.rules) {
      final formula = r.formula;
      if (formula == null) {
        if ((r.schedule == null) == (r.valueNano == null)) {
          throw StateError('Exactly one scalar or schedule is required');
        }
      } else {
        if (formula.isEmpty ||
            r.valueNano != null ||
            (r.schedule != null && !formula.any((s) => s is BracketApply))) {
          throw StateError('Invalid formula instruction shape: ${r.id}');
        }
        for (final step in formula.whereType<BracketApply>()) {
          if (step.scheduleId != r.schedule?.id) {
            throw StateError('Formula schedule mismatch');
          }
        }
      }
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
            'nano_params': this.nanoParams.toList()..sort(compareTaxKeys),
            'activity_sets_by_rule': {
              for (final e in this.activitySetsByRule.entries)
                e.key: {
                  for (final s in e.value.entries)
                    s.key: activitySetSnapshot(s.value),
                },
            },
            'knowledge_at': this.knowledgeAt.microsecondsSinceEpoch,
            'engine_version': engineVersion,
          }),
        ),
      ),
    );
  }

  /// Keys whose values are nano coefficients rather than integer operands.
  late final Set<String> nanoParams;

  /// Independently resolved activity content for each rule version.
  final Map<String, Map<String, ActivitySet>> activitySetsByRule;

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
