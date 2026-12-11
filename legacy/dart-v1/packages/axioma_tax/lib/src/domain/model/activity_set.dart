/// A classification code is meaningful only within its scheme.
final class IndustryCode {
  /// Constructs a scheme-qualified code.
  const IndustryCode({required this.scheme, required this.code});

  /// Content-defined classification scheme.
  final String scheme;

  /// Code in that scheme.
  final String code;
}

/// A scheme-qualified prefix from an activity-set version.
final class ActivitySetItem {
  /// Constructs a prefix selector.
  const ActivitySetItem({required this.scheme, required this.codePrefix});

  /// Classification scheme identity.
  final String scheme;

  /// Whole-segment prefix, optionally ending with a dot.
  final String codePrefix;

  /// Prevents 10.1 from matching 10.11, and never crosses schemes.
  bool matches(IndustryCode value) =>
      scheme == value.scheme &&
      codePrefix.isNotEmpty &&
      (value.code == codePrefix ||
          (value.code.startsWith(codePrefix) &&
              (codePrefix.endsWith('.') ||
                  value.code.substring(codePrefix.length).startsWith('.'))));
}

/// Immutable, independently versioned content set.
final class ActivitySet {
  /// Freezes version children.
  ActivitySet({
    required this.id,
    required this.setKey,
    required Iterable<ActivitySetItem> items,
  }) : items = List.unmodifiable(items);

  /// Version identity.
  final String id;

  /// Stable business key.
  final String setKey;

  /// Scheme-qualified prefixes.
  final List<ActivitySetItem> items;

  /// Whether any supplied activity matches a prefix in the same scheme.
  bool matches(Iterable<IndustryCode> codes) =>
      codes.any((c) => items.any((i) => i.matches(c)));
}
