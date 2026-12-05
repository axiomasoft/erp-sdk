/// Maximum allowed AST nesting depth for `.atcp` v2 `KsRuleAst` (`<= 24`).
const int kMaxKsAstDepth = 24;

/// Severity of a control-ratio rule violation.
enum KsSeverity {
  /// Hard statutory refusal blocking submission.
  criticalRefusal('critical_refusal'),

  /// Non-blocking audit risk warning requiring documented override reason.
  auditRiskWarning('audit_risk_warning');

  const KsSeverity(this.wireName);

  /// Wire string in `.atcp` v2 JSON.
  final String wireName;

  /// Parses wire value strictly.
  static KsSeverity parse(String value) => switch (value) {
    'critical_refusal' => KsSeverity.criticalRefusal,
    'audit_risk_warning' => KsSeverity.auditRiskWarning,
    _ => throw FormatException('Unknown KS severity: $value'),
  };
}

/// Explicit integer rounding mode supported by `mul_ratio`.
enum KsRoundingMode {
  /// Symmetric half away from zero (`HALF_UP`).
  halfUp('HALF_UP'),

  /// Bankers rounding (`HALF_EVEN`).
  halfEven('HALF_EVEN'),

  /// Round toward negative infinity (`FLOOR`).
  floor('FLOOR'),

  /// Round toward zero (`TRUNC`).
  trunc('TRUNC');

  const KsRoundingMode(this.wireName);

  /// Wire string in `.atcp` v2 JSON.
  final String wireName;

  /// Parses wire value strictly.
  static KsRoundingMode parse(String value) => switch (value) {
    'HALF_UP' => KsRoundingMode.halfUp,
    'HALF_EVEN' => KsRoundingMode.halfEven,
    'FLOOR' => KsRoundingMode.floor,
    'TRUNC' => KsRoundingMode.trunc,
    _ => throw FormatException('Unknown KS rounding mode: $value'),
  };
}

/// Cell unit scale in `.atcp` v2 form mappings.
enum KsUnitScale {
  /// Full currency major units rounded half-up (normalized to `round*100`
  /// minor units in `KsAstEvaluator`).
  fullRubHalfUp('FULL_RUB_HALF_UP'),

  /// Exact minor units (`10^-2`).
  kopecksDec2('KOPECKS_DEC2'),

  /// Exact dimensionless integer.
  intExact('INT_EXACT'),

  /// Exact string value.
  stringExact('STRING_EXACT'),

  /// Calendar date formatted as `DD.MM.YYYY`.
  dateDdmmyyyy('DATE_DDMMYYYY');

  const KsUnitScale(this.wireName);

  /// Wire string in `.atcp` v2 JSON.
  final String wireName;

  /// Parses wire value strictly.
  static KsUnitScale parse(String value) => switch (value) {
    'FULL_RUB_HALF_UP' => KsUnitScale.fullRubHalfUp,
    'KOPECKS_DEC2' => KsUnitScale.kopecksDec2,
    'INT_EXACT' => KsUnitScale.intExact,
    'STRING_EXACT' => KsUnitScale.stringExact,
    'DATE_DDMMYYYY' => KsUnitScale.dateDdmmyyyy,
    _ => throw FormatException('Unknown KS unitScale: $value'),
  };
}

/// Period shift grain for `period_shift`.
enum KsPeriodGrain {
  /// Monthly grain (`M`).
  month('M'),

  /// Quarterly grain (`Q`).
  quarter('Q'),

  /// Annual grain (`Y`).
  year('Y');

  const KsPeriodGrain(this.wireName);

  /// Wire string in `.atcp` v2 JSON.
  final String wireName;

  /// Parses wire value strictly.
  static KsPeriodGrain parse(String value) => switch (value) {
    'M' => KsPeriodGrain.month,
    'Q' => KsPeriodGrain.quarter,
    'Y' => KsPeriodGrain.year,
    _ => throw FormatException('Unknown KS period grain: $value'),
  };
}

/// Complete rule set (`ks_rules/*.json`) inside an `.atcp` v2 container.
final class KsRuleSet {
  /// Freezes the immutable rule list.
  KsRuleSet({
    required this.schema,
    required this.formKnd,
    required Iterable<KsRule> rules,
  }) : rules = List.unmodifiable(rules);

  /// Strictly parses and depth-checks a `ks_rules.v2` document.
  factory KsRuleSet.fromJson(
    Map<String, Object?> json, {
    int maxDepth = kMaxKsAstDepth,
  }) {
    _checkKeys(json, const {'schema', 'formKnd', 'rules'});
    final schema = _reqString(json, 'schema');
    if (schema != 'axioma.regcontent.ks_rules.v2') {
      throw FormatException('Unsupported KS rules schema: $schema');
    }
    final formKnd = _reqString(json, 'formKnd');
    final rawRules = json['rules'];
    if (rawRules is! List || rawRules.isEmpty) {
      throw const FormatException('KS rules must be a non-empty list');
    }
    return KsRuleSet(
      schema: schema,
      formKnd: formKnd,
      rules: [
        for (final item in rawRules)
          KsRule.fromJson(_asMap(item), maxDepth: maxDepth),
      ],
    );
  }

  /// Schema URI (`axioma.regcontent.ks_rules.v2`).
  final String schema;

  /// Form code (e.g. `1151001`, `1110355`).
  final String formKnd;

  /// Ordered immutable control-ratio rules.
  final List<KsRule> rules;
}

/// Single total, non-Turing-complete control-ratio rule (`KsRuleAst`).
final class KsRule {
  /// Creates a validated KS rule node.
  const KsRule({
    required this.ksId,
    required this.normRef,
    required this.severity,
    required this.when,
    required this.assertion,
    required this.toleranceMinor,
    required this.messageRu,
  });

  /// Strictly parses a `ksRule` matching `atcp-v2-xsd-mapping.schema.json`,
  /// rejecting any AST exceeding [maxDepth] (`<= 24`).
  factory KsRule.fromJson(
    Map<String, Object?> json, {
    int maxDepth = kMaxKsAstDepth,
  }) {
    if (maxDepth < 1 || maxDepth > kMaxKsAstDepth) {
      throw const FormatException('maxDepth must be 1..$kMaxKsAstDepth');
    }
    _checkKeys(json, const {
      'ksId',
      'normRef',
      'severity',
      'when',
      'assert',
      'toleranceMinor',
      'messageRu',
    });
    final ksId = _reqString(json, 'ksId');
    if (!RegExp(r'^KS-[A-Z0-9_-]{3,64}$').hasMatch(ksId)) {
      throw FormatException('Invalid ksId: $ksId');
    }
    final toleranceStr = _reqString(json, 'toleranceMinor');
    if (!RegExp(r'^(0|[1-9][0-9]{0,18})$').hasMatch(toleranceStr)) {
      throw FormatException('Invalid toleranceMinor: $toleranceStr');
    }
    return KsRule(
      ksId: ksId,
      normRef: _reqString(json, 'normRef'),
      severity: KsSeverity.parse(_reqString(json, 'severity')),
      when: KsBoolExpr.fromJson(
        _asMap(json['when']),
        depth: 1,
        maxDepth: maxDepth,
      ),
      assertion: KsBoolExpr.fromJson(
        _asMap(json['assert']),
        depth: 1,
        maxDepth: maxDepth,
      ),
      toleranceMinor: BigInt.parse(toleranceStr),
      messageRu: _reqString(json, 'messageRu'),
    );
  }

  /// Canonical control-ratio identifier (`KS-...`).
  final String ksId;

  /// Normative legal reference.
  final String normRef;

  /// Failure severity.
  final KsSeverity severity;

  /// Guard predicate; rule is skipped when `when` evaluates to `false`.
  final KsBoolExpr when;

  /// Assertion predicate; must hold when `when` is `true`.
  final KsBoolExpr assertion;

  /// Non-negative rounding tolerance in exact minor units.
  final BigInt toleranceMinor;

  /// Diagnostic message when the assertion fails.
  final String messageRu;

  /// Computes the maximum nesting depth across [when] and [assertion].
  int get maxDepth {
    final w = when.astDepth;
    final a = assertion.astDepth;
    return w > a ? w : a;
  }
}

/// Canonical boolean expression node of `KsRuleAst` (strictly finite, no loops
/// or recursion).
sealed class KsBoolExpr {
  const KsBoolExpr();

  /// Parses a boolean expression node enforcing `depth <= maxDepth` and
  /// non-nested collection iteration (`O(N)` contract).
  factory KsBoolExpr.fromJson(
    Map<String, Object?> json, {
    required int depth,
    int maxDepth = kMaxKsAstDepth,
    bool insideIteration = false,
  }) {
    if (depth > maxDepth) {
      throw FormatException(
        'KS AST depth $depth exceeds maxAstDepth ($maxDepth)',
      );
    }
    final op = _reqString(json, 'op');
    switch (op) {
      case 'const_bool':
        _checkKeys(json, const {'op', 'value'});
        final v = json['value'];
        if (v is! bool) throw const FormatException('const_bool needs bool');
        return KsConstBool(v);
      case 'eq' || 'ne' || 'lt' || 'le' || 'gt' || 'ge':
        _checkKeys(json, const {'op', 'left', 'right'});
        return KsCompareExpr(
          op: op,
          left: KsValueExpr.fromJson(
            _asMap(json['left']),
            depth: depth + 1,
            maxDepth: maxDepth,
          ),
          right: KsValueExpr.fromJson(
            _asMap(json['right']),
            depth: depth + 1,
            maxDepth: maxDepth,
          ),
        );
      case 'and' || 'or':
        _checkKeys(json, const {'op', 'args'});
        final rawArgs = json['args'];
        if (rawArgs is! List || rawArgs.length < 2 || rawArgs.length > 16) {
          throw const FormatException('and/or requires 2..16 args');
        }
        return KsLogicalExpr(
          op: op,
          args: [
            for (final arg in rawArgs)
              KsBoolExpr.fromJson(
                _asMap(arg),
                depth: depth + 1,
                maxDepth: maxDepth,
                insideIteration: insideIteration,
              ),
          ],
        );
      case 'not':
        _checkKeys(json, const {'op', 'arg'});
        return KsNotExpr(
          KsBoolExpr.fromJson(
            _asMap(json['arg']),
            depth: depth + 1,
            maxDepth: maxDepth,
            insideIteration: insideIteration,
          ),
        );
      case 'in_set':
        _checkKeys(json, const {'op', 'expr', 'values'});
        final rawVals = json['values'];
        if (rawVals is! List || rawVals.isEmpty || rawVals.length > 128) {
          throw const FormatException('in_set requires 1..128 values');
        }
        final values = <String>[];
        for (final v in rawVals) {
          if (v is! String) throw const FormatException('in_set string item');
          values.add(v);
        }
        return KsInSetExpr(
          expr: KsValueExpr.fromJson(
            _asMap(json['expr']),
            depth: depth + 1,
            maxDepth: maxDepth,
          ),
          values: values,
        );
      case 'docflow_exists':
        _checkKeys(json, const {'op', 'knd', 'periodKeyExpr', 'states'});
        final knd = _reqString(json, 'knd');
        if (!RegExp(r'^[0-9]{7}$').hasMatch(knd)) {
          throw FormatException('Invalid docflow_exists knd: $knd');
        }
        final rawStates = json['states'];
        if (rawStates is! List || rawStates.isEmpty) {
          throw const FormatException('docflow_exists requires states');
        }
        const allowedStates = {
          'SENT_PDO',
          'ACCEPTED_BY_FNS',
          'ENTERED_AIS_NALOG3',
        };
        final states = <String>[];
        for (final s in rawStates) {
          if (s is! String || !allowedStates.contains(s)) {
            throw FormatException('Invalid docflow state: $s');
          }
          states.add(s);
        }
        return KsDocflowExistsExpr(
          knd: knd,
          periodKeyExpr: KsValueExpr.fromJson(
            _asMap(json['periodKeyExpr']),
            depth: depth + 1,
            maxDepth: maxDepth,
          ),
          states: states,
        );
      case 'for_each_row':
        if (insideIteration) {
          throw const FormatException(
            'Nested collection iteration (for_each_row) is forbidden to '
            'preserve O(N) evaluation',
          );
        }
        _checkKeys(
          json,
          const {'op', 'collection', 'where', 'assert'},
          optional: const {'where'},
        );
        final rawWhere = json['where'];
        return KsForEachRowExpr(
          collection: _reqString(json, 'collection'),
          where: rawWhere == null
              ? null
              : KsBoolExpr.fromJson(
                  _asMap(rawWhere),
                  depth: depth + 1,
                  maxDepth: maxDepth,
                  insideIteration: true,
                ),
          assertion: KsBoolExpr.fromJson(
            _asMap(json['assert']),
            depth: depth + 1,
            maxDepth: maxDepth,
            insideIteration: true,
          ),
        );
      case 'for_each_group':
        if (insideIteration) {
          throw const FormatException(
            'Nested collection iteration (for_each_group) is forbidden to '
            'preserve O(N) evaluation',
          );
        }
        _checkKeys(json, const {'op', 'collection', 'groupBy', 'assert'});
        final rawGroupBy = json['groupBy'];
        if (rawGroupBy is! List ||
            rawGroupBy.isEmpty ||
            rawGroupBy.length > 8) {
          throw const FormatException('for_each_group requires 1..8 groupBy');
        }
        final groupBy = <String>[];
        for (final g in rawGroupBy) {
          if (g is! String || g.isEmpty) {
            throw const FormatException('groupBy fields must be non-empty');
          }
          groupBy.add(g);
        }
        return KsForEachGroupExpr(
          collection: _reqString(json, 'collection'),
          groupBy: groupBy,
          assertion: KsBoolExpr.fromJson(
            _asMap(json['assert']),
            depth: depth + 1,
            maxDepth: maxDepth,
            insideIteration: true,
          ),
        );
      default:
        throw FormatException('Unknown KS bool op: $op');
    }
  }

  /// Nesting depth of this boolean subtree.
  int get astDepth;
}

/// Constant boolean literal (`const_bool`).
final class KsConstBool extends KsBoolExpr {
  /// Wraps [value].
  const KsConstBool(this.value);

  /// Literal boolean value.
  final bool value;

  @override
  int get astDepth => 1;
}

/// Value comparison (`eq`, `ne`, `lt`, `le`, `gt`, `ge`).
final class KsCompareExpr extends KsBoolExpr {
  /// Compares [left] and [right] using [op].
  const KsCompareExpr({
    required this.op,
    required this.left,
    required this.right,
  });

  /// Comparison operator.
  final String op;

  /// Left operand.
  final KsValueExpr left;

  /// Right operand.
  final KsValueExpr right;

  @override
  int get astDepth =>
      1 + (left.astDepth > right.astDepth ? left.astDepth : right.astDepth);
}

/// N-ary conjunction (`and`) or disjunction (`or`).
final class KsLogicalExpr extends KsBoolExpr {
  /// Freezes [args].
  KsLogicalExpr({required this.op, required Iterable<KsBoolExpr> args})
    : args = List.unmodifiable(args);

  /// `'and'` or `'or'`.
  final String op;

  /// Child boolean predicates (`2..16`).
  final List<KsBoolExpr> args;

  @override
  int get astDepth =>
      1 + args.fold<int>(0, (m, a) => a.astDepth > m ? a.astDepth : m);
}

/// Logical negation (`not`).
final class KsNotExpr extends KsBoolExpr {
  /// Negates [arg].
  const KsNotExpr(this.arg);

  /// Inner predicate.
  final KsBoolExpr arg;

  @override
  int get astDepth => 1 + arg.astDepth;
}

/// Membership test against a finite set of string literals (`in_set`).
final class KsInSetExpr extends KsBoolExpr {
  /// Freezes [values].
  KsInSetExpr({required this.expr, required Iterable<String> values})
    : values = List.unmodifiable(values);

  /// Expression evaluated to a string scalar.
  final KsValueExpr expr;

  /// Allowed literal values.
  final List<String> values;

  @override
  int get astDepth => 1 + expr.astDepth;
}

/// Checks whether a peer statutory docflow exists (`docflow_exists`).
final class KsDocflowExistsExpr extends KsBoolExpr {
  /// Freezes [states].
  KsDocflowExistsExpr({
    required this.knd,
    required this.periodKeyExpr,
    required Iterable<String> states,
  }) : states = List.unmodifiable(states);

  /// 7-digit form KND.
  final String knd;

  /// Expression computing the target period key.
  final KsValueExpr periodKeyExpr;

  /// Matching submission states.
  final List<String> states;

  @override
  int get astDepth => 1 + periodKeyExpr.astDepth;
}

/// Bounded finite iteration over rows of [collection] (`for_each_row`).
final class KsForEachRowExpr extends KsBoolExpr {
  /// Checks [assertion] for every row in [collection] satisfying [where].
  const KsForEachRowExpr({
    required this.collection,
    required this.assertion,
    this.where,
  });

  /// Row collection name (e.g. `UVED_ROW`, `R9_LINE`).
  final String collection;

  /// Optional filter predicate evaluated per row.
  final KsBoolExpr? where;

  /// Assertion predicate evaluated per matching row.
  final KsBoolExpr assertion;

  @override
  int get astDepth {
    final wd = where?.astDepth ?? 0;
    final ad = assertion.astDepth;
    return 1 + (wd > ad ? wd : ad);
  }
}

/// Bounded finite grouping over [collection] (`for_each_group`).
final class KsForEachGroupExpr extends KsBoolExpr {
  /// Freezes [groupBy].
  KsForEachGroupExpr({
    required this.collection,
    required Iterable<String> groupBy,
    required this.assertion,
  }) : groupBy = List.unmodifiable(groupBy);

  /// Row collection name.
  final String collection;

  /// Field names forming the deterministic group key.
  final List<String> groupBy;

  /// Assertion predicate evaluated per group (`group_sum` available inside).
  final KsBoolExpr assertion;

  @override
  int get astDepth => 1 + assertion.astDepth;
}

/// Canonical value expression node of `KsRuleAst` (exact `BigInt` minor units
/// or exact strings; zero floating point).
sealed class KsValueExpr {
  const KsValueExpr();

  /// Parses a value expression node enforcing `depth <= maxDepth`.
  factory KsValueExpr.fromJson(
    Map<String, Object?> json, {
    required int depth,
    int maxDepth = kMaxKsAstDepth,
  }) {
    if (depth > maxDepth) {
      throw FormatException(
        'KS AST depth $depth exceeds maxAstDepth ($maxDepth)',
      );
    }
    final op = _reqString(json, 'op');
    switch (op) {
      case 'const_minor':
        _checkKeys(json, const {'op', 'value'});
        final raw = _reqString(json, 'value');
        if (!RegExp(r'^-?(0|[1-9][0-9]{0,18})$').hasMatch(raw)) {
          throw FormatException('Invalid const_minor: $raw');
        }
        return KsConstMinor(BigInt.parse(raw));
      case 'const_str':
        _checkKeys(json, const {'op', 'value'});
        final raw = json['value'];
        if (raw is! String || raw.length > 128) {
          throw const FormatException('Invalid const_str value');
        }
        return KsConstStr(raw);
      case 'add' || 'sub':
        _checkKeys(json, const {'op', 'left', 'right'});
        return KsBinaryArith(
          op: op,
          left: KsValueExpr.fromJson(
            _asMap(json['left']),
            depth: depth + 1,
            maxDepth: maxDepth,
          ),
          right: KsValueExpr.fromJson(
            _asMap(json['right']),
            depth: depth + 1,
            maxDepth: maxDepth,
          ),
        );
      case 'mul_ratio':
        _checkKeys(
          json,
          const {'op', 'arg', 'num', 'den', 'rounding'},
          optional: const {'rounding'},
        );
        final numVal = json['num'];
        final denVal = json['den'];
        if (numVal is! int ||
            denVal is! int ||
            numVal < -1000000 ||
            numVal > 1000000 ||
            denVal < 1 ||
            denVal > 1000000) {
          throw const FormatException('Invalid mul_ratio num/den');
        }
        final roundingStr = json['rounding'] as String?;
        return KsMulRatio(
          arg: KsValueExpr.fromJson(
            _asMap(json['arg']),
            depth: depth + 1,
            maxDepth: maxDepth,
          ),
          num: numVal,
          den: denVal,
          rounding: roundingStr == null
              ? KsRoundingMode.halfUp
              : KsRoundingMode.parse(roundingStr),
        );
      case 'abs':
        _checkKeys(json, const {'op', 'arg'});
        return KsAbsExpr(
          KsValueExpr.fromJson(
            _asMap(json['arg']),
            depth: depth + 1,
            maxDepth: maxDepth,
          ),
        );
      case 'cell':
        _checkKeys(json, const {'op', 'section', 'line'});
        return KsCellExpr(
          section: _reqString(json, 'section'),
          line: _reqString(json, 'line'),
        );
      case 'row_field':
        _checkKeys(json, const {'op', 'field'});
        return KsRowFieldExpr(_reqString(json, 'field'));
      case 'group_sum':
        _checkKeys(json, const {'op', 'field'});
        return KsGroupSumExpr(_reqString(json, 'field'));
      case 'sum_rows':
        _checkKeys(
          json,
          const {
            'op',
            'collection',
            'field',
            'whereKvoIn',
            'whereRateCodeIn',
          },
          optional: const {'whereKvoIn', 'whereRateCodeIn'},
        );
        return KsSumRowsExpr(
          collection: _reqString(json, 'collection'),
          field: _reqString(json, 'field'),
          whereKvoIn: _optStringList(json['whereKvoIn']),
          whereRateCodeIn: _optStringList(json['whereRateCodeIn']),
        );
      case 'prev_period':
        _checkKeys(json, const {'op', 'offsetQuarters', 'section', 'line'});
        final offset = json['offsetQuarters'];
        if (offset is! int || offset < 1 || offset > 12) {
          throw const FormatException(
            'prev_period offsetQuarters must be 1..12',
          );
        }
        return KsPrevPeriodExpr(
          offsetQuarters: offset,
          section: _reqString(json, 'section'),
          line: _reqString(json, 'line'),
        );
      case 'period_shift':
        _checkKeys(json, const {'op', 'grain', 'offset', 'section', 'line'});
        final offset = json['offset'];
        if (offset is! int || offset < 1 || offset > 36) {
          throw const FormatException('period_shift offset must be 1..36');
        }
        return KsPeriodShiftExpr(
          grain: KsPeriodGrain.parse(_reqString(json, 'grain')),
          offset: offset,
          section: _reqString(json, 'section'),
          line: _reqString(json, 'line'),
        );
      case 'period_map':
        _checkKeys(json, const {'op', 'mapping', 'arg'});
        final mapping = _reqString(json, 'mapping');
        if (!const {
          'ens_window_to_rsv_period',
          'ens_window_to_ndfl_quarter',
          'month_to_quarter',
        }.contains(mapping)) {
          throw FormatException('Unknown period_map mapping: $mapping');
        }
        return KsPeriodMapExpr(
          mapping: mapping,
          arg: KsValueExpr.fromJson(
            _asMap(json['arg']),
            depth: depth + 1,
            maxDepth: maxDepth,
          ),
        );
      case 'peer_cell':
        _checkKeys(json, const {
          'op',
          'knd',
          'periodKeyExpr',
          'section',
          'line',
        });
        return KsPeerCellExpr(
          knd: _reqString(json, 'knd'),
          periodKeyExpr: KsValueExpr.fromJson(
            _asMap(json['periodKeyExpr']),
            depth: depth + 1,
            maxDepth: maxDepth,
          ),
          section: _reqString(json, 'section'),
          line: _reqString(json, 'line'),
        );
      case 'catalog_lookup':
        _checkKeys(json, const {'op', 'catalog', 'keyExpr', 'attr'});
        final catalog = _reqString(json, 'catalog');
        if (!const {
          'kbk',
          'oktmo',
          'kvo',
          'okved_msp',
          'rate_code',
          'mrot',
          'key_rate_cbr',
        }.contains(catalog)) {
          throw FormatException('Unknown catalog_lookup catalog: $catalog');
        }
        return KsCatalogLookupExpr(
          catalog: catalog,
          keyExpr: KsValueExpr.fromJson(
            _asMap(json['keyExpr']),
            depth: depth + 1,
            maxDepth: maxDepth,
          ),
          attr: _reqString(json, 'attr'),
        );
      default:
        throw FormatException('Unknown KS value op: $op');
    }
  }

  /// Nesting depth of this value subtree.
  int get astDepth;
}

/// Exact integer minor-unit literal (`const_minor`).
final class KsConstMinor extends KsValueExpr {
  /// Wraps [value].
  const KsConstMinor(this.value);

  /// Exact integer value in minor units.
  final BigInt value;

  @override
  int get astDepth => 1;
}

/// Exact string literal (`const_str`).
final class KsConstStr extends KsValueExpr {
  /// Wraps [value].
  const KsConstStr(this.value);

  /// Literal string.
  final String value;

  @override
  int get astDepth => 1;
}

/// Binary addition or subtraction (`add`, `sub`).
final class KsBinaryArith extends KsValueExpr {
  /// Computes `left + right` or `left - right` in `BigInt`.
  const KsBinaryArith({
    required this.op,
    required this.left,
    required this.right,
  });

  /// `'add'` or `'sub'`.
  final String op;

  /// Left operand.
  final KsValueExpr left;

  /// Right operand.
  final KsValueExpr right;

  @override
  int get astDepth =>
      1 + (left.astDepth > right.astDepth ? left.astDepth : right.astDepth);
}

/// Exact rational multiplication `arg * num / den` with explicit [rounding].
final class KsMulRatio extends KsValueExpr {
  /// Scales [arg] by `num / den` using [rounding].
  const KsMulRatio({
    required this.arg,
    required this.num,
    required this.den,
    this.rounding = KsRoundingMode.halfUp,
  });

  /// Operand expression.
  final KsValueExpr arg;

  /// Integer numerator.
  final int num;

  /// Positive integer denominator.
  final int den;

  /// Explicit integer rounding mode.
  final KsRoundingMode rounding;

  @override
  int get astDepth => 1 + arg.astDepth;
}

/// Absolute value (`abs`).
final class KsAbsExpr extends KsValueExpr {
  /// Wraps [arg].
  const KsAbsExpr(this.arg);

  /// Operand expression.
  final KsValueExpr arg;

  @override
  int get astDepth => 1 + arg.astDepth;
}

/// Reads a cell from the current declaration (`cell`).
final class KsCellExpr extends KsValueExpr {
  /// Identifies `(section, line)`.
  const KsCellExpr({required this.section, required this.line});

  /// Section ID (e.g. `R3`).
  final String section;

  /// Line/cell code (e.g. `118_gr5`).
  final String line;

  @override
  int get astDepth => 1;
}

/// Reads a field from the currently iterated row (`row_field`).
final class KsRowFieldExpr extends KsValueExpr {
  /// Identifies [field].
  const KsRowFieldExpr(this.field);

  /// Row field key.
  final String field;

  @override
  int get astDepth => 1;
}

/// Sums a numeric field across the currently iterated group (`group_sum`).
final class KsGroupSumExpr extends KsValueExpr {
  /// Identifies [field].
  const KsGroupSumExpr(this.field);

  /// Group field key.
  final String field;

  @override
  int get astDepth => 1;
}

/// Sums a numeric field over a filtered collection (`sum_rows`).
final class KsSumRowsExpr extends KsValueExpr {
  /// Freezes filter lists.
  KsSumRowsExpr({
    required this.collection,
    required this.field,
    Iterable<String>? whereKvoIn,
    Iterable<String>? whereRateCodeIn,
  }) : whereKvoIn = whereKvoIn == null ? null : List.unmodifiable(whereKvoIn),
       whereRateCodeIn = whereRateCodeIn == null
           ? null
           : List.unmodifiable(whereRateCodeIn);

  /// Target collection name.
  final String collection;

  /// Field name to sum.
  final String field;

  /// Optional KVO whitelist filter.
  final List<String>? whereKvoIn;

  /// Optional VAT/tax rate-code whitelist filter.
  final List<String>? whereRateCodeIn;

  @override
  int get astDepth => 1;
}

/// Reads a cell from a prior quarter (`prev_period`).
final class KsPrevPeriodExpr extends KsValueExpr {
  /// Shifts backward by [offsetQuarters] quarters.
  const KsPrevPeriodExpr({
    required this.offsetQuarters,
    required this.section,
    required this.line,
  });

  /// Positive quarter offset (`1..12`).
  final int offsetQuarters;

  /// Section ID.
  final String section;

  /// Line code.
  final String line;

  @override
  int get astDepth => 1;
}

/// Reads a cell shifted backward by [offset] units of [grain] (`period_shift`).
final class KsPeriodShiftExpr extends KsValueExpr {
  /// Shifts backward by [offset] in [grain] (`M`, `Q`, or `Y`).
  const KsPeriodShiftExpr({
    required this.grain,
    required this.offset,
    required this.section,
    required this.line,
  });

  /// Time grain.
  final KsPeriodGrain grain;

  /// Positive offset (`1..36`).
  final int offset;

  /// Section ID.
  final String section;

  /// Line code.
  final String line;

  @override
  int get astDepth => 1;
}

/// Maps a period code via a named deterministic mapping (`period_map`).
final class KsPeriodMapExpr extends KsValueExpr {
  /// Applies [mapping] to [arg].
  const KsPeriodMapExpr({required this.mapping, required this.arg});

  /// Mapping identifier (`ens_window_to_rsv_period`, etc.).
  final String mapping;

  /// Input period expression.
  final KsValueExpr arg;

  @override
  int get astDepth => 1 + arg.astDepth;
}

/// Reads a cell from a peer declaration (`peer_cell`).
final class KsPeerCellExpr extends KsValueExpr {
  /// Identifies peer form [knd], [periodKeyExpr], [section], and [line].
  const KsPeerCellExpr({
    required this.knd,
    required this.periodKeyExpr,
    required this.section,
    required this.line,
  });

  /// Peer form KND.
  final String knd;

  /// Period key expression.
  final KsValueExpr periodKeyExpr;

  /// Peer section ID.
  final String section;

  /// Peer line code.
  final String line;

  @override
  int get astDepth => 1 + periodKeyExpr.astDepth;
}

/// Looks up an attribute from a regulatory catalog (`catalog_lookup`).
final class KsCatalogLookupExpr extends KsValueExpr {
  /// Queries [catalog] by [keyExpr] for attribute [attr].
  const KsCatalogLookupExpr({
    required this.catalog,
    required this.keyExpr,
    required this.attr,
  });

  /// Catalog name (`kbk`, `oktmo`, `kvo`, `okved_msp`, `rate_code`, `mrot`,
  /// `key_rate_cbr`).
  final String catalog;

  /// Key expression.
  final KsValueExpr keyExpr;

  /// Attribute name.
  final String attr;

  @override
  int get astDepth => 1 + keyExpr.astDepth;
}

Map<String, Object?> _asMap(Object? value) {
  if (value is! Map) throw const FormatException('Expected JSON object');
  return value.cast<String, Object?>();
}

String _reqString(Map<String, Object?> json, String key) {
  final v = json[key];
  if (v is! String || v.isEmpty) {
    throw FormatException('Required non-empty string: $key');
  }
  return v;
}

List<String>? _optStringList(Object? value) {
  if (value == null) return null;
  if (value is! List) throw const FormatException('Expected string list');
  final out = <String>[];
  for (final item in value) {
    if (item is! String || item.isEmpty) {
      throw const FormatException('Expected non-empty string item');
    }
    out.add(item);
  }
  return out;
}

void _checkKeys(
  Map<String, Object?> json,
  Set<String> allowed, {
  Set<String> optional = const {},
}) {
  for (final key in json.keys) {
    if (!allowed.contains(key)) {
      throw FormatException('Unexpected KS AST field: $key');
    }
  }
  for (final req in allowed) {
    if (!optional.contains(req) && !json.containsKey(req)) {
      throw FormatException('Missing required KS AST field: $req');
    }
  }
}
