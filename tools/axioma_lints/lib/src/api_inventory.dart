import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/token.dart';
import 'package:path/path.dart' as p;

/// Source export inventory, complementary to the semantic module ABI gate.
/// It deliberately requires no Flutter resolution or executable SDK imports.
final class ApiInventory {
  /// SDK package roots, excluding examples and third-party dependencies.
  ApiInventory(this.packages);

  /// The checked package catalog.
  final Map<String, String> packages;

  /// Public symbols reachable through exports, retaining source identity.
  Map<String, Object?> surface(String path, [Set<String>? ancestors]) {
    final file = p.normalize(p.absolute(path));
    final visited = {...?ancestors};
    if (!visited.add(file)) return {};
    final source = File(file).readAsStringSync();
    final unit = parseString(content: source, path: file).unit;
    final result = <String, Object?>{};
    final imports =
        unit.directives.whereType<ImportDirective>().map(_tokens).toList()
          ..sort();
    for (final declaration in unit.declarations) {
      for (final name in _names(declaration)) {
        if (name.startsWith('_')) continue;
        result[name] = {
          'origin': _uri(file),
          'signature': _shape(declaration),
          'imports': imports,
        };
      }
    }
    for (final directive in unit.directives) {
      if (directive is PartDirective) {
        result.addAll(
          surface(_resolve(file, directive.uri.stringValue!), visited),
        );
      } else if (directive is ExportDirective) {
        final uris = [
          directive.uri.stringValue!,
          ...directive.configurations.map((c) => c.uri.stringValue!),
        ];
        for (final uri in uris) {
          final target = _resolve(file, uri);
          if (target.isEmpty) {
            result['external:$uri'] = _tokens(directive);
            continue;
          }
          final exported = surface(target, visited);
          for (final filter in directive.combinators) {
            if (filter is ShowCombinator) {
              final shown = filter.shownNames.map((n) => n.name).toSet();
              exported.removeWhere((key, _) => !shown.contains(key));
            } else if (filter is HideCombinator) {
              final hidden = filter.hiddenNames.map((n) => n.name).toSet();
              exported.removeWhere((key, _) => hidden.contains(key));
            }
          }
          for (final entry in exported.entries) {
            final old = result[entry.key];
            if (old == null || old.toString() == entry.value.toString()) {
              result[entry.key] = entry.value;
            } else {
              // Conditional alternatives / ambiguity stay visible to review.
              result['${entry.key}@$uri'] = entry.value;
            }
          }
        }
      }
    }
    return {for (final key in result.keys.toList()..sort()) key: result[key]};
  }

  String _resolve(String file, String uri) {
    if (uri.startsWith('dart:')) return '';
    if (!uri.startsWith('package:')) return p.join(p.dirname(file), uri);
    final slash = uri.indexOf('/');
    final root = packages[uri.substring(8, slash)];
    return root == null ? '' : p.join(root, 'lib', uri.substring(slash + 1));
  }

  String _uri(String file) {
    for (final entry in packages.entries) {
      final lib = p.join(entry.value, 'lib');
      if (p.isWithin(lib, file)) {
        return 'package:${entry.key}/${p.relative(file, from: lib)}';
      }
    }
    throw StateError('Source outside the SDK: $file');
  }
}

Iterable<String> _names(CompilationUnitMember node) => switch (node) {
  ClassDeclaration() => [node.namePart.beginToken.lexeme],
  EnumDeclaration() => [node.namePart.beginToken.lexeme],
  MixinDeclaration() => [node.name.lexeme],
  ExtensionDeclaration() => [if (node.name != null) node.name!.lexeme],
  ExtensionTypeDeclaration() => [node.namePart.beginToken.lexeme],
  TypeAlias() => [node.name.lexeme],
  FunctionDeclaration() => [node.name.lexeme],
  TopLevelVariableDeclaration() => node.variables.variables.map(
    (v) => v.name.lexeme,
  ),
  _ => throw UnsupportedError('Unknown declaration: ${node.runtimeType}'),
};

String _tokens(AstNode node, {int? end}) {
  final tokens = <String>[];
  Token? token = node.beginToken;
  final limit = end ?? node.end;
  while (token != null && !token.isEof && token.offset < limit) {
    tokens.add(token.lexeme);
    token = token.next;
  }
  return tokens.join(' ');
}

Object _shape(CompilationUnitMember node) {
  final body = switch (node) {
    ClassDeclaration() => node.body,
    EnumDeclaration() => node.body,
    MixinDeclaration() => node.body,
    ExtensionDeclaration() => node.body,
    ExtensionTypeDeclaration() => node.body,
    _ => null,
  };
  if (body != null) {
    final members = <String>[];
    for (final child in body.childEntities.whereType<AstNode>()) {
      if (child is MethodDeclaration) {
        if (!child.name.lexeme.startsWith('_')) {
          members.add(
            _tokens(
              child,
              end: child.returnType == null ? null : child.body.offset,
            ),
          );
        }
      } else if (child is ConstructorDeclaration) {
        if (!(child.name?.lexeme.startsWith('_') ?? false)) {
          members.add(_tokens(child, end: child.parameters.end));
        }
      } else if (child is FieldDeclaration) {
        for (final field in child.fields.variables) {
          if (field.name.lexeme.startsWith('_')) continue;
          // Retain inferred and const initializers: they can change API types
          // and constant values. Typed non-const initializers are private.
          final end = child.fields.type != null && !child.fields.isConst
              ? field.name.end
              : null;
          members.add(
            '${child.isStatic ? 'static ' : ''}'
            '${child.fields.keyword?.lexeme ?? ''} '
            '${child.fields.type?.toSource() ?? ''} '
            '${_tokens(field, end: end)}',
          );
        }
      } else if (child is EnumConstantDeclaration) {
        members.add(_tokens(child));
      }
    }
    members.sort();
    return {'header': _tokens(node, end: body.offset), 'members': members};
  }
  if (node is FunctionDeclaration && node.returnType != null) {
    return _tokens(node, end: node.functionExpression.body.offset);
  }
  return _tokens(node);
}
