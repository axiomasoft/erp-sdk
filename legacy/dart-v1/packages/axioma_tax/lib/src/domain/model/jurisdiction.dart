/// Immutable temporal jurisdiction version selected by the read repository.
final class Jurisdiction {
  /// Creates a path-qualified jurisdiction.
  Jurisdiction({
    required this.id,
    required this.path,
    required this.kind,
    this.parentId,
  }) {
    if (id.isEmpty || path.isEmpty || path.split('/').any((p) => p.isEmpty)) {
      throw ArgumentError('Invalid jurisdiction path');
    }
  }

  /// Version identity referenced by rules.
  final String id;

  /// Parent version, if any.
  final String? parentId;

  /// Materialized content path.
  final String path;

  /// Content classification, including special_zone.
  final String kind;

  /// Hierarchy depth dominates selector specificity.
  int get depth => path.split('/').length;
}

/// Index over the selected temporal jurisdiction slice.
final class JurisdictionIndex {
  /// Rejects duplicate version identities.
  JurisdictionIndex(Iterable<Jurisdiction> jurisdictions) {
    for (final j in jurisdictions) {
      if (_values.containsKey(j.id)) {
        throw ArgumentError('Duplicate jurisdiction');
      }
      _values[j.id] = j;
    }
  }
  final _values = <String, Jurisdiction>{};

  /// Requires a known jurisdiction; missing content never reduces specificity.
  Jurisdiction get(String id) =>
      _values[id] ?? (throw StateError('Unknown jurisdiction $id'));

  /// Depth of a referenced version.
  int depthOf(String id) => get(id).depth;

  /// Includes all path prefixes plus explicitly supplied organization zones.
  Set<String> cascade(String id, Iterable<String> specialZoneIds) {
    final path = get(id).path;
    final result = {
      for (final j in _values.values)
        if (j.kind != 'special_zone' &&
            (path == j.path || path.startsWith('${j.path}/')))
          j.id,
    };
    for (final zone in specialZoneIds) {
      if (get(zone).kind != 'special_zone') {
        throw ArgumentError('Not a special zone');
      }
      result.add(zone);
    }
    return Set.unmodifiable(result);
  }
}
