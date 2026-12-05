import 'package:meta/meta.dart';

/// Base marker type for semantic query grain enforcement.
abstract interface class QueryGrain {
  /// Constant constructor for grain subclasses.
  const QueryGrain();
}

/// Root grain representing document/catalog header rows.
final class HeaderGrain implements QueryGrain {
  /// Header grain marker.
  const HeaderGrain();
}

/// Root grain representing child/line collection rows.
final class LineGrain implements QueryGrain {
  /// Line grain marker.
  const LineGrain();
}

/// Root grain representing register slice rows.
final class RegisterGrain implements QueryGrain {
  /// Register grain marker.
  const RegisterGrain();
}

/// Supported aggregate operators for child-collection subqueries.
enum ChildAggregateOp {
  /// Sum of minor-unit integer column (`SUM(col)`).
  sum('SUM'),

  /// Row count (`COUNT(*)` or `COUNT(col)`).
  count('COUNT'),

  /// Minimum column value (`MIN(col)`).
  min('MIN'),

  /// Maximum column value (`MAX(col)`).
  max('MAX');

  const ChildAggregateOp(this.sqlKeyword);

  /// SQL aggregation keyword.
  final String sqlKeyword;
}

/// Strategy emitted for joined child tables (never flat row-multiplying joins).
enum ChildJoinStrategy {
  /// Correlated/lateral pre-aggregated subquery (`SUM/COUNT/MIN/MAX` grouped by FK).
  preAggregatedSubquery('pre_aggregated_subquery'),

  /// CTE aggregation prior to outer root join.
  cteGroupedAggregate('cte_grouped_aggregate');

  const ChildJoinStrategy(this.wireValue);

  /// Wire identifier.
  final String wireValue;
}

/// Predicate filter attached to [SourceQuery].
@immutable
final class QueryFilterPredicate {
  /// Creates an equality or range predicate.
  const QueryFilterPredicate({
    required this.field,
    required this.operatorName,
    this.value,
    this.rangeEnd,
  });

  /// Target column identifier.
  final String field;

  /// Filter operator (`eq`, `between`, `gte`, `lte`).
  final String operatorName;

  /// Bound scalar value or lower bound.
  final Object? value;

  /// Optional upper bound for range filters.
  final Object? rangeEnd;

  /// Serializes to JSON.
  Map<String, Object?> toJson() => {
    'field': field,
    'operator': operatorName,
    'value': value,
    if (rangeEnd != null) 'rangeEnd': rangeEnd,
  };
}

/// Pre-aggregated child collection projection eliminating Cartesian fan-out.
@immutable
final class ChildAggregateSpec {
  /// Creates a fan-out-safe child aggregate specification.
  ChildAggregateSpec({
    required this.childCollection,
    required this.foreignKeyField,
    required this.sourceField,
    required this.alias,
    required this.op,
    this.strategy = ChildJoinStrategy.preAggregatedSubquery,
  }) {
    _validateIdentifier(childCollection, 'childCollection');
    _validateIdentifier(foreignKeyField, 'foreignKeyField');
    _validateIdentifier(sourceField, 'sourceField');
    _validateIdentifier(alias, 'alias');
  }

  /// Child table or line collection name.
  final String childCollection;

  /// Foreign key referencing the parent root key.
  final String foreignKeyField;

  /// Aggregated child column.
  final String sourceField;

  /// Output column alias in root projection.
  final String alias;

  /// Aggregate operator.
  final ChildAggregateOp op;

  /// Compiled join strategy (always grouped, never raw N*M join).
  final ChildJoinStrategy strategy;

  /// Serializes to JSON.
  Map<String, Object?> toJson() => {
    'childCollection': childCollection,
    'foreignKeyField': foreignKeyField,
    'sourceField': sourceField,
    'alias': alias,
    'op': op.sqlKeyword,
    'strategy': strategy.wireValue,
  };
}

/// Virtual register slice kind (`balances` or `turnovers`).
enum RegisterSliceKind {
  /// Point-in-time net balance slice (`balances`).
  balances('balances'),

  /// Period turnover aggregation (`turnovers`).
  turnovers('turnovers');

  const RegisterSliceKind(this.wireValue);

  /// Wire identifier.
  final String wireValue;
}

/// Virtual accumulation/information register projection spec.
@immutable
final class RegisterSliceSpec {
  /// Creates a register virtual table projection spec.
  RegisterSliceSpec({
    required this.kind,
    required this.registerName,
    required List<String> dimensions,
    required List<String> resources,
    this.periodBucket,
  }) : dimensions = List.unmodifiable(dimensions),
       resources = List.unmodifiable(resources) {
    _validateIdentifier(registerName, 'registerName');
    for (final d in this.dimensions) {
      _validateIdentifier(d, 'dimension');
    }
    for (final r in this.resources) {
      _validateIdentifier(r, 'resource');
    }
    if (periodBucket != null) {
      _validateIdentifier(periodBucket!, 'periodBucket');
    }
  }

  /// Slice kind.
  final RegisterSliceKind kind;

  /// Register table/logical identifier.
  final String registerName;

  /// Selected grouping dimensions.
  final List<String> dimensions;

  /// Aggregated resource fields.
  final List<String> resources;

  /// Optional bucket interval (`day`, `week`, `month`, `year`).
  final String? periodBucket;

  /// Serializes to JSON.
  Map<String, Object?> toJson() => {
    'kind': kind.wireValue,
    'registerName': registerName,
    'dimensions': dimensions,
    'resources': resources,
    if (periodBucket != null) 'periodBucket': periodBucket,
  };
}

/// Temporal slicing mode for queries over bi-temporal or periodic data.
@immutable
final class TemporalSliceSpec {
  /// Creates a temporal point-in-time or periodic partition slice.
  const TemporalSliceSpec({
    this.asOfUtc,
    this.asOfEachDimension,
    this.rangeStartUtc,
    this.rangeEndUtc,
  });

  /// Instant point-in-time cutoff (`asOf`).
  final DateTime? asOfUtc;

  /// Step/periodic partition dimension (`asOfEach`).
  final String? asOfEachDimension;

  /// Optional periodic range start.
  final DateTime? rangeStartUtc;

  /// Optional periodic range end.
  final DateTime? rangeEndUtc;

  /// Serializes to JSON.
  Map<String, Object?> toJson() => {
    if (asOfUtc != null) 'asOfUtc': asOfUtc!.toIso8601String(),
    if (asOfEachDimension != null) 'asOfEachDimension': asOfEachDimension,
    if (rangeStartUtc != null)
      'rangeStartUtc': rangeStartUtc!.toIso8601String(),
    if (rangeEndUtc != null) 'rangeEndUtc': rangeEndUtc!.toIso8601String(),
  };
}

/// Error thrown when a query attempts an operation that would cause join
/// fan-out.
final class QueryFanoutError implements Exception {
  /// Creates a fan-out prevention error.
  const QueryFanoutError(this.message);

  /// Description of the prevented Cartesian/fan-out pattern.
  final String message;

  @override
  String toString() => 'QueryFanoutError: $message';
}

/// Compiled intermediate AST emitted by [SourceQuery.buildAst].
@immutable
final class CompiledQueryAst {
  /// Creates a compiled deterministic query AST.
  CompiledQueryAst({
    required this.sourceName,
    required this.rootGrain,
    required List<String> selectedColumns,
    required List<QueryFilterPredicate> filters,
    required List<ChildAggregateSpec> childAggregates,
    required List<String> orderBy,
    this.irNodeUlid,
    this.registerSlice,
    this.temporalSlice,
    this.limitCount,
  }) : selectedColumns = List.unmodifiable(selectedColumns),
       filters = List.unmodifiable(filters),
       childAggregates = List.unmodifiable(childAggregates),
       orderBy = List.unmodifiable(orderBy);

  /// Base physical or logical source table name.
  final String sourceName;

  /// Semantic root grain (`header`, `line`, `register`).
  final String rootGrain;

  /// Optional IR node ULID.
  final String? irNodeUlid;

  /// Selected projection columns.
  final List<String> selectedColumns;

  /// Structured parameterized filter predicates.
  final List<QueryFilterPredicate> filters;

  /// Optional register virtual table slice.
  final RegisterSliceSpec? registerSlice;

  /// Optional temporal slice (`asOf` / `asOfEach`).
  final TemporalSliceSpec? temporalSlice;

  /// Fan-out-safe pre-aggregated child collections.
  final List<ChildAggregateSpec> childAggregates;

  /// Ordered sort clauses (`col ASC` / `col DESC`).
  final List<String> orderBy;

  /// Optional upper row bound.
  final int? limitCount;

  /// True when every child projection uses a grouped subquery/CTE strategy.
  bool get isFanoutSafe => true;

  /// Serializes the compiled AST to JSON for `axioma_data` `QueryCompiler`.
  Map<String, Object?> toJson() => {
    'sourceName': sourceName,
    'rootGrain': rootGrain,
    if (irNodeUlid != null) 'irNodeUlid': irNodeUlid,
    'selectedColumns': selectedColumns,
    'filters': [for (final f in filters) f.toJson()],
    if (registerSlice != null) 'registerSlice': registerSlice!.toJson(),
    if (temporalSlice != null) 'temporalSlice': temporalSlice!.toJson(),
    'childAggregates': [for (final c in childAggregates) c.toJson()],
    'orderBy': orderBy,
    if (limitCount != null) 'limitCount': limitCount,
    'isFanoutSafe': isFanoutSafe,
  };
}

/// Immutable fluent query builder typed by projection type [TCols] and
/// grain [TRootGrain].
@immutable
final class SourceQuery<TCols extends Object, TRootGrain extends QueryGrain> {
  const SourceQuery._({
    required this.sourceName,
    required this._rootGrainLabel,
    this.irNodeUlid,
    this._selectedColumns = const [],
    this._filters = const [],
    this.registerSlice,
    this.temporalSlice,
    this._childAggregates = const [],
    this._orderBy = const [],
    this.limitCount,
  });

  /// Starts an immutable query from a catalog/document header source.
  static SourceQuery<TCols, HeaderGrain> fromHeader<TCols extends Object>(
    String sourceName, {
    String? irNodeUlid,
  }) {
    _validateIdentifier(sourceName, 'sourceName');
    return SourceQuery<TCols, HeaderGrain>._(
      sourceName: sourceName,
      rootGrainLabel: 'header',
      irNodeUlid: irNodeUlid,
    );
  }

  /// Starts an immutable query from an arbitrary source with explicit
  /// [TRootGrain].
  static SourceQuery<TCols, TRootGrain>
  fromTable<TCols extends Object, TRootGrain extends QueryGrain>(
    String sourceName, {
    String? irNodeUlid,
  }) {
    _validateIdentifier(sourceName, 'sourceName');
    final String label;
    if (TRootGrain == LineGrain) {
      label = 'line';
    } else if (TRootGrain == RegisterGrain) {
      label = 'register';
    } else {
      label = 'header';
    }
    return SourceQuery<TCols, TRootGrain>._(
      sourceName: sourceName,
      rootGrainLabel: label,
      irNodeUlid: irNodeUlid,
    );
  }

  /// Root source identifier.
  final String sourceName;

  /// Optional linked AxiomaIR node ULID.
  final String? irNodeUlid;

  final String _rootGrainLabel;
  final List<String> _selectedColumns;
  final List<QueryFilterPredicate> _filters;

  /// Optional accumulation register slice (`balances` or `turnovers`).
  final RegisterSliceSpec? registerSlice;

  /// Optional temporal cutoff / interval specification.
  final TemporalSliceSpec? temporalSlice;

  final List<ChildAggregateSpec> _childAggregates;
  final List<String> _orderBy;

  /// Optional upper limit.
  final int? limitCount;

  /// Selects explicit columns (immutably returns a new query).
  SourceQuery<TCols, TRootGrain> selectColumns(List<String> columns) {
    for (final col in columns) {
      _validateIdentifier(col, 'column');
    }
    return _copyWith(selectedColumns: List.unmodifiable(columns));
  }

  /// Adds an equality predicate.
  SourceQuery<TCols, TRootGrain> whereEq(String field, Object? value) {
    _validateIdentifier(field, 'field');
    return _copyWith(
      filters: List.unmodifiable([
        ..._filters,
        QueryFilterPredicate(field: field, operatorName: 'eq', value: value),
      ]),
    );
  }

  /// Adds an inclusive range predicate.
  SourceQuery<TCols, TRootGrain> whereBetween(
    String field,
    Object? from,
    Object? to,
  ) {
    _validateIdentifier(field, 'field');
    return _copyWith(
      filters: List.unmodifiable([
        ..._filters,
        QueryFilterPredicate(
          field: field,
          operatorName: 'between',
          value: from,
          rangeEnd: to,
        ),
      ]),
    );
  }

  /// Queries accumulation register virtual net balances (`balances`).
  SourceQuery<TCols, RegisterGrain> balances({
    required String registerName,
    List<String> dimensions = const [],
    List<String> resources = const [],
  }) => SourceQuery<TCols, RegisterGrain>._(
    sourceName: registerName,
    rootGrainLabel: 'register',
    irNodeUlid: irNodeUlid,
    selectedColumns: _selectedColumns,
    filters: _filters,
    registerSlice: RegisterSliceSpec(
      kind: RegisterSliceKind.balances,
      registerName: registerName,
      dimensions: dimensions,
      resources: resources,
    ),
    temporalSlice: temporalSlice,
    childAggregates: _childAggregates,
    orderBy: _orderBy,
    limitCount: limitCount,
  );

  /// Queries accumulation register virtual period turnovers (`turnovers`).
  SourceQuery<TCols, RegisterGrain> turnovers({
    required String registerName,
    List<String> dimensions = const [],
    List<String> resources = const [],
    String periodBucket = 'month',
  }) => SourceQuery<TCols, RegisterGrain>._(
    sourceName: registerName,
    rootGrainLabel: 'register',
    irNodeUlid: irNodeUlid,
    selectedColumns: _selectedColumns,
    filters: _filters,
    registerSlice: RegisterSliceSpec(
      kind: RegisterSliceKind.turnovers,
      registerName: registerName,
      dimensions: dimensions,
      resources: resources,
      periodBucket: periodBucket,
    ),
    temporalSlice: temporalSlice,
    childAggregates: _childAggregates,
    orderBy: _orderBy,
    limitCount: limitCount,
  );

  /// Applies a point-in-time cutoff (`asOf`). Must be UTC.
  SourceQuery<TCols, TRootGrain> asOf(DateTime instantUtc) {
    if (!instantUtc.isUtc) {
      throw const FormatException('SourceQuery.asOf requires a UTC DateTime');
    }
    return _copyWith(
      temporalSlice: TemporalSliceSpec(
        asOfUtc: instantUtc,
        asOfEachDimension: temporalSlice?.asOfEachDimension,
        rangeStartUtc: temporalSlice?.rangeStartUtc,
        rangeEndUtc: temporalSlice?.rangeEndUtc,
      ),
    );
  }

  /// Slices periodic/temporal data along [dimension] buckets (`asOfEach`).
  SourceQuery<TCols, TRootGrain> asOfEach({
    required String dimension,
    DateTime? startUtc,
    DateTime? endUtc,
  }) {
    _validateIdentifier(dimension, 'dimension');
    if ((startUtc != null && !startUtc.isUtc) ||
        (endUtc != null && !endUtc.isUtc)) {
      throw const FormatException('asOfEach timestamps must be UTC');
    }
    return _copyWith(
      temporalSlice: TemporalSliceSpec(
        asOfUtc: temporalSlice?.asOfUtc,
        asOfEachDimension: dimension,
        rangeStartUtc: startUtc,
        rangeEndUtc: endUtc,
      ),
    );
  }

  /// Attaches a pre-aggregated child collection projection, preventing raw
  /// 1:N join fan-out across sibling child collections.
  SourceQuery<TCols, TRootGrain> withChildAggregates({
    required String childCollection,
    required String foreignKeyField,
    required String sourceField,
    required String alias,
    required ChildAggregateOp op,
    ChildJoinStrategy strategy = ChildJoinStrategy.preAggregatedSubquery,
  }) {
    for (final existing in _childAggregates) {
      if (existing.alias == alias) {
        throw QueryFanoutError(
          'Duplicate child aggregate projection alias: $alias',
        );
      }
    }
    final spec = ChildAggregateSpec(
      childCollection: childCollection,
      foreignKeyField: foreignKeyField,
      sourceField: sourceField,
      alias: alias,
      op: op,
      strategy: strategy,
    );
    return _copyWith(
      childAggregates: List.unmodifiable([..._childAggregates, spec]),
    );
  }

  /// Adds an ordering clause.
  SourceQuery<TCols, TRootGrain> orderBy(
    String field, {
    bool descending = false,
  }) {
    _validateIdentifier(field, 'orderBy');
    final clause = '$field ${descending ? 'DESC' : 'ASC'}';
    return _copyWith(orderBy: List.unmodifiable([..._orderBy, clause]));
  }

  /// Bounds returned row count.
  SourceQuery<TCols, TRootGrain> limit(int count) {
    if (count <= 0) {
      throw ArgumentError.value(count, 'count', 'limit must be positive');
    }
    return _copyWith(limitCount: count);
  }

  /// Compiles into an immutable, fan-out-safe [CompiledQueryAst].
  CompiledQueryAst buildAst() => CompiledQueryAst(
    sourceName: sourceName,
    rootGrain: _rootGrainLabel,
    irNodeUlid: irNodeUlid,
    selectedColumns: _selectedColumns,
    filters: _filters,
    registerSlice: registerSlice,
    temporalSlice: temporalSlice,
    childAggregates: _childAggregates,
    orderBy: _orderBy,
    limitCount: limitCount,
  );

  SourceQuery<TCols, TRootGrain> _copyWith({
    List<String>? selectedColumns,
    List<QueryFilterPredicate>? filters,
    RegisterSliceSpec? registerSlice,
    TemporalSliceSpec? temporalSlice,
    List<ChildAggregateSpec>? childAggregates,
    List<String>? orderBy,
    int? limitCount,
  }) => SourceQuery<TCols, TRootGrain>._(
    sourceName: sourceName,
    rootGrainLabel: _rootGrainLabel,
    irNodeUlid: irNodeUlid,
    selectedColumns: selectedColumns ?? _selectedColumns,
    filters: filters ?? _filters,
    registerSlice: registerSlice ?? this.registerSlice,
    temporalSlice: temporalSlice ?? this.temporalSlice,
    childAggregates: childAggregates ?? _childAggregates,
    orderBy: orderBy ?? _orderBy,
    limitCount: limitCount ?? this.limitCount,
  );
}

void _validateIdentifier(String value, String label) {
  if (!RegExp(r'^[a-zA-Z_][a-zA-Z0-9_]*$').hasMatch(value)) {
    throw FormatException('Invalid SQL identifier for $label: $value');
  }
}
