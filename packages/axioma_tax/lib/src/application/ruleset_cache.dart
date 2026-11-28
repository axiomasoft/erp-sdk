import 'package:axioma_tax/src/domain/model/activity_set.dart';
import 'package:axioma_tax/src/domain/model/jurisdiction.dart';
import 'package:axioma_tax/src/domain/model/tax_rule.dart';
import 'package:axioma_utils/axioma_utils.dart';
import 'package:meta/meta.dart';

/// Org/date lookup slot; CandidateSet verifies the complete selection input.
@immutable
final class CacheKey {
  /// Constructs a value-based key.
  const CacheKey({required this.orgId, required this.date});

  /// Organization partition.
  final String orgId;

  /// Document date.
  final BusinessDate date;
  @override
  bool operator ==(Object other) =>
      other is CacheKey && orgId == other.orgId && date == other.date;
  @override
  int get hashCode => Object.hash(orgId, date);
}

/// A temporal parameter resolved from content, retaining units and provenance.
final class TaxParameter {
  /// Exactly one scalar representation is required.
  TaxParameter({
    required this.id,
    required this.key,
    required this.year,
    required this.legalSourceId,
    this.valueMinor,
    this.valueNano,
  }) {
    if (id.isEmpty ||
        key.isEmpty ||
        legalSourceId.isEmpty ||
        (valueMinor == null) == (valueNano == null)) {
      throw ArgumentError('Invalid content parameter');
    }
  }

  /// Parameter version identity.
  final String id;

  /// Content key.
  final String key;

  /// Year selected by the rule's date basis.
  final int year;

  /// Required legal anchor.
  final String legalSourceId;

  /// Amount/boundary, if the parameter is denominated in minor units.
  final int? valueMinor;

  /// Multiplier, if the parameter is in nano units.
  final int? valueNano;

  /// The sole supplied scalar value.
  int get value => valueMinor ?? valueNano!;
}

/// Immutable, consistent candidate snapshot before line-specific predicates.
final class CandidateSet {
  /// Freezes all data needed after the candidate read.
  CandidateSet({
    required this.fingerprint,
    required this.knowledgeAt,
    required Iterable<TaxRule> rules,
    required this.jurisdictions,
    required Map<String, Map<String, ActivitySet>> activitySets,
    required Map<int, Map<String, TaxParameter>> parameters,
  }) : rules = List.unmodifiable(rules),
       activitySets = Map.unmodifiable(
         activitySets.map(
           (k, v) => MapEntry(k, Map<String, ActivitySet>.unmodifiable(v)),
         ),
       ),
       parameters = Map.unmodifiable(
         parameters.map(
           (k, v) => MapEntry(k, Map<String, TaxParameter>.unmodifiable(v)),
         ),
       );

  /// Canonical selection inputs including every basis date and jurisdiction.
  final String fingerprint;

  /// Knowledge timestamp belonging to this snapshot.
  final DateTime knowledgeAt;

  /// Valid-time/jurisdiction candidates; applicability has not been evaluated.
  final List<TaxRule> rules;

  /// Selected jurisdiction versions.
  final JurisdictionIndex jurisdictions;

  /// Activity sets indexed by valid date then business key.
  final Map<String, Map<String, ActivitySet>> activitySets;

  /// Coefficients indexed by tax year and parameter key.
  final Map<int, Map<String, TaxParameter>> parameters;
}

/// Candidate cache with explicit invalidation epoch; no result caching.
abstract interface class RulesetCache {
  /// Monotonically increasing invalidation counter.
  int get generation;

  /// Returns a cached selection slot, updating its recency.
  CandidateSet? get(CacheKey key);

  /// Stores a slot only when the loading epoch remains current.
  void put(CacheKey key, CandidateSet set, {required int generation});

  /// Package application invalidates every date, including retroactive dates.
  void invalidateByPackage(String contentPackageId);

  /// Clears all candidate selections.
  void invalidateAll();
}

/// Isolate-local bounded LRU.
final class LruRulesetCache implements RulesetCache {
  /// Requires a positive capacity.
  LruRulesetCache({this.capacity = 512}) {
    if (capacity < 1) throw ArgumentError.value(capacity, 'capacity');
  }

  /// Maximum org/date slots.
  final int capacity;
  final _entries = <CacheKey, CandidateSet>{};
  int _generation = 0;
  @override
  int get generation => _generation;
  @override
  CandidateSet? get(CacheKey key) {
    final value = _entries.remove(key);
    if (value != null) _entries[key] = value;
    return value;
  }

  @override
  void put(CacheKey key, CandidateSet set, {required int generation}) {
    if (generation != _generation) return;
    _entries.remove(key);
    _entries[key] = set;
    while (_entries.length > capacity) {
      _entries.remove(_entries.keys.first);
    }
  }

  @override
  void invalidateByPackage(String contentPackageId) {
    if (contentPackageId.isEmpty) {
      throw ArgumentError('Missing content package');
    }
    invalidateAll();
  }

  @override
  void invalidateAll() {
    _generation++;
    _entries.clear();
  }
}
