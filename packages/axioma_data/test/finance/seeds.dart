import 'package:axioma_data/axioma_data.dart';
import '../support/harness.dart';
import '../tax_content/support.dart';

Future<void> seedFx(Fixture f) async {
  for (final (code, exp) in [('AAA', 0), ('BBB', 3)]) {
    await insertSeed(
      f,
      SchemaSeed('ref_currency', {
        'id': code,
        'created_at': 0,
        'code': code,
        'numeric_code': code,
        'minor_exponent': exp,
        'rounding_mode_amount': 'halfEven',
        'rounding_mode_price': 'halfEven',
        'override_source': null,
      }),
    );
    await insertSeed(
      f,
      SchemaSeed('ref_exchange_rate', {
        'id': 'rate-$code',
        'created_at': 0,
        'currency_from': code,
        'currency_to': 'RUB',
        'rate_type': 'spot',
        'rate_date': DateTime.utc(2026, 1, 5).millisecondsSinceEpoch,
        'source': 'fixture',
        'rate_nano': 2000000000,
        'method': 'direct',
      }),
    );
  }
}
