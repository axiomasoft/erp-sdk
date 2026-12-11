import 'dart:convert';

import 'package:axioma_fiscal/src/adapters/ru_ffd/drivers/atol/bindings.g.dart';
import 'package:axioma_fiscal/src/domain/fiscal.dart';
import 'package:axioma_utils/axioma_utils.dart';

// Canon M2.3 §6.2: this file is the sole ATOL floating-point wire boundary.
// No tax selection or business arithmetic occurs on floating-point values.
// ignore: axioma_no_double_money
double _rubles(int minor) {
  if (minor < 0 || minor > 100000000000) {
    throw ArgumentError('Amount outside the reviewed ATOL wire range');
  }
  return minor / 100.0;
}

// The quantity's fixed-point nano value is converted only at the vendor wire.
// ignore: axioma_no_double_money
double _quantity(int nano) {
  if (nano <= 0 || nano > 1000000000000000) {
    throw ArgumentError('Quantity outside the reviewed ATOL wire range');
  }
  return nano / 1000000000.0;
}

/// ATOL wire comparison only; domain amounts remain integer minor units.
int atolResponseMinor(Object? value) {
  if (value is! num || !value.isFinite || value < 0 || value > 1000000000) {
    throw ArgumentError('Invalid ATOL response amount');
  }
  return (value * 100).round();
}

/// Converts frozen resolver-backed facts to the vendor's documented JSON.
/// Unsupported country cases are rejected before any native submission.
Map<String, Object?> atolReceiptJson(
  DriverReceipt receipt, {
  required String operatorName,
  required bool electronically,
  String? operatorTaxId,
}) {
  final part = receipt.part;
  final identity = receipt.identity;
  final payload = part.payload;
  if (identity.currency != 'RUB' ||
      payload['currency'] != 'RUB' ||
      identity.totalMinor != part.totalMinor ||
      identity.hash != sha256Hex(CanonicalJson.canonicalBytes(part.toJson())) ||
      payload['kind'] != identity.kind.name) {
    throw ArgumentError('ATOL receipt identity/country case mismatch');
  }
  final type = switch (identity.kind) {
    ReceiptKind.income => 'sell',
    ReceiptKind.incomeReturn => 'sellReturn',
    ReceiptKind.correction => 'sellCorrection',
    ReceiptKind.correctionReturn => 'sellReturnCorrection',
  };
  final correction = payload['correction'];
  final isCorrection =
      identity.kind == ReceiptKind.correction ||
      identity.kind == ReceiptKind.correctionReturn;
  final correctionFields = <String, Object?>{};
  if (isCorrection) {
    if (correction is! Map ||
        correction.keys.any(
          (key) => !const {
            'type',
            'baseName',
            'baseNumber',
            'baseDate',
          }.contains(key),
        ) ||
        !const {'self', 'instruction'}.contains(correction['type']) ||
        correction['baseName'] is! String ||
        (correction['baseName']! as String).isEmpty ||
        correction['baseNumber'] is! String ||
        (correction['baseNumber']! as String).isEmpty ||
        correction['baseDate'] is! String) {
      throw ArgumentError('Incomplete reviewed correction basis');
    }
    final date = BusinessDate.parse(correction['baseDate']! as String);
    correctionFields.addAll({
      'correctionType': correction['type'],
      'correctionBaseName': correction['baseName'],
      'correctionBaseNumber': correction['baseNumber'],
      'correctionBaseDate': date.toString(),
    });
  } else if (correction != null &&
      (correction is! Map || correction.isNotEmpty)) {
    throw ArgumentError('Unexpected correction basis');
  }
  final tags = payload['tags']! as Map;
  final regime = tags['1055']! as int;
  final taxation = <int, String>{
    libfptr_taxation_type.LIBFPTR_TT_OSN.value: 'osn',
    libfptr_taxation_type.LIBFPTR_TT_USN_INCOME.value: 'usnIncome',
    libfptr_taxation_type.LIBFPTR_TT_USN_INCOME_OUTCOME.value:
        'usnIncomeOutcome',
    libfptr_taxation_type.LIBFPTR_TT_ESN.value: 'esn',
    libfptr_taxation_type.LIBFPTR_TT_PATENT.value: 'patent',
  }[regime];
  if (taxation == null) throw ArgumentError('Unmapped ATOL regime');
  final items = <Map<String, Object?>>[];
  var total = 0;
  for (final value in payload['items']! as List) {
    final line = value as Map;
    final tags = line['tags']! as Map;
    if (tags.keys.any(
      (key) => !const {'1212', '1214', '2108', '1163'}.contains(key),
    )) {
      throw UnsupportedError('ATOL extended item requires review');
    }
    final tax = line['taxCode']! as int;
    libfptr_tax_type.fromValue(tax);
    total += line['totalMinor']! as int;
    items.add({
      'type': 'position',
      'name': line['title'],
      'price': _rubles(line['unitPriceMinor']! as int),
      'quantity': _quantity(line['qtyNano']! as int),
      'amount': _rubles(line['totalMinor']! as int),
      'tax': {
        'type': tax.toString(),
        'sum': _rubles(line['taxAmountMinor']! as int),
      },
      'paymentObject': tags['1212'].toString(),
      'paymentMethod': tags['1214'].toString(),
      'measurementUnit': tags['2108'],
      if (tags['1163'] != null)
        'imcParams': _markingParams(line, identity.kind),
    });
  }
  final payments = <Map<String, Object?>>[];
  var paid = 0;
  for (final value in payload['payments']! as List) {
    final payment = value as Map;
    final kind = PayKind.values.byName(payment['kind']! as String);
    final amount = payment['amountMinor']! as int;
    paid += amount;
    payments.add({
      'type': kind == PayKind.electronic ? 'electronically' : kind.name,
      'sum': _rubles(amount),
    });
  }
  if (items.isEmpty || paid != part.totalMinor || total != part.totalMinor) {
    throw ArgumentError('Unbalanced ATOL wire receipt');
  }
  final customer = payload['customer'];
  if (customer is! Map ||
      customer.keys.any(
        (key) => !const {'emailOrPhone', 'vatin', 'name'}.contains(key),
      )) {
    throw UnsupportedError('ATOL customer case requires review');
  }
  return {
    'type': type,
    ...correctionFields,
    'operator': {
      'name': operatorName,
      'vatin': ?operatorTaxId,
    },
    'electronically': electronically,
    // Physical shift readiness is checked separately before this submission.
    'ignoreNonFiscalPrintErrors': false,
    'taxationType': taxation,
    'items': items,
    'payments': payments,
    'total': _rubles(part.totalMinor),
    if (customer.isNotEmpty) 'clientInfo': Map<String, Object?>.from(customer),
  };
}

Map<String, Object?> _markingParams(
  Map<Object?, Object?> line,
  ReceiptKind kind,
) {
  final tags = line['tags']! as Map;
  final code = tags['1163'];
  if (code is! String ||
      code.isEmpty ||
      code.length > 4096 ||
      line['qtyNano'] != 1000000000 ||
      tags['2108'] != libfptr_item_units.LIBFPTR_IU_PIECE.value) {
    throw UnsupportedError(
      'Fractional marked goods require a reviewed profile',
    );
  }
  return {
    'imc': base64Encode(utf8.encode(code)),
    'imcType': 'auto',
    'itemEstimatedStatus':
        kind == ReceiptKind.incomeReturn || kind == ReceiptKind.correctionReturn
        ? 'itemDryReturn'
        : 'itemDryForSale',
    'imcModeProcessing': 0,
    'itemQuantity': _quantity(line['qtyNano']! as int),
    'itemUnits': 'piece',
  };
}

/// Context-bound marking request for whole piece goods, with no inferred proof.
Map<String, Object?> atolMarkingJson(DriverReceipt receipt) {
  final parameters = <Map<String, Object?>>[];
  for (final value in receipt.part.payload['items']! as List) {
    final line = value as Map;
    if ((line['tags']! as Map)['1163'] != null) {
      parameters.add(_markingParams(line, receipt.identity.kind));
    }
  }
  return {
    'type': 'validateMarks',
    'waitForResult': true,
    'timeout': 10000,
    'params': parameters,
  };
}
