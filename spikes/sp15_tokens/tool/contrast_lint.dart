import 'dart:io';

import 'package:sp15_tokens/token_compiler.dart';

void main(List<String> arguments) {
  final directory = Directory(arguments.isEmpty ? 'tokens' : arguments.single);
  final violations = TokenCompiler.fromDirectory(
    directory,
  ).contrastViolations();
  if (violations.isNotEmpty) {
    stderr.writeln(violations.join('\n'));
    exitCode = 1;
  } else {
    stdout.writeln('All declared contrast pairs pass WCAG AA in both modes.');
  }
}
