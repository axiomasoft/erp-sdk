import 'package:axioma_ui/axioma_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reactive_forms/reactive_forms.dart';

void main() {
  test(
    'AXF compiles metadata/form arrays and shared reactive predicates',
    () async {
      const compiler = AxfCompiler();
      final compiled = compiler.compile(
        compiler.parse('''
axf: 1
screen: {id: core.form, kind: form}
layout:
 - field: {id: type, bind: type, widget: text}
 - field: {id: ref, bind: ref, widget: text, rules: [shown]}
 - table: {id: lines, bind: lines, columns: [{field: {id: qty, bind: qty, widget: quantity}}]}
 - future-node: {id: future}
actions:
 - action: {id: unknown, command: unknown}
rules:
 - rule: {id: shown, deps: [record.type], visibleIf: "record.type == 'by_order'"}
'''),
        initial: {
          'type': 'direct',
          'lines': [
            {'qty': 2},
          ],
        },
      );
      expect(compiled.form.control('lines'), isA<FormArray<dynamic>>());
      expect(compiled.visible(compiled.fields['ref']!), false);
      compiled.form.control('type').value = 'by_order';
      await Future<void>.delayed(Duration.zero);
      expect(compiled.visible(compiled.fields['ref']!), true);
      expect(compiled.fallbacks, ['future-node:future']);
      expect(compiled.actions['unknown'], false);
      compiled.dispose();
    },
  );
  test('canonical row computation and footer react to edits', () async {
    final compiled = const AxfCompiler().compile(
      const AxfCompiler().parse('''
axf: 1
screen: {id: receipt, kind: form}
layout:
 - table:
     id: lines
     bind: lines
     columns:
       - field: {id: qty, bind: qty, widget: quantity}
       - field: {id: price, bind: price, widget: money}
       - field: {id: amount, bind: amount, widget: money, readonly: true, compute: total}
     footer: [{label: {ru: Итого}, expr: "sum(lines[].amount)"}]
rules:
 - rule: {id: total, scope: lines, deps: [row.qty, row.price], compute: "round(row.qty * row.price, 2)"}
'''),
      initial: {
        'lines': [
          {'qty': 2, 'price': 125},
        ],
      },
    );
    final row =
        (compiled.form.control('lines') as FormArray<dynamic>).controls.single
            as FormGroup;
    expect(row.control('amount').value, 250);
    expect(compiled.footerValue(compiled.footers['lines']!.single), 250);
    row.control('qty').value = 3;
    await Future<void>.delayed(Duration.zero);
    expect(row.control('amount').value, 375);
    expect(compiled.footerValue(compiled.footers['lines']!.single), 375);
    compiled.dispose();
  });
  test(
    'visual literal, ungrounded signal, '
    'unguided empty and missing ETA are denied',
    () {
      for (final block in [
        {
          'field': {'id': 'x', 'bind': 'x', 'color': 'red'},
        },
        {
          'signal-card': {'id': 'x', 'value': 'metric'},
        },
        {
          'empty-state': {'id': 'x', 'kind': 'empty'},
        },
        {
          'async-status': {'id': 'x', 'status': 'running'},
        },
      ]) {
        expect(
          () => const AxfCompiler().compile({
            'axf': 1,
            'screen': {'id': 'x'},
            'layout': [block],
          }),
          throwsFormatException,
        );
      }
      expect(
        () => const AxfCompiler().compile({
          'axf': 1,
          'screen': {'id': 'r', 'kind': 'report'},
          'layout': <Object?>[],
        }),
        throwsFormatException,
      );
    },
  );
  test(
    'computed fields follow binding dependencies rather than declaration order',
    () {
      final document = const AxfCompiler().parse('''
axf: 1
screen: {id: computed, kind: form}
layout:
 - field: {id: final, bind: final, compute: multiplied}
 - field: {id: base, bind: base}
 - field: {id: subtotal, bind: subtotal, compute: added}
rules:
 - rule: {id: multiplied, deps: [record.subtotal], compute: "record.subtotal * 2"}
 - rule: {id: added, deps: [record.base], compute: "record.base + 1"}
''');
      final compiled = const AxfCompiler().compile(
        document,
        initial: {'base': 3},
      );
      expect(compiled.form.control('final').value, 8);
      compiled.dispose();
      final cyclic = const AxfCompiler().parse('''
axf: 1
screen: {id: computed, kind: form}
layout:
 - field: {id: a, bind: a, compute: a}
 - field: {id: b, bind: b, compute: b}
rules:
 - rule: {id: a, deps: [record.b], compute: "record.b + 1"}
 - rule: {id: b, deps: [record.a], compute: "record.a + 1"}
''');
      expect(() => const AxfCompiler().compile(cyclic), throwsFormatException);
    },
  );
  testWidgets(
    'numeric input edits retain numeric model and update computation',
    (tester) async {
      final compiled = const AxfCompiler().compile(
        const AxfCompiler().parse('''
axf: 1
screen: {id: numeric, kind: form}
layout:
 - field: {id: qty, bind: qty, widget: quantity, min: 0.001}
 - field: {id: total, bind: total, widget: money, readonly: true, compute: total}
rules:
 - rule: {id: total, deps: [record.qty], compute: "record.qty * 125"}
'''),
        initial: {'qty': 2},
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AxfFormView(
              compiled: compiled,
              onAction: (_) async {},
              unknownNodeLabel: (id) => id,
              resolveLabel: (_, id) => id,
              actionLabels: const {},
            ),
          ),
        ),
      );
      await tester.enterText(find.widgetWithText(TextField, 'qty'), '3');
      await tester.pump();
      expect(compiled.form.control('qty').value, 3);
      expect(compiled.form.control('total').value, 375);
      expect(find.text('375'), findsOneWidget);
      await tester.enterText(find.widgetWithText(TextField, 'qty'), '-1');
      await tester.pump();
      expect(compiled.form.control('qty').valid, false);
      await tester.pumpWidget(const SizedBox());
      compiled.dispose();
    },
  );
  test(
    'capability/runtime changes refresh presentation rules on existing controls',
    () {
      final compiled = const AxfCompiler().compile(
        const AxfCompiler().parse('''
axf: 1
screen: {id: runtime, kind: form}
layout:
 - field: {id: x, bind: x, rules: [connected]}
rules:
 - rule: {id: connected, deps: [runtime.connected], visibleIf: "runtime.connected == true"}
'''),
        environment: {'runtime.connected': true},
      );
      expect(compiled.visible(compiled.fields['x']!), true);
      compiled.updateEnvironment({'runtime.connected': false});
      expect(compiled.visible(compiled.fields['x']!), false);
      expect(
        () => compiled.updateEnvironment({'resource.role': 'owner'}),
        throwsFormatException,
      );
      compiled.dispose();
    },
  );
  testWidgets(
    'semantic blocks retain narrative, comparison, ETA and guided next step',
    (tester) async {
      final compiled = const AxfCompiler().compile(
        const AxfCompiler().parse('''
axf: 1
screen: {id: owner, kind: report}
layout:
 - narrative: {id: story}
 - signal-card: {id: signal, value: total, comparison: prior}
 - empty-state: {id: empty, kind: connect, title: Connect, message: Import, next_step: connect}
 - async-status: {id: progress, status: running, eta: eta, history: history}
 - action-bar:
     id: actions
     children:
       - action_button: {action: connect, role: primary}
       - action_button: {action: unavailable}
actions:
 - action: {id: connect, command: core.connect}
'''),
        commands: {'core.connect'},
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AxfFormView(
              compiled: compiled,
              onAction: (_) async {},
              unknownNodeLabel: (id) => 'Unavailable $id',
              resolveLabel: (_, id) => id,
              actionLabels: const {},
              blockData: {
                'story': const AxfNarrativeData(
                  what: 'What',
                  why: 'Why',
                  check: 'Check',
                ),
                'signal': const AxfSignalData(
                  label: 'Total',
                  value: '400',
                  comparison: 'Prior 350',
                ),
                'empty': const AxfGuidanceData(
                  title: 'Connect',
                  message: 'Import records',
                  nextStep: 'Start',
                  action: 'connect',
                ),
                'progress': AxfAsyncData(
                  status: 'Running',
                  eta: '2 minutes',
                  history: ['Started'],
                ),
              },
            ),
          ),
        ),
      );
      expect(find.text('What'), findsOneWidget);
      expect(find.text('Prior 350'), findsOneWidget);
      expect(find.text('2 minutes'), findsOneWidget);
      expect(find.text('Import records'), findsOneWidget);
      expect(find.byType(FilledButton), findsOneWidget);
      expect(
        tester
            .widget<TextButton>(
              find.widgetWithText(TextButton, 'unavailable'),
            )
            .onPressed,
        isNull,
      );
      await tester.pumpWidget(const SizedBox());
      compiled.dispose();
    },
  );
  test(
    'enabledIf follows current record values and unknown actions stay disabled',
    () async {
      final compiled = const AxfCompiler().compile(
        const AxfCompiler().parse("""
axf: 1
screen: {id: actions, kind: form}
layout:
 - field: {id: status, bind: status}
actions:
 - action: {id: save, command: core.save, enabledIf: "record.status == 'draft'"}
"""),
        commands: {'core.save'},
        initial: {'status': 'draft'},
      );
      expect(compiled.actions['save'], true);
      compiled.form.control('status').value = 'posted';
      await Future<void>.delayed(Duration.zero);
      expect(compiled.actions['save'], false);
      compiled.dispose();
    },
  );
}
