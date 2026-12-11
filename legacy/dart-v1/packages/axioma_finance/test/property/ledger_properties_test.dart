@Tags(['property'])
library;

import 'package:axioma_utils/axioma_utils.dart';
import 'package:kiri_check/kiri_check.dart';
import 'package:test/test.dart';

import '../../../../tool/test/property_seed.dart';
import '../../../axioma_data/test/finance/seeds.dart';
import '../support/fixture.dart';

void main() {
  final seed = propertyTestSeed(710017);
  for (final pg in [false, true]) {
    for (final name in [
      'PT-14 functional multi-currency balance',
      'PT-15 reversal frozen version grain',
    ]) {
      property(
        '${pg ? "PostgreSQL" : "SQLite"} $name: 500 cases seed $seed',
        () async {
          final f = await FinanceFixture.open(postgres: pg);
          addTearDown(f.close);
          await seedFx(f.raw);
          final a = await f.account('a', currency: 'AAA');
          final b = await f.account('b', currency: 'BBB');
          final ledger = Ledger(
            context: f.context,
            fxPolicy: const FxPolicy(
              rateType: 'spot',
              source: 'fixture',
              rounding: RoundingMode.halfEven,
            ),
          );
          var caseIndex = 0;
          forAll(
            integer(min: 1, max: 10000000),
            (n) async {
              final i = ++caseIndex;
              final request = PostRequest(
                occurredOn: const BusinessDate(2026, 1, 5),
                description: 'generated',
                origin: 'manual',
                idempotencyKey: '$name-$i',
                legs: [
                  PostLeg(
                    accountId: a,
                    side: PostingSide.debit,
                    amount: Money(n, 'AAA'),
                  ),
                  PostLeg(
                    accountId: b,
                    side: PostingSide.credit,
                    amount: Money(n * 1000, 'BBB'),
                  ),
                ],
              );
              final posted = (await ledger.post(request)).getOrThrow();
              expect(
                posted.lines[0].baseAmountMinor,
                posted.lines[1].baseAmountMinor,
              );
              expect(posted.lines[0].baseAmountMinor, n * 200);
              expect(
                posted.lines[0].amount.amountMinor,
                isNot(posted.lines[1].amount.amountMinor),
              );
              final original = (await f.storage.accountVersion(
                a.toString(),
                '2026-01-05',
              ))!;
              if (name.startsWith('PT-15')) {
                await f.accounts.versions.supersede(
                  AccountVersion({...original, 'name_i18n': '{"case":$i}'}),
                  supersedes: [original['id']! as String],
                );
              }
              final reversed = (await ledger.reverse(
                ReverseRequest(
                  originalId: posted.id,
                  occurredOn: const BusinessDate(2026, 2, 1),
                  idempotencyKey: 'undo-$name-$i',
                  description: 'reverse',
                ),
              )).getOrThrow();
              for (var k = 0; k < posted.lines.length; k++) {
                expect(
                  reversed.lines[k].accountVersionId,
                  posted.lines[k].accountVersionId,
                );
                expect(
                  reversed.lines[k].baseAmountMinor,
                  posted.lines[k].baseAmountMinor,
                );
                expect(
                  reversed.lines[k].exchangeRateId,
                  posted.lines[k].exchangeRateId,
                );
                expect(reversed.lines[k].side, posted.lines[k].side.reversed);
              }
              if (i == 500) {
                await f.balance.rebuild();
                expect(
                  (await f.balance.read()).map((r) => r['balance_minor']),
                  everyElement(0),
                );
                expect(
                  (await f.balance.read()).map((r) => r['base_balance_minor']),
                  everyElement(0),
                );
                expect((await ledger.payer.rebuild()).watermark, 1000);
              }
            },
            seed: seed,
            maxExamples: 500,
            shrinkingPolicy: ShrinkingPolicy.full,
          );
        },
      );
    }
  }
}
