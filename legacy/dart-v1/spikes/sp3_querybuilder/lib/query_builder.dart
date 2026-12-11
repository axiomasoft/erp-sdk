import 'package:drift/drift.dart';
import 'src/data/database.dart';

enum OrderField {
  id,
  name,
  amountMinor,
  createdAtEpoch,
  priority,
  active,
  accountLabel,
}

sealed class OrderFilter {
  const OrderFilter();
}

class AmountAtLeast extends OrderFilter {
  const AmountAtLeast(this.value);
  final int value;
}

class NameContains extends OrderFilter {
  const NameContains(this.value);
  final String value;
}

class IdEquals extends OrderFilter {
  const IdEquals(this.value);
  final String value;
}

class ActiveEquals extends OrderFilter {
  const ActiveEquals(this.value);
  final bool value;
}

/// A deliberately small AST: projection, AND filters, optional account join.
/// Org comes from trusted context; no SQL text or identifiers enter the DSL.
class OrderQuery {
  const OrderQuery({
    this.select = const [OrderField.id, OrderField.amountMinor],
    this.where = const [],
    this.joinAccount = false,
    this.limit = 100,
    this.offset = 0,
  });
  final List<OrderField> select;
  final List<OrderFilter> where;
  final bool joinAccount;
  final int limit;
  final int offset;
}

class QueryBuilder {
  QueryBuilder(this._db);
  final QueryDatabase _db;

  Future<List<Map<String, Object?>>> run(
    String orgId,
    OrderQuery request,
  ) async {
    if (orgId.trim().isEmpty ||
        request.select.isEmpty ||
        request.select.toSet().length != request.select.length ||
        request.limit < 1 ||
        request.offset < 0) {
      throw ArgumentError('Invalid query scope, projection or pagination');
    }
    if (request.select.contains(OrderField.accountLabel) &&
        !request.joinAccount) {
      throw ArgumentError('accountLabel requires joinAccount');
    }
    final t = _db.orders;
    final a = _db.accounts;
    final columns = <OrderField, Expression>{
      OrderField.id: t.id,
      OrderField.name: t.name,
      OrderField.amountMinor: t.amountMinor,
      OrderField.createdAtEpoch: t.createdAtEpoch,
      OrderField.priority: t.priority,
      OrderField.active: t.active,
      OrderField.accountLabel: a.label,
    };
    final query = _db.selectOnly(t)
      ..addColumns(request.select.map((f) => columns[f]!))
      ..where(t.orgId.equals(orgId));
    if (request.joinAccount) {
      query.join([
        innerJoin(a, a.orgId.equalsExp(t.orgId) & a.id.equalsExp(t.accountId)),
      ]);
    }
    for (final filter in request.where) {
      query.where(switch (filter) {
        AmountAtLeast(:final value) => t.amountMinor.isBiggerOrEqualValue(
          value,
        ),
        IdEquals(:final value) => t.id.equals(value),
        ActiveEquals(:final value) => t.active.equals(value),
        NameContains(:final value) => t.nameNorm.like(
          '%${_escapeLike(normalizeName(value))}%',
          escapeChar: '\\',
        ),
      });
    }
    query
      ..orderBy([
        OrderingTerm(expression: t.priority, nulls: NullsOrder.last),
        OrderingTerm(expression: t.id),
      ])
      ..limit(request.limit, offset: request.offset);
    final rows = await query.get();
    return [
      for (final row in rows)
        {
          for (final field in request.select)
            field.name: row.read(columns[field]!),
        },
    ];
  }

  /// Exact rational average = sumMinor/count, rounded by the consumer in Dart.
  /// Explicit CAST prevents PostgreSQL SUM(bigint)'s numeric result crossing
  /// the money boundary as a string/decimal/double.
  Future<({int? sumMinor, int count})> totals(String orgId) async {
    if (orgId.trim().isEmpty) throw ArgumentError.value(orgId, 'orgId');
    final t = _db.orders;
    final sum = t.amountMinor.sum().cast<int>();
    final count = t.id.count();
    final row =
        await (_db.selectOnly(t)
              ..addColumns([sum, count])
              ..where(t.orgId.equals(orgId)))
            .getSingle();
    return (sumMinor: row.read(sum), count: row.read(count)!);
  }
}

/// PoC normalization for its ASCII/Cyrillic fixtures, not full Unicode folding.
String normalizeName(String value) => value.toLowerCase();
String _escapeLike(String value) => value
    .replaceAll('\\', '\\\\')
    .replaceAll('%', '\\%')
    .replaceAll('_', '\\_');
