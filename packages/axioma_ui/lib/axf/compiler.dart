import 'dart:async';
import 'dart:convert';

import 'package:axioma_ui/axf/blocks.dart';
import 'package:axioma_utils/axioma_utils.dart';
import 'package:collection/collection.dart';
import 'package:reactive_forms/reactive_forms.dart';
import 'package:yaml/yaml.dart';

/// AXF v1 parser and reactive-form compiler over the shared pure evaluator.
class AxfCompiler {
  /// Creates a axf compiler from host inputs.
  const AxfCompiler();

  /// Decodes authoring YAML into a detached AXF v1 JSON document.
  Map<String, Object?> parse(String yaml) {
    dynamic plain(dynamic value) {
      if (value is YamlMap) {
        return value.map((key, value) => MapEntry('$key', plain(value)));
      }
      if (value is YamlList) return value.map(plain).toList();
      return value;
    }

    final decoded = jsonDecode(jsonEncode(plain(loadYaml(yaml))));
    if (decoded is! Map<String, Object?> || decoded['axf'] != 1) {
      throw const FormatException('AXF version 1 required');
    }
    return decoded;
  }

  /// Merges metadata and compiles reactive controls using the shared evaluator.
  CompiledAxf compile(
    Map<String, Object?> document, {
    Map<String, Map<String, Object?>> entity = const {},
    Map<String, Map<String, Object?>> extensions = const {},
    Map<String, Map<String, Object?>> overlay = const {},
    Map<String, Object?> initial = const {},
    Map<String, Object?> user = const {},
    Map<String, Object?> environment = const {},
    DateTime? today,
    Set<String> commands = const {},
  }) {
    final screen = _map(document['screen']);
    if (document['axf'] != 1 || screen['id'] is! String) {
      throw const FormatException('Invalid AXF screen');
    }
    final fields = <String, Map<String, Object?>>{};
    final tables = <String, Map<String, Map<String, Object?>>>{};
    final fallbacks = <String>[];
    final actions = <String, bool>{};
    final actionRoles = <String, String>{};
    final actionGuards = <String, String>{};
    final definedActions = <String>{};
    final blocks = <AxfBlock>[];
    final rules = <String, _Rule>{};
    final footers = <String, List<AxfFooter>>{};

    var nodeCount = 0;
    void visit(dynamic source, [int depth = 0]) {
      if (depth > 32) throw const FormatException('AXF nesting budget');
      if (++nodeCount > 10000) throw const FormatException('AXF node budget');
      if (source is List) {
        for (final child in source) {
          visit(child, depth + 1);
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
      if (body.keys.any(
        (k) => const {
          'color',
          'font',
          'spacing',
          'style',
          'size',
          'border',
          'density',
        }.contains(k),
      )) {
        throw const FormatException('AXF visual literals are not allowed');
      }
      final blockKind = AxfBlockKind.values
          .where((k) => k.nodeName == kind)
          .singleOrNull;
      if (blockKind != null) {
        final id = body['id'];
        if (id is! String || id.isEmpty || blocks.any((b) => b.id == id)) {
          throw const FormatException('Block ID missing or duplicate');
        }
        blocks.add(AxfBlock(blockKind, id, body));
      }
      switch (kind) {
        case 'field':
          final bind = body['bind'] as String?;
          if (bind == null) {
            throw const FormatException('Field binding required');
          }
          if (fields.containsKey(bind) || tables.containsKey(bind)) {
            throw const FormatException('Duplicate field binding');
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
          final columns = <String, Map<String, Object?>>{};
          for (final column in body['columns'] as List? ?? []) {
            final field = _map(_map(column)['field']);
            final name = field['bind'] as String?;
            if (name != null) columns[name] = field;
          }
          if (tables.containsKey(bind) || fields.containsKey(bind)) {
            throw const FormatException('Duplicate table binding');
          }
          tables[bind] = columns;
          final dictionary = {
            for (final column in columns.keys) '$bind[].$column',
          };
          footers[bind] = [
            for (final raw in body['footer'] as List? ?? [])
              AxfFooter(
                _map(raw)['label'],
                AxfUiExpression.parse(
                  _map(raw)['expr']! as String,
                  dictionary,
                ),
              ),
          ];
        case 'action':
          final id = body['id'] as String?;
          if (id != null) {
            if (!definedActions.add(id)) {
              throw const FormatException('Duplicate action definition');
            }
            actions[id] = commands.contains(body['command']);
            if (body['enabledIf'] != null) {
              if (body['enabledIf'] is! String) {
                throw const FormatException('Action condition');
              }
              actionGuards[id] = body['enabledIf']! as String;
            }
          }
        case 'action_button':
          final id = body['action'] as String?;
          if (id != null) {
            final role = body['role'] as String? ?? 'secondary';
            if (!const {'primary', 'secondary', 'destructive'}.contains(role)) {
              throw const FormatException('Unknown action intent role');
            }
            actionRoles[id] = role;
            if (!actions.containsKey(id)) actions[id] = false;
          }
        case 'action-bar':
          final children = body['children'] as List? ?? [];
          final primaries = children.where(
            (n) => _map(_map(n).values.first)['role'] == 'primary',
          );
          if (primaries.length != 1) {
            throw const FormatException('One primary action required');
          }
          visit(children, depth + 1);
        case 'signal-strip':
          final children = body['children'] as List? ?? [];
          if (children.length > 7) throw const FormatException('Signal budget');
          visit(children, depth + 1);
        case 'signal-card':
          if (!body.containsKey('value') || !body.containsKey('comparison')) {
            throw const FormatException('Signal comparison required');
          }
        case 'empty-state':
          if (!const {
                'connect',
                'verify',
                'processing',
                'template',
              }.contains(body['kind']) ||
              !const [
                'title',
                'message',
                'next_step',
              ].every(body.containsKey)) {
            throw const FormatException('Guided empty state required');
          }
        case 'business-error':
          if (!const ['message', 'next_step'].every(body.containsKey)) {
            throw const FormatException('Business error contract');
          }
        case 'async-status':
          if (!const ['status', 'eta', 'history'].every(body.containsKey)) {
            throw const FormatException('Async ETA/history required');
          }
        case 'narrative':
        case 'anomaly-card':
        case 'kpi-tile':
        case 'chart':
        case 'menu-entry':
          break;
        case 'dashboard-grid':
          if ((body['children'] as List? ?? []).length > 24) {
            throw const FormatException('Dashboard budget');
          }
          visit(body['children'], depth + 1);
        case 'list':
        case 'record-form':
        case 'detail-tab':
        case 'action-center':
        case 'section':
        case 'tabs':
        case 'page':
          visit(body['children'], depth + 1);
          visit(body['pages'], depth + 1);
        case 'slot':
          break;
        default:
          fallbacks.add('$kind:${body['id'] ?? ''}');
      }
    }

    if (screen['kind'] == 'report') {
      final layout = document['layout'] as List? ?? [];
      if (layout.isEmpty || !_map(layout.first).containsKey('narrative')) {
        throw const FormatException('Report narrative must precede tables');
      }
    }
    visit(document['layout']);
    visit(document['actions'] as List? ?? []);
    if (actionRoles.values.where((r) => r == 'primary').length > 1) {
      throw const FormatException('One primary action per screen');
    }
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
      final source = body[expression]! as String;

      final deps = (body['deps'] as List? ?? []).cast<String>();
      final ast = AxfUiExpression.parse(source, deps.toSet());
      if (rules.containsKey(id)) throw const FormatException('Duplicate rule');
      final scope = body['scope'] as String?;
      if (scope != null && !tables.containsKey(scope)) {
        throw const FormatException('Unknown rule scope');
      }
      rules[id] = _Rule(expression, ast, deps, scope);
    }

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
            (parts.first == 'user' && !user.containsKey(parts.last)) ||
            (const {'caps', 'runtime'}.contains(parts.first) &&
                !environment.containsKey(dep))) {
          throw FormatException('Unknown dependency $dep');
        }
      }
    }
    for (final metadata in [
      ...fields.values,
      ...tables.values.expand((t) => t.values),
    ]) {
      for (final id in metadata['rules'] as List? ?? []) {
        if (!rules.containsKey(id)) throw FormatException('Unknown rule $id');
      }
      final compute = metadata['compute'];
      if (compute != null && rules[compute]?.kind != 'compute') {
        throw FormatException('Unknown compute rule $compute');
      }
    }
    final computeOrder = <String, List<String>>{
      'record': _computeOrder(fields, rules, 'record'),
      for (final table in tables.entries)
        table.key: _computeOrder(table.value, rules, table.key),
    };
    final actionDictionary = <String>{
      for (final key in {
        ...entity.keys,
        ...extensions.keys,
        ...fields.keys,
        ...tables.keys,
      })
        'record.$key',
      for (final key in user.keys) 'user.$key',
      'env.today',
      ...environment.keys,
    };
    final enabledRules = actionGuards.map(
      (id, source) =>
          MapEntry(id, AxfUiExpression.parse(source, actionDictionary)),
    );
    final controls = <String, AbstractControl<dynamic>>{};
    for (final entry in fields.entries) {
      controls[entry.key] = FormControl<dynamic>(
        value: initial[entry.key],
        validators: _validators(entry.value, entry.value['required'] == true),
      );
    }
    for (final entry in tables.entries) {
      final rows = initial[entry.key] as List? ?? [];
      controls[entry.key] = FormArray<dynamic>([
        for (final raw in rows)
          FormGroup({
            for (final column in entry.value.keys)
              column: FormControl<dynamic>(
                value: _map(raw)[column],
                validators: _validators(
                  entry.value[column]!,
                  entry.value[column]!['required'] == true,
                ),
              ),
          }),
      ]);
    }
    final form = FormGroup(controls);
    final result = CompiledAxf._(
      form,
      fields,
      tables,
      fallbacks,
      actions,
      rules,
      user,
      today ?? const SystemClock().nowUtc(),
      footers,
      computeOrder,
      environment,
      blocks,
      actionRoles,
      enabledRules,
    )..start();
    return result;
  }
}

Map<String, Object?> _presentationEnvironment(Map<String, Object?> values) {
  if (values.keys.any(
    (key) => !RegExp(r'^(caps|runtime)\.[A-Za-z_][A-Za-z_0-9]*$').hasMatch(key),
  )) {
    throw const FormatException('Presentation environment attributes');
  }
  return Map.unmodifiable(values);
}

List<Validator<dynamic>> _validators(
  Map<String, Object?> field,
  bool required,
) => [
  if (required) Validators.required,
  if (field['min'] is num) Validators.min(field['min']! as num),
  if (field['max'] is num) Validators.max(field['max']! as num),
  if (field['pattern'] is String)
    Validators.pattern(field['pattern']! as String),
];

Map<String, Object?> _map(dynamic value) =>
    value is Map ? value.map((key, value) => MapEntry('$key', value)) : {};

List<String> _computeOrder(
  Map<String, Map<String, Object?>> fields,
  Map<String, _Rule> rules,
  String scope,
) {
  final active = <String>{};
  final done = <String>{};
  final order = <String>[];
  void visit(String bind) {
    final id = fields[bind]?['compute'];
    if (id is! String || done.contains(bind)) return;
    if (!active.add(bind)) throw FormatException('Compute cycle at $bind');
    final rule = rules[id]!;
    if ((rule.scope ?? 'record') != scope) {
      throw FormatException('Compute scope mismatch at $bind');
    }
    for (final dep in rule.deps) {
      final parts = dep.split('.');
      if (parts.first == (scope == 'record' ? 'record' : 'row')) {
        if (!fields.containsKey(parts.last)) {
          throw FormatException('Unknown computed dependency $dep');
        }
        visit(parts.last);
      }
    }
    active.remove(bind);
    done.add(bind);
    order.add(bind);
  }

  fields.keys.forEach(visit);
  return order;
}

class _Rule {
  _Rule(this.kind, this.expression, this.deps, this.scope);
  final String? scope;
  final String kind;
  final AxfUiExpression expression;
  final List<String> deps;
}

/// A table footer computed by the same pure expression evaluator.
final class AxfFooter {
  /// Binds a localized label to a validated projection expression.
  const AxfFooter(this.label, this.expression);

  /// Locale map resolved by the host.
  final Object? label;

  /// Prevalidated pure presentation computation.
  final AxfUiExpression expression;
}

/// Owned reactive form tree and evaluated presentation rules.
class CompiledAxf {
  /// Creates a compiled axf from host inputs.
  CompiledAxf._(
    this.form,
    this.fields,
    this.tables,
    this.fallbacks,
    Map<String, bool> actions,
    this._rules,
    this._user,
    this._today,
    this.footers,
    this._computeOrder,
    Map<String, Object?> environment,
    Iterable<AxfBlock> blocks,
    Map<String, String> actionRoles,
    this._enabledRules,
  ) : _registeredActions = Map.unmodifiable(actions),
      _actions = Map.of(actions),
      blocks = List.unmodifiable(blocks),
      actionRoles = Map.unmodifiable(actionRoles),
      _environment = _presentationEnvironment(environment);
  Map<String, Object?> _environment;
  late void Function() _update;
  final Map<String, List<String>> _computeOrder;

  /// Declarative semantic blocks; host bindings supply certified values.
  final List<AxfBlock> blocks;

  /// Intent roles used to keep one primary action and secondary alternatives.
  final Map<String, String> actionRoles;

  /// Table footers keyed by stable table binding.
  final Map<String, List<AxfFooter>> footers;

  /// Owned reactive control tree; dispose it with the compilation.
  final FormGroup form;

  /// Merged entity, extension, AXF and user-overlay field metadata.
  final Map<String, Map<String, Object?>> fields;

  /// Bound repeating control groups and their semantic column metadata.
  final Map<String, Map<String, Map<String, Object?>>> tables;

  /// Unknown node identifiers reported to the host for telemetry.
  final List<String> fallbacks;

  /// Action availability; unregistered command references remain disabled.
  Map<String, bool> get actions => Map.unmodifiable(_actions);
  final Map<String, bool> _actions;
  final Map<String, bool> _registeredActions;
  final Map<String, AxfUiExpression> _enabledRules;
  final Map<String, _Rule> _rules;
  final Map<String, Object?> _user;
  final DateTime _today;

  /// Most recent evaluated presentation predicates.
  final Map<String, Object?> ruleValues = {};
  StreamSubscription<dynamic>? _subscription;

  /// Starts the owned reactive rule subscription.
  void start() {
    void update() {
      var changed = false;
      void assign(AbstractControl<dynamic> control, dynamic value) {
        if (!const DeepCollectionEquality().equals(control.value, value)) {
          control.updateValue(value, updateParent: false);
          changed = true;
        }
      }

      for (final bind in _computeOrder['record']!) {
        final id = fields[bind]!['compute']! as String;
        final value = _rules[id]!.expression.evaluate(_bag(const {}));
        assign(form.control(bind), value);
      }
      for (final table in tables.entries) {
        final array = form.control(table.key) as FormArray<dynamic>;
        for (final row in array.controls.whereType<FormGroup>()) {
          for (final bind in _computeOrder[table.key]!) {
            final id = table.value[bind]!['compute']! as String;
            final value = _rules[id]!.expression.evaluate(
              _bag(_map(row.rawValue)),
            );
            assign(row.control(bind), value);
          }
          row.updateValueAndValidity(updateParent: false, emitEvent: false);
        }
        array.updateValueAndValidity(updateParent: false, emitEvent: false);
      }
      form.updateValueAndValidity(updateParent: false, emitEvent: false);
      final values = evaluate(recordOnly: true);
      ruleValues
        ..clear()
        ..addAll(values);
      for (final entry in fields.entries) {
        final required =
            entry.value['required'] == true ||
            (entry.value['rules'] as List? ?? []).any(
              (id) => _rules[id]?.kind == 'requiredIf' && values[id] == true,
            );
        form.control(entry.key)
          ..setValidators(_validators(entry.value, required))
          ..updateValueAndValidity(updateParent: false, emitEvent: false);
      }
      for (final action in _registeredActions.entries) {
        _actions[action.key] =
            action.value &&
            (_enabledRules[action.key] == null ||
                _enabledRules[action.key]!.evaluate(_bag(const {})) == true);
      }
      // Emit one complete computed snapshot. The following pass has no changed
      // values, so it cannot recursively emit another root event.
      form.updateValueAndValidity(updateParent: false, emitEvent: changed);
    }

    _update = update;
    update();
    _subscription = form.valueChanges.listen((_) => update());
  }

  /// Refreshes host-owned capability/runtime attributes without rebuilding controls.
  void updateEnvironment(Map<String, Object?> values) {
    _environment = _presentationEnvironment(values);
    _update();
  }

  /// Evaluates the current field visibility policy.
  bool visible(Map<String, Object?> field) => (field['rules'] as List? ?? [])
      .every((id) => _rules[id]?.kind != 'visibleIf' || ruleValues[id] == true);

  /// Whether the current presentation rules make a field read-only.
  bool readonly(Map<String, Object?> field) =>
      field['readonly'] == true ||
      (field['rules'] as List? ?? []).any(
        (id) => _rules[id]?.kind == 'readonlyIf' && ruleValues[id] == true,
      );

  /// Releases the rule subscription and owned control tree.
  void dispose() {
    unawaited(_subscription?.cancel());
    form.dispose();
  }

  AttrBag _bag(Map<String, Object?> row) => AttrBag({
    for (final entry in _map(form.rawValue).entries)
      'record.${entry.key}': entry.value,
    for (final entry in row.entries) 'row.${entry.key}': entry.value,
    for (final entry in _user.entries) 'user.${entry.key}': entry.value,
    'env.today': _today.toIso8601String(),
    ..._environment,
  });

  /// Computes a table footer against current reactive form values.
  Object? footerValue(AxfFooter footer) => footer.expression.evaluate(
    AttrBag({
      for (final entry in _map(form.rawValue).entries)
        'record.${entry.key}': entry.value,
    }),
  );

  /// Evaluates declared rules against current form values and a row context.
  Map<String, Object?> evaluate({
    Map<String, Object?> row = const {},
    bool recordOnly = false,
  }) {
    final context = _bag(row);
    return {
      for (final rule in _rules.entries)
        if (!recordOnly ||
            rule.value.deps.every((dep) => !dep.startsWith('row.')))
          rule.key: rule.value.expression.evaluate(context),
    };
  }
}
