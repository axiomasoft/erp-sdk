import 'dart:convert';
import 'dart:io';
import 'package:sp20_explanation/explanation.dart';
import 'package:sp20_explanation/fixtures.dart';

void main() {
  final dialogue = ExplanationAssembler().assemble(fixture());
  File('artifacts/dialogue.json').writeAsStringSync(
    '${const JsonEncoder.withIndent('  ').convert(dialogue.toJson())}\n',
  );
  File('artifacts/dialogue.md').writeAsStringSync(dialogue.markdown);
  print(dialogue.markdown);
}
