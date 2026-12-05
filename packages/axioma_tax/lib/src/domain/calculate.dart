import 'package:axioma_tax/src/domain/facts.dart';
import 'package:axioma_tax/src/domain/model/formula.dart';
import 'package:axioma_tax/src/domain/model/rate_schedule.dart';
import 'package:axioma_tax/src/domain/model/ruleset.dart';
import 'package:axioma_tax/src/domain/rounding.dart';
import 'package:axioma_tax/src/domain/schedule_eval.dart';
import 'package:axioma_tax/src/domain/tax_emission.dart';
import 'package:axioma_tax/src/domain/trace.dart';
import 'package:axioma_utils/axioma_utils.dart';
import 'package:decimal/decimal.dart';

/// Recoverable failures requiring fact refresh/reassembly.
sealed class TaxCalculationException implements Exception {
  const TaxCalculationException();
}

/// An accumulator does not cover the required source journal position.
final class StaleAccumulatorError extends TaxCalculationException {
  /// Records the missing freshness interval.
  const StaleAccumulatorError({
    required this.metricKey,
    required this.have,
    required this.need,
  });

  /// Metric identity.
  final String metricKey;

  /// Available watermark.
  final int have;

  /// Required watermark.
  final int need;
}

/// A required input is absent; never substituted with zero.
final class MissingAccumulatorError extends TaxCalculationException {
  /// Identifies the required metric and its consumer.
  const MissingAccumulatorError({
    required this.metricKey,
    required this.requiredBy,
    this.partyId,
  });

  /// Base metric key.
  final String metricKey;

  /// Person scope, when applicable.
  final String? partyId;

  /// Rule or operation requiring the metric.
  final String requiredBy;
}

/// Reserved warning shape; v1 emits no warning codes.
final class TaxWarning {
  TaxWarning._(this.code, this.message);

  /// Future versioned warning code.
  final String code;

  /// Future human-readable diagnostic.
  final String message;
}

/// Immutable result of the pure engine.
final class TaxResult {
  /// Freezes results and the set of exact rule versions.
  TaxResult({
    required Map<String, Money> amountsPerTax,
    required this.trace,
    Iterable<TaxEmission>? emissions,
  }) : emissions = emissions == null ? null : List.unmodifiable(emissions),
       amountsPerTax = Map.unmodifiable(amountsPerTax),
       appliedRuleVersionIds = Set.unmodifiable(
         trace.steps.map((s) => s.ruleVersionId),
       );

  /// null denotes legacy output whose exact emissions are unavailable.
  final List<TaxEmission>? emissions;

  /// Authoritative rounded emissions, grouped by tax.
  final Map<String, Money> amountsPerTax;

  /// Every version that emitted at least one explanatory step.
  final Set<String> appliedRuleVersionIds;

  /// Deterministic explanation and facts provenance.
  final EvaluationTrace trace;

  /// Empty closed vocabulary in v1.
  List<TaxWarning> get warnings => const [];
}

/// Pure calculation: explicit facts/rules only, no persistence or ambient state.
TaxResult calculate({required TaxRuleset ruleset, required TaxFacts facts}) {
  for (final key in facts.accumulators.keys.toList()..sort(compareTaxKeys)) {
    final a = facts.accumulators[key]!;
    if (a.sourceWatermark < facts.requiredWatermark) {
      throw StaleAccumulatorError(
        metricKey: a.metricKey,
        have: a.sourceWatermark,
        need: facts.requiredWatermark,
      );
    }
  }
  final factor = facts.minorPerMajor;
  if (factor == null || factor <= 0) {
    throw ArgumentError('minorPerMajor is required for calculation');
  }
  final steps = <TraceStep>[];
  final totals = <String, Money>{};
  final emissions = <TaxEmission>[];
  TaxResult result() => TaxResult(
    amountsPerTax: totals,
    emissions: emissions,
    trace: EvaluationTrace(
      steps: steps,
      engineVersion: ruleset.engineVersion,
      rulesetKnowledgeAt: ruleset.knowledgeAt,
      factsHash: canonicalFactsHash(facts),
    ),
  );
  // No monetary granule and no currency to emit when the document has no lines.
  if (facts.lines.isEmpty) return result();
  final currency = facts.lines.first.amount.currencyCode;
  var document = Money(0, currency);
  for (final line in facts.lines) {
    document = document + line.amount;
  }
  final periodRaw = <String, Decimal>{};
  final periodEmitted = <String, Money>{};
  AccumulatorFact accumulator(
    String metric,
    String requiredBy, [
    String? party,
  ]) {
    final key = party == null ? metric : '$metric::$party';
    final a = facts.accumulators[key];
    if (a == null) {
      throw MissingAccumulatorError(
        metricKey: metric,
        requiredBy: requiredBy,
        partyId: party,
      );
    }
    if (a.metricKey != metric || a.partyId != party) {
      throw ArgumentError('Accumulator key mismatch: $key');
    }
    return a;
  }

  for (final rule in ruleset.rules) {
    final threshold = rule.applicability.threshold;
    if (threshold != null &&
        !facts.accumulators.containsKey(threshold.metric)) {
      throw MissingAccumulatorError(
        metricKey: threshold.metric,
        requiredBy: rule.id,
      );
    }
    final bound = ruleset.activitySetsByRule[rule.id];
    final context = bound == null
        ? facts
        : facts.forResolution(
            dates: facts.dates,
            jurisdictionId: facts.jurisdictionId,
            regimeCode: facts.regimeCode,
            activitySets: bound,
          );
    if (!rule.applicability.evaluate(context).applies) continue;
    final formula = rule.formula;
    final schedule = rule.schedule;
    final split = schedule is SplitBaseSchedule;
    if (split && facts.lines.any((l) => l.partyId == null)) {
      throw ScheduleDomainError(schedule.id, 'missing partyId');
    }
    final granules = <List<LineFacts>>[];
    if (rule.rounding.scope == RoundingScope.perLine) {
      granules.addAll(facts.lines.map((l) => [l]));
    } else if (split) {
      final parties = facts.lines.map((l) => l.partyId!).toSet().toList()
        ..sort(compareTaxKeys);
      for (final party in parties) {
        granules.add(facts.lines.where((l) => l.partyId == party).toList());
      }
    } else {
      granules.add(facts.lines);
    }
    final offsets = <String, Decimal>{};
    final monthOffsets = <String, Decimal>{};
    var rawTotal = Decimal.zero;
    final noteFields = rule.applicability
        .toJson()
        .entries
        .where(
          (e) =>
              e.value != null &&
              (e.value is! List || (e.value! as List).isNotEmpty),
        )
        .map((e) => e.key)
        .join('+');
    final baseNote = 'applicability:$noteFields';
    void emit(
      String kind,
      Decimal base,
      Decimal value, {
      int? rate,
      String? bracket,
      String? note,
      Money? rounded,
    }) {
      steps.add(
        TraceStep(
          seq: steps.length,
          taxCode: rule.taxCode,
          ruleVersionId: rule.id,
          stepKind: kind,
          baseMinor: _floor(base),
          rateNano: rate,
          resultMinor: rounded ?? Money(_floor(value), currency),
          bracketId: bracket,
          note: note ?? baseNote,
          legalSourceId: rule.legalSourceId,
        ),
      );
    }

    void round(Decimal raw, {String suffix = '', String? partyId}) {
      Money out;
      var noteSuffix = suffix;
      if (rule.rounding.scope == RoundingScope.perPayerPeriod) {
        final rawKey = '${rule.taxCode}.raw_ytd';
        final emittedKey = '${rule.taxCode}.emitted_ytd';
        if (!periodRaw.containsKey(rule.taxCode)) {
          final a = accumulator(rawKey, rule.id);
          if (a.rawDecimal == null) {
            throw MissingAccumulatorError(
              metricKey: rawKey,
              requiredBy: 'exact rawDecimal',
            );
          }
          periodRaw[rule.taxCode] = Decimal.parse(a.rawDecimal!);
          periodEmitted[rule.taxCode] = Money(
            accumulator(emittedKey, rule.id).valueMinor,
            currency,
          );
        }
        out = rule.rounding.applyCumulative(
          raw,
          rawYtdPrev: periodRaw[rule.taxCode]!,
          emittedYtdPrev: periodEmitted[rule.taxCode]!,
          minorPerMajor: factor,
          currencyCode: currency,
        );
        periodRaw[rule.taxCode] = periodRaw[rule.taxCode]! + raw;
        periodEmitted[rule.taxCode] = periodEmitted[rule.taxCode]! + out;
        noteSuffix += ';cum';
      } else {
        out = rule.rounding.apply(
          raw,
          minorPerMajor: factor,
          currencyCode: currency,
        );
      }
      emissions.add(
        TaxEmission(
          ruleVersionId: rule.id,
          taxCode: rule.taxCode,
          roundingStepSeq: steps.length,
          rawDecimal: raw.toString(),
          emittedMinor: out.amountMinor,
          currencyCode: currency,
          partyId: partyId,
          effectiveDate: facts.dates.byBasis(rule.dateBasis),
        ),
      );
      emit('rounding', raw, raw, rounded: out, note: '$baseNote$noteSuffix');
      totals.update(rule.taxCode, (old) => old + out, ifAbsent: () => out);
    }

    for (final lines in granules) {
      final party = split ? lines.first.partyId : null;
      final suffix = party == null ? '' : ';party:$party';
      final base = lines.fold(
        Decimal.zero,
        (sum, l) => sum + Decimal.fromInt(l.amount.amountMinor),
      );
      Decimal scheduleDelta({bool diagnostic = false}) {
        final s = schedule!;
        final key = party == null ? s.baseRef : '${s.baseRef}::$party';
        final y =
            Decimal.fromInt(accumulator(s.baseRef, rule.id, party).valueMinor) +
            (offsets[key] ?? Decimal.zero);
        if (s is WindowedSliceSchedule) {
          final minorRef = s.spec.minorBaseRef;
          final defaultMonthMetric = '${s.baseRef}.month';
          final defaultMonthLookup = party == null
              ? defaultMonthMetric
              : '$defaultMonthMetric::$party';
          final priorMonthAcc = minorRef != null
              ? Decimal.fromInt(
                  accumulator(minorRef, rule.id, party).valueMinor,
                )
              : facts.accumulators.containsKey(defaultMonthLookup)
              ? Decimal.fromInt(
                  accumulator(defaultMonthMetric, rule.id, party).valueMinor,
                )
              : Decimal.zero;
          final monthBefore =
              priorMonthAcc + (monthOffsets[key] ?? Decimal.zero);
          final ytdStartOfMonth = y - monthBefore;
          if (base < Decimal.zero ||
              monthBefore < Decimal.zero ||
              ytdStartOfMonth < Decimal.zero) {
            throw ScheduleDomainError(
              s.id,
              'invalid windowed slice bases '
              '(base=$base, monthPrior=$monthBefore, ytdPrior=$y)',
            );
          }
          final ytdStartInt = _floor(ytdStartOfMonth);
          final monthBeforeInt = _floor(monthBefore);
          final monthAfterInt = _floor(monthBefore + base);
          final beforeRes = evalWindowedSlice(
            s,
            monthlyBaseMinor: monthBeforeInt,
            ytdPriorBaseMinor: ytdStartInt,
          );
          final afterRes = evalWindowedSlice(
            s,
            monthlyBaseMinor: monthAfterInt,
            ytdPriorBaseMinor: ytdStartInt,
          );
          final delta = afterRes.exactTaxDecimal - beforeRes.exactTaxDecimal;
          if (diagnostic) {
            final floorDelta =
                afterRes.floorWithinCapBaseMinor -
                beforeRes.floorWithinCapBaseMinor;
            final excessDelta =
                afterRes.excessWithinCapBaseMinor -
                beforeRes.excessWithinCapBaseMinor;
            final aboveCapDelta =
                afterRes.aboveCapBaseMinor - beforeRes.aboveCapBaseMinor;
            var emitted = false;
            if (floorDelta != 0) {
              final b = Decimal.fromInt(floorDelta);
              emit(
                'schedule.windowed_slice.floor',
                b,
                b * rateFromNano(s.spec.belowFloorRateNano),
                rate: s.spec.belowFloorRateNano,
                note: '$baseNote$suffix',
              );
              emitted = true;
            }
            if (excessDelta != 0) {
              final b = Decimal.fromInt(excessDelta);
              emit(
                'schedule.windowed_slice.excess',
                b,
                b * rateFromNano(s.spec.aboveFloorWithinCapRateNano),
                rate: s.spec.aboveFloorWithinCapRateNano,
                note: '$baseNote$suffix',
              );
              emitted = true;
            }
            if (aboveCapDelta != 0) {
              final b = Decimal.fromInt(aboveCapDelta);
              emit(
                'schedule.windowed_slice.above_cap',
                b,
                b * rateFromNano(s.spec.aboveCapRateNano),
                rate: s.spec.aboveCapRateNano,
                note: '$baseNote$suffix',
              );
              emitted = true;
            }
            if (!emitted) {
              emit(
                'schedule.windowed_slice.floor',
                Decimal.zero,
                Decimal.zero,
                rate: s.spec.belowFloorRateNano,
                note: '$baseNote$suffix',
              );
            }
          }
          return delta;
        }
        final after = y + base;
        final delta = evalSchedule(s, after) - evalSchedule(s, y);
        if (diagnostic) {
          if (s is SwitchSchedule) {
            Bracket bracket(Decimal b) =>
                s.brackets.lastWhere((v) => b >= Decimal.fromInt(v.fromMinor!));
            final beforeBracket = bracket(y);
            final afterBracket = bracket(after);
            final transition = beforeBracket.id == afterBracket.id
                ? afterBracket.id
                : '${beforeBracket.id}->${afterBracket.id}';
            emit(
              'schedule.switch',
              after,
              delta,
              rate: afterBracket.rateNano,
              bracket: afterBracket.id,
              note: 'switch:$transition$suffix',
            );
          } else {
            var emitted = false;
            Decimal clipped(Bracket b, Decimal v) {
              final lo = Decimal.fromInt(b.fromMinor!);
              if (v < lo) return lo;
              if (b.toMinor != null && v > Decimal.fromInt(b.toMinor!)) {
                return Decimal.fromInt(b.toMinor!);
              }
              return v;
            }

            for (final b in s.brackets) {
              final part = clipped(b, after) - clipped(b, y);
              if (part == Decimal.zero) continue;
              emit(
                'schedule.marginal.part',
                part,
                marginalContribution(b, after) - marginalContribution(b, y),
                rate: b.rateNano,
                bracket: b.id,
                note: '$baseNote$suffix',
              );
              emitted = true;
            }
            if (!emitted) {
              final b = s.brackets.lastWhere(
                (b) => y >= Decimal.fromInt(b.fromMinor!),
              );
              emit(
                'schedule.marginal.part',
                Decimal.zero,
                Decimal.zero,
                rate: b.rateNano,
                bracket: b.id,
                note: '$baseNote$suffix',
              );
            }
          }
        }
        return delta;
      }

      var current = base;
      if (formula != null) {
        int parameter(String key) =>
            ruleset.params[key] ?? (throw StateError('Missing parameter $key'));
        for (final step in formula) {
          final before = current;
          int? rate;
          switch (step) {
            case PercentOfBase(:final rateNano):
              current = base * rateFromNano(rateNano);
              rate = rateNano;
            case FixedPerUnit(:final amountMinor, :final unitRef):
              if (lines.any((l) => l.quantity == null)) {
                throw ScheduleDomainError(unitRef, 'missing quantity');
              }
              current =
                  lines.fold(Decimal.zero, (sum, l) => sum + l.quantity!) *
                  Decimal.fromInt(amountMinor);
            case BracketApply():
              current = scheduleDelta();
            case SubtractDeduction(:final deductionRef):
              current -= Decimal.fromInt(
                accumulator(deductionRef, rule.id, party).valueMinor,
              );
              if (current < Decimal.zero) current = Decimal.zero;
            case MinCap(:final paramRef):
              final p = Decimal.fromInt(parameter(paramRef));
              if (current < p) current = p;
            case MaxCap(:final paramRef):
              final p = Decimal.fromInt(parameter(paramRef));
              if (current > p) current = p;
            case MultiplyParam(:final paramRef):
              final p = parameter(paramRef);
              current *= ruleset.nanoParams.contains(paramRef)
                  ? rateFromNano(p)
                  : Decimal.fromInt(p);
            case CompoundOnPrevious(:final rateNano):
              current += current * rateFromNano(rateNano);
              rate = rateNano;
          }
          emit(
            'formula.${step.toJson()['kind']}',
            before,
            current,
            rate: rate,
            note: '$baseNote$suffix',
          );
        }
      } else if (schedule != null) {
        current = scheduleDelta(diagnostic: true);
      } else {
        current = base * rateFromNano(rule.valueNano!);
        emit(
          'rate',
          base,
          current,
          rate: rule.valueNano,
          note: '$baseNote$suffix',
        );
      }
      if (schedule != null) {
        final key = party == null
            ? schedule.baseRef
            : '${schedule.baseRef}::$party';
        offsets.update(key, (v) => v + base, ifAbsent: () => base);
        if (schedule is WindowedSliceSchedule) {
          monthOffsets.update(key, (v) => v + base, ifAbsent: () => base);
        }
      }
      rawTotal += current;
      if (rule.rounding.scope == RoundingScope.perLine) {
        round(current, suffix: suffix, partyId: party);
      }
    }
    if (rule.rounding.scope != RoundingScope.perLine) round(rawTotal);
  }
  return result();
}

int _floor(Decimal value) {
  final r = value.toRational();
  return checkedToInt(
    divRounded(r.numerator, r.denominator, RoundingMode.floor),
  );
}
