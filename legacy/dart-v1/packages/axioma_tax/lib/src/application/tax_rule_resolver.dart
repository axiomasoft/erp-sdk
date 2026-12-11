import 'package:axioma_tax/src/application/ruleset_cache.dart';
import 'package:axioma_tax/src/domain/facts.dart';
import 'package:axioma_tax/src/domain/model/activity_set.dart';
import 'package:axioma_tax/src/domain/model/formula.dart';
import 'package:axioma_tax/src/domain/model/jurisdiction.dart';
import 'package:axioma_tax/src/domain/model/rate_schedule.dart';
import 'package:axioma_tax/src/domain/model/ruleset.dart';
import 'package:axioma_tax/src/domain/model/tax_rule.dart';
import 'package:axioma_utils/axioma_utils.dart';

/// Bounded infrastructure port producing a consistent content snapshot.
// Infrastructure and test adapters implement the same snapshot boundary.
// ignore: one_member_abstracts
abstract interface class TaxRuleReadPort {
  /// Reads candidates and referenced versions at both temporal dimensions.
  Future<CandidateSet> read({
    required FactDates dates,
    required String jurisdictionId,
    required Set<String> specialZoneIds,
    required String fingerprint,
    required DateTime observedAt,
    String? regimeCode,
    DateTime? knowledgeAt,
  });
}

/// Resolution cannot produce a complete self-contained ruleset.
final class RulesetBuildError implements Exception {
  /// Describes missing or contradictory content.
  const RulesetBuildError(this.message);

  /// Stable diagnostic detail.
  final String message;
  @override
  String toString() => 'RulesetBuildError($message)';
}

/// Equal specificity/priority must never silently choose different content.
final class TaxResolveTieError implements Exception {
  /// Freezes candidate identities in deterministic order.
  TaxResolveTieError({
    required this.ruleKey,
    required Iterable<String> candidateIds,
    required this.score,
    required this.priority,
  }) : candidateIds = List.unmodifiable(candidateIds.toList()..sort());

  /// Conflicting business key.
  final String ruleKey;

  /// All equally ranked versions.
  final List<String> candidateIds;

  /// Equal specificity.
  final int score;

  /// Equal content priority.
  final int priority;
  @override
  String toString() => 'TaxResolveTieError($ruleKey, $candidateIds)';
}

/// Jurisdiction depth dominates the number of populated selector fields.
int specificityScore(TaxRule rule, JurisdictionIndex jurisdictions) =>
    jurisdictions.depthOf(rule.jurisdictionId) * 100 +
    rule.applicability.filledFieldCount;

/// Resolves versions before the pure calculation stage.
final class TaxRuleResolver {
  /// Injects infrastructure, cache and clock; domain types never read time.
  TaxRuleResolver({
    required this._port,
    required this._cache,
    required this._engineVersion,
    required this._clock,
  });
  final TaxRuleReadPort _port;
  final RulesetCache _cache;
  final String _engineVersion;
  final Clock _clock;

  /// Resolves each rule using its own basis date; replay always bypasses cache.
  Future<TaxRuleset> resolve({
    required FactDates dates,
    required String jurisdictionId,
    required ResolveContext context,
    String? regimeCode,
    DateTime? knowledgeAt,
  }) async {
    if (context.orgId.isEmpty) throw ArgumentError('Organization is required');
    final zones = context.specialZoneIds.toList()..sort();
    final fingerprint = CanonicalJson.canonicalize({
      'dates': dates.basisDates,
      if (dates.taxPointDateOverride != null)
        'tax_point_override': dates.taxPointDateOverride.toString(),
      'jurisdiction': jurisdictionId,
      'special_zones': zones,
      'regime': regimeCode,
    });
    final key = CacheKey(
      orgId: context.orgId,
      date: dates.taxPointDateOverride ?? dates.docDate,
    );
    var candidates = knowledgeAt == null ? _cache.get(key) : null;
    if (candidates?.fingerprint != fingerprint) candidates = null;
    if (candidates == null) {
      final generation = _cache.generation;
      candidates = await _port.read(
        dates: dates,
        jurisdictionId: jurisdictionId,
        specialZoneIds: context.specialZoneIds,
        regimeCode: regimeCode,
        fingerprint: fingerprint,
        knowledgeAt: knowledgeAt?.toUtc(),
        observedAt: _clock.nowUtc(),
      );
      if (candidates.fingerprint != fingerprint) {
        throw const RulesetBuildError('Read port selection mismatch');
      }
      if (knowledgeAt == null) {
        _cache.put(key, candidates, generation: generation);
      }
    }
    final cascade = candidates.jurisdictions.cascade(
      jurisdictionId,
      context.specialZoneIds,
    );
    final groups = <String, List<TaxRule>>{};
    for (final rule in candidates.rules) {
      if (!rule.visible(dates.byBasis(rule.dateBasis), knowledgeAt) ||
          !cascade.contains(rule.jurisdictionId) ||
          (rule.regimeCode != null && rule.regimeCode != regimeCode)) {
        continue;
      }
      final facts = context.forResolution(
        dates: dates,
        jurisdictionId: jurisdictionId,
        regimeCode: regimeCode,
        activitySets:
            candidates.activitySets[dates.byBasis(rule.dateBasis).toString()] ??
            const {},
      );
      if (rule.applicability.evaluate(facts).applies) {
        groups.putIfAbsent(rule.ruleKey, () => []).add(rule);
      }
    }
    final winners = <TaxRule>[];
    final params = <String, int>{};
    final nanoParams = <String>{};
    final activitySetsByRule = <String, Map<String, ActivitySet>>{};
    for (final entries in groups.values) {
      entries.sort((a, b) {
        final score = specificityScore(
          b,
          candidates!.jurisdictions,
        ).compareTo(specificityScore(a, candidates.jurisdictions));
        return score != 0 ? score : b.priority.compareTo(a.priority);
      });
      final best = entries.first;
      final score = specificityScore(best, candidates.jurisdictions);
      final ties = entries
          .where(
            (r) =>
                specificityScore(r, candidates!.jurisdictions) == score &&
                r.priority == best.priority,
          )
          .toList();
      final bytes = CanonicalJson.canonicalize(best.toJson(includeId: false));
      if (ties.any(
        (r) => CanonicalJson.canonicalize(r.toJson(includeId: false)) != bytes,
      )) {
        throw TaxResolveTieError(
          ruleKey: best.ruleKey,
          candidateIds: ties.map((r) => r.id),
          score: score,
          priority: best.priority,
        );
      }
      ties.sort((a, b) => a.id.compareTo(b.id));
      final winner = ties.first;
      activitySetsByRule[winner.id] =
          candidates.activitySets[dates.byBasis(winner.dateBasis).toString()] ??
          const {};
      final year = dates.byBasis(winner.dateBasis).year;
      TaxParameter parameter(String key) =>
          candidates!.parameters[year]?[key] ??
          (throw RulesetBuildError('Missing parameter $key for $year'));
      var schedule = winner.schedule;
      if (schedule is WindowedSliceSchedule) {
        final spec = schedule.spec;
        var floorMinor = spec.minMonthlyFloorMinor;
        if (spec.minMonthlyFloorParamRef != null) {
          final p = parameter(spec.minMonthlyFloorParamRef!);
          floorMinor =
              p.valueMinor ??
              (throw RulesetBuildError(
                'Window floor ${p.key} is not in minor units',
              ));
        }
        var capMinor = spec.annualCapMinor;
        if (spec.annualCapParamRef != null) {
          final p = parameter(spec.annualCapParamRef!);
          capMinor =
              p.valueMinor ??
              (throw RulesetBuildError(
                'Window annual cap ${p.key} is not in minor units',
              ));
        }
        schedule = schedule.withSpec(
          spec.materialize(
            minMonthlyFloorMinor: floorMinor,
            annualCapMinor: capMinor,
          ),
        );
      } else if (schedule != null &&
          schedule.brackets.any((b) => b.lowerParamRef != null)) {
        final bs = schedule.brackets;
        final lowers = bs.map((b) {
          if (b.lowerParamRef == null) {
            return b.fromMinor ??
                (throw const RulesetBuildError('Missing lower boundary'));
          }
          final p = parameter(b.lowerParamRef!);
          return p.valueMinor ??
              (throw RulesetBuildError(
                'Boundary ${p.key} is not in minor units',
              ));
        }).toList();
        for (var i = 0; i < bs.length; i++) {
          final expected = i + 1 < bs.length ? lowers[i + 1] : null;
          if (bs[i].toMinor != null && bs[i].toMinor != expected) {
            throw const RulesetBuildError('Conflicting upper boundary');
          }
        }
        schedule = schedule.withBrackets([
          for (var i = 0; i < bs.length; i++)
            Bracket(
              id: bs[i].id,
              seq: bs[i].seq,
              fromMinor: lowers[i],
              toMinor: i + 1 < bs.length ? lowers[i + 1] : null,
              lowerParamRef: bs[i].lowerParamRef,
              rateNano: bs[i].rateNano,
              fixedMinor: bs[i].fixedMinor,
              minMinor: bs[i].minMinor,
              maxMinor: bs[i].maxMinor,
            ),
        ]);
      }
      if (schedule != null) validateSchedule(schedule);
      for (final step in winner.formula ?? const <FormulaStep>[]) {
        final key = switch (step) {
          MinCap(:final paramRef) ||
          MaxCap(:final paramRef) ||
          MultiplyParam(:final paramRef) => paramRef,
          _ => null,
        };
        if (key != null) {
          final p = parameter(key);
          if ((step is MinCap || step is MaxCap) && p.valueMinor == null) {
            throw RulesetBuildError('Incorrect units for parameter $key');
          }
          if (params.containsKey(key) &&
              (params[key] != p.value ||
                  nanoParams.contains(key) != (p.valueNano != null))) {
            throw RulesetBuildError('Conflicting years for parameter $key');
          }
          params[key] = p.value;
          if (p.valueNano != null) nanoParams.add(key);
        }
        if (step is BracketApply && step.scheduleId != schedule?.id) {
          throw const RulesetBuildError('Formula schedule mismatch');
        }
      }
      winners.add(winner.withSchedule(schedule));
    }
    return TaxRuleset(
      rules: winners,
      params: params,
      nanoParams: nanoParams,
      activitySetsByRule: activitySetsByRule,
      knowledgeAt: candidates.knowledgeAt,
      engineVersion: _engineVersion,
    );
  }
}
