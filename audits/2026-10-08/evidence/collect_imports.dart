import 'dart:convert';
import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';

void main() {
  final result = <String, Map<String, int>>{};
  final parseDiagnostics = <String>[];
  for (final group in ['packages', 'contracts']) {
    for (final base in Directory(group).listSync().whereType<Directory>()) {
      final name = base.uri.pathSegments.where((s) => s.isNotEmpty).last;
      if (!name.startsWith('axioma_')) continue;
      final imports = <String, int>{};
      for (final file in Directory(
        '${base.path}/lib',
      ).listSync(recursive: true).whereType<File>()) {
        if (!file.path.endsWith('.dart') ||
            file.path.endsWith('.g.dart') ||
            file.path.endsWith('.freezed.dart'))
          continue;
        final parsed = parseString(
          content: file.readAsStringSync(),
          throwIfDiagnostics: false,
        );
        if (parsed.errors.isNotEmpty) parseDiagnostics.add(file.path);
        for (final directive in parsed.unit.directives) {
          final String? uri = switch (directive) {
            ImportDirective(:final uri) => uri.stringValue,
            ExportDirective(:final uri) => uri.stringValue,
            _ => null,
          };
          if (uri == null || !uri.startsWith('package:')) continue;
          final dependency = uri.substring(8).split('/').first;
          imports[dependency] = (imports[dependency] ?? 0) + 1;
        }
      }
      result[name] = imports;
    }
  }
  stdout.writeln(
    jsonEncode({'imports': result, 'parse_diagnostics': parseDiagnostics}),
  );
}
