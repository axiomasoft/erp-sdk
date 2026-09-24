import 'package:kiri_check/kiri_check.dart';
import 'package:sp5_reversal/reversal.dart';
import 'package:test/test.dart';

void main() {
  test('old account version remains bound after a newer version appears', () {
    const original = JournalEntry(
      id: 'entry-1',
      orgId: 'org-1',
      lines: [
        JournalLine(
          side: Side.debit,
          accountVersionId: 'account-v1',
          taxCalculationId: 'tax-v1',
          baseAmountMinor: 500,
        ),
        JournalLine(
          side: Side.credit,
          accountVersionId: 'offset-v1',
          baseAmountMinor: 500,
        ),
      ],
    );
    final reversed = Reversal.of(original, id: 'entry-2');
    expect(reversed.reversalOfId, original.id);
    expect(reversed.lines.first.accountVersionId, 'account-v1');
    expect(reversed.lines.first.taxCalculationId, 'tax-v1');
    expect(contributions([original, reversed]).values, everyElement(0));
  });

  property('entry and reversal cancel on every version/dimension granule', () {
    forAll(
      list(integer(min: 1, max: 1000000000), minLength: 1, maxLength: 30),
      (amounts) {
        final lines = <JournalLine>[];
        for (var i = 0; i < amounts.length; i++) {
          lines
            ..add(
              JournalLine(
                side: Side.debit,
                accountVersionId: 'account-v${i % 4}',
                taxCalculationId: 'tax-v${i % 3}',
                articleId: 'article-${i % 2}',
                baseAmountMinor: amounts[i],
              ),
            )
            ..add(
              JournalLine(
                side: Side.credit,
                accountVersionId: 'offset-v${i % 5}',
                baseAmountMinor: amounts[i],
              ),
            );
        }
        final original = JournalEntry(id: 'o', orgId: 'org', lines: lines);
        final reversed = Reversal.of(original, id: 'r');
        expect(reversed.lines.length, original.lines.length);
        for (var i = 0; i < original.lines.length; i++) {
          final a = original.lines[i];
          final b = reversed.lines[i];
          expect(b.side, isNot(a.side));
          expect(b.accountVersionId, a.accountVersionId);
          expect(b.taxCalculationId, a.taxCalculationId);
          expect(b.baseAmountMinor, a.baseAmountMinor);
        }
        expect(contributions([original, reversed]).values, everyElement(0));
      },
      seed: 240925,
      maxExamples: 200,
    );
  });
}
