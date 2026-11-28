import 'dart:convert';
import 'dart:async';
import 'dart:math' as math;

import 'package:expressions/expressions.dart';
import 'package:reactive_forms/reactive_forms.dart';
import 'package:yaml/yaml.dart';

/// A bounded proof of the six AXF v1 primitives.
class AxfCompiler {
  const AxfCompiler();

  Map<String, dynamic> parse(String yaml) {
    dynamic plain(dynamic value) {
      if (value is YamlMap) {
        return value.map((key, value) => MapEntry('$key', plain(value)));
      }
      if (value is YamlList) return value.map(plain).toList();
      return value;
    }

    final decoded = jsonDecode(jsonEncode(plain(loadYaml(yaml))));
    if (decoded is! Map<String, dynamic> || decoded['axf'] != 1) {
      throw const FormatException('AXF version 1 required');
    }
    return decoded;
  }

  CompiledAxf compile(
    Map<String, dynamic> document, {
    Map<String, Map<String, dynamic>> entity = const {},
    Map<String, Map<String, dynamic>> extensions = const {},
    Map<String, Map<String, dynamic>> overlay = const {},
    Map<String, dynamic> initial = const {},
    Map<String, dynamic> user = const {},
    DateTime? today,
    Set<String> commands = const {},
  }) {
    final screen = _map(document['screen']);
    if (document['axf'] != 1 || screen['id'] is! String) {
      throw const FormatException('Invalid AXF screen');
    }
    final fields = <String, Map<String, dynamic>>{};
    final tables = <String, Map<String, Map<String, dynamic>>>{};
    final fallbacks = <String>[];
    final actions = <String, bool>{};
    final rules = <String, _Rule>{};

    void visit(dynamic source) {
      if (source is List) {
        for (final child in source) {
          visit(child);
        }
        return;
      }
      if (source is! Map) return;
      final node = _map(source);
      if (node.length != 1) {
        fallbacks.add('malformed-node');
        return;
      }
      final kind = node.keys.single;
      final body = _map(node[kind]);
      switch (kind) {
        case 'field':
          final bind = body['bind'] as String?;
          if (bind == null) {
            throw const FormatException('Field binding required');
          }
          fields[bind] = {
            ...?entity[bind],
            ...?extensions[bind],
            ...body,
            ...?overlay[bind],
          };
        case 'table':
          final bind = body['bind'] as String?;
          if (bind == null) {
            throw const FormatException('Table binding required');
          }
          final columns = <String, Map<String, dynamic>>{};
          for (final column in body['columns'] as List? ?? []) {
            final field = _map(_map(column)['field']);
            final name = field['bind'] as String?;
            if (name != null) columns[name] = field;
          }
          tables[bind] = columns;
        case 'action':
          final id = body['id'] as String?;
          if (id != null) actions[id] = commands.contains(body['command']);
        case 'action_button':
          final id = body['action'] as String?;
          if (id != null && !actions.containsKey(id)) actions[id] = false;
        case 'section':
        case 'tabs':
        case 'page':
          visit(body['children']);
          visit(body['pages']);
        case 'slot':
          break;
        default:
          fallbacks.add('$kind:${body['id'] ?? ''}');
      }
    }

    visit(document['layout']);
    visit((document['actions'] as List? ?? []));
    for (final raw in document['rules'] as List? ?? []) {
      final body = _map(_map(raw)['rule']);
      final id = body['id'] as String?;
      final expression = [
        'visibleIf',
        'readonlyIf',
        'requiredIf',
        'compute',
      ].where(body.containsKey).singleOrNull;
      if (id == null || expression == null) {
        throw const FormatException('Invalid AXF rule');
      }
      final source = body[expression] as String;
      final ast = Expression.tryParse(source);
      if (ast == null) throw FormatException('Invalid rule $id');
      final deps = (body['deps'] as List? ?? []).cast<String>();
      _validate(ast, deps.toSet());
      rules[id] = _Rule(expression, ast, deps);
    }
    _checkCycles(rules);
    for (final rule in rules.values) {
      for (final dep in rule.deps) {
        final parts = dep.split('.');
        if (parts.length != 2 ||
            (parts.first == 'record' &&
                !{
                  ...entity.keys,
                  ...extensions.keys,
                  ...fields.keys,
                }.contains(parts.last)) ||
            (parts.first == 'row' &&
                !tables.values.any(
                  (columns) => columns.containsKey(parts.last),
                )) ||
            (parts.first == 'user' && !user.containsKey(parts.last))) {
          throw FormatException('Unknown dependency $dep');
        }
      }
    }
    final controls = <String, AbstractControl<dynamic>>{};
    for (final entry in fields.entries) {
      controls[entry.key] = FormControl<dynamic>(
        value: initial[entry.key],
        validators: entry.value['required'] == true
            ? [Validators.required]
            : [],
      );
    }
    for (final entry in tables.entries) {
      final rows = (initial[entry.key] as List? ?? []);
      controls[entry.key] = FormArray<dynamic>([
        for (final raw in rows)
          FormGroup({
            for (final column in entry.value.keys)
              column: FormControl<dynamic>(value: _map(raw)[column]),
          }),
      ]);
    }
    final form = FormGroup(controls);
    final result = CompiledAxf(
      form,
      fields,
      fallbacks,
      actions,
      rules,
      user,
      today ?? DateTime.now(),
    );
    result.start();
    return result;
  }
}

Map<String, dynamic> _map(dynamic value) =>
    value is Map ? value.map((key, value) => MapEntry('$key', value)) : {};

void _validate(Expression expression, Set<String> deps) {
  if (expression is Literal) return;
  if (expression is MemberExpression) {
    if (expression.object is! Variable) {
      throw const FormatException('Nested member denied');
    }
    final root = (expression.object as Variable).identifier.name;
    final path = '$root.${expression.property.name}';
    if (root == 'env' ? path != 'env.today' : !deps.contains(path)) {
      throw FormatException('Undeclared reference $path');
    }
    if (!{'record', 'row', 'user', 'env'}.contains(root)) {
      throw FormatException('Denied root $root');
    }
    return;
  }
  if (expression is CallExpression) {
    if (expression.callee is! Variable ||
        !{
          'sum',
          'round',
          'lookup',
        }.contains((expression.callee as Variable).identifier.name)) {
      throw const FormatException('Function denied');
    }
    for (final argument in expression.arguments) {
      _validate(argument, deps);
    }
    return;
  }
  if (expression is BinaryExpression) {
    _validate(expression.left, deps);
    _validate(expression.right, deps);
    return;
  }
  if (expression is UnaryExpression) {
    _validate(expression.argument, deps);
    return;
  }
  if (expression is ConditionalExpression) {
    _validate(expression.test, deps);
    _validate(expression.consequent, deps);
    _validate(expression.alternate, deps);
    return;
  }
  throw FormatException('Expression node denied: ${expression.runtimeType}');
}

void _checkCycles(Map<String, _Rule> rules) {
  final active = <String>{};
  final done = <String>{};
  void visit(String id) {
    if (done.contains(id)) return;
    if (!active.add(id)) throw FormatException('Rule cycle at $id');
    for (final dep in rules[id]!.deps) {
      final target = dep.split('.').last;
      if (rules.containsKey(target)) visit(target);
    }
    active.remove(id);
    done.add(id);
  }

  for (final id in rules.keys) {
    visit(id);
  }
}

class _Rule {
  _Rule(this.kind, this.expression, this.deps);
  final String kind;
  final Expression expression;
  final List<String> deps;
}

class CompiledAxf {
  CompiledAxf(
    this.form,
    this.fields,
    this.fallbacks,
    this.actions,
    this._rules,
    this._user,
    this._today,
  );
  final FormGroup form;
  final Map<String, Map<String, dynamic>> fields;
  final List<String> fallbacks;
  final Map<String, bool> actions;
  final Map<String, _Rule> _rules;
  final Map<String, dynamic> _user;
  final DateTime _today;
  final Map<String, dynamic> ruleValues = {};
  StreamSubscription<dynamic>? _subscription;

  void start() {
    void update() {
      final values = evaluate(row: const {}, recordOnly: true);
      ruleValues
        ..clear()
        ..addAll(values);
    }

    update();
    _subscription = form.valueChanges.listen((_) => update());
  }

  void dispose() {
    _subscription?.cancel();
    form.dispose();
  }

  Map<String, dynamic> evaluate({
    Map<String, dynamic> row = const {},
    bool recordOnly = false,
  }) {
    final record = _map(form.rawValue);
    final context = <String, dynamic>{
      'record': record,
      'row': row,
      'user': _user,
      'env': {'today': _today},
      'sum': (List<dynamic> items) =>
          items.whereType<num>().fold<num>(0, (a, b) => a + b),
      'round': (num value, num digits) =>
          (value * math.pow(10, digits)).round() / math.pow(10, digits),
      'lookup': (Map<dynamic, dynamic> table, String key) => table[key],
    };
    const evaluator = ExpressionEvaluator(
      memberAccessors: [MemberAccessor.mapAccessor],
    );
    return {
      for (final rule in _rules.entries)
        if (!recordOnly ||
            rule.value.deps.every((dep) => !dep.startsWith('row.')))
          rule.key: evaluator.eval(rule.value.expression, context),
    };
  }
}
