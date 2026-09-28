import 'dart:convert';

import 'package:axioma_contracts/axioma_contracts.dart';
import 'package:axioma_regcontent/axioma_regcontent.dart';
import 'package:axioma_utils/axioma_utils.dart';

void main() {
  final maximum = int.parse('9223372036854775807');
  final next = maximum + 1;
  Object? overflow;
  try {
    Money(maximum, 'RUB') + const Money(1, 'RUB');
  } on MoneyOverflowError catch (error) {
    overflow = error.value.toString();
  }
  var surrogateRejected = false;
  var collision = false;
  try {
    collision = base64Encode(utf8.encode(tufCanonical('\ud800'))) ==
        base64Encode(utf8.encode(tufCanonical('\ufffd')));
  } on FormatException {
    surrogateRejected = true;
  }
  print(jsonEncode({
    'nativeMaximumPlusOne': next,
    'moneyOverflowExactValue': overflow,
    'maximumBigIntValidInt': BigInt.from(maximum).isValidInt,
    'maximumPlusOneBigIntValidInt':
        (BigInt.from(maximum) + BigInt.one).isValidInt,
    'tufUnpairedSurrogateRejected': surrogateRejected,
    'tufSignatureByteCollision': collision,
    'canonicalJsonLineSeparatorRaw':
        CanonicalJson.canonicalize('\u2028') == '"\u2028"',
  }));
  if (next != -0x8000000000000000 ||
      overflow != '9223372036854775808' ||
      (BigInt.from(maximum) + BigInt.one).isValidInt) {
    throw StateError('Money G-1 reproduction disagrees with native int64');
  }
}
