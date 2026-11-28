@Tags(['property'])
library;

import 'dart:math';

import 'package:axioma_utils/axioma_utils.dart';
import 'package:test/test.dart';

import '../../../../tool/test/property_seed.dart';
import '../support/fixture.dart';

void main() {
  final seed = propertyTestSeed(710017);
  test(
    'allocated journal amounts survive both dialects (seed $seed)',
    () async {
      final sqlite = await _postAllocations(postgres: false, seed: seed);
      final pg = await _postAllocations(postgres: true, seed: seed);
      expect(pg, sqlite);
    },
  );
}

Future<List<List<(PostingSide, Money, int)>>> _postAllocations({
  required bool postgres,
  required int seed,
}) async {
  final fixture = await FinanceFixture.open(postgres: postgres);
  try {
    final ledger = Ledger(context: fixture.context);
    final credit = await fixture.account('funding');
    final debits = [
      for (var i = 0; i < 3; i++) await fixture.account('recipient-$i'),
    ];
    final results = <List<(PostingSide, Money, int)>>[];
    final random = Random(seed);
    for (var trial = 0; trial < 32; trial++) {
      final total = Money(
        trial == 0
            ? int.parse('9007199254740993')
            : random.nextInt(1000000) + 100,
        'RUB',
      );
      final parts = total.allocate([
        for (final _ in debits) random.nextInt(9) + 1,
      ]);
      final request = PostRequest(
        occurredOn: const BusinessDate(2026, 1, 5),
        description: 'Split funding',
        origin: 'manual',
        idempotencyKey: 'split-$trial',
        legs: [
          for (final (i, amount) in parts.indexed)
            PostLeg(
              accountId: debits[i],
              side: PostingSide.debit,
              amount: amount,
            ),
          PostLeg(accountId: credit, side: PostingSide.credit, amount: total),
        ],
      );
      final posted = (await ledger.post(request)).getOrThrow();
      final entry = JournalEntry.fromStored(
        (await fixture.storage.entry(posted.id.toString()))!,
      );
      final actual = [
        for (final line in entry.lines)
          (line.side, line.amount, line.baseAmountMinor),
      ];
      expect(actual, [
        for (final part in parts) (PostingSide.debit, part, part.amountMinor),
        (PostingSide.credit, total, total.amountMinor),
      ], reason: 'seed=$seed trial=$trial');
      results.add(actual);
    }
    return results;
  } finally {
    await fixture.close();
  }
}
