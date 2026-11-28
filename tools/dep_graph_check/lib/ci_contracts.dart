import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:dep_graph_check/ci_selection.dart';
import 'package:dep_graph_check/dep_graph_check.dart';
import 'package:yaml/yaml.dart';

/// Checks the independent analyzer plugin's copy without merging SDK graphs.
List<Violation> checkLintMatrix(Directory root, {String? source}) {
  final text =
      source ??
      File(
        '${root.path}/tools/axioma_lints/lib/src/dep_matrix.dart',
      ).readAsStringSync();
  final block = RegExp(
    r'const _direct = <String, Set<String>>\{([\s\S]*?)\n\};',
  ).firstMatch(text)?.group(1);
  if (block == null) return [Violation('lint', 'Missing dependency matrix')];
  final entry = RegExp(r"'(axioma_[a-z_]+)'\s*:\s*\{([^{}]*)\},");
  final residue = block.replaceAll(entry, '').trim();
  if (residue.isNotEmpty) {
    return [
      Violation('lint', 'Unsupported matrix syntax; update parity check'),
    ];
  }
  final parsed = <String, Set<String>>{};
  for (final match in entry.allMatches(block)) {
    final value = match.group(2)!;
    final names = RegExp("'(axioma_[a-z_]+)'");
    if (value.replaceAll(names, '').replaceAll(',', '').trim().isNotEmpty ||
        parsed.containsKey(match.group(1))) {
      return [Violation('lint', 'Invalid or duplicate matrix entry')];
    }
    parsed[match.group(1)!] = names
        .allMatches(value)
        .map((m) => m.group(1)!)
        .toSet();
  }
  return [
    for (final name in {...parsed.keys, ...kAllowedDirect.keys})
      if (parsed[name] == null ||
          kAllowedDirect[name] == null ||
          parsed[name]!.difference(kAllowedDirect[name]!).isNotEmpty ||
          kAllowedDirect[name]!.difference(parsed[name]!).isNotEmpty)
        Violation(name, 'IDE and CLI dependency matrices differ'),
  ];
}

/// Every literal suite tag in a test/support file must have a lane selecting
/// its package. This also covers conditional tags supplied by shared harnesses.
List<Violation> checkTaggedLanes(Directory root, {String? manifest}) {
  final yaml =
      loadYaml(manifest ?? File('${root.path}/pubspec.yaml').readAsStringSync())
          as YamlMap;
  final scripts = (yaml['melos'] as YamlMap)['scripts'] as YamlMap;
  final violations = <Violation>[];
  for (final tag in ['sqlite', 'pg', 'property', 'golden']) {
    final lane = tag == 'golden' ? 'golden:tax' : 'test:$tag';
    final script = scripts[lane] as YamlMap;
    final run = script['run'] as String;
    final scopes = RegExp('''--scope=["']?([a-z_*]+)''')
        .allMatches(run)
        .map((m) => RegExp('^${m.group(1)!.replaceAll('*', '.*')}\$'))
        .toList();
    for (final package in workspacePackages(root).entries) {
      final tests = Directory('${root.path}/${package.value.path}/test');
      if (!tests.existsSync()) continue;
      final usesTag = tests
          .listSync(recursive: true, followLinks: false)
          .whereType<File>()
          .where((f) => f.path.endsWith('.dart'))
          .any(
            (f) => declaredSuiteTags(f.readAsStringSync()).contains(tag),
          );
      if (usesTag &&
          scopes.isNotEmpty &&
          !scopes.any((s) => s.hasMatch(package.key))) {
        violations.add(
          Violation(package.key, 'Tagged tests missing from $lane'),
        );
      }
    }
  }
  return violations;
}

/// Literal metadata, including multiline/conditional tags; comments and test
/// data strings cannot masquerade as executable suite metadata.
Set<String> declaredSuiteTags(String source) {
  final visitor = _SuiteTags();
  parseString(content: source).unit.accept(visitor);
  return visitor.tags;
}

final class _SuiteTags extends RecursiveAstVisitor<void> {
  final tags = <String>{};
  void _collect(AstNode node) => node.accept(_TagLiterals(tags));

  @override
  void visitAnnotation(Annotation node) {
    if (node.name.name.split('.').last == 'Tags') {
      final arguments = node.arguments;
      if (arguments != null) _collect(arguments);
    }
    super.visitAnnotation(node);
  }

  @override
  void visitNamedArgument(NamedArgument node) {
    if (node.name.lexeme == 'tags') _collect(node.argumentExpression);
    super.visitNamedArgument(node);
  }
}

final class _TagLiterals extends RecursiveAstVisitor<void> {
  _TagLiterals(this.tags);
  final Set<String> tags;
  @override
  void visitSimpleStringLiteral(SimpleStringLiteral node) {
    tags.add(node.value);
  }
}
