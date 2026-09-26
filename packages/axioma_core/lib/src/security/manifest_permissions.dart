/// Validated ability declarations contributed by one module manifest.
final class ManifestPermissions {
  ManifestPermissions._(this._abilities);

  /// Validates and freezes declared ability keys.
  factory ManifestPermissions.fromAbilities(Iterable<String> abilities) {
    final values = <String>{};
    for (final ability in abilities) {
      if (!RegExp(r'^[a-z][a-z0-9_]*(\.[a-z][a-z0-9_]*)+$').hasMatch(ability)) {
        throw FormatException('Invalid manifest ability', ability);
      }
      if (!values.add(ability)) {
        throw FormatException('Duplicate manifest ability', ability);
      }
    }
    return ManifestPermissions._(Set.unmodifiable(values));
  }

  final Set<String> _abilities;

  /// Whether the module declared [ability].
  bool allows(String ability) => _abilities.contains(ability);

  /// Read-only declared ability set.
  Set<String> get abilities => _abilities;
}
