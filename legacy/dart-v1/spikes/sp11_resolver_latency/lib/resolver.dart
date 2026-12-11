import 'dart:collection';
import 'dart:convert';

/// This PoC uses a single tax date. The product resolver later selects each
/// rule's date basis; it must preserve the cache correctness shown here.
final class TaxRule {
  const TaxRule({
    required this.id,
    required this.ruleKey,
    required this.jurisdictionId,
    required this.validFrom,
    required this.validTo,
    required this.applicability,
    required this.priority,
    required this.payload,
    required this.contentPackageId,
    this.superseded = false,
  });

  final String id;
  final String ruleKey;
  final String jurisdictionId;
  final DateTime validFrom;
  final DateTime? validTo;
  final Applicability applicability;
  final int priority;
  final String payload;
  final String contentPackageId;
  final bool superseded;

  bool activeOn(DateTime date) =>
      !superseded &&
      !date.isBefore(validFrom) &&
      (validTo == null || date.isBefore(validTo!));

  /// The surrogate ID and delivery package are not tax semantics. Every other
  /// modeled field participates in duplicate equivalence.
  String get equivalenceBytes => jsonEncode([
    ruleKey,
    jurisdictionId,
    validFrom.toIso8601String(),
    validTo?.toIso8601String(),
    applicability.canonicalFields,
    priority,
    payload,
    superseded,
  ]);
}

final class Applicability {
  Applicability({
    Set<String>? payerKinds,
    Set<String>? regimes,
    Set<String>? requiredStatuses,
    Set<String>? absentStatuses,
    Set<String>? objectKinds,
    this.minAmountMinor,
  }) : payerKinds = Set.unmodifiable(payerKinds ?? const {}),
       regimes = Set.unmodifiable(regimes ?? const {}),
       requiredStatuses = Set.unmodifiable(requiredStatuses ?? const {}),
       absentStatuses = Set.unmodifiable(absentStatuses ?? const {}),
       objectKinds = Set.unmodifiable(objectKinds ?? const {});

  final Set<String> payerKinds;
  final Set<String> regimes;
  final Set<String> requiredStatuses;
  final Set<String> absentStatuses;
  final Set<String> objectKinds;
  final int? minAmountMinor;

  int get filledFieldCount =>
      (payerKinds.isNotEmpty ? 1 : 0) +
      (regimes.isNotEmpty ? 1 : 0) +
      (requiredStatuses.isNotEmpty ? 1 : 0) +
      (absentStatuses.isNotEmpty ? 1 : 0) +
      (objectKinds.isNotEmpty ? 1 : 0) +
      (minAmountMinor != null ? 1 : 0);

  bool matches(ResolveFacts facts) =>
      (payerKinds.isEmpty || payerKinds.contains(facts.payerKind)) &&
      (regimes.isEmpty || regimes.contains(facts.regime)) &&
      facts.statuses.containsAll(requiredStatuses) &&
      !facts.statuses.any(absentStatuses.contains) &&
      (objectKinds.isEmpty || objectKinds.contains(facts.objectKind)) &&
      (minAmountMinor == null || facts.amountMinor >= minAmountMinor!);

  List<Object?> get canonicalFields => [
    _sorted(payerKinds),
    _sorted(regimes),
    _sorted(requiredStatuses),
    _sorted(absentStatuses),
    _sorted(objectKinds),
    minAmountMinor,
  ];

  static List<String> _sorted(Set<String> values) => values.toList()..sort();
}

final class ResolveFacts {
  ResolveFacts({
    required this.payerKind,
    required this.regime,
    required this.objectKind,
    required this.amountMinor,
    Set<String>? statuses,
  }) : statuses = Set.unmodifiable(statuses ?? const {});

  final String payerKind;
  final String regime;
  final String objectKind;
  final int amountMinor;
  final Set<String> statuses;
}

abstract interface class RuleSource {
  List<TaxRule> load(String orgId, DateTime date);
}

/// The source is intentionally in memory: the benchmark measures the warm
/// line-resolution path, not a database driver or package import.
final class InMemoryRuleSource implements RuleSource {
  InMemoryRuleSource(this.rulesByOrg);

  final Map<String, List<TaxRule>> rulesByOrg;
  int loadCount = 0;

  @override
  List<TaxRule> load(String orgId, DateTime date) {
    loadCount++;
    return List.unmodifiable(
      (rulesByOrg[orgId] ?? const <TaxRule>[]).where((r) => r.activeOn(date)),
    );
  }
}

typedef CacheKey = (String, DateTime);

/// One org/date snapshot. Jurisdiction cascades are memoized inside it, while
/// line and payer facts are deliberately evaluated for each receipt line.
final class CandidateSet {
  CandidateSet(List<TaxRule> rules) {
    for (final rule in rules) {
      (_byKey[rule.ruleKey] ??= <TaxRule>[]).add(rule);
    }
  }

  final Map<String, List<TaxRule>> _byKey = {};
  final Map<(String, String, String), List<TaxRule>> _byZone = {};

  List<TaxRule> eligible(
    String ruleKey,
    String jurisdictionId,
    Set<String> specialZones,
  ) {
    final zones = specialZones.toList()..sort();
    final key = (ruleKey, jurisdictionId, jsonEncode(zones));
    return _byZone.putIfAbsent(key, () {
      final path = TaxRuleResolver._ancestors(jurisdictionId)
        ..addAll(specialZones);
      return List.unmodifiable(
        (_byKey[ruleKey] ?? const <TaxRule>[]).where(
          (rule) => path.contains(rule.jurisdictionId),
        ),
      );
    });
  }
}

/// Isolate-local LRU. A content apply invalidates all entries; packages are
/// rare and a targeted date-range eviction is outside this PoC.
final class RulesetCache {
  RulesetCache({this.capacity = 512}) : assert(capacity > 0);

  final int capacity;
  final LinkedHashMap<CacheKey, CandidateSet> _entries = LinkedHashMap();

  CandidateSet? get(CacheKey key) {
    final value = _entries.remove(key);
    if (value != null) _entries[key] = value;
    return value;
  }

  void put(CacheKey key, CandidateSet candidates) {
    _entries.remove(key);
    _entries[key] = candidates;
    if (_entries.length > capacity) _entries.remove(_entries.keys.first);
  }

  void invalidateByPackage(String contentPackageId) {
    if (contentPackageId.isEmpty) {
      throw ArgumentError.value(contentPackageId, 'contentPackageId');
    }
    invalidateAll();
  }

  void invalidateAll() => _entries.clear();
}

final class TaxResolveTieError implements Exception {
  TaxResolveTieError(
    this.ruleKey,
    this.candidateIds,
    this.score,
    this.priority,
  );

  final String ruleKey;
  final List<String> candidateIds;
  final int score;
  final int priority;

  @override
  String toString() =>
      'TaxResolveTieError($ruleKey, $candidateIds, $score, $priority)';
}

final class TaxRuleResolver {
  TaxRuleResolver({required this.source, required this.cache});

  final RuleSource source;
  final RulesetCache cache;

  /// Returns one winner for a rule family, or null when no rule applies.
  /// Applicability runs on every call, including cache hits.
  TaxRule? resolve({
    required String orgId,
    required DateTime date,
    required String ruleKey,
    required String jurisdictionId,
    required ResolveFacts facts,
    Set<String> specialZones = const {},
  }) {
    final taxDate = DateTime.utc(date.year, date.month, date.day);
    final key = (orgId, taxDate);
    var candidates = cache.get(key);
    if (candidates == null) {
      candidates = CandidateSet(source.load(orgId, taxDate));
      cache.put(key, candidates);
    }

    TaxRule? winner;
    var bestScore = -1;
    var bestPriority = -0x7fffffffffffffff;
    for (final rule in candidates.eligible(
      ruleKey,
      jurisdictionId,
      specialZones,
    )) {
      if (!rule.applicability.matches(facts)) {
        continue;
      }
      // Six modeled selector fields fit below the 100-point depth stride.
      final score =
          _depth(rule.jurisdictionId) * 100 +
          rule.applicability.filledFieldCount;
      if (score > bestScore ||
          (score == bestScore && rule.priority > bestPriority)) {
        winner = rule;
        bestScore = score;
        bestPriority = rule.priority;
      } else if (score == bestScore && rule.priority == bestPriority) {
        if (winner!.equivalenceBytes != rule.equivalenceBytes) {
          throw TaxResolveTieError(
            ruleKey,
            [winner.id, rule.id]..sort(),
            score,
            rule.priority,
          );
        }
        if (rule.id.compareTo(winner.id) < 0) winner = rule;
      }
    }
    return winner;
  }

  static Set<String> _ancestors(String path) {
    final parts = path.split('/');
    final result = <String>{};
    for (var i = 1; i <= parts.length; i++) {
      result.add(parts.take(i).join('/'));
    }
    return result;
  }

  static int _depth(String path) => path.split('/').length;
}
