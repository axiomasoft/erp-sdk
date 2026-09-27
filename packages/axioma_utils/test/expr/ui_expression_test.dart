import 'package:axioma_utils/axioma_utils.dart';
import 'package:test/test.dart';

void main() {
  test(
    'pure arithmetic, comparison, sum/round/lookup share explicit dependencies',
    () {
      final bag = AttrBag({
        'row.qty': 3,
        'row.price': 1.25,
        'record.amounts': [3, 4],
        'record.lookup': {'a': 7},
      });
      expect(
        AxfUiExpression.parse('round(row.qty * row.price, 2)', {
          'row.qty',
          'row.price',
        }).evaluate(bag),
        3.75,
      );
      expect(
        AxfUiExpression.parse('sum(record.amounts)', {
          'record.amounts',
        }).evaluate(bag),
        7,
      );
      expect(
        AxfUiExpression.parse("lookup(record.lookup, 'a')", {
          'record.lookup',
        }).evaluate(bag),
        7,
      );
      expect(
        AxfUiExpression.parse('row.qty > 2', {'row.qty'}).evaluate(bag),
        true,
      );
    },
  );
  test(
    'undeclared attributes/functions/calls/indexing/host objects fail closed',
    () {
      for (final source in [
        'record.secret',
        'evil(1)',
        'record.fn()',
        'record.x[0]',
        'env.deployMode',
      ]) {
        expect(
          () => AxfUiExpression.parse(source, {'record.x', 'env.deployMode'}),
          throwsFormatException,
        );
      }
      final e = AxfUiExpression.parse('record.x == 1', {'record.x'});
      expect(
        () => e.evaluate(AttrBag({'record.x': () => 1})),
        throwsFormatException,
      );
    },
  );
  test('canonical projection is pure and missing operands fail closed', () {
    final expression = AxfUiExpression.parse('sum(lines[].amount)', {
      'lines[].amount',
    });
    expect(
      expression.evaluate(
        AttrBag({
          'record.lines': [
            {'amount': 4},
            {'amount': 7},
          ],
        }),
      ),
      11,
    );
    expect(
      expression.evaluate(
        AttrBag({
          'record.lines': [
            {'other': 4},
          ],
        }),
      ),
      isNull,
    );
    final missing = AttrBag({});
    expect(
      AxfUiExpression.parse('record.x != 1', {'record.x'}).evaluate(missing),
      isNull,
    );
    expect(missing.warnings, contains('attr_missing:record.x'));
    expect(
      AxfUiExpression.parse("'lines[].amount'", {}).evaluate(AttrBag({})),
      'lines[].amount',
    );
  });
  test('PDP decoder cannot accept UI arithmetic or call ASTs', () {
    for (final op in ['add', 'sum', 'round', 'call', 'lookup']) {
      expect(
        () => AxfExpr.fromJson({
          'op': op,
          'left': {'op': 'lit', 'value': 1},
          'right': {'op': 'lit', 'value': 2},
        }),
        throwsArgumentError,
      );
    }
    final allowed = AxfExpr.fromJson({
      'op': 'eq',
      'left': {'op': 'attr', 'path': 'resource.state'},
      'right': {'op': 'lit', 'value': 'draft'},
    });
    expect(allowed.compile()(AttrBag({'resource.state': 'draft'})).value, true);
    expect(allowed.compile()(AttrBag({})).value, false);
  });
  test(
    'type mismatches and overflow produce diagnostics instead of host errors',
    () {
      for (final source in [
        "'abc' * 100000000",
        'round(true,2)',
        'sum(3)',
        "lookup(3,'x')",
        '1 / 0',
        '9223372036854775807 + 1',
      ]) {
        final bag = AttrBag({});
        expect(
          AxfUiExpression.parse(source, {}).evaluate(bag),
          isNull,
          reason: source,
        );
        expect(bag.warnings, contains('ui_expression_invalid'));
      }
    },
  );
}
