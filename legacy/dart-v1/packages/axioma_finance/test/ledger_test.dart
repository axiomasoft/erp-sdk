import 'package:axioma_contracts/axioma_contracts.dart';
import 'package:test/test.dart';
import '../../axioma_data/test/support/harness.dart' as data;
import '../../axioma_tax/test/support/storage.dart' as tax;
import 'support/fixture.dart';

void main() {
  for (final pg in [false, true]) {
    group(pg ? 'PostgreSQL' : 'SQLite', () {
      late FinanceFixture f;
      late Ulid a;
      late Ulid b;
      setUp(() async {
        f = await FinanceFixture.open(postgres: pg);
        a = await f.account('a');
        b = await f.account('b');
      });
      tearDown(() => f.close());
      test(
        'atomic balanced post, retry rights, conflict, version-frozen reversal',
        () async {
          final ledger = Ledger(context: f.context);
          final request = f.request(a, b, 'one');
          final result = await ledger.post(request);
          expect(
            result.isOk,
            isTrue,
            reason: result.failureOrNull is InfraFailure
                ? (result.failureOrNull! as InfraFailure).cause.toString()
                : result.failureOrNull.toString(),
          );
          final entry = result.getOrThrow();
          expect(entry.firstSequence, 1);
          expect((await ledger.post(request)).getOrThrow().id, entry.id);
          expect(
            (await ledger.post(
              f.request(a, b, 'one', amount: 101),
            )).failureOrNull,
            isA<ConflictFailure>(),
          );
          f.policy.denied.add('fin.entry.read');
          expect(
            (await ledger.post(request)).failureOrNull,
            isA<PermissionFailure>(),
          );
          f.policy.denied.clear();
          final old = (await f.storage.accountVersion(
            a.toString(),
            '2026-01-05',
          ))!;
          await f.accounts.versions.supersede(
            AccountVersion({...old, 'name_i18n': '{"en":"changed"}'}),
            supersedes: [old['id']! as String],
          );
          final reversed = (await ledger.reverse(
            ReverseRequest(
              originalId: entry.id,
              occurredOn: const BusinessDate(2026, 2, 1),
              idempotencyKey: 'undo',
              description: 'correction',
            ),
          )).getOrThrow();
          for (var i = 0; i < entry.lines.length; i++) {
            expect(
              reversed.lines[i].accountVersionId,
              entry.lines[i].accountVersionId,
            );
            expect(reversed.lines[i].amount, entry.lines[i].amount);
            expect(reversed.lines[i].side, entry.lines[i].side.reversed);
          }
          expect(
            (await ledger.reverse(
              ReverseRequest(
                originalId: entry.id,
                occurredOn: const BusinessDate(2026, 2, 1),
                idempotencyKey: 'other',
                description: 'correction',
              ),
            )).failureOrNull,
            isA<ConflictFailure>(),
          );
          await f.balance.rebuild();
          expect(
            (await f.balance.read()).map((r) => r['balance_minor']),
            everyElement(0),
          );
          expect(await ledger.storage.head(data.orgA), 2);
          expect(
            await f.db
                .forOrganization(data.orgB)
                .finance
                .entry(entry.id.toString()),
            isNull,
          );
          expect(
            () => ledger.storage.read(data.orgB, after: 0, through: 2),
            throwsArgumentError,
          );
        },
      );
      test(
        'period close/reopen, obligations and no effects on refusals',
        () async {
          final ledger = Ledger(context: f.context);
          final periods = PeriodCloseService(f.context);
          final close = (await periods.close(
            const CloseRequest(
              periodEnd: BusinessDate(2026, 1, 31),
              kind: 'soft',
              reason: 'month',
            ),
          )).getOrThrow();
          expect(
            (await ledger.post(f.request(a, b, 'blocked'))).failureOrNull,
            isA<PeriodClosedFailure>(),
          );
          f.policy.denied.add('fin.period.post_locked');
          expect(
            (await ledger.post(
              f.request(a, b, 'blocked', reason: 'adjustment'),
            )).failureOrNull,
            isA<PermissionFailure>(),
          );
          f.policy.denied.clear();
          expect(
            (await ledger.post(
              f.request(a, b, 'override', reason: 'adjustment'),
            )).isOk,
            isTrue,
          );
          await periods.reopen(
            ReopenRequest(closeId: close.id, reason: 'reopen'),
          );
          final hard = (await periods.close(
            const CloseRequest(
              periodEnd: BusinessDate(2026, 1, 31),
              kind: 'hard',
              reason: 'final',
            ),
          )).getOrThrow();
          expect(
            (await ledger.post(
              f.request(a, b, 'hard', reason: 'adjustment'),
            )).failureOrNull,
            isA<PeriodClosedFailure>(),
          );
          await periods.reopen(
            ReopenRequest(closeId: hard.id, reason: 'correct'),
          );
          f.policy.obligations.add(const DualControlObligation());
          expect(
            (await ledger.post(f.request(a, b, 'dual'))).failureOrNull,
            isA<PermissionFailure>(),
          );
          expect(await f.storage.head(data.orgA), 1);
        },
      );
      test(
        'trusted functional ABAC attrs and explicit command boundary',
        () async {
          final ledger = Ledger(context: f.context);
          f.policy.predicate = (action, resource) =>
              action != 'fin.entry.post' ||
              (resource.attrs['currency'] == 'RUB' &&
                  resource.attrs['state'] == 'draft' &&
                  (resource.attrs['amount_minor']! as int) <= 100);
          final request = f.request(a, b, 'limit');
          expect((await ledger.post(request)).isOk, isTrue);
          expect(
            (await ledger.post(
              f.request(a, b, 'too-much', amount: 101),
            )).failureOrNull,
            isA<PermissionFailure>(),
          );
          expect((await ledger.post(request)).isOk, isTrue);
          expect(
            (await f.storage.transaction(
              () => ledger.post(f.request(a, b, 'nested')),
            )).failureOrNull,
            isA<ValidationFailure>(),
          );
        },
      );
      test('concurrent durable retries allocate one prefix', () async {
        final ledger = Ledger(context: f.context);
        final request = f.request(a, b, 'parallel');
        final results = await Future.wait(
          List.generate(6, (_) => ledger.post(request)),
        );
        expect(results.map((r) => r.getOrThrow().id).toSet(), hasLength(1));
        expect(await f.storage.head(data.orgA), 1);
      });
      test(
        'true content resolver calculates exact raw, checkpoints and replay',
        () async {
          final t = tax.TaxFixture(f.raw, f.db);
          // Separate test generators must not overlap the financial ULIDs.
          t.clock.now = DateTime.utc(2026, 6);
          (t.repositories.ids as dynamic).counter = 100000;
          final j = await t.jurisdiction('test');
          await t.taxRule(j.id, value: 104000000);
          final vat = VatCalculator(
            readPort: TaxRuleReadRepository(t.repositories),
            clock: f.clock,
            engineVersion: 'test',
            selector: (request, doc, lines) => TaxSelection(
              facts: TaxFacts(
                orgId: data.orgA.value.toString(),
                dates: FactDates(docDate: request.occurredOn),
                payerKind: 'ip',
                jurisdictionId: j.id,
                minorPerMajor: 100,
                lines: [
                  LineFacts(lineId: 'l', amount: request.legs.first.amount),
                ],
              ),
              bases: [
                const BaseClassification(
                  metricKey: 'turnover',
                  dateBasis: DateBasis.accrual,
                ),
              ],
            ),
          );
          final ledger = Ledger(context: f.context, tax: vat);
          final first = (await ledger.post(
            f.request(a, b, 'tax'),
          )).getOrThrow();
          expect(first.header['exact_emissions'], contains('10.4'));
          expect(first.lines.first.taxCalculationId, isNotNull);
          final state = await ledger.payer.catchUp();
          expect(state.watermark, 1);
          expect((await ledger.payer.rebuild()).toJson(), state.toJson());
          final saved = await f.context.access.taxCalculations.read(
            first.lines.first.taxCalculationId!,
          );
          expect(saved, isNotNull);
          final second = (await ledger.post(
            f.request(a, b, 'tax2'),
          )).getOrThrow();
          expect(second.firstSequence, 2);
          await ledger.reverse(
            ReverseRequest(
              originalId: first.id,
              occurredOn: const BusinessDate(2026, 2, 1),
              idempotencyKey: 'taxundo',
              description: 'undo',
            ),
          );
          final after = await ledger.payer.catchUp();
          expect(after.watermark, 3);
          expect((await ledger.payer.rebuild()).toJson(), after.toJson());
        },
      );
    });
  }
}
