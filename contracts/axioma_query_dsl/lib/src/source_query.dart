import 'package:axioma_contracts/axioma_contracts.dart';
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

/// Temporal slicing mode for queries over bi-temporal or periodic data
/// (`[valid_from, valid_to) x [tx_from, tx_to)`).
@immutable
final class TemporalSliceSpec {
  /// Creates a temporal point-in-time or correlated per-row slice.
  const TemporalSliceSpec({
    this.validAt,
    this.knowledgeAtUtc,
    this.asOfEachLeftDateField,
    this.asOfEachRightSource,
    this.asOfEachLeftKey,
    this.asOfEachRightKey,
  });

  /// Valid-time business date cutoff (`asOf`).
  final BusinessDate? validAt;

  /// Transaction/knowledge time cutoff (`tx_from <= k < tx_to`, UTC).
  final DateTime? knowledgeAtUtc;

  /// Correlated per-left-row business-date column name (`asOfEach`).
  final String? asOfEachLeftDateField;

  /// Correlated right-hand bitemporal source (`asOfEach`).
  final String? asOfEachRightSource;

  /// Left join column for correlated `asOfEach`.
  final String? asOfEachLeftKey;

  /// Right join column for correlated `asOfEach`.
  final String? asOfEachRightKey;

  /// Canonical PostgreSQL bitemporal predicate shape.
  String get bitemporalPredicate => '[valid_from, valid_to) x [tx_from, tx_to)';

  /// Serializes to JSON.
  Map<String, Object?> toJson() => {
    if (validAt != null) 'validAt': validAt!.toString(),
    if (knowledgeAtUtc != null)
      'knowledgeAtUtc': knowledgeAtUtc!.toIso8601String(),
    if (asOfEachLeftDateField != null)
      'asOfEachLeftDateField': asOfEachLeftDateField,
    if (asOfEachRightSource != null)
      'asOfEachRightSource': asOfEachRightSource,
    if (asOfEachLeftKey != null) 'asOfEachLeftKey': asOfEachLeftKey,
    if (asOfEachRightKey != null) 'asOfEachRightKey': asOfEachRightKey,
    'bitemporalPredicate': bitemporalPredicate,
  };
}

/// Grain-preserving N:1 reference join projection (`joinOne`).
@immutable
final class JoinOneSpec {
  /// Creates a cardinality-safe N:1 lookup join specification.
  JoinOneSpec({
    required this.targetSource,
    required this.leftKey,
    required this.rightKey,
    required this.aliasPrefix,
    List<String> selectedColumns = const [],
  }) : selectedColumns = List.unmodifiable(selectedColumns) {
    _validateIdentifier(targetSource, 'targetSource');
    _validateIdentifier(leftKey, 'leftKey');
    _validateIdentifier(rightKey, 'rightKey');
    _validateIdentifier(aliasPrefix, 'aliasPrefix');
    for (final col in this.selectedColumns) {
      _validateIdentifier(col, 'selectedColumn');
    }
  }

  /// Target N:1 referenced table/catalog.
  final String targetSource;

  /// Foreign key on left table.
  final String leftKey;

  /// Unique key on right table (default `'id'`).
  final String rightKey;

  /// Column prefix for joined attributes.
  final String aliasPrefix;

  /// Projected columns from target table.
  final List<String> selectedColumns;

  /// Serializes to JSON.
  Map<String, Object?> toJson() => {
    'targetSource': targetSource,
    'leftKey': leftKey,
    'rightKey': rightKey,
    'aliasPrefix': aliasPrefix,
    'selectedColumns': selectedColumns,
    'cardinality': 'N:1',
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
    List<JoinOneSpec> joinOnes = const [],
    this.irNodeUlid,
    this.registerSlice,
    this.temporalSlice,
    this.limitCount,
  }) : selectedColumns = List.unmodifiable(selectedColumns),
       filters = List.unmodifiable(filters),
       childAggregates = List.unmodifiable(childAggregates),
       joinOnes = List.unmodifiable(joinOnes),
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

  /// Grain-preserving N:1 joins.
  final List<JoinOneSpec> joinOnes;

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
    'joinOnes': [for (final j in joinOnes) j.toJson()],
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
    List<String> selectedColumns = const [],
    List<QueryFilterPredicate> filters = const [],
    this.registerSlice,
    this.temporalSlice,
    List<ChildAggregateSpec> childAggregates = const [],
    List<JoinOneSpec> joinOnes = const [],
    List<String> orderBy = const [],
    this.limitCount,
  }) : _selectedColumns = selectedColumns,
       _filters = filters,
       _childAggregates = childAggregates,
       _joinOnes = joinOnes,
       _orderBy = orderBy;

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
  final List<JoinOneSpec> _joinOnes;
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
    joinOnes: _joinOnes,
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
    joinOnes: _joinOnes,
    orderBy: _orderBy,
    limitCount: limitCount,
  );

  /// Applies a bi-temporal cutoff (`[valid_from, valid_to) x [tx_from, tx_to)`)
  /// using a calendar [BusinessDate] and optional UTC `knowledgeAt` instant.
  SourceQuery<TCols, TRootGrain> asOf(
    BusinessDate validAt, {
    DateTime? knowledgeAt,
  }) {
    if (knowledgeAt != null && !knowledgeAt.isUtc) {
      throw const FormatException(
        'SourceQuery.asOf knowledgeAt must be a UTC DateTime',
      );
    }
    return _copyWith(
      temporalSlice: TemporalSliceSpec(
        validAt: validAt,
        knowledgeAtUtc: knowledgeAt,
        asOfEachLeftDateField: temporalSlice?.asOfEachLeftDateField,
        asOfEachRightSource: temporalSlice?.asOfEachRightSource,
        asOfEachLeftKey: temporalSlice?.asOfEachLeftKey,
        asOfEachRightKey: temporalSlice?.asOfEachRightKey,
      ),
    );
  }

  /// Correlated per-left-row bitemporal join lookup (`asOfEach`), evaluating
  /// `[valid_from, valid_to) x [tx_from, tx_to)` against each outer row's
  /// [leftDateField] without fan-out.
  SourceQuery<TCols, TRootGrain> asOfEach({
    required String leftDateField,
    required String rightSource,
    required String leftKey,
    String rightKey = 'id',
    DateTime? knowledgeAt,
  }) {
    _validateIdentifier(leftDateField, 'leftDateField');
    _validateIdentifier(rightSource, 'rightSource');
    _validateIdentifier(leftKey, 'leftKey');
    _validateIdentifier(rightKey, 'rightKey');
    if (knowledgeAt != null && !knowledgeAt.isUtc) {
      throw const FormatException('asOfEach knowledgeAt must be UTC');
    }
    return _copyWith(
      temporalSlice: TemporalSliceSpec(
        validAt: temporalSlice?.validAt,
        knowledgeAtUtc: knowledgeAt ?? temporalSlice?.knowledgeAtUtc,
        asOfEachLeftDateField: leftDateField,
        asOfEachRightSource: rightSource,
        asOfEachLeftKey: leftKey,
        asOfEachRightKey: rightKey,
      ),
    );
  }

  /// Attaches a cardinality-safe N:1 lookup join preserving [TRootGrain].
  SourceQuery<TCols, TRootGrain> joinOne({
    required String targetSource,
    required String leftKey,
    required String aliasPrefix,
    String rightKey = 'id',
    List<String> selectColumns = const [],
  }) {
    for (final existing in _joinOnes) {
      if (existing.aliasPrefix == aliasPrefix) {
        throw QueryFanoutError(
          'Duplicate joinOne aliasPrefix: $aliasPrefix',
        );
      }
    }
    final spec = JoinOneSpec(
      targetSource: targetSource,
      leftKey: leftKey,
      rightKey: rightKey,
      aliasPrefix: aliasPrefix,
      selectedColumns: selectColumns,
    );
    return _copyWith(joinOnes: List.unmodifiable([..._joinOnes, spec]));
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
    joinOnes: _joinOnes,
    orderBy: _orderBy,
    limitCount: limitCount,
  );

  SourceQuery<TCols, TRootGrain> _copyWith({
    List<String>? selectedColumns,
    List<QueryFilterPredicate>? filters,
    RegisterSliceSpec? registerSlice,
    TemporalSliceSpec? temporalSlice,
    List<ChildAggregateSpec>? childAggregates,
    List<JoinOneSpec>? joinOnes,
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
    joinOnes: joinOnes ?? _joinOnes,
    orderBy: orderBy ?? _orderBy,
    limitCount: limitCount ?? this.limitCount,
  );
}

void _validateIdentifier(String value, String label) {
  if (!RegExp(r'^[a-zA-Z_][a-zA-Z0-9_]*$').hasMatch(value)) {
    throw FormatException('Invalid SQL identifier for $label: $value');
  }
}
