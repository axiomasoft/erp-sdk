import 'dart:io';

import 'package:sp15_tokens/token_compiler.dart';

void main() {
  final compiler = TokenCompiler.fromDirectory(Directory('tokens'));
  for (final entry in compiler.generate().entries) {
    final file = File(entry.key);
    file.parent.createSync(recursive: true);
    file.writeAsStringSync(entry.value);
    stdout.writeln('Generated ${entry.key}');
  }
}
