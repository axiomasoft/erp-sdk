@Timeout(Duration(minutes: 4))
library;

import 'package:axioma_contracts/axioma_contracts.dart';
import 'package:axioma_data/axioma_data.dart';
import 'package:axioma_finance/axioma_ledger.dart' as ledger_barrel;
import 'package:kiri_check/kiri_check.dart';
import 'package:test/test.dart';

import '../../../../tool/test/property_seed.dart';
import '../../../axioma_data/test/support/harness.dart' as data;
import '../support/fixture.dart';

Future<String> _seedParty(
  FinanceFixture f,
  String name, {
  required bool postgres,
}) async {
  final partyId = f.ids.next().toString();
  final escaped = name.replaceAll("'", "''");
  final sortKey = escaped.toLowerCase();
  final createdAt = f.clock.nowUtc().microsecondsSinceEpoch;
  final activeLit = postgres ? 'TRUE' : '1';
  await f.raw.raw(
    'INSERT INTO party_party '
    '(id, created_at, org_id, kind, name, name_sort_key, ext, is_active) '
    "VALUES ('$partyId', $createdAt, '${data.orgA.value}', 'legal', "
    "'$escaped', '$sortKey', '{}', $activeLit)",
    null,
  );
  return partyId;
}

void _assertDualBalance(
  PostedEntry entry,
  Map<String, String> accountClassByVersionId,
) {
  var balDr = BigInt.zero;
  var balCr = BigInt.zero;
  var offDr = BigInt.zero;
  var offCr = BigInt.zero;
  for (final line in entry.lines) {
    final cls =
        accountClassByVersionId[line.accountVersionId.toString()] ?? 'balance';
    final base = BigInt.from(line.baseAmountMinor);
    if (line.side == PostingSide.debit) {
      if (cls == 'off_balance') {
        offDr += base;
      } else {
        balDr += base;
      }
    } else {
      if (cls == 'off_balance') {
        offCr += base;
      } else {
        balCr += base;
      }
    }
  }
  expect(balDr - balCr, BigInt.zero, reason: 'I1a balance invariant');
  expect(offDr - offCr, BigInt.zero, reason: 'I1b off-balance invariant');
}

void main() {
  final seed = propertyTestSeed(903017);

  group('FxRevaluation 5 modes without floating point', () {
    const engine = FxRevaluation();

    test(
      'evaluates all 5 modes across unit_scale = 1, 10, 100 including '
      'negative liabilities, contractDriven VAT preservation, and zero '
      'revaluation on nonMonetaryHistorical advances',
      () {
        // 1. monetarySpot (unit_scale = 1): +100.00 FCY @ 92.50 = 9250.00
        final spotAsset = engine.evaluateLot(
          const FxRevalLot(
            lotId: 'spot-asset-s1',
            mode: FxRevalMode.monetarySpot,
            foreignBalanceMinor: 10000,
            currentBuBaseMinor: 900000,
            currentNuBaseMinor: 900000,
            rateNano: 92500000000,
          ),
        );
        expect(spotAsset.targetBuBaseMinor, 925000);
        expect(spotAsset.buDeltaMinor, 25000);
        expect(spotAsset.nuDeltaMinor, 25000);
        expect(spotAsset.deferredNuDeltaMinor, 0);
        expect(spotAsset.taxDiffCode, isNull);

        // 2. monetarySpot negative liability (unit_scale = 100):
        // -20000 minor (-200.00 FCY) @ 65.00 per 100 FCY => -13000 minor.
        final spotLiab = engine.evaluateLot(
          const FxRevalLot(
            lotId: 'spot-liab-s100',
            mode: FxRevalMode.monetarySpot,
            foreignBalanceMinor: -20000,
            currentBuBaseMinor: -12000,
            currentNuBaseMinor: -12000,
            rateNano: 65000000000,
            unitScale: 100,
          ),
        );
        expect(spotLiab.targetBuBaseMinor, -13000);
        expect(spotLiab.buDeltaMinor, -1000);
        expect(spotLiab.nuDeltaMinor, -1000);

        // 3. monetaryDeferredTax: reporting date defers NU, settlement realizes
        // proportional NU.
        final defReport = engine.evaluateLot(
          const FxRevalLot(
            lotId: 'def-rep-s1',
            mode: FxRevalMode.monetaryDeferredTax,
            foreignBalanceMinor: 10000,
            currentBuBaseMinor: 900000,
            currentNuBaseMinor: 900000,
            rateNano: 95000000000,
          ),
        );
        expect(defReport.targetBuBaseMinor, 950000);
        expect(defReport.buDeltaMinor, 50000);
        expect(defReport.nuDeltaMinor, 0);
        expect(defReport.deferredNuDeltaMinor, 50000);
        expect(defReport.taxDiffCode, 'TEMP_CARRYING_DIFF');

        // Partial settlement of 40.00 FCY out of 100.00 FCY @ 96.00:
        // settledAtPayRate = 384000, historical NU slice = 360000 -> +24000 NU.
        final defSettle = engine.evaluateLot(
          const FxRevalLot(
            lotId: 'def-settle-s1',
            mode: FxRevalMode.monetaryDeferredTax,
            foreignBalanceMinor: 6000,
            currentBuBaseMinor: 570000,
            currentNuBaseMinor: 900000,
            rateNano: 96000000000,
            isSettlementEvent: true,
            settledForeignMinor: 4000,
          ),
        );
        expect(defSettle.targetBuBaseMinor, 576000);
        expect(defSettle.buDeltaMinor, 6000);
        expect(defSettle.nuDeltaMinor, 24000);
        expect(defSettle.deferredNuDeltaMinor, 36000);

        // 4. contractDriven (unit_scale = 10): revalues receivable in BU,
        // keeps seller's accrued VAT untouched (vatAdjustmentMinor == 0).
        final ueContract = engine.evaluateLot(
          const FxRevalLot(
            lotId: 'ue-s10',
            mode: FxRevalMode.contractDriven,
            foreignBalanceMinor: 5000,
            currentBuBaseMinor: 100000,
            currentNuBaseMinor: 100000,
            rateNano: 220000000000,
            unitScale: 10,
            sellerVatAccruedMinor: 15000,
          ),
        );
        // 5000 * 220 / 10 = 110000 -> delta +10000, VAT delta == 0.
        expect(ueContract.targetBuBaseMinor, 110000);
        expect(ueContract.buDeltaMinor, 10000);
        expect(ueContract.nuDeltaMinor, 0);
        expect(ueContract.vatAdjustmentMinor, 0);
        expect(ueContract.taxDiffCode, 'TEMP_CARRYING_DIFF');

        // contractDriven with fixed RUB rate produces 0 delta.
        final ueFixed = engine.evaluateLot(
          const FxRevalLot(
            lotId: 'ue-fixed',
            mode: FxRevalMode.contractDriven,
            foreignBalanceMinor: 5000,
            currentBuBaseMinor: 100000,
            currentNuBaseMinor: 100000,
            rateNano: 250000000000,
            unitScale: 10,
            contractIsFixedRub: true,
          ),
        );
        expect(ueFixed.buDeltaMinor, 0);
        expect(ueFixed.nuDeltaMinor, 0);

        // 5. netForeignInvestment routes BU FX diff to OCI/CTA (`oci_83`).
        final cta = engine.evaluateLot(
          const FxRevalLot(
            lotId: 'cta-s1',
            mode: FxRevalMode.netForeignInvestment,
            foreignBalanceMinor: 10000,
            currentBuBaseMinor: 800000,
            currentNuBaseMinor: 800000,
            rateNano: 85000000000,
          ),
        );
        expect(cta.buDeltaMinor, 50000);
        expect(cta.nuDeltaMinor, 0);
        expect(cta.pbu18Origin, 'oci_83');
        expect(cta.taxDiffCode, 'TEMP_CARRYING_DIFF');

        // 6. nonMonetaryHistorical (advances) always produces 0 revaluation.
        final advance = engine.evaluateLot(
          const FxRevalLot(
            lotId: 'adv-s100',
            mode: FxRevalMode.nonMonetaryHistorical,
            foreignBalanceMinor: 50000,
            currentBuBaseMinor: 4000000,
            currentNuBaseMinor: 4000000,
            rateNano: 120000000000,
            unitScale: 100,
          ),
        );
        expect(advance.targetBuBaseMinor, 4000000);
        expect(advance.buDeltaMinor, 0);
        expect(advance.nuDeltaMinor, 0);
        expect(advance.deferredNuDeltaMinor, 0);
        expect(advance.taxDiffCode, isNull);
      },
    );

    test('rejects unsupported unit_scale and non-positive rateNano', () async {
      final badScale = await engine.revalue([
        const FxRevalLot(
          lotId: 'bad-scale',
          mode: FxRevalMode.monetarySpot,
          foreignBalanceMinor: 100,
          currentBuBaseMinor: 100,
          currentNuBaseMinor: 100,
          rateNano: 1000000000,
          unitScale: 5,
        ),
      ]);
      expect(badScale.failureOrNull, isA<ValidationFailure>());

      final badRate = engine.evaluateLots([
        const FxRevalLot(
          lotId: 'bad-rate',
          mode: FxRevalMode.monetarySpot,
          foreignBalanceMinor: 100,
          currentBuBaseMinor: 100,
          currentNuBaseMinor: 100,
          rateNano: 0,
        ),
      ]);
      expect(badRate.failureOrNull, isA<ValidationFailure>());
    });
  });

  for (final pg in [false, true]) {
    final backend = pg ? 'PG' : 'SQLite';

    property(
      '$backend kiri_check 300 runs: multibook RSBU/MGMT, 000.OB off-balance, '
      'CumulativeTargetPoster, partial+full storno, telescopic 4-comp clearing',
      () async {
        final f = await FinanceFixture.open(postgres: pg);
        addTearDown(f.close);

        final accCash = await f.account('101.01');
        final accAr = await f.account('102.01');
        final accRev = await f.account('103.01');
        final accRes = await f.account('104.01');
        final offVer = await f.accounts.open(
          code: '901.OB',
          kind: 'off_balance',
          currency: 'RUB',
          name: '{"en":"Collateral"}',
          openedOn: const BusinessDate(2025, 1, 1),
          accountClass: 'off_balance',
          accountKind: 'off_balance',
        );
        final accOff = Ulid.parse(offVer.values['account_id']! as String);

        final partyId = await _seedParty(
          f,
          'Counterparty Alpha',
          postgres: pg,
        );

        final ledger = ledger_barrel.Ledger(context: f.context);
        final targetPoster = ledger_barrel.CumulativeTargetPoster<String>(
          ledger,
        );
        final settlement = SettlementAllocationEngine(f.context);

        final bridgeId = await f.accounts.ensureOffBalanceBridge(
          currency: 'RUB',
        );
        final classByVersion = <String, String>{};
        for (final accId in [
          accCash,
          accAr,
          accRev,
          accRes,
          accOff,
          bridgeId,
        ]) {
          final v = (await f.storage.accountVersion(
            accId.toString(),
            '2026-03-15',
          ))!;
          classByVersion[v['id']! as String] =
              v['account_class'] as String? ?? 'balance';
        }
        final arVersionId =
            (await f.storage.accountVersion(accAr.toString(), '2026-03-15'))![
                'id']!
                as String;

        var run = 0;
        var curBalA = 0;
        var curBalB = 0;
        PostedEntry? anchorEntry;

        forAll(
          combine6(
            integer(min: 0, max: 3),
            integer(min: 300, max: 50000),
            integer(min: 0, max: 1),
            integer(min: 1, max: 40),
            integer(min: 0, max: 30000),
            integer(min: 1, max: 99),
          ),
          (tuple) async {
            final (op, amt, bookBit, p1Pct, aggTarget, settlePct) = tuple;
            final i = ++run;
            final bookCode = bookBit == 0 ? 'RSBU' : 'MGMT';
            const date = BusinessDate(2026, 3, 15);
            final nuAmt = (amt * 4) ~/ 5;
            final qty = amt * 10;

            if (op == 0 || anchorEntry == null) {
              // 1. Multibook RSBU/MGMT balanced posting + two sequential
              // partial red stornos + final full storno of remainder.
              final posted = (await ledger.post(
                PostRequest(
                  occurredOn: date,
                  description: 'prop-post-$i',
                  origin: 'manual',
                  idempotencyKey: 'prop-post-$i',
                  bookCode: bookCode,
                  legs: [
                    PostLeg(
                      accountId: accAr,
                      side: PostingSide.debit,
                      amount: Money(amt, 'RUB'),
                      nuAmountMinor: nuAmt,
                      qtyMicro: qty,
                    ),
                    PostLeg(
                      accountId: accRev,
                      side: PostingSide.credit,
                      amount: Money(amt, 'RUB'),
                      nuAmountMinor: nuAmt,
                      qtyMicro: qty,
                    ),
                  ],
                  corrPairs: [
                    CorrPairInput(
                      debitLineIndex: 0,
                      creditLineIndex: 1,
                      baseAmountMinor: amt,
                    ),
                  ],
                ),
              )).getOrThrow();
              expect(posted.bookCode, bookCode);
              expect(posted.postingPeriod, '2026-03');
              _assertDualBalance(posted, classByVersion);
              anchorEntry ??= posted;

              if (op == 0 && posted.id != anchorEntry!.id) {
                final p2Pct = (p1Pct % 35) + 1;
                final p1Amt = (amt * p1Pct) ~/ 100;
                final p2Amt = (amt * p2Pct) ~/ 100;
                final p1Nu = (nuAmt * p1Pct) ~/ 100;
                final p2Nu = (nuAmt * p2Pct) ~/ 100;
                final p1Qty = (qty * p1Pct) ~/ 100;
                final p2Qty = (qty * p2Pct) ~/ 100;
                final drOrig = posted.lines[0];
                final crOrig = posted.lines[1];

                for (final (idx, pAmt, pNu, pQty) in [
                  (1, p1Amt, p1Nu, p1Qty),
                  (2, p2Amt, p2Nu, p2Qty),
                ]) {
                  if (pAmt <= 0) continue;
                  final partial = (await ledger.reverse(
                    ReverseRequest(
                      originalId: posted.id,
                      occurredOn: date,
                      idempotencyKey: 'prop-st$idx-$i',
                      description: 'partial-$idx-$i',
                      stornoMode: StornoMode.redNegative,
                      stornoScope: StornoScope.partial,
                      partialLines: [
                        StornoLineAdjustment(
                          origLineId: drOrig.id,
                          amountMinor: -pAmt,
                          baseAmountMinor: -pAmt,
                          nuAmountMinor: -pNu,
                          qtyMicro: -pQty,
                        ),
                        StornoLineAdjustment(
                          origLineId: crOrig.id,
                          amountMinor: -pAmt,
                          baseAmountMinor: -pAmt,
                          nuAmountMinor: -pNu,
                          qtyMicro: -pQty,
                        ),
                      ],
                    ),
                  )).getOrThrow();
                  _assertDualBalance(partial, classByVersion);
                }

                final sFull = (await ledger.reverse(
                  ReverseRequest(
                    originalId: posted.id,
                    occurredOn: date,
                    idempotencyKey: 'prop-stfull-$i',
                    description: 'full-rem-$i',
                    stornoMode: StornoMode.redNegative,
                  ),
                )).getOrThrow();
                _assertDualBalance(sFull, classByVersion);

                final drCeiling = (await f.storage.stornoCeiling(drOrig.id))!;
                expect(drCeiling['cum_amount_minor'], amt);
                expect(drCeiling['cum_base_minor'], amt);
                expect(drCeiling['cum_nu_minor'], nuAmt);
                expect(drCeiling['cum_qty_micro'], qty);
              }
            } else if (op == 1) {
              // 2. Single-sided off-balance posting auto-paired to '000.OB'.
              final offEntry = (await ledger.postSingleOffBalance(
                accountId: accOff,
                side: i.isEven ? PostingSide.debit : PostingSide.credit,
                amount: Money(amt, 'RUB'),
                occurredOn: date,
                description: 'prop-off-$i',
                idempotencyKey: 'prop-off-$i',
                bookCode: bookCode,
              )).getOrThrow();
              expect(offEntry.lines.length, 2);
              _assertDualBalance(offEntry, classByVersion);
            } else if (op == 2) {
              // 3. CumulativeTargetPoster (with negative red-storno rollback).
              final ctpRes = (await targetPoster.postAggregate(
                aggregateTarget: Money(aggTarget, 'RUB'),
                buckets: [
                  CumulativeTargetBucket<String>(
                    key: 'bucket-a',
                    keyId: 'bucket-a',
                    debitAccountId: accRes,
                    creditAccountId: accCash,
                    currentBalanceMinor: curBalA,
                    weight: BigInt.from(3),
                  ),
                  CumulativeTargetBucket<String>(
                    key: 'bucket-b',
                    keyId: 'bucket-b',
                    debitAccountId: accRes,
                    creditAccountId: accCash,
                    currentBalanceMinor: curBalB,
                    weight: BigInt.from(7),
                  ),
                ],
                occurredOn: date,
                description: 'prop-ctp-$i',
                idempotencyKeyPrefix: 'prop-ctp-$i',
                bookCode: bookCode,
              )).getOrThrow();
              for (final entry in ctpRes.entries) {
                _assertDualBalance(entry, classByVersion);
              }
              for (final d in ctpRes.deltas) {
                if (d.bucket.key == 'bucket-a') {
                  expect(curBalA + d.deltaMinor, d.targetMinor);
                  curBalA = d.targetMinor;
                } else {
                  expect(curBalB + d.deltaMinor, d.targetMinor);
                  curBalB = d.targetMinor;
                }
              }
              expect(curBalA + curBalB, aggTarget);
            } else {
              // 4. Multi-step telescopic clearing of a 4-component open-item
              // pair.
              final anchor = anchorEntry!;
              final drOrig = anchor.lines[0];
              final crOrig = anchor.lines[1];
              final origVat = amt ~/ 6 + 1;
              final origBu = amt + (i % 7);
              final origNu = amt - (i % 5);
              final invItem = (await settlement.openItem(
                OpenItemRequest(
                  itemKind: OpenItemKind.arInvoice,
                  entryId: anchor.id.toString(),
                  lineId: drOrig.id,
                  accountVersionId: arVersionId,
                  partyId: partyId,
                  contractId: 'C-$i',
                  currency: 'RUB',
                  economicDate: date,
                  origAmountMinor: amt,
                  origBuBaseMinor: origBu,
                  origNuBaseMinor: origNu,
                  origVatMinor: origVat,
                ),
              )).getOrThrow();
              final advItem = (await settlement.openItem(
                OpenItemRequest(
                  itemKind: OpenItemKind.arAdvance,
                  entryId: anchor.id.toString(),
                  lineId: crOrig.id,
                  accountVersionId: arVersionId,
                  partyId: partyId,
                  contractId: 'C-$i',
                  currency: 'RUB',
                  economicDate: date,
                  origAmountMinor: amt,
                  origBuBaseMinor: origBu,
                  origNuBaseMinor: origNu,
                  origVatMinor: origVat,
                ),
              )).getOrThrow();

              final step1 = ((amt * settlePct) ~/ 100).clamp(1, amt - 1);
              final step2 = amt - step1;

              final b1 = (await settlement.settle(
                SettlementBatchRequest(
                  batchKind: SettlementBatchKind.clearing,
                  settlementMode: SettlementMode.clearingEntry,
                  effectiveDate: date,
                  idempotencyKey: 'prop-settle-1-$i',
                  legs: [
                    SettlementLegInput(
                      openItemId: invItem['id']! as String,
                      legRole: SettlementLegRole.debitObligation,
                      clearAmountMinor: step1,
                    ),
                    SettlementLegInput(
                      openItemId: advItem['id']! as String,
                      legRole: SettlementLegRole.creditSettlement,
                      clearAmountMinor: step1,
                    ),
                  ],
                ),
              )).getOrThrow();
              expect(b1.legs.length, 2);

              final b2 = (await settlement.settle(
                SettlementBatchRequest(
                  batchKind: SettlementBatchKind.clearing,
                  settlementMode: SettlementMode.clearingEntry,
                  effectiveDate: date,
                  idempotencyKey: 'prop-settle-2-$i',
                  legs: [
                    SettlementLegInput(
                      openItemId: invItem['id']! as String,
                      legRole: SettlementLegRole.debitObligation,
                      clearAmountMinor: step2,
                    ),
                    SettlementLegInput(
                      openItemId: advItem['id']! as String,
                      legRole: SettlementLegRole.creditSettlement,
                      clearAmountMinor: step2,
                    ),
                  ],
                ),
              )).getOrThrow();
              expect(b2.legs.length, 2);

              final closedInv = (await f.storage.openItem(
                invItem['id']! as String,
              ))!;
              final closedAdv = (await f.storage.openItem(
                advItem['id']! as String,
              ))!;
              for (final closed in [closedInv, closedAdv]) {
                expect(closed['status'], 'CLEARED');
                expect(closed['open_amount_minor'], 0);
                expect(closed['open_bu_base_minor'], 0);
                expect(closed['open_nu_base_minor'], 0);
                expect(closed['open_vat_minor'], 0);
              }
            }
          },
          seed: seed,
          maxExamples: 300,
          shrinkingPolicy: ShrinkingPolicy.off,
        );
      },
    );

    group('$backend negative guards, multilateral clearing & period locks', () {
      late FinanceFixture f;
      late Ledger ledger;
      late SettlementAllocationEngine settlement;
      late PeriodCloseService periodClose;
      late Ulid accA;
      late Ulid accB;
      late Ulid accSynthetic;
      late Ulid accOff;

      setUp(() async {
        f = await FinanceFixture.open(postgres: pg);
        ledger = Ledger(context: f.context);
        settlement = SettlementAllocationEngine(f.context);
        periodClose = PeriodCloseService(f.context);

        accA = await f.account('201.01');
        accB = await f.account('202.01');
        final synVer = await f.accounts.open(
          code: '200',
          kind: 'asset',
          currency: 'RUB',
          name: '{"en":"Synthetic group"}',
          openedOn: const BusinessDate(2025, 1, 1),
          isPostable: false,
        );
        accSynthetic = Ulid.parse(synVer.values['account_id']! as String);
        final offVer = await f.accounts.open(
          code: '902.OB',
          kind: 'off_balance',
          currency: 'RUB',
          name: '{"en":"Off-balance collateral"}',
          openedOn: const BusinessDate(2025, 1, 1),
          accountClass: 'off_balance',
          accountKind: 'off_balance',
        );
        accOff = Ulid.parse(offVer.values['account_id']! as String);
      });

      tearDown(() => f.close());

      test(
        'rejects synthetic account posting, sensitive asymmetry, and I1a/I1b '
        'dual-balance violations',
        () async {
          const date = BusinessDate(2026, 4, 10);

          // 1. Non-postable synthetic account -> synthetic_account_posting.
          final synRes = await ledger.post(
            PostRequest(
              occurredOn: date,
              description: 'synthetic-fail',
              origin: 'manual',
              idempotencyKey: 'neg-syn',
              legs: [
                PostLeg(
                  accountId: accSynthetic,
                  side: PostingSide.debit,
                  amount: const Money(100, 'RUB'),
                ),
                PostLeg(
                  accountId: accB,
                  side: PostingSide.credit,
                  amount: const Money(100, 'RUB'),
                ),
              ],
            ),
          );
          expect(synRes.failureOrNull, isA<ValidationFailure>());
          expect(synRes.failureOrNull!.code, 'synthetic_account_posting');

          // 2. Sensitivity asymmetry -> ERR_SENSITIVE_ASYMMETRY.
          final sensRes = await ledger.post(
            PostRequest(
              occurredOn: date,
              description: 'sens-asym',
              origin: 'manual',
              idempotencyKey: 'neg-sens',
              legs: [
                PostLeg(
                  accountId: accA,
                  side: PostingSide.debit,
                  amount: const Money(100, 'RUB'),
                  isSensitiveEntry: true,
                ),
                PostLeg(
                  accountId: accB,
                  side: PostingSide.credit,
                  amount: const Money(100, 'RUB'),
                ),
              ],
            ),
          );
          expect(sensRes.failureOrNull, isA<ValidationFailure>());
          expect(sensRes.failureOrNull!.code, 'ERR_SENSITIVE_ASYMMETRY');

          // 3. I1a balance mismatch.
          final i1aRes = await ledger.post(
            PostRequest(
              occurredOn: date,
              description: 'i1a-fail',
              origin: 'manual',
              idempotencyKey: 'neg-i1a',
              legs: [
                PostLeg(
                  accountId: accA,
                  side: PostingSide.debit,
                  amount: const Money(100, 'RUB'),
                ),
                PostLeg(
                  accountId: accB,
                  side: PostingSide.credit,
                  amount: const Money(99, 'RUB'),
                ),
              ],
            ),
          );
          expect(i1aRes.failureOrNull, isA<ValidationFailure>());
          expect(i1aRes.failureOrNull!.code, 'ERR_I1A_BALANCE_MISMATCH');

          // 4. Mixing balance debit with off-balance credit violates I1a/I1b.
          final crossClass = await ledger.post(
            PostRequest(
              occurredOn: date,
              description: 'i1b-cross-fail',
              origin: 'manual',
              idempotencyKey: 'neg-i1b-cross',
              legs: [
                PostLeg(
                  accountId: accA,
                  side: PostingSide.debit,
                  amount: const Money(100, 'RUB'),
                ),
                PostLeg(
                  accountId: accOff,
                  side: PostingSide.credit,
                  amount: const Money(100, 'RUB'),
                ),
              ],
            ),
          );
          expect(crossClass.failureOrNull, isA<ValidationFailure>());
          expect(crossClass.failureOrNull!.code, 'ERR_I1A_BALANCE_MISMATCH');

          // 5. postSingleOffBalance on a regular balance account fails closed.
          final wrongOff = await ledger.postSingleOffBalance(
            accountId: accA,
            side: PostingSide.debit,
            amount: const Money(100, 'RUB'),
            occurredOn: date,
            description: 'wrong-off',
            idempotencyKey: 'neg-wrong-off',
          );
          expect(wrongOff.failureOrNull, isA<ValidationFailure>());
          expect(wrongOff.failureOrNull!.code, 'ERR_I1B_OFFBALANCE_MISMATCH');
        },
      );

      test(
        'enforces I3 storno guards: analytic/sensitivity mutation, '
        'counter_entry side/account violations, O(1) ceiling overflow by 1, '
        'and unallocation before storno',
        () async {
          const date = BusinessDate(2026, 4, 15);
          final party1 = await _seedParty(f, 'Party One', postgres: pg);
          final party2 = await _seedParty(f, 'Party Two', postgres: pg);
          final partyUlid1 = Ulid.parse(party1);

          final orig = (await ledger.post(
            PostRequest(
              occurredOn: date,
              description: 'orig-entry',
              origin: 'manual',
              idempotencyKey: 'i3-orig',
              legs: [
                PostLeg(
                  accountId: accA,
                  side: PostingSide.debit,
                  amount: const Money(1000, 'RUB'),
                  nuAmountMinor: 800,
                  qtyMicro: 5000,
                  partyId: partyUlid1,
                  contractId: 'K-1',
                ),
                PostLeg(
                  accountId: accB,
                  side: PostingSide.credit,
                  amount: const Money(1000, 'RUB'),
                  nuAmountMinor: 800,
                  qtyMicro: 5000,
                  partyId: partyUlid1,
                  contractId: 'K-1',
                ),
              ],
            ),
          )).getOrThrow();
          final dr = orig.lines[0];
          final cr = orig.lines[1];

          // 1. Mutating analytic (contractId) or isSensitiveEntry ->
          // I3_STORNO_ANALYTIC_MUTATION.
          final mutAnalytic = await ledger.reverse(
            ReverseRequest(
              originalId: orig.id,
              occurredOn: date,
              idempotencyKey: 'i3-mut-contract',
              description: 'mut-contract',
              stornoMode: StornoMode.redNegative,
              stornoScope: StornoScope.partial,
              partialLines: [
                StornoLineAdjustment(
                  origLineId: dr.id,
                  amountMinor: -100,
                  baseAmountMinor: -100,
                  contractIdOverride: 'K-TAMPERED',
                ),
                StornoLineAdjustment(
                  origLineId: cr.id,
                  amountMinor: -100,
                  baseAmountMinor: -100,
                ),
              ],
            ),
          );
          expect(mutAnalytic.failureOrNull, isA<ValidationFailure>());
          expect(
            mutAnalytic.failureOrNull!.code,
            'I3_STORNO_ANALYTIC_MUTATION',
          );

          final mutSensitive = await ledger.reverse(
            ReverseRequest(
              originalId: orig.id,
              occurredOn: date,
              idempotencyKey: 'i3-mut-sens',
              description: 'mut-sens',
              stornoMode: StornoMode.redNegative,
              stornoScope: StornoScope.partial,
              partialLines: [
                StornoLineAdjustment(
                  origLineId: dr.id,
                  amountMinor: -100,
                  baseAmountMinor: -100,
                  isSensitiveEntryOverride: true,
                ),
                StornoLineAdjustment(
                  origLineId: cr.id,
                  amountMinor: -100,
                  baseAmountMinor: -100,
                  isSensitiveEntryOverride: true,
                ),
              ],
            ),
          );
          expect(mutSensitive.failureOrNull, isA<ValidationFailure>());
          expect(
            mutSensitive.failureOrNull!.code,
            'I3_STORNO_ANALYTIC_MUTATION',
          );

          // 2. counter_entry on same side -> I3_COUNTER_ENTRY_SIDE_VIOLATION.
          final badCounterSide = await ledger.reverse(
            ReverseRequest(
              originalId: orig.id,
              occurredOn: date,
              idempotencyKey: 'i3-bad-ce-side',
              description: 'bad-ce-side',
              stornoScope: StornoScope.partial,
              partialLines: [
                StornoLineAdjustment(
                  origLineId: dr.id,
                  amountMinor: 100,
                  baseAmountMinor: 100,
                  sideOverride: PostingSide.debit, // same side forbidden
                ),
                StornoLineAdjustment(
                  origLineId: cr.id,
                  amountMinor: 100,
                  baseAmountMinor: 100,
                  sideOverride: PostingSide.debit,
                ),
              ],
            ),
          );
          expect(badCounterSide.failureOrNull, isA<ValidationFailure>());
          expect(
            badCounterSide.failureOrNull!.code,
            'I3_COUNTER_ENTRY_SIDE_VIOLATION',
          );

          // 3. counter_entry targeting foreign account_version_id ->
          // I3_COUNTER_ENTRY_SIDE_VIOLATION.
          final badCounterAcc = await ledger.reverse(
            ReverseRequest(
              originalId: orig.id,
              occurredOn: date,
              idempotencyKey: 'i3-bad-ce-acc',
              description: 'bad-ce-acc',
              stornoScope: StornoScope.partial,
              partialLines: [
                StornoLineAdjustment(
                  origLineId: dr.id,
                  amountMinor: 100,
                  baseAmountMinor: 100,
                  accountVersionIdOverride: cr.accountVersionId.toString(),
                ),
                StornoLineAdjustment(
                  origLineId: cr.id,
                  amountMinor: 100,
                  baseAmountMinor: 100,
                ),
              ],
            ),
          );
          expect(badCounterAcc.failureOrNull, isA<ValidationFailure>());
          expect(
            badCounterAcc.failureOrNull!.code,
            'I3_COUNTER_ENTRY_SIDE_VIOLATION',
          );

          // 4. Exceeding O(1) fin_storno_ceiling by 1 -> I3_STORNO_OVERFLOW.
          final partial600 = await ledger.reverse(
            ReverseRequest(
              originalId: orig.id,
              occurredOn: date,
              idempotencyKey: 'i3-p600',
              description: 'partial-600',
              stornoMode: StornoMode.redNegative,
              stornoScope: StornoScope.partial,
              partialLines: [
                StornoLineAdjustment(
                  origLineId: dr.id,
                  amountMinor: -600,
                  baseAmountMinor: -600,
                  nuAmountMinor: -400,
                  qtyMicro: -3000,
                ),
                StornoLineAdjustment(
                  origLineId: cr.id,
                  amountMinor: -600,
                  baseAmountMinor: -600,
                  nuAmountMinor: -400,
                  qtyMicro: -3000,
                ),
              ],
            ),
          );
          expect(partial600.isOk, isTrue);

          final overflowBy1 = await ledger.reverse(
            ReverseRequest(
              originalId: orig.id,
              occurredOn: date,
              idempotencyKey: 'i3-overflow-1',
              description: 'overflow-by-1',
              stornoMode: StornoMode.redNegative,
              stornoScope: StornoScope.partial,
              partialLines: [
                StornoLineAdjustment(
                  origLineId: dr.id,
                  amountMinor: -401,
                  baseAmountMinor: -401,
                  nuAmountMinor: -400,
                  qtyMicro: -2000,
                ),
                StornoLineAdjustment(
                  origLineId: cr.id,
                  amountMinor: -401,
                  baseAmountMinor: -401,
                  nuAmountMinor: -400,
                  qtyMicro: -2000,
                ),
              ],
            ),
          );
          expect(overflowBy1.failureOrNull, isA<ValidationFailure>());
          expect(overflowBy1.failureOrNull!.code, 'I3_STORNO_OVERFLOW');

          // 5. Storno of an entry with allocated open item fails until
          // UNALLOCATION restores open balances.
          final inv = (await settlement.openItem(
            OpenItemRequest(
              itemKind: OpenItemKind.arInvoice,
              entryId: orig.id.toString(),
              lineId: dr.id,
              accountVersionId: dr.accountVersionId.toString(),
              partyId: party1,
              contractId: 'K-1',
              currency: 'RUB',
              economicDate: date,
              origAmountMinor: 1000,
              origBuBaseMinor: 1000,
              origNuBaseMinor: 800,
              origVatMinor: 100,
            ),
          )).getOrThrow();
          final adv = (await settlement.openItem(
            OpenItemRequest(
              itemKind: OpenItemKind.arAdvance,
              entryId: orig.id.toString(),
              lineId: cr.id,
              accountVersionId: cr.accountVersionId.toString(),
              partyId: party1,
              contractId: 'K-1',
              currency: 'RUB',
              economicDate: date,
              origAmountMinor: 1000,
              origBuBaseMinor: 1000,
              origNuBaseMinor: 800,
              origVatMinor: 100,
            ),
          )).getOrThrow();

          final clearing = (await settlement.settle(
            SettlementBatchRequest(
              batchKind: SettlementBatchKind.clearing,
              settlementMode: SettlementMode.directOnPay,
              effectiveDate: date,
              idempotencyKey: 'settle-before-storno',
              legs: [
                SettlementLegInput(
                  openItemId: inv['id']! as String,
                  legRole: SettlementLegRole.debitObligation,
                  clearAmountMinor: 300,
                ),
                SettlementLegInput(
                  openItemId: adv['id']! as String,
                  legRole: SettlementLegRole.creditSettlement,
                  clearAmountMinor: 300,
                ),
              ],
            ),
          )).getOrThrow();

          final blockedStorno = await ledger.reverse(
            ReverseRequest(
              originalId: orig.id,
              occurredOn: date,
              idempotencyKey: 'storno-blocked-alloc',
              description: 'blocked-storno',
              stornoMode: StornoMode.redNegative,
            ),
          );
          expect(blockedStorno.failureOrNull, isA<ConflictFailure>());
          expect(
            blockedStorno.failureOrNull!.message,
            contains('ERR_STORNO_REQUIRES_UNALLOCATION'),
          );

          // Unallocate and retry full storno -> now succeeds cleanly.
          final unalloc = (await settlement.unallocate(
            batchId: clearing.id,
            effectiveDate: date,
            idempotencyKey: 'unalloc-1',
            reason: 'prepare for storno',
          )).getOrThrow();
          expect(unalloc.batch['batch_kind'], 'UNALLOCATION');

          final fullAfterUnalloc = await ledger.reverse(
            ReverseRequest(
              originalId: orig.id,
              occurredOn: date,
              idempotencyKey: 'storno-after-unalloc',
              description: 'full-storno-after-unalloc',
              stornoMode: StornoMode.redNegative,
            ),
          );
          expect(fullAfterUnalloc.isOk, isTrue);

          // Agency isolation & tripartite 410 GK netting check.
          final ownItem = (await settlement.openItem(
            OpenItemRequest(
              itemKind: OpenItemKind.arInvoice,
              entryId: orig.id.toString(),
              lineId: dr.id,
              accountVersionId: dr.accountVersionId.toString(),
              partyId: party1,
              contractId: 'K-OWN',
              currency: 'RUB',
              economicDate: date,
              origAmountMinor: 500,
              origBuBaseMinor: 500,
              origNuBaseMinor: 500,
              origVatMinor: 50,
            ),
          )).getOrThrow();
          final agencyItem = (await settlement.openItem(
            OpenItemRequest(
              itemKind: OpenItemKind.arAdvance,
              entryId: orig.id.toString(),
              lineId: cr.id,
              accountVersionId: cr.accountVersionId.toString(),
              partyId: party2,
              contractId: 'K-AG',
              agencyPrincipalPartyId: party2,
              currency: 'RUB',
              economicDate: date,
              origAmountMinor: 500,
              origBuBaseMinor: 500,
              origNuBaseMinor: 500,
              origVatMinor: 50,
            ),
          )).getOrThrow();
          final badAgencyNet = await settlement.settle(
            SettlementBatchRequest(
              batchKind: SettlementBatchKind.tripartiteNetting,
              settlementMode: SettlementMode.tripartite410gk,
              effectiveDate: date,
              idempotencyKey: 'bad-agency-net',
              legs: [
                SettlementLegInput(
                  openItemId: ownItem['id']! as String,
                  legRole: SettlementLegRole.debitObligation,
                  clearAmountMinor: 500,
                ),
                SettlementLegInput(
                  openItemId: agencyItem['id']! as String,
                  legRole: SettlementLegRole.creditSettlement,
                  clearAmountMinor: 500,
                ),
              ],
            ),
          );
          expect(badAgencyNet.failureOrNull, isA<ValidationFailure>());
          expect(
            badAgencyNet.failureOrNull!.code,
            'ERR_AGENCY_OWN_NETTING_FORBIDDEN',
          );

          // Valid tripartite 410 GK netting across two distinct own parties.
          final party2Credit = (await settlement.openItem(
            OpenItemRequest(
              itemKind: OpenItemKind.arAdvance,
              entryId: orig.id.toString(),
              lineId: cr.id,
              accountVersionId: cr.accountVersionId.toString(),
              partyId: party2,
              contractId: 'K-P2',
              currency: 'RUB',
              economicDate: date,
              origAmountMinor: 500,
              origBuBaseMinor: 500,
              origNuBaseMinor: 500,
              origVatMinor: 50,
            ),
          )).getOrThrow();
          final triOk = await settlement.settle(
            SettlementBatchRequest(
              batchKind: SettlementBatchKind.tripartiteNetting,
              settlementMode: SettlementMode.tripartite410gk,
              effectiveDate: date,
              idempotencyKey: 'tri-410-ok',
              legs: [
                SettlementLegInput(
                  openItemId: ownItem['id']! as String,
                  legRole: SettlementLegRole.debitObligation,
                  clearAmountMinor: 500,
                ),
                SettlementLegInput(
                  openItemId: party2Credit['id']! as String,
                  legRole: SettlementLegRole.creditSettlement,
                  clearAmountMinor: 500,
                ),
              ],
            ),
          );
          expect(triOk.isOk, isTrue);
          expect(
            (await f.storage.openItem(ownItem['id']! as String))!['status'],
            'CLEARED',
          );
          final clearedP2 = (await f.storage.openItem(
            party2Credit['id']! as String,
          ))!;
          expect(clearedP2['status'], 'CLEARED');
        },
      );

      test(
        'enforces irreversible bfoApprovedSealed period lock, dual-control '
        'HARD_CLOSED reopen, tax_period_lock VAT sheet guard, and '
        'resolveAdjustmentTarget routing',
        () async {
          // 1. Seal 2025-12 as bfo_approved_sealed -> posting/reopen fail.
          final sealed = (await periodClose.close(
            const CloseRequest(
              periodEnd: BusinessDate(2025, 12, 31),
              kind: 'bfo_approved_sealed',
              reason: 'annual BFO approved',
              periodId: '2025-12',
            ),
          )).getOrThrow();
          expect(sealed.kind, 'bfo_approved_sealed');

          final blockedPost = await ledger.post(
            f.request(
              accA,
              accB,
              'post-into-bfo',
              date: const BusinessDate(2025, 12, 20),
              reason: 'attempted override',
            ),
          );
          expect(blockedPost.failureOrNull, isA<PeriodClosedFailure>());

          final reopenSealed = await periodClose.reopen(
            ReopenRequest(
              closeId: sealed.id,
              reason: 'cannot reopen sealed BFO',
              periodId: '2025-12',
            ),
          );
          expect(reopenSealed.failureOrNull, isA<PeriodClosedFailure>());
          expect(
            reopenSealed.failureOrNull!.message,
            contains('ERR_PERIOD_BFO_SEALED_IRREVERSIBLE'),
          );

          final setOpenSealed = await periodClose.setPeriodLock(
            bookCode: 'RSBU',
            periodId: '2025-12',
            status: PeriodCloseKind.open,
            reason: 'cannot unlock sealed',
            dualControlReopenToken: 'tok-123',
          );
          expect(setOpenSealed.failureOrNull, isA<PeriodClosedFailure>());

          // 2. HARD_CLOSED requires dualControlReopenToken to reopen.
          await periodClose.setPeriodLock(
            bookCode: 'RSBU',
            periodId: '2026-01',
            status: PeriodCloseKind.hardClosed,
            reason: 'january hard close',
          );
          final noTokenReopen = await periodClose.setPeriodLock(
            bookCode: 'RSBU',
            periodId: '2026-01',
            status: PeriodCloseKind.softClosed,
            reason: 'reopen without token',
          );
          expect(noTokenReopen.failureOrNull, isA<ValidationFailure>());
          expect(
            noTokenReopen.failureOrNull!.code,
            'ERR_DUAL_CONTROL_TOKEN_REQUIRED',
          );

          final withToken = (await periodClose.setPeriodLock(
            bookCode: 'RSBU',
            periodId: '2026-01',
            status: PeriodCloseKind.softClosed,
            reason: 'dual-control approved reopen',
            dualControlReopenToken: 'dc-token-42',
          )).getOrThrow();
          expect(withToken['lock_status'], 'SOFT_CLOSED');
          expect(withToken['lock_epoch'], 2);

          // 3. tax_period_lock DECLARATION_FILED blocks main VAT sheet and
          // permits additional_sheet.
          await periodClose.setTaxPeriodLock(
            taxRegime: 'VAT',
            periodId: '2026-Q1',
            status: TaxPeriodLockStatus.declarationFiled,
            reason: 'Q1 VAT filed',
            baseSnapshotId: 'snap-q1-base',
          );
          final blockedMainVat = await ledger.post(
            PostRequest(
              occurredOn: const BusinessDate(2026, 4, 20),
              description: 'main-vat-blocked',
              origin: 'manual',
              idempotencyKey: 'vat-main-blocked',
              vatPeriod: '2026-Q1',
              vatSheetKind: VatSheetKind.main,
              legs: [
                PostLeg(
                  accountId: accA,
                  side: PostingSide.debit,
                  amount: const Money(100, 'RUB'),
                ),
                PostLeg(
                  accountId: accB,
                  side: PostingSide.credit,
                  amount: const Money(100, 'RUB'),
                ),
              ],
            ),
          );
          expect(blockedMainVat.failureOrNull, isA<PeriodClosedFailure>());

          final allowedAddSheet = await ledger.post(
            PostRequest(
              occurredOn: const BusinessDate(2026, 4, 20),
              description: 'add-sheet-ok',
              origin: 'manual',
              idempotencyKey: 'vat-add-ok',
              vatPeriod: '2026-Q1',
              vatSheetKind: VatSheetKind.additionalSheet,
              legs: [
                PostLeg(
                  accountId: accA,
                  side: PostingSide.debit,
                  amount: const Money(100, 'RUB'),
                ),
                PostLeg(
                  accountId: accB,
                  side: PostingSide.credit,
                  amount: const Money(100, 'RUB'),
                ),
              ],
            ),
          );
          expect(allowedAddSheet.isOk, isTrue);

          // 4. resolveAdjustmentTarget routes material prior-year BFO error,
          // filed ISF, UKD, and prior-year rate increase deterministically.
          final materialPrior = (await periodClose.resolveAdjustmentTarget(
            economicDate: const BusinessDate(2025, 12, 10),
            firstOpenPeriod: '2026-04',
            documentKind: LateDocumentKind.isf,
            isMaterial: true,
            isPriorYear: true,
            errorYearTaxRateNano: 200000000,
            currentYearTaxRateNano: 250000000,
            originalVatPeriod: '2026-Q1',
            currentVatPeriod: '2026-Q2',
          )).getOrThrow();
          expect(materialPrior.targetPostingPeriod, '2026-04');
          expect(materialPrior.targetBookChannel, 'retained_earnings_prior');
          expect(
            materialPrior.reconBridgeCode,
            'PRIOR_PERIOD_RESTATEMENT_84',
          );
          expect(materialPrior.retroRestatementYear, 2025);
          expect(materialPrior.vatTargetPeriod, '2026-Q1');
          expect(materialPrior.vatSheetKind, VatSheetKind.additionalSheet);
          expect(materialPrior.routeNuToAmendedReturn, isTrue);
          expect(materialPrior.taxDiffCode, 'PERM_ART54_PRIOR_YEAR_RATE');

          final ukdRes = (await periodClose.resolveAdjustmentTarget(
            economicDate: const BusinessDate(2026, 3, 5),
            firstOpenPeriod: '2026-04',
            documentKind: LateDocumentKind.ukd,
            originalVatPeriod: '2026-Q1',
            currentVatPeriod: '2026-Q2',
          )).getOrThrow();
          expect(ukdRes.vatTargetPeriod, '2026-Q2');
          expect(ukdRes.vatSheetKind, VatSheetKind.main);
        },
      );

      test(
        'Round 1 regressions: 4-col full storno, BalanceProjection book_code, '
        'N:M corrPairs, settlement role/kind & single unallocation',
        () async {
          final party = await _seedParty(f, 'Reg Party', postgres: pg);
          const date = BusinessDate(2026, 5, 10);

          final acc1 = accA;
          final acc2 = accB;
          final acc3 = await f.account('51.01');
          final acc4 = await f.account('60.01');

          // Major #3: explicit full storno leaving unreversed NU or qty fails.
          final nuEntry = (await ledger.post(
            PostRequest(
              occurredOn: date,
              description: 'bu-nu-qty',
              origin: 'manual',
              idempotencyKey: 'r1-nu-entry',
              legs: [
                PostLeg(
                  accountId: acc1,
                  side: PostingSide.debit,
                  amount: const Money(100, 'RUB'),
                  nuAmountMinor: 80,
                  qtyMicro: 50,
                ),
                PostLeg(
                  accountId: acc2,
                  side: PostingSide.credit,
                  amount: const Money(100, 'RUB'),
                  nuAmountMinor: 80,
                  qtyMicro: 50,
                ),
              ],
            ),
          )).getOrThrow();
          final incompleteNuFull = await ledger.reverse(
            ReverseRequest(
              originalId: nuEntry.id,
              occurredOn: date,
              idempotencyKey: 'r1-incomplete-nu-full',
              description: 'bu-only-full',
              stornoMode: StornoMode.redNegative,
              partialLines: [
                StornoLineAdjustment(
                  origLineId: nuEntry.lines[0].id,
                  amountMinor: -100,
                  baseAmountMinor: -100,
                  qtyMicro: -50,
                ),
                StornoLineAdjustment(
                  origLineId: nuEntry.lines[1].id,
                  amountMinor: -100,
                  baseAmountMinor: -100,
                  qtyMicro: -50,
                ),
              ],
            ),
          );
          expect(incompleteNuFull.isErr, isTrue);
          expect(
            incompleteNuFull.failureOrNull!.message,
            contains('ERR_FULL_STORNO_INCOMPLETE'),
          );

          // Full storno covering all 4 columns (amount, base, NU, qty) passes.
          final completeFull = await ledger.reverse(
            ReverseRequest(
              originalId: nuEntry.id,
              occurredOn: date,
              idempotencyKey: 'r1-complete-nu-full',
              description: 'all-4-full',
              stornoMode: StornoMode.redNegative,
              partialLines: [
                StornoLineAdjustment(
                  origLineId: nuEntry.lines[0].id,
                  amountMinor: -100,
                  baseAmountMinor: -100,
                  nuAmountMinor: -80,
                  qtyMicro: -50,
                ),
                StornoLineAdjustment(
                  origLineId: nuEntry.lines[1].id,
                  amountMinor: -100,
                  baseAmountMinor: -100,
                  nuAmountMinor: -80,
                  qtyMicro: -50,
                ),
              ],
            ),
          );
          expect(completeFull.isOk, isTrue);

          // Major #4: BalanceProjection separates RSBU and MGMT balances.
          await ledger.post(
            PostRequest(
              occurredOn: date,
              description: 'rsbu-100',
              origin: 'manual',
              idempotencyKey: 'r1-bal-rsbu',
              legs: [
                PostLeg(
                  accountId: acc3,
                  side: PostingSide.debit,
                  amount: const Money(100, 'RUB'),
                ),
                PostLeg(
                  accountId: acc4,
                  side: PostingSide.credit,
                  amount: const Money(100, 'RUB'),
                ),
              ],
            ),
          );
          await ledger.post(
            PostRequest(
              occurredOn: date,
              description: 'mgmt-40',
              origin: 'manual',
              idempotencyKey: 'r1-bal-mgmt',
              bookCode: 'MGMT',
              legs: [
                PostLeg(
                  accountId: acc3,
                  side: PostingSide.debit,
                  amount: const Money(40, 'RUB'),
                ),
                PostLeg(
                  accountId: acc4,
                  side: PostingSide.credit,
                  amount: const Money(40, 'RUB'),
                ),
              ],
            ),
          );
          await f.balance.rebuild();
          final balRows = await f.balance.read();
          final acc3Version = (await f.storage.accountVersion(
            acc3.toString(),
            date.toString(),
          ))!['id']! as String;
          final acc3Balances = balRows
              .where((r) => r['account_version_id'] == acc3Version)
              .toList();
          expect(acc3Balances, hasLength(2));
          final byBook = {
            for (final r in acc3Balances)
              r['book_code']! as String: r['base_balance_minor']! as int,
          };
          expect(byBook, {'RSBU': 100, 'MGMT': 40});

          // Major #5: N:M entry without corrPairs is rejected; explicit pair
          // leaving lines uncovered is rejected; full per-line pairs succeed.
          final nmLegs = [
            PostLeg(
              accountId: acc1,
              side: PostingSide.debit,
              amount: const Money(50, 'RUB'),
            ),
            PostLeg(
              accountId: acc3,
              side: PostingSide.debit,
              amount: const Money(50, 'RUB'),
            ),
            PostLeg(
              accountId: acc2,
              side: PostingSide.credit,
              amount: const Money(50, 'RUB'),
            ),
            PostLeg(
              accountId: acc4,
              side: PostingSide.credit,
              amount: const Money(50, 'RUB'),
            ),
          ];
          final nmOmitted = await ledger.post(
            PostRequest(
              occurredOn: date,
              description: 'nm-no-pairs',
              origin: 'manual',
              idempotencyKey: 'r1-nm-omitted',
              legs: nmLegs,
            ),
          );
          expect(nmOmitted.isErr, isTrue);
          expect(
            nmOmitted.failureOrNull!.message,
            contains('ERR_CORR_PAIR_REQUIRED_FOR_NM'),
          );

          final nmUncovered = await ledger.post(
            PostRequest(
              occurredOn: date,
              description: 'nm-uncovered-pair',
              origin: 'manual',
              idempotencyKey: 'r1-nm-uncovered',
              legs: nmLegs,
              corrPairs: const [
                CorrPairInput(
                  debitLineIndex: 0,
                  creditLineIndex: 2,
                  baseAmountMinor: 100,
                ),
              ],
            ),
          );
          expect(nmUncovered.isErr, isTrue);
          expect(
            nmUncovered.failureOrNull!.message,
            contains('ERR_CORR_PAIR_LINE_MISMATCH'),
          );

          final nmValid = (await ledger.post(
            PostRequest(
              occurredOn: date,
              description: 'nm-explicit-ok',
              origin: 'manual',
              idempotencyKey: 'r1-nm-valid',
              legs: nmLegs,
              corrPairs: const [
                CorrPairInput(
                  debitLineIndex: 0,
                  creditLineIndex: 2,
                  baseAmountMinor: 50,
                ),
                CorrPairInput(
                  debitLineIndex: 1,
                  creditLineIndex: 3,
                  baseAmountMinor: 50,
                ),
              ],
            ),
          )).getOrThrow();
          final nmAutoStorno = await ledger.reverse(
            ReverseRequest(
              originalId: nmValid.id,
              occurredOn: date,
              idempotencyKey: 'r1-nm-storno',
              description: 'nm-auto-storno',
              stornoMode: StornoMode.redNegative,
            ),
          );
          expect(nmAutoStorno.isOk, isTrue);

          // Major #6 & #7: Settlement role/kind verification + single
          // unallocation per batch.
          final inv = (await settlement.openItem(
            OpenItemRequest(
              itemKind: OpenItemKind.arInvoice,
              entryId: nmValid.id.toString(),
              lineId: nmValid.lines[0].id,
              accountVersionId: nmValid.lines[0].accountVersionId.toString(),
              partyId: party,
              contractId: 'C-R1',
              currency: 'RUB',
              economicDate: date,
              origAmountMinor: 100,
              origBuBaseMinor: 100,
              origNuBaseMinor: 100,
              origVatMinor: 0,
            ),
          )).getOrThrow();
          final adv = (await settlement.openItem(
            OpenItemRequest(
              itemKind: OpenItemKind.arAdvance,
              entryId: nmValid.id.toString(),
              lineId: nmValid.lines[2].id,
              accountVersionId: nmValid.lines[2].accountVersionId.toString(),
              partyId: party,
              contractId: 'C-R1',
              currency: 'RUB',
              economicDate: date,
              origAmountMinor: 100,
              origBuBaseMinor: 100,
              origNuBaseMinor: 100,
              origVatMinor: 0,
            ),
          )).getOrThrow();

          // Self-netting one AR_INVOICE with opposite roles MUST fail.
          final selfNet = await settlement.settle(
            SettlementBatchRequest(
              batchKind: SettlementBatchKind.clearing,
              settlementMode: SettlementMode.clearingEntry,
              effectiveDate: date,
              idempotencyKey: 'r1-self-net',
              legs: [
                SettlementLegInput(
                  openItemId: inv['id']! as String,
                  legRole: SettlementLegRole.debitObligation,
                  clearAmountMinor: 50,
                ),
                SettlementLegInput(
                  openItemId: inv['id']! as String,
                  legRole: SettlementLegRole.creditSettlement,
                  clearAmountMinor: 50,
                ),
              ],
            ),
          );
          expect(selfNet.isErr, isTrue);

          // Wrong role for item_kind (AR_INVOICE as creditSettlement) MUST
          // fail.
          final inv2 = (await settlement.openItem(
            OpenItemRequest(
              itemKind: OpenItemKind.arInvoice,
              entryId: nmValid.id.toString(),
              lineId: nmValid.lines[1].id,
              accountVersionId: nmValid.lines[1].accountVersionId.toString(),
              partyId: party,
              contractId: 'C-R1',
              currency: 'RUB',
              economicDate: date,
              origAmountMinor: 100,
              origBuBaseMinor: 100,
              origNuBaseMinor: 100,
              origVatMinor: 0,
            ),
          )).getOrThrow();
          final wrongRole = await settlement.settle(
            SettlementBatchRequest(
              batchKind: SettlementBatchKind.clearing,
              settlementMode: SettlementMode.clearingEntry,
              effectiveDate: date,
              idempotencyKey: 'r1-wrong-role',
              legs: [
                SettlementLegInput(
                  openItemId: inv['id']! as String,
                  legRole: SettlementLegRole.debitObligation,
                  clearAmountMinor: 50,
                ),
                SettlementLegInput(
                  openItemId: inv2['id']! as String,
                  legRole: SettlementLegRole.creditSettlement,
                  clearAmountMinor: 50,
                ),
              ],
            ),
          );
          expect(wrongRole.isErr, isTrue);
          expect(
            wrongRole.failureOrNull!.message,
            contains('ERR_SETTLEMENT_ROLE_KIND_MISMATCH'),
          );

          // Major #7: 100 -> clear 30 (b1) -> unallocate b1 -> clear 30 (b2)
          // -> attempt second unallocate of b1 with new key MUST fail, leaving
          // open balance at 70.
          final b1 = (await settlement.settle(
            SettlementBatchRequest(
              batchKind: SettlementBatchKind.clearing,
              settlementMode: SettlementMode.clearingEntry,
              effectiveDate: date,
              idempotencyKey: 'r1-b1',
              legs: [
                SettlementLegInput(
                  openItemId: inv['id']! as String,
                  legRole: SettlementLegRole.debitObligation,
                  clearAmountMinor: 30,
                ),
                SettlementLegInput(
                  openItemId: adv['id']! as String,
                  legRole: SettlementLegRole.creditSettlement,
                  clearAmountMinor: 30,
                ),
              ],
            ),
          )).getOrThrow();
          final u1 = await settlement.unallocate(
            batchId: b1.batch['id']! as String,
            effectiveDate: date,
            idempotencyKey: 'r1-u1',
            reason: 'first unalloc',
          );
          expect(u1.isOk, isTrue);

          final b2 = await settlement.settle(
            SettlementBatchRequest(
              batchKind: SettlementBatchKind.clearing,
              settlementMode: SettlementMode.clearingEntry,
              effectiveDate: date,
              idempotencyKey: 'r1-b2',
              legs: [
                SettlementLegInput(
                  openItemId: inv['id']! as String,
                  legRole: SettlementLegRole.debitObligation,
                  clearAmountMinor: 30,
                ),
                SettlementLegInput(
                  openItemId: adv['id']! as String,
                  legRole: SettlementLegRole.creditSettlement,
                  clearAmountMinor: 30,
                ),
              ],
            ),
          );
          expect(b2.isOk, isTrue);

          final u1Again = await settlement.unallocate(
            batchId: b1.batch['id']! as String,
            effectiveDate: date,
            idempotencyKey: 'r1-u1-second-key',
            reason: 'duplicate unalloc attempt',
          );
          expect(u1Again.isErr, isTrue);
          expect(
            u1Again.failureOrNull!.message,
            contains('ERR_SETTLEMENT_ALREADY_UNALLOCATED'),
          );
          final invAfter = (await f.storage.openItem(inv['id']! as String))!;
          expect(invAfter['open_amount_minor'], 70);
        },
      );
    });
  }

  for (final pg in [false, true]) {
    test(
      'FinSchemaModule upgrades populated BASE_SHA v1 ${pg ? 'PG' : 'SQLite'} '
      'database to P0.3 schema with posting_period backfill, historical seals, '
      'and FK integrity (R2 Blocker #1 & Major #2)',
      () async {
        final baseFin = FinSchemaModule(installAt: 1, upgradeAt: 2);
        final v1FinTables = [
          for (final c in baseFin.migrations.first.changes)
            if (c is CreateTable) c.table,
        ];
        final baseTax = TaxSchemaModule(
          installAt: 1,
          windowedSliceUpgradeAt: 2,
        );
        final v1TaxTables = [
          for (final c in baseTax.migrations.first.changes)
            if (c is CreateTable) c.table,
        ];

        final raw = await (pg
            ? data.Fixture.postgres()
            : data.Fixture.sqlite());
        try {
          final base = data.modules();
          final refSeeds = base.first.seeds.where(
            (s) => s.table != 'ref_jurisdiction',
          );
          final v1Db = await raw.open(
            schema: [
              RefTaxSchemaModule(seeds: [...refSeeds]),
              CoreSchemaModule(),
              DocSchemaModule(),
              SysSchemaModule(),
              _RegContentStub(),
              _FixedModule(
                key: 'tax',
                dependencies: const ['core', 'doc', 'ref'],
                prefixes: const {'tax_'},
                tables: v1TaxTables,
              ),
              _FixedModule(
                key: 'fin',
                dependencies: const [
                  'core',
                  'ref',
                  'doc',
                  'regc',
                  'tax',
                  'sys',
                ],
                prefixes: const {'fin_'},
                tables: v1FinTables,
              ),
            ],
          );

          // Seed a real historical BASE_SHA v1 entry before upgrading to v2.
          final jurId = data.id(901).toString();
          await raw.raw(
            'INSERT INTO "ref_jurisdiction" '
            '(id, created_at, parent_id, kind, code, path, name_i18n, '
            'valid_from, valid_to, recorded_at, superseded_by_id) '
            "VALUES ('$jurId', 0, NULL, 'country', 'RU', 'RU', "
            '\'{"ru":"Россия"}\', \'2020-01-01\', NULL, 0, NULL)',
            null,
          );
          final orgId = data.orgA.value.toString();
          await raw.raw(
            'INSERT INTO "core_organization" '
            '(id, created_at, name, country_jurisdiction_id, '
            'functional_currency, self_party_id, settings, '
            'period_locked_until, deleted_at) '
            "VALUES ('$orgId', 0, 'Org', '$jurId', 'RUB', NULL, '{}', "
            'NULL, NULL)',
            null,
          );
          final accDr = data.id(910).toString();
          final accCr = data.id(911).toString();
          final avDr = data.id(912).toString();
          final avCr = data.id(913).toString();
          final histEntryId = data.id(920).toString();
          final histLineDr = data.id(921).toString();
          final histLineCr = data.id(922).toString();
          final v1Fin = v1Db.forOrganization(data.orgA).finance;
          await v1Fin.createAccount({
            'id': accDr,
            'created_at': 1000,
            'code': '50',
            'kind': 'asset',
            'currency': 'RUB',
            'opened_on': '2025-01-01',
            'closed_on': null,
          });
          await v1Fin.createAccount({
            'id': accCr,
            'created_at': 1000,
            'code': '51',
            'kind': 'asset',
            'currency': 'RUB',
            'opened_on': '2025-01-01',
            'closed_on': null,
          });
          await raw.raw(
            'INSERT INTO "fin_account_version" '
            '(id, valid_from, valid_to, recorded_at, superseded_by_id, '
            'created_at, org_id, account_id, name_i18n, parent_path) '
            "VALUES ('$avDr', '2025-01-01', NULL, 1000, NULL, 1000, "
            "'$orgId', '$accDr', '{}', '50'), "
            "('$avCr', '2025-01-01', NULL, 1000, NULL, 1000, "
            "'$orgId', '$accCr', '{}', '51')",
            data.orgA,
          );
          await v1Fin.append(
            header: {
              'id': histEntryId,
              'created_at': 2000,
              'document_id': null,
              'occurred_on': '2026-01-15',
              'posted_at': 2000,
              'description': 'historical v1 entry',
              'reversal_of_id': null,
              'origin': 'manual',
              'posted_by': 'u1',
              'idempotency_key': 'hist-v1-1',
              'sequence': 1,
              'group_count': 1,
              'request_hash': 'hash-v1',
              'functional_currency': 'RUB',
              'classification_version': 1,
              'exact_emissions': '{}',
            },
            lines: [
              {
                'id': histLineDr,
                'created_at': 2000,
                'entry_id': histEntryId,
                'line_no': 0,
                'side': 'debit',
                'account_version_id': avDr,
                'amount_minor': 10000,
                'currency': 'RUB',
                'base_amount_minor': 10000,
                'exchange_rate_id': null,
                'article_id': null,
                'direction_id': null,
                'party_id': null,
                'tax_calculation_id': null,
                'ext': '{}',
              },
              {
                'id': histLineCr,
                'created_at': 2000,
                'entry_id': histEntryId,
                'line_no': 1,
                'side': 'credit',
                'account_version_id': avCr,
                'amount_minor': 10000,
                'currency': 'RUB',
                'base_amount_minor': 10000,
                'exchange_rate_id': null,
                'article_id': null,
                'direction_id': null,
                'party_id': null,
                'tax_calculation_id': null,
                'ext': '{}',
              },
            ],
            groups: [
              {
                'id': data.id(923).toString(),
                'created_at': 2000,
                'entry_id': histEntryId,
                'sequence': 1,
                'effective_date': '2026-01-15',
                'payload':
                    '{"orgId":"$orgId","effectiveDate":"2026-01-15"}',
              },
            ],
          );
          await v1Db.close();

          final v2Schema = [
            RefTaxSchemaModule(seeds: [...refSeeds]),
            CoreSchemaModule(),
            DocSchemaModule(),
            SysSchemaModule(),
            _RegContentStub(),
            TaxSchemaModule(windowedSliceUpgradeAt: 2),
            FinSchemaModule(upgradeAt: 2),
          ];
          final v2Db = await raw.open(version: 2, schema: v2Schema);

          // 1. Historical entry has backfilled posting_period = '2026-01'.
          final histRows = await raw.raw(
            'SELECT posting_period, book_code FROM "fin_journal_entry" '
            "WHERE id = '$histEntryId'",
            data.orgA,
          );
          expect(histRows, hasLength(1));
          expect(histRows.single['posting_period'], '2026-01');
          expect(histRows.single['book_code'], 'RSBU');

          // 1b. Historical 0-based line_no rows MUST be renumbered to 1..N
          //     on both SQLite and PostgreSQL.
          final histLineRows = await raw.raw(
            'SELECT id, line_no FROM "fin_journal_line" '
            "WHERE entry_id = '$histEntryId' ORDER BY line_no",
            data.orgA,
          );
          expect(histLineRows, hasLength(2));
          expect(
            {
              for (final r in histLineRows)
                r['id']! as String: r['line_no']! as int,
            },
            {histLineDr: 1, histLineCr: 2},
          );

          // 1c. New entries with line_no = 0 MUST be rejected by v2 CHECK
          //     (line_no BETWEEN 1 AND 9000) on both SQLite and PostgreSQL.
          final zeroLineEntry = data.id(934).toString();
          await expectLater(
            () => v2Db.forOrganization(data.orgA).finance.append(
              header: {
                'id': zeroLineEntry,
                'created_at': 4100,
                'document_id': null,
                'occurred_on': '2026-02-02',
                'posting_period': '2026-02',
                'book_code': 'RSBU',
                'posted_at': 4100,
                'description': 'bad line_no 0',
                'reversal_of_id': null,
                'origin': 'manual',
                'posted_by': 'u1',
                'idempotency_key': 'bad-line-no-0',
                'sequence': 3,
                'group_count': 1,
                'request_hash': 'hash-line-no-0',
                'functional_currency': 'RUB',
                'classification_version': 1,
                'exact_emissions': '{}',
              },
              lines: [
                {
                  'id': data.id(935).toString(),
                  'created_at': 4100,
                  'entry_id': zeroLineEntry,
                  'book_code': 'RSBU',
                  'line_no': 0,
                  'side': 'debit',
                  'account_version_id': avDr,
                  'amount_minor': 100,
                  'currency': 'RUB',
                  'base_amount_minor': 100,
                  'ext': '{}',
                },
                {
                  'id': data.id(936).toString(),
                  'created_at': 4100,
                  'entry_id': zeroLineEntry,
                  'book_code': 'RSBU',
                  'line_no': 1,
                  'side': 'credit',
                  'account_version_id': avCr,
                  'amount_minor': 100,
                  'currency': 'RUB',
                  'base_amount_minor': 100,
                  'ext': '{}',
                },
              ],
              groups: [
                {
                  'id': data.id(937).toString(),
                  'created_at': 4100,
                  'entry_id': zeroLineEntry,
                  'sequence': 3,
                  'effective_date': '2026-02-02',
                  'payload':
                      '{"orgId":"$orgId","effectiveDate":"2026-02-02"}',
                },
              ],
            ),
            throwsA(anything),
          );

          // 2. Historical entry is sealed in fin_entry_seal.
          final sealRows = await raw.raw(
            'SELECT entry_id, book_code FROM "fin_entry_seal" '
            "WHERE entry_id = '$histEntryId'",
            data.orgA,
          );
          expect(sealRows, hasLength(1));
          expect(sealRows.single['entry_id'], histEntryId);
          expect(sealRows.single['book_code'], 'RSBU');

          // 3. Appending an extra debit line to the historical BASE_SHA entry
          //    MUST fail (I1 protection via fin_entry_seal on SQLite and
          //    fin_append on PostgreSQL).
          final rogueLineId = data.id(929).toString();
          await expectLater(
            () => raw.raw(
              'INSERT INTO "fin_journal_line" '
              '(id, created_at, org_id, entry_id, book_code, line_no, side, '
              'account_version_id, amount_minor, currency, base_amount_minor, '
              'nu_amount_minor, qty_micro, is_red_storno, is_sensitive_entry, '
              'ext) '
              "VALUES ('$rogueLineId', 3000, '$orgId', '$histEntryId', "
              "'RSBU', 3, 'debit', '$avDr', 5000, 'RUB', 5000, 0, 0, "
              "${pg ? 'FALSE, FALSE' : '0, 0'}, '{}')",
              data.orgA,
            ),
            throwsA(anything),
          );

          if (pg) {
            // 4. PG FK verification: fin_journal_line MUST have FKs targeting
            //    fin_dimension_set(org_id, id) and
            //    fin_journal_entry(org_id, id, book_code), not just matching
            //    by ordinal constraint name.
            final fkRows = await raw.raw(
              'SELECT t.relname AS target_table, '
              'array_to_string(ARRAY( '
              '  SELECT a.attname '
              '  FROM unnest(c.conkey) WITH ORDINALITY AS k(attnum, ord) '
              '  JOIN pg_attribute a '
              '    ON a.attrelid = c.conrelid AND a.attnum = k.attnum '
              '  ORDER BY k.ord '
              "), ',') AS src_cols "
              'FROM pg_constraint c '
              'JOIN pg_class t ON t.oid = c.confrelid '
              "WHERE c.conrelid = 'fin_journal_line'::regclass "
              "AND c.contype = 'f'",
              null,
            );
            final fkPairs = {
              for (final r in fkRows)
                '${r['target_table']}:${r['src_cols']}',
            };
            expect(
              fkPairs,
              containsAll([
                'fin_dimension_set:org_id,dimension_set_id',
                'fin_journal_entry:org_id,entry_id,book_code',
                'fin_journal_line:org_id,storno_of_line_id',
                'tax_calculation:org_id,tax_calculation_id',
              ]),
            );

            // 4b. PG v2 CHECK constraints on fin_journal_line MUST include
            //     line_no BETWEEN 1 AND 9000 and is_red_storno sign rules.
            final lineChecks = await raw.raw(
              'SELECT pg_get_constraintdef(oid) AS def FROM pg_constraint '
              "WHERE conrelid = 'fin_journal_line'::regclass "
              "AND contype = 'c'",
              null,
            );
            final checkDefs = [
              for (final r in lineChecks) r['def']! as String,
            ];
            expect(
              checkDefs.any(
                (d) => d.contains('line_no') && d.contains('9000'),
              ),
              isTrue,
              reason: 'Missing line_no BETWEEN 1 AND 9000 CHECK: $checkDefs',
            );
            expect(
              checkDefs.any((d) => d.contains('is_red_storno')),
              isTrue,
              reason: 'Missing v2 is_red_storno CHECK: $checkDefs',
            );

            // Attempting to post a new entry referencing a nonexistent
            // dimension_set_id MUST be rejected by the FK constraint.
            final badDimEntry = data.id(930).toString();
            final badDimId = data.id(999).toString();
            await expectLater(
              () => v2Db.forOrganization(data.orgA).finance.append(
                header: {
                  'id': badDimEntry,
                  'created_at': 4000,
                  'document_id': null,
                  'occurred_on': '2026-02-01',
                  'posting_period': '2026-02',
                  'book_code': 'RSBU',
                  'posted_at': 4000,
                  'description': 'bad dim fk',
                  'reversal_of_id': null,
                  'origin': 'manual',
                  'posted_by': 'u1',
                  'idempotency_key': 'bad-dim-fk',
                  'sequence': 2,
                  'group_count': 1,
                  'request_hash': 'hash-bad-dim',
                  'functional_currency': 'RUB',
                  'classification_version': 1,
                  'exact_emissions': '{}',
                },
                lines: [
                  {
                    'id': data.id(931).toString(),
                    'created_at': 4000,
                    'entry_id': badDimEntry,
                    'book_code': 'RSBU',
                    'line_no': 1,
                    'side': 'debit',
                    'account_version_id': avDr,
                    'amount_minor': 100,
                    'currency': 'RUB',
                    'base_amount_minor': 100,
                    'dimension_set_id': badDimId,
                    'ext': '{}',
                  },
                  {
                    'id': data.id(932).toString(),
                    'created_at': 4000,
                    'entry_id': badDimEntry,
                    'book_code': 'RSBU',
                    'line_no': 2,
                    'side': 'credit',
                    'account_version_id': avCr,
                    'amount_minor': 100,
                    'currency': 'RUB',
                    'base_amount_minor': 100,
                    'ext': '{}',
                  },
                ],
                groups: [
                  {
                    'id': data.id(933).toString(),
                    'created_at': 4000,
                    'entry_id': badDimEntry,
                    'sequence': 2,
                    'effective_date': '2026-02-01',
                    'payload':
                        '{"orgId":"$orgId","effectiveDate":"2026-02-01"}',
                  },
                ],
              ),
              throwsA(anything),
            );
          } else {
            final entryCols = await raw.raw(
              'PRAGMA table_info("fin_journal_entry")',
              null,
            );
            expect(
              entryCols.map((r) => r['name']),
              containsAll(['book_code', 'posting_period', 'storno_scope']),
            );
            final balCols = await raw.raw(
              'PRAGMA table_info("fin_balance_projection")',
              null,
            );
            expect(balCols.map((r) => r['name']), contains('book_code'));
            final newTables = await raw.raw(
              "SELECT name FROM sqlite_master WHERE type='table' AND name IN "
              "('fin_storno_ceiling', 'fin_entry_seal', 'fin_open_item', "
              "'fin_settlement_batch', 'fin_settlement_leg', "
              "'tax_period_lock')",
              null,
            );
            expect(newTables, hasLength(6));
          }

          // Reopen upgraded v2 database cleanly to verify idempotency.
          await v2Db.close();
          final reopened = await raw.open(version: 2, schema: v2Schema);
          await reopened.close();
        } finally {
          await raw.close();
        }
      },
    );
  }
}

final class _FixedModule extends SchemaModule {
  _FixedModule({
    required this.key,
    required this.dependencies,
    required this.prefixes,
    required this.tables,
  });
  @override
  final String key;
  @override
  final List<String> dependencies;
  @override
  final Set<String> prefixes;
  @override
  final List<SchemaTable> tables;
}

final class _RegContentStub extends SchemaModule {
  @override
  String get key => 'regc';
  @override
  Set<String> get prefixes => const {'regc_'};
  @override
  List<SchemaTable> get tables => [
    SchemaTable(
      name: 'regc_package',
      columns: const [
        SchemaColumn('id', StorageType.text),
        SchemaColumn('created_at', StorageType.int64),
      ],
    ),
  ];
}
