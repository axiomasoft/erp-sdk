import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:reactive_forms/reactive_forms.dart';
import 'package:sp_ui_1_axf/axf.dart';

void main() {
  const compiler = AxfCompiler();
  final yaml = File('fixtures/receipt.yaml').readAsStringSync();

  test('receipt compiles through parser, merge and FormGroup', () async {
    final parsed = compiler.parse(yaml);
    final compiled = compiler.compile(
      parsed,
      entity: {
        'supplier_id': {'type': 'string', 'widget': 'text'},
      },
      extensions: {
        'supplier_id': {'label': 'Supplier'},
      },
      overlay: {
        'supplier_id': {'label': 'My supplier'},
      },
      initial: {
        'lines': [
          {'qty': 2, 'price': 3},
        ],
      },
      commands: {'core.saveDocument'},
    );
    expect(parsed['screen'], isA<Map<String, dynamic>>());
    expect(compiled.form.control('lines'), isA<FormArray<dynamic>>());
    expect(compiled.form.control('lines.0.qty').value, 2);
    expect(compiled.fields['supplier_id']!['type'], 'string');
    expect(compiled.fields['supplier_id']!['widget'], 'ref');
    expect(compiled.fields['supplier_id']!['label'], 'My supplier');
    expect(compiled.actions['save'], true);
    expect(compiled.ruleValues['visible_if_po'], false);
    compiled.form.control('receipt_kind').value = 'by_order';
    await Future<void>.delayed(Duration.zero);
    expect(compiled.ruleValues['visible_if_po'], true);
    expect(compiled.fallbacks, ['vendor_widget:future_panel']);
    expect(compiled.evaluate(row: {'qty': 2, 'price': 3})['line_amount'], 6);
    compiled.dispose();
  });

  test('rules reject undeclared data and unauthorized calls', () {
    final parsed = compiler.parse(yaml);
    final compiled = compiler.compile(parsed);
    expect(
      compiled.evaluate(row: {'qty': 1.234, 'price': 2})['line_amount'],
      2.47,
    );
    expect(
      compiled.evaluate(row: {'qty': 0, 'price': 0})['visible_if_po'],
      false,
    );
    compiled.dispose();
    final rule = ((parsed['rules'] as List).first as Map)['rule'] as Map;
    rule['visibleIf'] = 'record.secret == true';
    expect(() => compiler.compile(parsed), throwsFormatException);
    rule['visibleIf'] = 'record.receipt_kind.toString()';
    expect(() => compiler.compile(parsed), throwsFormatException);
  });

  test('unknown action disabled and wrong version rejected', () {
    final compiled = compiler.compile(compiler.parse(yaml));
    expect(compiled.actions['save'], false);
    compiled.dispose();
    expect(
      () => compiler.parse(yaml.replaceFirst('axf: 1', 'axf: 2')),
      throwsFormatException,
    );
  });
}
