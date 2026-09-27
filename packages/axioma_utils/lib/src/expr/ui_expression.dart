import 'dart:math' as math;

import 'package:axioma_utils/src/expr/axf.dart';
import 'package:expressions/expressions.dart';

/// Bounded UI expression language. Policy AxfExpr remains a separate closed
/// AST.
/// Values are presentation computations, never authoritative financial writes.
final class AxfUiExpression {
  /// Parses pure expressions once. Every attribute must be explicitly declared.
  factory AxfUiExpression.parse(String source, Set<String> dependencies) {
    if (source.length > 4096) throw const FormatException('Expression budget');
    final projections = <String, String>{};
    final translated = StringBuffer();
    final projection = RegExp(
      r'(?:record\.)?[A-Za-z_][A-Za-z_0-9]*\[\]\.[A-Za-z_][A-Za-z_0-9]*',
    );
    // Scan quoted literals intact: text inside a literal is never a binding.
    for (var i = 0; i < source.length;) {
      final character = source[i];
      if (character == "'" || character == '"') {
        final quote = character;
        translated.write(source[i++]);
        while (i < source.length) {
          final next = source[i++];
          translated.write(next);
          if (next == r'\' && i < source.length) {
            translated.write(source[i++]);
          } else if (next == quote) {
            break;
          }
        }
      } else {
        final match = projection.matchAsPrefix(source, i);
        if (match == null) {
          translated.write(source[i++]);
        } else {
          final path = match.group(0)!;
          if (!dependencies.contains(path)) {
            throw FormatException('Undeclared projection: $path');
          }
          final alias = '_projection${projections.length}';
          projections[alias] = path;
          translated.write(alias);
          i = match.end;
        }
      }
    }
    final expression = Expression.tryParse(translated.toString());
    if (expression == null) throw const FormatException('Invalid expression');
    var nodes = 0;
    final referenced = <String>{};
    void visit(Expression node, int depth) {
      if (++nodes > 256 || depth > 32) {
        throw const FormatException('Expression complexity');
      }
      switch (node) {
        case Literal(:final value):
          if (value != null &&
              value is! String &&
              value is! bool &&
              value is! num) {
            throw const FormatException('Literal type');
          }
        case Variable(:final identifier):
          final path = projections[identifier.name];
          if (path == null) throw const FormatException('Variable denied');
          referenced.add(path);
        case MemberExpression(:final object, :final property):
          if (object is! Variable ||
              !const {
                'record',
                'row',
                'user',
                'env',
                'caps',
                'runtime',
              }.contains(object.identifier.name)) {
            throw const FormatException('Attribute root');
          }
          final path = '${object.identifier.name}.${property.name}';
          referenced.add(path);
          if (!dependencies.contains(path) ||
              object.identifier.name == 'env' && path != 'env.today') {
            throw FormatException('Undeclared attribute: $path');
          }
        case BinaryExpression(:final left, :final right, :final operator):
          if (!const {
            '+',
            '-',
            '*',
            '/',
            '%',
            '==',
            '!=',
            '<',
            '<=',
            '>',
            '>=',
            '&&',
            '||',
          }.contains(operator)) {
            throw const FormatException('Operator denied');
          }
          visit(left, depth + 1);
          visit(right, depth + 1);
        case UnaryExpression(:final argument, :final operator):
          if (!const {'!', '-', '+'}.contains(operator)) {
            throw const FormatException('Unary denied');
          }
          visit(argument, depth + 1);
        case ConditionalExpression(
          :final test,
          :final consequent,
          :final alternate,
        ):
          visit(test, depth + 1);
          visit(consequent, depth + 1);
          visit(alternate, depth + 1);
        case CallExpression(:final callee, :final arguments):
          if (callee is! Variable ||
              !const {
                'sum',
                'round',
                'lookup',
              }.contains(callee.identifier.name)) {
            throw const FormatException('Function denied');
          }
          final arity = callee.identifier.name == 'sum' ? 1 : 2;
          if (arguments.length != arity) {
            throw const FormatException('Function arity');
          }
          for (final a in arguments) {
            visit(a, depth + 1);
          }
        default:
          throw const FormatException('Expression node denied');
      }
    }

    visit(expression, 0);
    return AxfUiExpression._(
      expression,
      Set.unmodifiable(referenced),
      Map.unmodifiable(projections),
    );
  }
  AxfUiExpression._(this._expression, this.dependencies, this._projections);
  final Map<String, String> _projections;
  final Expression _expression;

  /// Explicit flattened attribute whitelist accepted at parse time.
  final Set<String> dependencies;

  /// Evaluates only copied JSON-like values. No callables or host objects
  /// enter.
  Object? evaluate(AttrBag bag) {
    final context = <String, dynamic>{};
    for (final path in dependencies) {
      if (path.contains('[]')) {
        final parts = path.split('[].');
        final root = parts.first.startsWith('record.')
            ? parts.first
            : 'record.${parts.first}';
        final rows = _data(bag.read(root), 0);
        if (rows is! List ||
            rows.any((row) => row is! Map || !row.containsKey(parts.last))) {
          bag.warnings.add('ui_projection_invalid:$path');
          return null;
        }
        final alias = _projections.entries
            .firstWhere((e) => e.value == path)
            .key;
        context[alias] = [for (final row in rows) (row as Map)[parts.last]];
        // Repeated projections can have distinct aliases in the parsed tree.
        for (final entry in _projections.entries.where(
          (e) => e.value == path,
        )) {
          context[entry.key] = context[alias];
        }
        continue;
      }
      final parts = path.split('.');
      if (parts.length != 2) throw const FormatException('Attribute path');
      final root =
          context.putIfAbsent(parts.first, () => <String, dynamic>{})
              as Map<String, dynamic>;
      final value = bag.read(path);
      if (value == null) return null;
      root[parts.last] = _data(value, 0);
    }
    context.addAll({
      'sum': (Object? values) {
        if (values is! List || values.any((v) => v is! num)) {
          throw const FormatException('sum type');
        }
        return values.cast<num>().fold<num>(0, (a, b) => _number('+', a, b));
      },
      'round': (Object? value, Object? digits) {
        if (value is! num ||
            digits is! int ||
            digits < 0 ||
            digits > 9 ||
            !value.isFinite) {
          throw const FormatException('round range');
        }
        final scale = math.pow(10, digits);
        final scaled = value * scale;
        if (!scaled.isFinite || scaled.abs() > 9007199254740991) {
          throw const FormatException('round precision budget');
        }
        return scaled.round() / scale;
      },
      'lookup': (Object? values, Object? key) {
        if (values is! Map || key is! String) {
          throw const FormatException('lookup type');
        }
        return values[key];
      },
    });
    try {
      final result = const _UiEvaluator().eval(_expression, context);
      if (result is num && !result.isFinite) {
        throw const FormatException('Nonfinite expression');
      }
      return result;
    } on Exception {
      bag.warnings.add('ui_expression_invalid');
      return null;
    }
  }

  static Object? _data(Object? value, int depth) {
    if (depth > 16) throw const FormatException('Value depth');
    if (value is List) {
      if (value.length > 10000) throw const FormatException('Value budget');
      return value.map((v) => _data(v, depth + 1)).toList();
    }
    if (value is Map) {
      if (value.length > 10000 || value.keys.any((k) => k is! String)) {
        throw const FormatException('Value shape');
      }
      return value.map((k, v) => MapEntry(k, _data(v, depth + 1)));
    }
    if (value == null ||
        value is String ||
        value is bool ||
        value is num && value.isFinite) {
      return value;
    }
    throw const FormatException('Non-data expression input');
  }
}

// Reuse vendor AST traversal with strict operand types.
final class _UiEvaluator extends ExpressionEvaluator {
  const _UiEvaluator()
    : super(memberAccessors: const [MemberAccessor.mapAccessor]);
  @override
  dynamic evalBinaryExpression(
    BinaryExpression expression,
    Map<String, dynamic> context,
  ) {
    final left = eval(expression.left, context);
    if (expression.operator == '&&' || expression.operator == '||') {
      if (left is! bool) throw const FormatException('Boolean operand');
      if (expression.operator == '&&' && !left) return false;
      if (expression.operator == '||' && left) return true;
      final right = eval(expression.right, context);
      if (right is! bool) throw const FormatException('Boolean operand');
      return right;
    }
    final right = eval(expression.right, context);
    if (expression.operator == '==') return left == right;
    if (expression.operator == '!=') return left != right;
    if (left is! num || right is! num) {
      throw const FormatException('Numeric operands');
    }
    return switch (expression.operator) {
      '<' => left < right,
      '<=' => left <= right,
      '>' => left > right,
      '>=' => left >= right,
      _ => _number(expression.operator, left, right),
    };
  }

  @override
  dynamic evalUnaryExpression(
    UnaryExpression expression,
    Map<String, dynamic> context,
  ) {
    final value = eval(expression.argument, context);
    if (expression.operator == '!') {
      if (value is! bool) throw const FormatException('Boolean operand');
      return !value;
    }
    if (value is! num) throw const FormatException('Numeric operand');
    return expression.operator == '-' ? _number('-', 0, value) : value;
  }

  @override
  dynamic evalConditionalExpression(
    ConditionalExpression expression,
    Map<String, dynamic> context,
  ) {
    final value = eval(expression.test, context);
    if (value is! bool) throw const FormatException('Boolean condition');
    return eval(value ? expression.consequent : expression.alternate, context);
  }
}

num _number(String operator, num left, num right) {
  if (!left.isFinite ||
      !right.isFinite ||
      const {'/', '%'}.contains(operator) && right == 0) {
    throw const FormatException('Numeric range');
  }
  if (left is int && right is int && const {'+', '-', '*'}.contains(operator)) {
    final a = BigInt.from(left);
    final b = BigInt.from(right);
    final result = switch (operator) {
      '+' => a + b,
      '-' => a - b,
      _ => a * b,
    };
    if (result < -(BigInt.one << 63) || result >= (BigInt.one << 63)) {
      throw const FormatException('Integer overflow');
    }
    return result.toInt();
  }
  final result = switch (operator) {
    '+' => left + right,
    '-' => left - right,
    '*' => left * right,
    '/' => left / right,
    '%' => left % right,
    _ => throw const FormatException('Numeric operator'),
  };
  if (!result.isFinite) throw const FormatException('Nonfinite result');
  return result;
}
