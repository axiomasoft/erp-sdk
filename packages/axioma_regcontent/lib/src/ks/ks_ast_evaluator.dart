import 'package:axioma_regcontent/src/ks/ks_rule_ast.dart';
import 'package:axioma_utils/axioma_utils.dart';

/// Exact typed scalar evaluated by [KsAstEvaluator] (integer-only).
sealed class KsScalar {
  const KsScalar();
}

/// Exact arbitrary-precision integer scalar in minor units (`BigInt`).
final class KsMinorScalar extends KsScalar {
  /// Wraps [minor].
  const KsMinorScalar(this.minor);

  /// Integer value in minor units (e.g. kopecks).
  final BigInt minor;

  @override
  // All fields are final; package:meta is not a direct dependency.
  // ignore: avoid_equals_and_hash_code_on_mutable_classes
  bool operator ==(Object other) =>
      other is KsMinorScalar && other.minor == minor;

  @override
  // All fields are final; package:meta is not a direct dependency.
  // ignore: avoid_equals_and_hash_code_on_mutable_classes
  int get hashCode => minor.hashCode;

  @override
  String toString() => 'KsMinorScalar($minor)';
}

/// Exact string scalar.
final class KsStringScalar extends KsScalar {
  /// Wraps [value].
  const KsStringScalar(this.value);

  /// String value.
  final String value;

  @override
  // All fields are final; package:meta is not a direct dependency.
  // ignore: avoid_equals_and_hash_code_on_mutable_classes
  bool operator ==(Object other) =>
      other is KsStringScalar && other.value == value;

  @override
  // All fields are final; package:meta is not a direct dependency.
  // ignore: avoid_equals_and_hash_code_on_mutable_classes
  int get hashCode => value.hashCode;

  @override
  String toString() => 'KsStringScalar($value)';
}

/// Cell value returned by [KsEvaluationContextPort], carrying its declared
/// [unitScale] so `FULL_RUB_HALF_UP` cells normalize to `roundHalfUp(m, 100) *
/// 100` minor units when compared against `KOPECKS_DEC2` rows.
final class KsCellValue {
  /// Creates a typed cell reading.
  const KsCellValue({
    required this.scalar,
    this.unitScale = KsUnitScale.kopecksDec2,
    this.resolvedFromSnapshotId,
  });

  /// Convenience constructor for integer minor-unit cells.
  KsCellValue.minor(
    int minorUnits, {
    this.unitScale = KsUnitScale.kopecksDec2,
    this.resolvedFromSnapshotId,
  }) : scalar = KsMinorScalar(BigInt.from(minorUnits));

  /// Convenience constructor for string cells.
  KsCellValue.string(
    String value, {
    this.unitScale = KsUnitScale.stringExact,
    this.resolvedFromSnapshotId,
  }) : scalar = KsStringScalar(value);

  /// Raw scalar before scale normalization.
  final KsScalar scalar;

  /// Declared unit scale from the form mapping.
  final KsUnitScale unitScale;

  /// Optional base snapshot ID when resolved across an amended return chain.
  final String? resolvedFromSnapshotId;

  /// Normalizes monetary values into a single canonical minor-unit scale:
  /// `FULL_RUB_HALF_UP` -> `divRounded(minor, 100, RoundingMode.halfUp) * 100`.
  KsScalar normalized() {
    if (unitScale == KsUnitScale.fullRubHalfUp && scalar is KsMinorScalar) {
      final raw = (scalar as KsMinorScalar).minor;
      final hundred = BigInt.from(100);
      final roundedMajors = divRounded(raw, hundred, RoundingMode.halfUp);
      return KsMinorScalar(roundedMajors * hundred);
    }
    return scalar;
  }
}

/// Immutable collection row exposed to `for_each_row` / `for_each_group` /
/// `sum_rows`.
final class KsRow {
  /// Freezes row fields with a stable [subjectKey] for finding attribution.
  KsRow({
    required this.subjectKey,
    required Map<String, KsScalar> fields,
    this.kvoCode,
    this.rateCode,
    this.resolvedFromSnapshotId,
  }) : fields = Map.unmodifiable(fields);

  /// Stable address of this row (e.g. `row#1`, `kbk:182...|21/03`).
  final String subjectKey;

  /// Typed field values.
  final Map<String, KsScalar> fields;

  /// Optional operation code (`kvoCode`) used by `sum_rows.whereKvoIn`.
  final String? kvoCode;

  /// Optional rate code used by `sum_rows.whereRateCodeIn`.
  final String? rateCode;

  /// Optional snapshot ID if resolved from a prior amended return base.
  final String? resolvedFromSnapshotId;
}

/// Pure read port decoupling the canonical `KsAstEvaluator` from host storage
/// and reporting adapters.
abstract interface class KsEvaluationContextPort {
  /// Base snapshot ID for amended declarations when unchanged sections carry
  /// `priznSved == '0'`.
  String? get baseSnapshotId;

  /// Returns `'0'` if [sectionOrCollection] is suppressed/unchanged on an
  /// amended declaration (triggering fallback to [baseSnapshotId]), `'1'` if
  /// re-submitted, or `null` on primary declarations.
  String? sectionPriznSved(String sectionOrCollection);

  /// Reads one cell from the current (or explicitly selected [snapshotId])
  /// declaration.
  KsCellValue readCell(String section, String line, {String? snapshotId});

  /// Iterates over all rows of [collection] (optionally from [snapshotId]).
  Iterable<KsRow> iterRows(String collection, {String? snapshotId});

  /// Sums [field] in exact `BigInt` minor units over [collection] with
  /// optional KVO and rate-code filters (optionally from [snapshotId]).
  BigInt sumRows(
    String collection,
    String field, {
    List<String>? whereKvoIn,
    List<String>? whereRateCodeIn,
    String? snapshotId,
  });

  /// Reads a cell from a peer statutory form ([knd]) at [periodKey].
  KsCellValue readPeerCell({
    required String knd,
    required String periodKey,
    required String section,
    required String line,
  });

  /// Reads a cell from a shifted prior period (`grain`, `offset`).
  KsCellValue readShiftedPeriodCell({
    required KsPeriodGrain grain,
    required int offset,
    required String section,
    required String line,
  });

  /// Maps an input period code according to [mapping].
  String mapPeriodKey(String mapping, String input);

  /// Looks up [attr] for [key] in regulatory [catalog].
  KsScalar lookupCatalogAttr(String catalog, String key, String attr);

  /// Checks whether a peer docflow for [knd] and [periodKey] exists in any of
  /// [states].
  bool checkDocflowExists({
    required String knd,
    required String periodKey,
    required List<String> states,
  });
}

/// Evaluation verdict for a single rule (or a specific row/group subject).
final class KsFinding {
  /// Records rule metadata, pass/fail status, and optional row/group
  /// [subjectKey].
  const KsFinding({
    required this.ksId,
    required this.normRef,
    required this.severity,
    required this.passed,
    required this.messageRu,
    this.subjectKey,
    this.skipped = false,
  });

  /// Rule ID.
  final String ksId;

  /// Normative reference.
  final String normRef;

  /// Severity (`criticalRefusal` or `auditRiskWarning`).
  final KsSeverity severity;

  /// True when the rule passed (or was skipped because `when == false`).
  final bool passed;

  /// True when `when` evaluated to `false`.
  final bool skipped;

  /// Optional row or group key identifying the exact failing subject.
  final String? subjectKey;

  /// Diagnostic message.
  final String messageRu;
}

/// Canonical total `O(N)` `BigInt` evaluator for `.atcp` v2 [KsRule] ASTs.
///
/// Zero floating point, zero loops/recursion beyond finite row and
/// group iteration, strict `maxAstDepth <= 24`, automatic `FULL_RUB_HALF_UP`
/// minor-unit normalization, and automatic `priznSved == '0'` resolution from
/// `baseSnapshotId`.
final class KsAstEvaluator {
  /// Creates an evaluator enforcing [maxDepth] (`<= 24`).
  const KsAstEvaluator({this.maxDepth = kMaxKsAstDepth});

  /// Maximum permitted AST nesting depth.
  final int maxDepth;

  /// Evaluates all rules in [ruleSet] against [context].
  List<KsFinding> evaluateRuleSet(
    KsRuleSet ruleSet,
    KsEvaluationContextPort context,
  ) => evaluateRules(ruleSet.rules, context);

  /// Evaluates an ordered list of [rules] against [context].
  List<KsFinding> evaluateRules(
    Iterable<KsRule> rules,
    KsEvaluationContextPort context,
  ) {
    final findings = <KsFinding>[];
    for (final rule in rules) {
      findings.addAll(evaluateRule(rule, context));
    }
    return List.unmodifiable(findings);
  }

  /// Evaluates a single [rule] against [context], emitting per-row or
  /// per-group findings when `for_each_row` / `for_each_group` fails.
  List<KsFinding> evaluateRule(KsRule rule, KsEvaluationContextPort context) {
    if (rule.maxDepth > maxDepth) {
      throw FormatException(
        'Rule ${rule.ksId} AST depth ${rule.maxDepth} exceeds $maxDepth',
      );
    }
    final sumRowsCache = <String, BigInt>{};
    final whenOk = _evalBool(rule.when, context, sumRowsCache: sumRowsCache);
    if (!whenOk) {
      return [
        KsFinding(
          ksId: rule.ksId,
          normRef: rule.normRef,
          severity: rule.severity,
          passed: true,
          skipped: true,
          messageRu: rule.messageRu,
        ),
      ];
    }

    final failedSubjects = <String>[];
    final ok = _evalBool(
      rule.assertion,
      context,
      failedSubjects: failedSubjects,
      sumRowsCache: sumRowsCache,
    );
    if (ok) {
      return [
        KsFinding(
          ksId: rule.ksId,
          normRef: rule.normRef,
          severity: rule.severity,
          passed: true,
          messageRu: rule.messageRu,
        ),
      ];
    }
    if (failedSubjects.isEmpty) {
      return [
        KsFinding(
          ksId: rule.ksId,
          normRef: rule.normRef,
          severity: rule.severity,
          passed: false,
          messageRu: rule.messageRu,
        ),
      ];
    }
    return [
      for (final subject in failedSubjects)
        KsFinding(
          ksId: rule.ksId,
          normRef: rule.normRef,
          severity: rule.severity,
          passed: false,
          subjectKey: subject,
          messageRu: rule.messageRu,
        ),
    ];
  }

  String? _effectiveSnapshot(
    KsEvaluationContextPort context,
    String sectionOrCollection,
  ) {
    if (context.sectionPriznSved(sectionOrCollection) == '0') {
      final base = context.baseSnapshotId;
      if (base == null || base.isEmpty) {
        throw StateError(
          'Suppressed section "$sectionOrCollection" (priznSved == "0") '
          'requires baseSnapshotId',
        );
      }
      return base;
    }
    return null;
  }

  bool _evalBool(
    KsBoolExpr expr,
    KsEvaluationContextPort context, {
    KsRow? currentRow,
    List<KsRow>? currentGroup,
    List<String>? failedSubjects,
    Map<String, BigInt>? sumRowsCache,
  }) => switch (expr) {
    KsConstBool(:final value) => value,
    KsCompareExpr(:final op, :final left, :final right) => _compare(
      op,
      _evalValue(
        left,
        context,
        currentRow: currentRow,
        currentGroup: currentGroup,
        sumRowsCache: sumRowsCache,
      ),
      _evalValue(
        right,
        context,
        currentRow: currentRow,
        currentGroup: currentGroup,
        sumRowsCache: sumRowsCache,
      ),
    ),
    KsLogicalExpr(:final op, :final args) =>
      op == 'and'
          ? args.every(
              (a) => _evalBool(
                a,
                context,
                currentRow: currentRow,
                currentGroup: currentGroup,
                failedSubjects: failedSubjects,
                sumRowsCache: sumRowsCache,
              ),
            )
          : args.any(
              (a) => _evalBool(
                a,
                context,
                currentRow: currentRow,
                currentGroup: currentGroup,
                sumRowsCache: sumRowsCache,
              ),
            ),
    KsNotExpr(:final arg) => !_evalBool(
      arg,
      context,
      currentRow: currentRow,
      currentGroup: currentGroup,
      sumRowsCache: sumRowsCache,
    ),
    KsInSetExpr(:final expr, :final values) => () {
      final v = _evalValue(
        expr,
        context,
        currentRow: currentRow,
        currentGroup: currentGroup,
        sumRowsCache: sumRowsCache,
      );
      final s = _expectString(v);
      return values.contains(s);
    }(),
    KsDocflowExistsExpr(:final knd, :final periodKeyExpr, :final states) => () {
      final periodKey = _expectString(
        _evalValue(
          periodKeyExpr,
          context,
          currentRow: currentRow,
          currentGroup: currentGroup,
          sumRowsCache: sumRowsCache,
        ),
      );
      return context.checkDocflowExists(
        knd: knd,
        periodKey: periodKey,
        states: states,
      );
    }(),
    KsForEachRowExpr(:final collection, :final where, :final assertion) => () {
      if (currentRow != null || currentGroup != null) {
        throw StateError(
          'Nested collection iteration (for_each_row) is forbidden to '
          'preserve O(N) evaluation',
        );
      }
      final snapshotId = _effectiveSnapshot(context, collection);
      var allPassed = true;
      for (final row in context.iterRows(collection, snapshotId: snapshotId)) {
        if (where != null &&
            !_evalBool(
              where,
              context,
              currentRow: row,
              sumRowsCache: sumRowsCache,
            )) {
          continue;
        }
        final rowOk = _evalBool(
          assertion,
          context,
          currentRow: row,
          sumRowsCache: sumRowsCache,
        );
        if (!rowOk) {
          allPassed = false;
          failedSubjects?.add(row.subjectKey);
        }
      }
      return allPassed;
    }(),
    KsForEachGroupExpr(:final collection, :final groupBy, :final assertion) =>
      () {
        if (currentRow != null || currentGroup != null) {
          throw StateError(
            'Nested collection iteration (for_each_group) is forbidden to '
            'preserve O(N) evaluation',
          );
        }
        final snapshotId = _effectiveSnapshot(context, collection);
        final groups = <String, List<KsRow>>{};
        final subjectLabels = <String, String>{};
        for (final row in context.iterRows(
          collection,
          snapshotId: snapshotId,
        )) {
          final key = CanonicalJson.canonicalize([
            for (final field in groupBy) _scalarKeyEntry(row.fields[field]),
          ]);
          if (!groups.containsKey(key)) {
            groups[key] = [];
            subjectLabels[key] = groupBy.length == 1
                ? _scalarKey(row.fields[groupBy.single])
                : CanonicalJson.canonicalize([
                    for (final field in groupBy) _scalarKey(row.fields[field]),
                  ]);
          }
          groups[key]!.add(row);
        }
        var allPassed = true;
        for (final entry in groups.entries) {
          final rows = entry.value;
          final ok = _evalBool(
            assertion,
            context,
            currentRow: rows.first,
            currentGroup: rows,
            sumRowsCache: sumRowsCache,
          );
          if (!ok) {
            allPassed = false;
            failedSubjects?.add(subjectLabels[entry.key]!);
          }
        }
        return allPassed;
      }(),
  };

  KsScalar _evalValue(
    KsValueExpr expr,
    KsEvaluationContextPort context, {
    KsRow? currentRow,
    List<KsRow>? currentGroup,
    Map<String, BigInt>? sumRowsCache,
  }) => switch (expr) {
    KsConstMinor(:final value) => KsMinorScalar(value),
    KsConstStr(:final value) => KsStringScalar(value),
    KsBinaryArith(:final op, :final left, :final right) => () {
      final l = _expectMinor(
        _evalValue(
          left,
          context,
          currentRow: currentRow,
          currentGroup: currentGroup,
          sumRowsCache: sumRowsCache,
        ),
      );
      final r = _expectMinor(
        _evalValue(
          right,
          context,
          currentRow: currentRow,
          currentGroup: currentGroup,
          sumRowsCache: sumRowsCache,
        ),
      );
      return KsMinorScalar(op == 'add' ? l + r : l - r);
    }(),
    KsMulRatio(:final arg, :final num, :final den, :final rounding) => () {
      final v = _expectMinor(
        _evalValue(
          arg,
          context,
          currentRow: currentRow,
          currentGroup: currentGroup,
          sumRowsCache: sumRowsCache,
        ),
      );
      final mode = switch (rounding) {
        KsRoundingMode.halfUp => RoundingMode.halfUp,
        KsRoundingMode.halfEven => RoundingMode.halfEven,
        KsRoundingMode.floor => RoundingMode.floor,
        KsRoundingMode.trunc => RoundingMode.down,
      };
      return KsMinorScalar(
        divRounded(v * BigInt.from(num), BigInt.from(den), mode),
      );
    }(),
    KsAbsExpr(:final arg) => KsMinorScalar(
      _expectMinor(
        _evalValue(
          arg,
          context,
          currentRow: currentRow,
          currentGroup: currentGroup,
          sumRowsCache: sumRowsCache,
        ),
      ).abs(),
    ),
    KsCellExpr(:final section, :final line) => context
        .readCell(
          section,
          line,
          snapshotId: _effectiveSnapshot(context, section),
        )
        .normalized(),
    KsRowFieldExpr(:final field) => () {
      if (currentRow == null) {
        throw StateError('row_field($field) used outside row iteration');
      }
      final val = currentRow.fields[field];
      if (val == null) {
        throw StateError(
          'Missing row field $field on ${currentRow.subjectKey}',
        );
      }
      return val;
    }(),
    KsGroupSumExpr(:final field) => () {
      if (currentGroup == null) {
        throw StateError('group_sum($field) used outside for_each_group');
      }
      var sum = BigInt.zero;
      for (final row in currentGroup) {
        final v = row.fields[field];
        if (v != null) sum += _expectMinor(v);
      }
      return KsMinorScalar(sum);
    }(),
    KsSumRowsExpr(
      :final collection,
      :final field,
      :final whereKvoIn,
      :final whereRateCodeIn,
    ) =>
      () {
        final snapshotId = _effectiveSnapshot(context, collection);
        if (sumRowsCache != null) {
          final cacheKey = CanonicalJson.canonicalize([
            collection,
            field,
            whereKvoIn,
            whereRateCodeIn,
            snapshotId,
          ]);
          final cached = sumRowsCache[cacheKey];
          if (cached != null) return KsMinorScalar(cached);
          final computed = context.sumRows(
            collection,
            field,
            whereKvoIn: whereKvoIn,
            whereRateCodeIn: whereRateCodeIn,
            snapshotId: snapshotId,
          );
          sumRowsCache[cacheKey] = computed;
          return KsMinorScalar(computed);
        }
        return KsMinorScalar(
          context.sumRows(
            collection,
            field,
            whereKvoIn: whereKvoIn,
            whereRateCodeIn: whereRateCodeIn,
            snapshotId: snapshotId,
          ),
        );
      }(),
    KsPrevPeriodExpr(:final offsetQuarters, :final section, :final line) =>
      context
          .readShiftedPeriodCell(
            grain: KsPeriodGrain.quarter,
            offset: offsetQuarters,
            section: section,
            line: line,
          )
          .normalized(),
    KsPeriodShiftExpr(
      :final grain,
      :final offset,
      :final section,
      :final line,
    ) =>
      context
          .readShiftedPeriodCell(
            grain: grain,
            offset: offset,
            section: section,
            line: line,
          )
          .normalized(),
    KsPeriodMapExpr(:final mapping, :final arg) => KsStringScalar(
      context.mapPeriodKey(
        mapping,
        _expectString(
          _evalValue(
            arg,
            context,
            currentRow: currentRow,
            currentGroup: currentGroup,
            sumRowsCache: sumRowsCache,
          ),
        ),
      ),
    ),
    KsPeerCellExpr(
      :final knd,
      :final periodKeyExpr,
      :final section,
      :final line,
    ) =>
      context
          .readPeerCell(
            knd: knd,
            periodKey: _expectString(
              _evalValue(
                periodKeyExpr,
                context,
                currentRow: currentRow,
                currentGroup: currentGroup,
                sumRowsCache: sumRowsCache,
              ),
            ),
            section: section,
            line: line,
          )
          .normalized(),
    KsCatalogLookupExpr(:final catalog, :final keyExpr, :final attr) =>
      context.lookupCatalogAttr(
        catalog,
        _expectString(
          _evalValue(
            keyExpr,
            context,
            currentRow: currentRow,
            currentGroup: currentGroup,
            sumRowsCache: sumRowsCache,
          ),
        ),
        attr,
      ),
  };

  bool _compare(String op, KsScalar left, KsScalar right) {
    if (left is KsMinorScalar && right is KsMinorScalar) {
      final cmp = left.minor.compareTo(right.minor);
      return switch (op) {
        'eq' => cmp == 0,
        'ne' => cmp != 0,
        'lt' => cmp < 0,
        'le' => cmp <= 0,
        'gt' => cmp > 0,
        'ge' => cmp >= 0,
        _ => throw FormatException('Unknown comparison op: $op'),
      };
    }
    if (left is KsStringScalar && right is KsStringScalar) {
      final cmp = left.value.compareTo(right.value);
      return switch (op) {
        'eq' => cmp == 0,
        'ne' => cmp != 0,
        'lt' => cmp < 0,
        'le' => cmp <= 0,
        'gt' => cmp > 0,
        'ge' => cmp >= 0,
        _ => throw FormatException('Unknown comparison op: $op'),
      };
    }
    throw StateError('Incompatible KS comparison operands: $left vs $right');
  }

  BigInt _expectMinor(KsScalar scalar) => switch (scalar) {
    KsMinorScalar(:final minor) => minor,
    KsStringScalar(:final value) => throw StateError(
      'Expected numeric minor scalar, got string "$value"',
    ),
  };

  String _expectString(KsScalar scalar) => switch (scalar) {
    KsStringScalar(:final value) => value,
    KsMinorScalar(:final minor) => minor.toString(),
  };

  String _scalarKey(KsScalar? scalar) => switch (scalar) {
    null => '',
    KsStringScalar(:final value) => value,
    KsMinorScalar(:final minor) => minor.toString(),
  };

  Object? _scalarKeyEntry(KsScalar? scalar) => switch (scalar) {
    null => null,
    KsStringScalar(:final value) => ['s', value],
    KsMinorScalar(:final minor) => ['m', minor.toString()],
  };
}
