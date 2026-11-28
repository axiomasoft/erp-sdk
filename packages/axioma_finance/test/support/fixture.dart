import 'package:axioma_contracts/axioma_contracts.dart';
import 'package:axioma_data/axioma_data.dart';
import 'package:axioma_finance/axioma_finance.dart';
import 'package:axioma_tax/axioma_tax.dart';
import '../../../axioma_data/test/support/harness.dart' as data;
import '../../../axioma_data/test/tax_content/support.dart' show insertSeed;
import '../../../axioma_tax/test/support/domain.dart' show TestClock, TestIds;
import '../../../axioma_tax/test/support/storage.dart' as tax;

export 'package:axioma_finance/axioma_finance.dart';
export 'package:axioma_tax/axioma_tax.dart';

final class Trace extends DecisionTrace {
  Trace()
    : super('test', [
        const TraceLine(step: 'allow', kind: 'test', refId: 'test'),
      ], []);
  @override
  String hash() => 'test-decision';
}

final class Policy implements Authz {
  final denied = <String>{};
  bool Function(String, ResourceRef)? predicate;
  final obligations = <Obligation>[];
  final calls = <(String, ResourceRef)>[];
  @override
  Decision can(
    Subject subject,
    String action,
    ResourceRef resource,
    AuthzContext context,
  ) {
    calls.add((action, resource));
    final allow =
        !denied.contains(action) && (predicate?.call(action, resource) ?? true);
    return Decision(
      allow ? Effect.allow : Effect.deny,
      allow ? 'allow' : 'deny.no_ability',
      Trace(),
      allow ? obligations : [],
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw StateError('Unexpected policy method');
}

final class FinanceFixture {
  FinanceFixture(this.raw, this.db);
  final data.Fixture raw;
  final AxiomaDatabase db;
  final clock = TestClock();
  final ids = TestIds();
  final policy = Policy();
  final correlationId = CorrelationId.parse('0123456789abcdef0123456789abcdef');
  FinanceContext get context => FinanceContext(
    access: db.forOrganization(data.orgA),
    subject: Subject('user', data.orgA.value.toString(), const []),
    authz: policy,
    authzContext: AuthzContext(),
    clock: clock,
    ids: ids,
    correlationId: correlationId,
  );
  FinanceStorage get storage => context.access.finance;
  AccountRepository get accounts =>
      AccountRepository(access: context.access, clock: clock, ids: ids);
  BalanceProjection get balance =>
      BalanceProjection(storage: storage, clock: clock, ids: ids);
  Future<Ulid> account(
    String code, {
    String currency = 'RUB',
    BusinessDate? closedOn,
  }) async => Ulid.parse(
    (await accounts.open(
          code: code,
          kind: 'asset',
          currency: currency,
          name: '{}',
          openedOn: const BusinessDate(2025, 1, 1),
          closedOn: closedOn,
        )).values['account_id']!
        as String,
  );
  PostRequest request(
    Ulid debit,
    Ulid credit,
    String key, {
    int amount = 100,
    BusinessDate date = const BusinessDate(2026, 1, 5),
    String? reason,
  }) => SimplePostRequest(
    debit: debit,
    credit: credit,
    amount: Money(amount, 'RUB'),
    occurredOn: date,
    description: 'entry',
    idempotencyKey: key,
    reason: reason,
  ).toPost();
  static Future<FinanceFixture> open({
    required bool postgres,
    Iterable<SchemaModule> extra = const [],
  }) async {
    final f = await (postgres
        ? data.Fixture.postgres()
        : data.Fixture.sqlite());
    try {
      final base = data.modules();
      final taxModules = tax.schema();
      final refSeeds = base.first.seeds.where(
        (s) => s.table != 'ref_jurisdiction',
      );
      final result = FinanceFixture(
        f,
        await f.open(
          schema: [
            RefTaxSchemaModule(seeds: [...refSeeds, ...taxModules.first.seeds]),
            CoreSchemaModule(),
            DocSchemaModule(),
            SysSchemaModule(),
            tax.RegContentHost(),
            taxModules.last,
            FinSchemaModule(),
            ...extra,
          ],
        ),
      );
      final content = tax.TaxFixture(f, result.db);
      (content.repositories.ids as TestIds).counter = 1000000;
      final jurisdiction = await content.jurisdiction('RU');
      for (final seed in base[1].seeds) {
        await insertSeed(
          f,
          SchemaSeed(seed.table, {
            ...seed.values,
            'country_jurisdiction_id': jurisdiction.id,
          }),
        );
      }
      return result;
    } catch (_) {
      await f.close();
      rethrow;
    }
  }

  Future<void> close() => raw.close();
}
