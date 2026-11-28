/// Attribute lookup supplied by a consumer; evaluation performs no I/O.
final class AttrBag {
  /// Creates a flattened immutable attribute environment.
  AttrBag(Map<String, Object?> values) : values = Map.unmodifiable(values);

  /// Flattened dotted attribute paths.
  final Map<String, Object?> values;

  /// Diagnostics collected by this evaluation only.
  final List<String> warnings = [];

  /// Reads a value, preserving missingness through NOT/ternary.
  Object? read(String path) {
    final value = values[path];
    if (value == null) warnings.add('attr_missing:$path');
    return value;
  }
}

/// Total boolean result plus diagnostics.
final class PredicateOutcome {
  /// Freezes evaluator diagnostics.
  // Value-object positional field order mirrors the evaluator result.
  // ignore: avoid_positional_boolean_parameters
  PredicateOutcome(this.value, Iterable<String> warnings)
    : warnings = List.unmodifiable(warnings);

  /// Only a clean true value grants a condition.
  final bool value;

  /// Missing or incompatible operands.
  final List<String> warnings;
}

/// Prevalidated pure predicate.
typedef CompiledPredicate = PredicateOutcome Function(AttrBag bag);

/// Serializable expression whitelist shared by authz and UI.
sealed class AxfExpr {
  const AxfExpr();

  /// Reads only from the supplied attribute bag.
  Object? eval(AttrBag bag);

  /// Referenced paths for consumer vocabulary validation.
  Iterable<String> get paths;

  /// Stable JSON AST; no source code or string parser.
  Map<String, Object?> toJson();

  /// Rejects undeclared attributes before persistence.
  void validate(Set<String> dictionary) {
    for (final path in paths) {
      if (!dictionary.contains(path)) {
        throw ArgumentError.value(path, 'attribute');
      }
    }
    // Decoding also validates operations and literals for programmatic ASTs.
    AxfExpr.fromJson(toJson());
  }

  /// Compiles once; each call collects its own warnings and fails closed.
  CompiledPredicate compile() => (bag) {
    final before = bag.warnings.length;
    final value = eval(bag);
    if (value is! bool && bag.warnings.length == before) {
      bag.warnings.add('attr_type:predicate');
    }
    return PredicateOutcome(value == true, bag.warnings.skip(before));
  };

  /// Decodes only known AST fields and operations.
  static AxfExpr fromJson(Map<String, Object?> json) {
    final op = json['op'];
    final keys = switch (op) {
      'attr' => {'op', 'path'},
      'lit' => {'op', 'value'},
      'not' => {'op', 'child'},
      'ternary' => {'op', 'condition', 'yes', 'no'},
      'eq' ||
      'ne' ||
      'le' ||
      'lt' ||
      'ge' ||
      'gt' ||
      'and' ||
      'or' => {'op', 'left', 'right'},
      _ => throw ArgumentError.value(op, 'op'),
    };
    if (json.length != keys.length || !json.keys.every(keys.contains)) {
      throw ArgumentError('Unknown or missing AST fields');
    }
    AxfExpr child(String key) {
      final value = json[key];
      if (value is! Map<String, Object?>) throw ArgumentError.value(value, key);
      return fromJson(value);
    }

    switch (op) {
      case 'attr':
        final path = json['path'];
        if (path is! String || path.isEmpty) {
          throw ArgumentError.value(path, 'path');
        }
        return Attr(path);
      case 'lit':
        final value = json['value'];
        if (value != null &&
            value is! String &&
            value is! bool &&
            value is! int) {
          throw ArgumentError.value(value, 'value');
        }
        return Lit(value);
      case 'not':
        return Not(child('child'));
      case 'ternary':
        return Ternary(child('condition'), child('yes'), child('no'));
      default:
        return Binary(op! as String, child('left'), child('right'));
    }
  }
}

/// Dotted attribute reference.
final class Attr extends AxfExpr {
  /// References a consumer-declared attribute.
  const Attr(this.path);

  /// Dotted path.
  final String path;
  @override
  Iterable<String> get paths => [path];
  @override
  Object? eval(AttrBag bag) => bag.read(path);
  @override
  Map<String, Object?> toJson() => {'op': 'attr', 'path': path};
}

/// Integer, boolean, string or null literal.
final class Lit extends AxfExpr {
  /// Creates a literal; validation rejects unsupported value types.
  const Lit(this.value);

  /// Literal value.
  final Object? value;
  @override
  Iterable<String> get paths => const [];
  @override
  Object? eval(AttrBag bag) => value;
  @override
  Map<String, Object?> toJson() => {'op': 'lit', 'value': value};
}

/// Whitelisted comparison or boolean operation.
final class Binary extends AxfExpr {
  /// Creates an operation, validated before compilation/persistence.
  const Binary(this.op, this.left, this.right);

  /// Operation key.
  final String op;

  /// Left operand.
  final AxfExpr left;

  /// Right operand.
  final AxfExpr right;
  @override
  Iterable<String> get paths => [...left.paths, ...right.paths];
  @override
  Object? eval(AttrBag bag) {
    final a = left.eval(bag);
    if (op == 'and' && a == false) return false;
    if (op == 'or' && a == true) return true;
    final b = right.eval(bag);
    if (op == 'and' || op == 'or') {
      if (a is! bool && a != null || b is! bool && b != null) {
        bag.warnings.add('attr_type:$op');
      }
      if (op == 'and') {
        return a == false || b == false
            ? false
            : (a is bool && b is bool ? a && b : null);
      }
      return a == true || b == true
          ? true
          : (a is bool && b is bool ? false : null);
    }
    if (a == null || b == null) return null;
    if (a.runtimeType != b.runtimeType) {
      bag.warnings.add('attr_type:$op');
      return null;
    }
    final result = switch (op) {
      'eq' => a == b,
      'ne' => a != b,
      'le' when a is int && b is int => a <= b,
      'lt' when a is int && b is int => a < b,
      'ge' when a is int && b is int => a >= b,
      'gt' when a is int && b is int => a > b,
      _ => null,
    };
    if (result == null) bag.warnings.add('attr_type:$op');
    return result;
  }

  @override
  Map<String, Object?> toJson() => {
    'op': op,
    'left': left.toJson(),
    'right': right.toJson(),
  };
}

/// Boolean negation that preserves missing/invalid operands.
final class Not extends AxfExpr {
  /// Negates a boolean child.
  const Not(this.child);

  /// Operand.
  final AxfExpr child;
  @override
  Iterable<String> get paths => child.paths;
  @override
  Object? eval(AttrBag bag) {
    final value = child.eval(bag);
    if (value is bool) return !value;
    if (value != null) bag.warnings.add('attr_type:not');
    return null;
  }

  @override
  Map<String, Object?> toJson() => {'op': 'not', 'child': child.toJson()};
}

/// Conditional expression; an invalid condition evaluates neither branch.
final class Ternary extends AxfExpr {
  /// Creates a conditional expression.
  const Ternary(this.condition, this.yes, this.no);

  /// Boolean condition.
  final AxfExpr condition;

  /// True branch.
  final AxfExpr yes;

  /// False branch.
  final AxfExpr no;
  @override
  Iterable<String> get paths => [...condition.paths, ...yes.paths, ...no.paths];
  @override
  Object? eval(AttrBag bag) {
    final value = condition.eval(bag);
    if (value is bool) return (value ? yes : no).eval(bag);
    if (value != null) bag.warnings.add('attr_type:ternary');
    return null;
  }

  @override
  Map<String, Object?> toJson() => {
    'op': 'ternary',
    'condition': condition.toJson(),
    'yes': yes.toJson(),
    'no': no.toJson(),
  };
}
