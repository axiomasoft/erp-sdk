/// String-only monetary wire DTO (`0` double/float/num).
final class MoneyDto {
  const MoneyDto({
    required this.minor,
    required this.currency,
  });

  factory MoneyDto.fromJson(Map<String, Object?> json) {
    final Object? rawMinor = json['minor'];
    final Object? rawCurrency = json['currency'];
    return MoneyDto(
      minor: rawMinor is String ? rawMinor : '0',
      currency: rawCurrency is String ? rawCurrency : 'USD',
    );
  }

  /// Decimal integer string of minor units.
  final String minor;

  /// 3-letter ISO 4217 currency code.
  final String currency;

  Map<String, Object?> toJson() => <String, Object?>{
        'minor': minor,
        'currency': currency,
      };

  String formatDisplay() => '$minor $currency';
}
