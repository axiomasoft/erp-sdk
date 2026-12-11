import 'dart:async';
import 'dart:convert';

import 'package:axioma_contracts/axioma_contracts.dart';
import 'package:axioma_data/axioma_data.dart';
import 'package:test/test.dart';

import '../../../axioma_finance/test/support/fixture.dart';
// Integration schema only; data has no production dependency on regcontent.
// ignore: avoid_relative_lib_imports
import '../../../axioma_regcontent/lib/axioma_regcontent.dart';
import '../../../axioma_tax/test/support/domain.dart' show TestIds;
import '../../../axioma_tax/test/support/storage.dart' as tax;
import '../support/harness.dart' as data;
import '../tax_content/support.dart';

// Publishes only after the coherent read-only content transaction has ended.
final class PublishingPort implements TaxRuleReadPort {
  PublishingPort(this.delegate, this.onPinned);
  final TaxRuleReadPort delegate;
  final Future<void> Function(CandidateSet) onPinned;
  @override
  Future<CandidateSet> read({
    required FactDates dates,
    required String jurisdictionId,
    required Set<String> specialZoneIds,
    required String fingerprint,
    required DateTime observedAt,
    String? regimeCode,
    DateTime? knowledgeAt,
  }) async {
    final pinned = await delegate.read(
      dates: dates,
      jurisdictionId: jurisdictionId,
      specialZoneIds: specialZoneIds,
      fingerprint: fingerprint,
      observedAt: observedAt,
      regimeCode: regimeCode,
      knowledgeAt: knowledgeAt,
    );
    await onPinned(pinned);
    return pinned;
  }
}

Future<void> failureTrigger(
  FinanceFixture f, {
  required bool pg,
  required String table,
  bool update = false,
}) async {
  final op = update ? 'UPDATE' : 'INSERT';
  if (pg) {
    await f.raw.raw(
      'CREATE OR REPLACE FUNCTION injected_failure() '
      "RETURNS trigger LANGUAGE plpgsql AS 'BEGIN "
      "RAISE EXCEPTION ''injected failure''; END'",
      null,
    );
    await f.raw.raw(
      'CREATE TRIGGER injected_failure BEFORE $op ON '
      '"$table" FOR EACH ROW EXECUTE FUNCTION '
      'injected_failure()',
      null,
    );
  } else {
    await f.raw.raw(
      'CREATE TRIGGER injected_failure BEFORE $op ON '
      "$table BEGIN SELECT RAISE(ABORT,'injected "
      "failure'); END",
      null,
    );
  }
}

Future<void> removeTrigger(
  FinanceFixture f, {
  required bool pg,
  required String table,
}) => f.raw
    .raw(
      pg
          ? 'DROP TRIGGER injected_failure ON "$table"'
          : 'DROP TRIGGER injected_failure',
      null,
    )
    .then((_) {});
Future<VatCalculator> vat(
  FinanceFixture f, {
  bool mixed = false,
  bool cumulative = false,
}) async {
  final content = tax.TaxFixture(f.raw, f.db);
  (content.repositories.ids as TestIds).counter = 100000;
  final j = await content.jurisdiction('tax');
  final rule = await content.taxRule(j.id, value: 104000000);
  if (cumulative) {
    await content.repositories
        .table('tax_rule')
        .supersede(
          TaxTemporalRecord({
            ...rule.values,
            'rounding':
                '{"unit":"minor", "mode":"half_even", '
                '"scope":"per_payer_period"}',
          }),
          supersedes: [rule.id],
        );
  }
  if (mixed) {
    await content.taxRule(j.id, key: 'cash', basis: 'cash', value: 200000000);
  }
  return VatCalculator(
    readPort: TaxRuleReadRepository(content.repositories),
    clock: f.clock,
    engineVersion: 'test',
    selector: (request, doc, rows) => TaxSelection(
      facts: TaxFacts(
        orgId: data.orgA.value.toString(),
        dates: FactDates(
          docDate: request.occurredOn,
          paymentDate: mixed ? const BusinessDate(2027, 1, 2) : null,
        ),
        payerKind: 'ip',
        jurisdictionId: j.id,
        minorPerMajor: 100,
        lines: [LineFacts(lineId: 'l', amount: request.legs.first.amount)],
      ),
      bases: [
        const BaseClassification(
          metricKey: 'turnover',
          dateBasis: DateBasis.accrual,
        ),
      ],
    ),
  );
}

Future<void> seedUser(FinanceFixture f) => insertSeed(
  f.raw,
  SchemaSeed('core_user', {
    'id': 'user',
    'created_at': 0,
    'email': 'user@test.invalid',
    'password_hash': null,
    'name': 'User',
    'status': 'active',
  }),
);
void main() {
  for (final pg in [false, true]) {
    group(pg ? 'PostgreSQL storage' : 'SQLite storage', () {
      test(
        'forward install, reopen registry, schema dependencies and protections',
        () async {
          final raw = await (pg
              ? data.Fixture.postgres()
              : data.Fixture.sqlite());
          addTearDown(raw.close);
          final base = <SchemaModule>[
            RefTaxSchemaModule(),
            CoreSchemaModule(),
            DocSchemaModule(),
            SysSchemaModule(),
          ];
          await raw.open(schema: base);
          final upgraded = [
            ...base,
            RegcSchemaModule(installAt: 2),
            TaxSchemaModule(installAt: 2),
            FinSchemaModule(installAt: 2),
          ];
          await raw.open(schema: upgraded, version: 2);
          await raw.open(schema: upgraded, version: 2);
          expect(
            await raw.raw('SELECT COUNT(*) AS n FROM fin_journal_entry', null),
            [
              {'n': 0},
            ],
          );
          await insertSeed(
            raw,
            SchemaSeed('regc_package', {
              'id': 'pack',
              'created_at': 0,
              'version': '2026.09.1',
              'channel': 'stable',
              'scope': '{}',
              'content_schema_version': 1,
              'signature_meta': '{}',
              'manifest_hash': 'synthetic',
            }),
          );
          await raw.raw(
            'INSERT INTO regc_apply_log '
            '(id,created_at,package_id,applied_at,sdk_version,'
            'items_applied,golden_passed,status,error,supersedes_log_id) '
            "VALUES ('log',0,'pack',0,'0.1.0',0,"
            "${pg ? 'false' : '0'},'failed',NULL,NULL)",
            null,
          );
          await expectLater(
            raw.raw("UPDATE regc_apply_log SET status='success'", null),
            throwsA(anything),
          );
          await expectLater(
            AxiomaDatabase.compose(
              connection: raw.connection,
              modules: [...base, FinSchemaModule()],
            ),
            throwsStateError,
          );
        },
      );
      test(
        'rollback at tax header, steps, entry, legs, '
        'groups, document and audit boundaries',
        () async {
          final f = await FinanceFixture.open(postgres: pg);
          addTearDown(f.close);
          final a = await f.account('a');
          final b = await f.account('b');
          await seedUser(f);
          final calculator = await vat(f);
          final ledger = Ledger(context: f.context, tax: calculator);
          final docId = f.ids.next();
          (await f.context.access.documents.createDraft(
            id: docId,
            number: 'test',
            date: const BusinessDate(2026, 1, 5),
            currency: 'RUB',
            totalMinor: 100,
            totalTaxMinor: 0,
            createdAtEpoch: 0,
          )).getOrThrow();
          final stamp = (await f.storage.documentStamp(docId.toString()))!;
          final plain = f.request(a, b, 'atomic');
          final request = PostRequest(
            occurredOn: plain.occurredOn,
            description: plain.description,
            origin: plain.origin,
            idempotencyKey: 'atomic',
            legs: plain.legs,
            documentId: docId,
            documentStamp: stamp,
          );
          for (final table in [
            'tax_calculation',
            'tax_calc_step',
            'fin_journal_entry',
            'fin_journal_line',
            'fin_posting_group',
            'doc_document',
            'sys_audit_record',
          ]) {
            await failureTrigger(
              f,
              pg: pg,
              table: table,
              update: table == 'doc_document',
            );
            final result = await ledger.post(request);
            expect(result.isErr, isTrue, reason: table);
            expect(await f.storage.head(data.orgA), 0, reason: table);
            expect(
              (await f.storage.document(docId.toString()))!['status'],
              'draft',
            );
            for (final t in [
              'tax_calculation',
              'tax_calc_step',
              'fin_journal_entry',
              'fin_journal_line',
              'fin_posting_group',
              'tax_payer_state',
              'sys_audit_record',
            ]) {
              expect(
                (await f.raw.raw(
                  'SELECT COUNT(*) AS n FROM $t',
                  null,
                )).single['n'],
                0,
                reason: '$table → $t',
              );
            }
            await removeTrigger(f, pg: pg, table: table);
          }
          final entry = (await ledger.post(request)).getOrThrow();
          expect(entry.lines.first.taxCalculationId, isNotNull);
          final audits = await f.raw.raw(
            'SELECT correlation_id, object_id FROM sys_audit_record '
            "WHERE action = 'fin.entry.post'",
            data.orgA,
          );
          expect(audits, isNotEmpty);
          for (final row in audits) {
            expect(row['correlation_id'], f.correlationId.toOtlpTraceId());
            expect(row['correlation_id'], isNot(row['object_id']));
          }
          expect(
            (await f.storage.document(docId.toString()))!['status'],
            'posted',
          );
          await expectLater(
            f.raw.raw(
              "UPDATE doc_document SET status='draft' WHERE id='$docId'",
              null,
            ),
            throwsA(anything),
          );
          await expectLater(
            f.raw.raw(
              'INSERT INTO doc_line '
              '(id,created_at,org_id,document_id,line_no,qty_nano,'
              'price_minor,amount_minor,ext) '
              "VALUES ('late',0,'${data.orgA.value}','$docId',0,1,1,1,'{}')",
              null,
            ),
            throwsA(anything),
          );
          await expectLater(
            f.raw.raw(
              'UPDATE fin_journal_line SET base_amount_minor=101',
              null,
            ),
            throwsA(anything),
          );
          expect((await ledger.post(request)).getOrThrow().id, entry.id);
        },
      );
      test(
        'mixed years, retro insertion, empty '
        'contributions, committed restart and replay',
        () async {
          final f = await FinanceFixture.open(postgres: pg);
          addTearDown(f.close);
          final a = await f.account('a');
          final b = await f.account('b');
          final ledger = Ledger(
            context: f.context,
            tax: await vat(f, mixed: true),
            onCommitted: (_) => throw StateError('crash after commit'),
          );
          final one = (await ledger.post(
            f.request(a, b, 'mixed'),
          )).getOrThrow();
          expect(one.firstSequence, 1);
          expect(one.lastSequence, 2);
          final initial = await ledger.payer.catchUp();
          expect(initial.metrics.values.map((v) => v.periodYear).toSet(), {
            2026,
            2027,
          });
          await ledger.post(
            f.request(a, b, 'retro', date: const BusinessDate(2025, 12, 31)),
          );
          final state = await ledger.payer.catchUp();
          expect(state.metrics.values.map((v) => v.periodYear).toSet(), {
            2025,
            2026,
            2027,
          });
          expect(state.watermark, 4);
          expect((await ledger.payer.rebuild()).toJson(), state.toJson());
          final repo = TaxCalculationRepository(
            storage: f.context.access.taxCalculations,
            clock: f.clock,
            ids: f.ids,
          );
          final saved = (await repo.read(one.lines.first.taxCalculationId!))!;
          final content = tax.TaxFixture(f.raw, f.db);
          (content.repositories.ids as TestIds).counter = 200000;
          content.clock.now = DateTime.utc(2026, 7);
          final oldRule = (await f.raw.raw(
            'SELECT rule_key,date_basis FROM tax_rule WHERE '
            "id='${saved.result.trace.steps.first.ruleVersionId}'",
            null,
          )).single;
          await content.taxRule(
            saved.facts.jurisdictionId,
            value: 210000000,
            key: oldRule['rule_key']! as String,
            basis: oldRule['date_basis']! as String,
            supersedes: [saved.result.trace.steps.first.ruleVersionId],
          );
          final replay = await content.resolver().resolve(
            dates: saved.facts.dates,
            jurisdictionId: saved.facts.jurisdictionId,
            context: saved.facts,
            knowledgeAt: saved.result.trace.rulesetKnowledgeAt,
          );
          expect(
            calculate(ruleset: replay, facts: saved.facts).trace.traceHash,
            saved.result.trace.traceHash,
          );
          final empty = Ledger(context: f.context);
          final posted = (await empty.post(
            f.request(a, b, 'empty'),
          )).getOrThrow();
          expect(
            (jsonDecode(posted.groups.single['payload']! as String)
                as Map)['deltas'],
            isEmpty,
          );
          expect((await empty.payer.catchUp()).watermark, 5);
          // Simulate process restart by opening a second composed connection.
          await f.db.close();
          final reopened = await AxiomaDatabase.compose(
            connection: f.raw.connection,
            modules: [
              RefTaxSchemaModule(),
              CoreSchemaModule(),
              DocSchemaModule(),
              SysSchemaModule(),
              tax.RegContentHost(),
              TaxSchemaModule(),
              FinSchemaModule(),
            ],
          );
          addTearDown(reopened.close);
          final storage = reopened.forOrganization(data.orgA).finance;
          expect(await storage.head(data.orgA), 5);
          expect(
            (await storage.byKey('mixed'))!.header['id'],
            one.id.toString(),
          );
        },
      );
      test(
        'D58 pin survives publication; facts include a new prefix',
        () async {
          final f = await FinanceFixture.open(postgres: pg);
          addTearDown(f.close);
          final a = await f.account('a');
          final b = await f.account('b');
          final calculator = await vat(f);
          final content = tax.TaxFixture(f.raw, f.db);
          (content.repositories.ids as TestIds).counter = 200000;
          String? pinnedId;
          final port = PublishingPort(calculator.readPort, (snapshot) async {
            pinnedId = snapshot.rules.single.id;
            content.clock.now = DateTime.utc(2026, 7);
            await content.taxRule(
              snapshot.rules.single.jurisdictionId,
              value: 210000000,
              supersedes: [pinnedId!],
            );
            (await Ledger(
              context: f.context,
            ).post(f.request(a, b, 'before-lock'))).getOrThrow();
          });
          final pinnedVat = VatCalculator(
            readPort: port,
            selector: calculator.selector,
            clock: f.clock,
            engineVersion: 'test',
          );
          final posted = (await Ledger(
            context: f.context,
            tax: pinnedVat,
          ).post(f.request(a, b, 'pinned'))).getOrThrow();
          expect(posted.firstSequence, 2);
          final repo = TaxCalculationRepository(
            storage: f.context.access.taxCalculations,
            clock: f.clock,
            ids: f.ids,
          );
          final saved = (await repo.read(
            posted.lines.first.taxCalculationId!,
          ))!;
          expect(saved.result.trace.steps.first.ruleVersionId, pinnedId);
          expect(saved.result.amountsPerTax['test']!.amountMinor, 10);
          expect(saved.facts.requiredWatermark, 1);
          final request = f.request(a, b, 'stale-direct');
          final prepared = (await calculator.prepare(request, f.storage))!;
          await expectLater(
            pinnedVat.calculatePrepared(
              prepared: prepared,
              request: request,
              storage: f.storage,
              state: PayerState.empty(data.orgA.value.toString()),
              head: 2,
              currency: 'RUB',
              factor: 100,
            ),
            throwsArgumentError,
          );
          expect(await f.storage.head(data.orgA), 2);
        },
      );
      test(
        'cumulative raw through H; preparation facts cannot drift',
        () async {
          final f = await FinanceFixture.open(postgres: pg);
          addTearDown(f.close);
          final a = await f.account('a');
          final b = await f.account('b');
          final calculator = await vat(f, cumulative: true);
          final ledger = Ledger(context: f.context, tax: calculator);
          final first = (await ledger.post(
            f.request(a, b, 'cumulative1'),
          )).getOrThrow();
          final second = (await ledger.post(
            f.request(a, b, 'cumulative2'),
          )).getOrThrow();
          final repo = TaxCalculationRepository(
            storage: f.context.access.taxCalculations,
            clock: f.clock,
            ids: f.ids,
          );
          final saved1 = (await repo.read(
            first.lines.first.taxCalculationId!,
          ))!;
          final saved2 = (await repo.read(
            second.lines.first.taxCalculationId!,
          ))!;
          expect(saved1.result.amountsPerTax['test']!.amountMinor, 10);
          expect(saved2.result.amountsPerTax['test']!.amountMinor, 11);
          expect(saved2.facts.requiredWatermark, 1);
          expect(saved2.facts.accumulators['test.raw_ytd']!.rawDecimal, '10.4');
          final before = await ledger.payer.catchUp();
          var calls = 0;
          final unstable = VatCalculator(
            readPort: calculator.readPort,
            clock: f.clock,
            engineVersion: 'test',
            selector: (request, doc, rows) {
              final selection = calculator.selector(request, doc, rows)!;
              calls++;
              final facts = selection.facts;
              return TaxSelection(
                facts: TaxFacts(
                  orgId: facts.orgId,
                  dates: facts.dates,
                  payerKind: facts.payerKind,
                  jurisdictionId: facts.jurisdictionId,
                  minorPerMajor: 100,
                  lines: [
                    LineFacts(
                      lineId: 'l',
                      amount: Money(calls == 1 ? 100 : 101, 'RUB'),
                    ),
                  ],
                ),
                bases: selection.bases,
              );
            },
          );
          final rejected = await Ledger(
            context: f.context,
            tax: unstable,
          ).post(f.request(a, b, 'unstable'));
          expect(rejected.failureOrNull, isA<ConflictFailure>());
          expect(await f.storage.head(data.orgA), 2);
          expect((await ledger.payer.catchUp()).toJson(), before.toJson());
        },
      );
      test(
        'source gap/version corruption fails closed; bad sum never commits',
        () async {
          final f = await FinanceFixture.open(postgres: pg);
          addTearDown(f.close);
          final a = await f.account('a');
          final b = await f.account('b');
          final ledger = Ledger(context: f.context);
          final entry = (await ledger.post(
            f.request(a, b, 'one'),
          )).getOrThrow();
          final bad = PostRequest(
            occurredOn: entry.occurredOn,
            description: 'bad',
            origin: 'manual',
            idempotencyKey: 'bad',
            legs: [
              PostLeg(
                accountId: a,
                side: PostingSide.debit,
                amount: const Money(101, 'RUB'),
              ),
              PostLeg(
                accountId: b,
                side: PostingSide.credit,
                amount: const Money(100, 'RUB'),
              ),
            ],
          );
          expect(
            (await ledger.post(bad)).failureOrNull,
            isA<ValidationFailure>(),
          );
          expect(await f.storage.head(data.orgA), 1);
          if (pg) {
            await f.raw.raw(
              'ALTER TABLE fin_journal_entry DISABLE TRIGGER fin_immutable',
              null,
            );
          } else {
            await f.raw.raw(
              'DROP TRIGGER fin_journal_entry_immutable_update',
              null,
            );
          }
          await f.raw.raw(
            'UPDATE fin_journal_entry SET classification_version=2',
            null,
          );
          await expectLater(ledger.payer.rebuild(), throwsStateError);
          await expectLater(f.balance.rebuild(), throwsStateError);
          await f.raw.raw(
            'UPDATE fin_journal_entry SET classification_version=1',
            null,
          );
          if (pg) {
            await f.raw.raw(
              'ALTER TABLE fin_journal_line DISABLE TRIGGER fin_immutable',
              null,
            );
          } else {
            await f.raw.raw(
              'DROP TRIGGER fin_journal_line_immutable_update',
              null,
            );
          }
          await f.raw.raw(
            'UPDATE fin_journal_line SET base_amount_minor=101 '
            "WHERE side='debit'",
            null,
          );
          await expectLater(f.balance.rebuild(), throwsStateError);
          await f.raw.raw(
            'UPDATE fin_journal_line SET base_amount_minor=100 '
            "WHERE side='debit'",
            null,
          );

          if (pg) {
            await f.raw.raw(
              'ALTER TABLE fin_posting_group DISABLE TRIGGER fin_immutable',
              null,
            );
          } else {
            await f.raw.raw(
              'DROP TRIGGER fin_posting_group_immutable_delete',
              null,
            );
          }
          await f.raw.raw('DELETE FROM fin_posting_group', null);
          await expectLater(
            f.storage.read(data.orgA, after: 0, through: 1),
            throwsStateError,
          );
        },
      );
      if (pg) {
        test(
          'separate connections serialize delayed close commit; '
          'runtime SQL is protected',
          () async {
            final f = await FinanceFixture.open(postgres: true);
            addTearDown(f.close);
            final a = await f.account('a');
            final b = await f.account('b');
            final other = await AxiomaDatabase.compose(
              connection: f.raw.connection,
              modules: [
                RefTaxSchemaModule(),
                CoreSchemaModule(),
                DocSchemaModule(),
                SysSchemaModule(),
                tax.RegContentHost(),
                TaxSchemaModule(),
                FinSchemaModule(),
              ],
            );
            addTearDown(other.close);
            final context = FinanceContext(
              access: other.forOrganization(data.orgA),
              subject: f.context.subject,
              authz: f.policy,
              authzContext: f.context.authzContext,
              clock: f.clock,
              ids: f.ids,
              correlationId: f.correlationId,
            );
            final acquired = Completer<void>();
            final release = Completer<void>();
            final held = f.storage.transaction(() async {
              (await PeriodCloseService(f.context).close(
                const CloseRequest(
                  periodEnd: BusinessDate(2026, 1, 31),
                  kind: 'hard',
                  reason: 'delayed',
                ),
              )).getOrThrow();
              acquired.complete();
              await release.future;
            });
            await acquired.future;
            final posting = Ledger(
              context: context,
            ).post(f.request(a, b, 'behind-close'));
            release.complete();
            await held;
            expect((await posting).failureOrNull, isA<PeriodClosedFailure>());
            expect(await context.access.finance.head(data.orgA), 0);
            await expectLater(
              f.raw.raw("UPDATE fin_period_close SET kind='soft'", data.orgA),
              throwsA(anything),
            );
            // A direct header insert without balanced legs must fail at COMMIT.
            await expectLater(
              f.raw.raw(
                'INSERT INTO fin_journal_entry (id,created_at,org_id, '
                'occurred_on, '
                'posted_at,description,origin,posted_by,sequence,group_count, '
                'request_hash,classification_version,functional_currency, '
                'exact_emissions) '
                "VALUES ('bad',0,'${data.orgA.value}','2026-02-01',0,'bad', "
                "'manual','user',1,1,'hash',1,'RUB','[]')",
                data.orgA,
              ),
              throwsA(anything),
            );
          },
        );
      }
      test(
        'foreign refs, authorized facet refusal, account '
        'interval and close serialization',
        () async {
          final f = await FinanceFixture.open(postgres: pg);
          addTearDown(f.close);
          final a = await f.account(
            'a',
            closedOn: const BusinessDate(2026, 1, 5),
          );
          final b = await f.account('b');
          final ledger = Ledger(context: f.context);
          expect(
            (await ledger.post(f.request(a, b, 'closed'))).failureOrNull,
            isA<ValidationFailure>(),
          );
          final user = f.context.access.authorized(
            RepositoryReadAuthorization(
              authz: f.policy,
              subject: f.context.subject,
              context: f.context.authzContext,
              auditRead: (_) async {},
            ),
          );
          expect(user, isNot(isA<OrgDataAccess>()));
          final foreign = AccountRepository(
            access: f.db.forOrganization(data.orgB),
            clock: f.clock,
            ids: f.ids,
          );
          final version = await foreign.open(
            code: 'foreign',
            kind: 'asset',
            currency: 'RUB',
            name: '{}',
            openedOn: const BusinessDate(2025, 1, 1),
          );
          final foreignId = Ulid.parse(version.values['account_id']! as String);
          expect(
            (await ledger.post(
              f.request(foreignId, b, 'foreign'),
            )).failureOrNull,
            isA<NotFoundFailure>(),
          );
          final c = await f.account('c');
          final close = PeriodCloseService(f.context);
          final outcomes = await Future.wait([
            close.close(
              const CloseRequest(
                periodEnd: BusinessDate(2026, 1, 31),
                kind: 'hard',
                reason: 'close',
              ),
            ),
            ledger.post(f.request(c, b, 'racing')),
          ]);
          expect(outcomes.first.isOk, isTrue);
          final head = await f.storage.head(data.orgA);
          expect(head, anyOf(0, 1));
          expect(
            (await ledger.post(f.request(c, b, 'after-close'))).failureOrNull,
            isA<PeriodClosedFailure>(),
          );
          expect(await f.storage.head(data.orgA), head);
        },
      );
    });
  }
}
