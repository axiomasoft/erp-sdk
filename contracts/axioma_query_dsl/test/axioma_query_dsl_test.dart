import 'package:axioma_query_dsl/axioma_query_dsl.dart';
import 'package:test/test.dart';

void main() {
  test(
    'SourceQuery is immutable and produces fan-out-safe child aggregates',
    () {
      final base = SourceQuery.fromHeader<Map<String, Object?>>(
        'plg_inv_0000000d',
        irNodeUlid: '01J0000000000000000000000D',
      ).selectColumns(['id', 'doc_number']);

      final withAggs = base
          .withChildAggregates(
            childCollection: 'plg_inv_0000000l',
            foreignKeyField: 'document_id',
            sourceField: 'qty_minor',
            alias: 'total_qty_minor',
            op: ChildAggregateOp.sum,
          )
          .withChildAggregates(
            childCollection: 'plg_inv_0000000t',
            foreignKeyField: 'document_id',
            sourceField: 'tax_minor',
            alias: 'total_tax_minor',
            op: ChildAggregateOp.sum,
          )
          .asOf(DateTime.utc(2026, 7, 28, 12))
          .orderBy('doc_number', descending: true)
          .limit(50);

      // Original query remains untouched.
      expect(base.buildAst().childAggregates, isEmpty);

      final ast = withAggs.buildAst();
      expect(ast.rootGrain, 'header');
      expect(ast.isFanoutSafe, isTrue);
      expect(ast.childAggregates, hasLength(2));
      expect(
        ast.childAggregates.every(
          (c) => c.strategy == ChildJoinStrategy.preAggregatedSubquery,
        ),
        isTrue,
      );
      expect(ast.temporalSlice?.asOfUtc, DateTime.utc(2026, 7, 28, 12));
      expect(ast.limitCount, 50);

      // Duplicate projection alias is rejected to prevent fan-out ambiguity.
      expect(
        () => withAggs.withChildAggregates(
          childCollection: 'plg_inv_0000000l',
          foreignKeyField: 'document_id',
          sourceField: 'amount_minor',
          alias: 'total_qty_minor',
          op: ChildAggregateOp.sum,
        ),
        throwsA(isA<QueryFanoutError>()),
      );
    },
  );

  test('balances/turnovers and asOfEach compile virtual register slices', () {
    final bal =
        SourceQuery.fromTable<Map<String, Object?>, RegisterGrain>(
              'plg_inv_0000000r',
            )
            .balances(
              registerName: 'plg_inv_0000000r',
              dimensions: const ['warehouse_id', 'sku_id'],
              resources: const ['qty_minor'],
            )
            .asOf(DateTime.utc(2026, 7, 28));

    expect(bal.buildAst().registerSlice?.kind, RegisterSliceKind.balances);

    final turn = bal
        .turnovers(
          registerName: 'plg_inv_0000000r',
          dimensions: const ['warehouse_id'],
          resources: const ['qty_minor'],
          periodBucket: 'month',
        )
        .asOfEach(
          dimension: 'month',
          startUtc: DateTime.utc(2026),
          endUtc: DateTime.utc(2026, 7, 31),
        );

    final ast = turn.buildAst();
    expect(ast.registerSlice?.kind, RegisterSliceKind.turnovers);
    expect(ast.registerSlice?.periodBucket, 'month');
    expect(ast.temporalSlice?.asOfEachDimension, 'month');
  });
}
