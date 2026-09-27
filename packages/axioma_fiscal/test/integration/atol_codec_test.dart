import 'package:axioma_fiscal/axioma_fiscal.dart';
import 'package:axioma_fiscal/src/adapters/ru_ffd/drivers/atol/bindings.g.dart';
import 'package:axioma_fiscal/src/adapters/ru_ffd/drivers/atol/money_ffi.dart';
import 'package:axioma_utils/axioma_utils.dart';
import 'package:test/test.dart';

DriverReceipt receipt({
  bool marked = false,
  ReceiptKind kind = ReceiptKind.income,
}) {
  final part = PreparedFiscalPart(
    regimeCode: 'fixture-regime',
    totalMinor: 101,
    calculationIds: const ['00000000000000000000000001'],
    payload: {
      'currency': 'RUB',
      'kind': kind.name,
      'correction':
          kind == ReceiptKind.correction || kind == ReceiptKind.correctionReturn
          ? {
              'type': 'self',
              'baseName': 'Исправление',
              'baseNumber': 'basis-1',
              'baseDate': '2026-09-27',
            }
          : <String, Object?>{},
      'tags': {'1055': libfptr_taxation_type.LIBFPTR_TT_OSN.value},
      'items': [
        {
          'title': 'Тест',
          'unitPriceMinor': 101,
          'qtyNano': 1000000000,
          'totalMinor': 101,
          'taxAmountMinor': 0,
          'taxCode': libfptr_tax_type.LIBFPTR_TAX_NO.value,
          'tags': {
            '1212': 1,
            '1214': 4,
            '2108': 0,
            if (marked) '1163': 'unverified-mark',
          },
        },
      ],
      'payments': [
        {'kind': PayKind.electronic.name, 'amountMinor': 101},
      ],
      'customer': <String, Object?>{},
    },
  );
  return DriverReceipt(
    FiscalReceiptIdentity(
      operationKey: 'fixture-key',
      hash: sha256Hex(CanonicalJson.canonicalBytes(part.toJson())),
      kind: kind,
      totalMinor: 101,
      currency: 'RUB',
    ),
    part,
  );
}

void main() {
  test('resolved frozen facts survive the ATOL numeric wire boundary', () {
    final command = atolReceiptJson(
      receipt(),
      operatorName: 'Тестовый кассир',
      electronically: false,
    );
    expect(command['type'], 'sell');
    expect(atolResponseMinor(command['total']), 101);
    final item = (command['items']! as List).single as Map;
    expect(atolResponseMinor(item['price']), 101);
    expect(item['quantity'], 1);
    expect(item['paymentMethod'], '4');
    expect(item['tax'], {
      'type': libfptr_tax_type.LIBFPTR_TAX_NO.value.toString(),
      'sum': 0,
    });
    final payment = (command['payments']! as List).single as Map;
    expect(payment['type'], 'electronically');
    expect(atolResponseMinor(payment['sum']), 101);
    expect(
      atolReceiptJson(
        receipt(kind: ReceiptKind.incomeReturn),
        operatorName: 'Кассир',
        electronically: false,
      )['type'],
      'sellReturn',
    );
  });
  test(
    'correction and marking mapping preserve frozen identity',
    () {
      final marked = atolReceiptJson(
        receipt(marked: true),
        operatorName: 'Кассир',
        electronically: false,
      );
      expect(
        ((marked['items']! as List).single as Map)['imcParams'],
        isA<Map<Object?, Object?>>(),
      );
      final correction = atolReceiptJson(
        receipt(kind: ReceiptKind.correction),
        operatorName: 'Кассир',
        electronically: false,
      );
      expect(correction['type'], 'sellCorrection');
      expect(correction['correctionBaseDate'], '2026-09-27');
      final original = receipt();
      final changed = DriverReceipt(
        const FiscalReceiptIdentity(
          operationKey: 'fixture-key',
          hash: 'changed',
          kind: ReceiptKind.income,
          totalMinor: 101,
          currency: 'RUB',
        ),
        original.part,
      );
      expect(
        () => atolReceiptJson(
          changed,
          operatorName: 'Кассир',
          electronically: false,
        ),
        throwsArgumentError,
      );
      expect(() => atolResponseMinor('1.01'), throwsArgumentError);
    },
  );
  test(
    'incomplete correction and fractional marking fail before submission',
    () {
      void refused(
        DriverReceipt original,
        Map<String, Object?> payload,
        Matcher error,
      ) {
        final part = PreparedFiscalPart(
          regimeCode: original.part.regimeCode,
          totalMinor: original.part.totalMinor,
          payload: payload,
          calculationIds: original.part.calculationIds,
        );
        final changed = DriverReceipt(
          FiscalReceiptIdentity(
            operationKey: original.identity.operationKey,
            hash: sha256Hex(CanonicalJson.canonicalBytes(part.toJson())),
            kind: original.identity.kind,
            totalMinor: part.totalMinor,
            currency: 'RUB',
          ),
          part,
        );
        expect(
          () => atolReceiptJson(
            changed,
            operatorName: 'Fixture',
            electronically: false,
          ),
          error,
        );
      }

      final correction = receipt(kind: ReceiptKind.correction);
      refused(correction, {
        ...correction.part.payload,
        'correction': {'type': 'self'},
      }, throwsArgumentError);
      final marked = receipt(marked: true);
      final payload = marked.part.payload;
      ((payload['items']! as List).single as Map)['qtyNano'] = 500000000;
      refused(marked, payload, throwsUnsupportedError);
    },
  );
}
