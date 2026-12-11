import 'dart:io';

import 'package:sp15_tokens/token_compiler.dart';

void main() {
  final outputs = TokenCompiler.fromDirectory(Directory('tokens')).generate();
  for (final entry in outputs.entries) {
    final file = File(entry.key);
    if (!file.existsSync() || file.readAsStringSync() != entry.value) {
      stderr.writeln(
        'Generated file is stale or manually edited: ${entry.key}',
      );
      exitCode = 1;
    }
  }
  if (exitCode == 0) stdout.writeln('Generated files match DTCG source.');
}
