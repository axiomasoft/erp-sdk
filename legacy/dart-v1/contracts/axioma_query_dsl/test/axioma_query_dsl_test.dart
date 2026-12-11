import 'package:axioma_contracts/axioma_contracts.dart';
import 'package:axioma_query_dsl/axioma_query_dsl.dart';
import 'package:test/test.dart';

void main() {
  test(
    'SourceQuery supports BusinessDate/knowledgeAt, joinOne, and fan-out-safe '
    'child aggregates',
    () {
      final base = SourceQuery.fromHeader<Map<String, Object?>>(
        'plg_inv_0000000d',
        irNodeUlid: '01963a90-1100-7000-8000-000000000005',
      ).selectColumns(['id', 'doc_number', 'posting_date', 'currency_id']);

      final withAggsAndJoin = base
          .joinOne(
            targetSource: 'core_currency',
            leftKey: 'currency_id',
            aliasPrefix: 'cur',
            selectColumns: const ['code', 'minor_unit'],
          )
          .withChildAggregates(
            childCollection: 'plg_inv_0000000l',
            foreignKeyField: 'document_id',
            sourceField: 'qty_minor',
            alias: 'total_qty_minor',
            op: ChildAggregateOp.sum,
          )
          .asOf(
            const BusinessDate(2026, 7, 28),
            knowledgeAt: DateTime.utc(2026, 7, 29, 8),
          )
          .orderBy('doc_number', descending: true)
          .limit(50);

      // Original query remains untouched.
      expect(base.buildAst().childAggregates, isEmpty);
      expect(base.buildAst().joinOnes, isEmpty);

      final ast = withAggsAndJoin.buildAst();
      expect(ast.rootGrain, 'header');
      expect(ast.isFanoutSafe, isTrue);
      expect(ast.childAggregates, hasLength(1));
      expect(ast.joinOnes, hasLength(1));
      expect(ast.joinOnes.single.targetSource, 'core_currency');
      expect(ast.temporalSlice?.validAt, const BusinessDate(2026, 7, 28));
      expect(
        ast.temporalSlice?.knowledgeAtUtc,
        DateTime.utc(2026, 7, 29, 8),
      );
      expect(
        ast.temporalSlice?.bitemporalPredicate,
        '[valid_from, valid_to) x [tx_from, tx_to)',
      );
      expect(ast.limitCount, 50);

      // Duplicate joinOne aliasPrefix fails closed.
      expect(
        () => withAggsAndJoin.joinOne(
          targetSource: 'core_party',
          leftKey: 'party_id',
          aliasPrefix: 'cur',
        ),
        throwsA(isA<QueryFanoutError>()),
      );
    },
  );

  test(
    'balances/turnovers and correlated per-left-row asOfEach compile cleanly',
    () {
      final query =
          SourceQuery.fromTable<Map<String, Object?>, HeaderGrain>('invoices')
              .asOfEach(
                leftDateField: 'doc_date',
                rightSource: 'fx_rates_bitemporal',
                leftKey: 'currency_code',
                rightKey: 'currency_code',
                knowledgeAt: DateTime.utc(2026, 8, 1, 12),
              );

      final ast = query.buildAst();
      expect(ast.temporalSlice?.asOfEachLeftDateField, 'doc_date');
      expect(ast.temporalSlice?.asOfEachRightSource, 'fx_rates_bitemporal');
      expect(ast.temporalSlice?.asOfEachLeftKey, 'currency_code');
      expect(
        ast.temporalSlice?.knowledgeAtUtc,
        DateTime.utc(2026, 8, 1, 12),
      );
      expect(
        ast.temporalSlice?.toJson()['bitemporalPredicate'],
        '[valid_from, valid_to) x [tx_from, tx_to)',
      );
    },
  );
}
