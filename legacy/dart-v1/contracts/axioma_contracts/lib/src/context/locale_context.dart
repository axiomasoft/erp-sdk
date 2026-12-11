import 'package:meta/meta.dart';

/// Session locale and jurisdiction selection.
@immutable
final class LocaleContext {
  /// Creates a locale value using BCP-47 and ISO country identifiers.
  const LocaleContext({
    required this.uiLanguage,
    required this.formatLocale,
    required this.jurisdiction,
  });

  /// Language used for product strings.
  final String uiLanguage;

  /// Locale used for dates and numbers.
  final String formatLocale;

  /// ISO 3166-1 alpha-2 regulatory jurisdiction.
  final String jurisdiction;

  /// Returns a copy with the selected values replaced.
  LocaleContext copyWith({
    String? uiLanguage,
    String? formatLocale,
    String? jurisdiction,
  }) => LocaleContext(
    uiLanguage: uiLanguage ?? this.uiLanguage,
    formatLocale: formatLocale ?? this.formatLocale,
    jurisdiction: jurisdiction ?? this.jurisdiction,
  );

  @override
  bool operator ==(Object other) =>
      other is LocaleContext &&
      other.uiLanguage == uiLanguage &&
      other.formatLocale == formatLocale &&
      other.jurisdiction == jurisdiction;

  @override
  int get hashCode => Object.hash(uiLanguage, formatLocale, jurisdiction);

  @override
  String toString() =>
      'LocaleContext($uiLanguage, $formatLocale, $jurisdiction)';
}
