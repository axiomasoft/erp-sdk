import 'package:axioma_contracts/axioma_contracts.dart';
import 'package:axioma_data/axioma_data.dart';
import 'package:axioma_finance/src/application/context.dart'
    show FinanceRefusal;
import 'package:axioma_utils/axioma_utils.dart';
import 'package:test/test.dart';

import '../../../axioma_data/test/support/harness.dart' as data;
import '../support/fixture.dart';

final class ReplicaSession extends Session {
  @override
  bool get isAuthenticated => true;
  @override
  OrgId get orgId => data.orgA;
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

final class ReplicaContext extends AxiomaContext {
  ReplicaContext(this.data);
  @override
  final OrgDataAccess data;
  @override
  Session get session => ReplicaSession();
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

void main() {
  for (final pg in [false, true]) {
    test(
      'immutable source replication ${pg ? 'PG' : 'SQLite'} preserves exact source and rejects gaps/PDP',
      () async {
        final source = await FinanceFixture.open(postgres: pg);
        final target = await FinanceFixture.open(postgres: pg);
        addTearDown(source.close);
        addTearDown(target.close);
        final debit = await source.account('cash');
        final credit = await source.account('equity');
        expect(await target.account('cash'), debit);
        expect(await target.account('equity'), credit);
        final ledger = Ledger(context: source.context);
        final result = await ledger.post(
          source.request(debit, credit, 'sync-source'),
        );
        expect(result.isOk, true);
        final entries = await source.storage.journal();
        final entry = entries.single;
        final access = target.context.access;
        final ctx = ReplicaContext(access);
        final adapter = FinanceJournalSyncAdapter(
          financeContext: (context) => FinanceContext(
            access: context.data as OrgDataAccess,
            subject: target.context.subject,
            authz: target.policy,
            authzContext: AuthzContext(),
            clock: target.clock,
            ids: target.ids,
            correlationId: target.correlationId,
          ),
          nodeId: data.id(10).toString(),
          deviceId: data.id(11).toString(),
          sessionId: data.id(12).toString(),
        );
        final incoming = adapter.envelope(
          entry,
          wireId: data.id(99),
          correlationId: '0123456789abcdef0123456789abcdef',
          createdAt: target.clock.nowUtc(),
        );
        expect(
          (await ledger.post(
            source.request(debit, credit, 'sync-successor'),
          )).isOk,
          true,
        );
        final successor = (await source.storage.journal()).last;
        final successorWire = adapter.envelope(
          successor,
          wireId: data.id(100),
          correlationId: '0123456789abcdef0123456789abcdef',
          createdAt: target.clock.nowUtc(),
        );
        await expectLater(
          access.finance.transaction(
            () => adapter.applyRemote(ctx, successorWire),
          ),
          throwsA(isA<StateError>()),
        );
        expect(await access.finance.journal(), isEmpty);
        expect(adapter.conflictPolicy, ConflictPolicy.appendOnly);
        await expectLater(
          adapter.applyRemote(ctx, incoming),
          throwsArgumentError,
        );
        target.policy.denied.add('fin.entry.sync');
        await expectLater(
          access.finance.transaction(() => adapter.applyRemote(ctx, incoming)),
          throwsA(isA<FinanceRefusal>()),
        );
        expect(await access.finance.journal(), isEmpty);
        target.policy.denied.clear();
        await access.finance.transaction(
          () => adapter.applyRemote(ctx, incoming),
        );
        final actual = (await access.finance.journal()).single;
        expect(
          CanonicalJson.canonicalize(adapter.toSyncPayload(actual)),
          CanonicalJson.canonicalize(adapter.toSyncPayload(entry)),
        );
        final head = await adapter.current(ctx, incoming.aggregateId);
        expect(
          CanonicalJson.canonicalize(head!.payload),
          CanonicalJson.canonicalize(incoming.payload),
        );
        // The adapter has neither a tax resolver nor a Ledger reference; every
        // source sequence, original id, classification and calculation ref
        // survives.
        expect(actual.header['sequence'], entry.header['sequence']);
        expect(actual.groups, entry.groups);
        expect(actual.lines, entry.lines);
        await access.finance.transaction(
          () => adapter.applyRemote(ctx, successorWire),
        );
        expect((await access.finance.journal()).length, 2);
      },
    );
  }
}
