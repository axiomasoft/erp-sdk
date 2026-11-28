// Internal deterministic CLI entrypoint.
import 'dart:io';
import 'token_compiler.dart';

void main() {
  final compiler = TokenCompiler.fromDirectory(Directory('theme/tokens'));
  for (final entry in compiler.generate().entries) {
    final file = File(entry.key);
    file.parent.createSync(recursive: true);
    file.writeAsStringSync(entry.value);
  }
}
