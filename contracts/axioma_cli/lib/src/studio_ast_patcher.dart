import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:meta/meta.dart';

/// AST-level patch failure thrown when Dart source cannot be parsed or edited.
final class AstPatchException implements Exception {
  /// Creates an AST patch exception.
  const AstPatchException(this.message);

  /// Failure explanation.
  final String message;

  @override
  String toString() => 'AstPatchException: $message';
}

/// Result of inspecting or patching a Dart source file via AST.
@immutable
final class AstPatchResult {
  /// Creates an AST patch outcome.
  const AstPatchResult({
    required this.patchedSource,
    required this.changed,
    required this.discoveredClasses,
  });

  /// Updated valid Dart source code.
  final String patchedSource;

  /// True when [patchedSource] differs from input.
  final bool changed;

  /// Top-level class declarations discovered in the file.
  final List<String> discoveredClasses;
}

/// Round-trip AST patcher powered by `package:analyzer` for visual Studio
/// edits.
@immutable
final class StudioAstPatcher {
  /// Creates a stateless AST patcher.
  const StudioAstPatcher();

  /// Parses [source] and returns top-level class names, throwing on syntax
  /// error.
  List<String> listClasses(String source) {
    final unit = _parseValidUnit(source);
    return [
      for (final decl in unit.declarations.whereType<ClassDeclaration>())
        decl.namePart.typeName.lexeme,
    ];
  }

  /// Inserts an import directive if missing while preserving existing
  /// formatting.
  AstPatchResult ensureImport(String source, String packageUri) {
    final unit = _parseValidUnit(source);
    for (final directive in unit.directives.whereType<ImportDirective>()) {
      if (directive.uri.stringValue == packageUri) {
        return AstPatchResult(
          patchedSource: source,
          changed: false,
          discoveredClasses: listClasses(source),
        );
      }
    }
    final importLine = "import '$packageUri';\n";
    final insertOffset = unit.directives.isEmpty
        ? 0
        : unit.directives.last.end + 1;
    final needsLeadingNewline =
        insertOffset > 0 && !source.substring(0, insertOffset).endsWith('\n');
    final patched = insertOffset <= source.length
        ? '${source.substring(0, insertOffset)}'
              '${needsLeadingNewline ? '\n' : ''}'
              '$importLine'
              '${source.substring(insertOffset)}'
        : '$source\n$importLine';
    _parseValidUnit(patched);
    return AstPatchResult(
      patchedSource: patched,
      changed: true,
      discoveredClasses: listClasses(patched),
    );
  }

  /// Adds or replaces a `FieldDef` entry inside a
  /// `List<FieldDef> get fields => [...]` getter of [targetClass] using exact
  /// analyzer AST spans.
  AstPatchResult upsertFieldGetterEntry({
    required String source,
    required String targetClass,
    required String fieldEntryCode,
  }) {
    final unit = _parseValidUnit(source);
    final cls = unit.declarations.whereType<ClassDeclaration>().where(
      (c) => c.namePart.typeName.lexeme == targetClass,
    );
    if (cls.isEmpty) {
      throw AstPatchException('Target class $targetClass not found');
    }
    final body = cls.single.body;
    if (body is! BlockClassBody) {
      throw AstPatchException('Class $targetClass has no block body');
    }
    for (final member in body.members.whereType<MethodDeclaration>()) {
      if (member.isGetter && member.name.lexeme == 'fields') {
        final fnBody = member.body;
        if (fnBody is ExpressionFunctionBody &&
            fnBody.expression is ListLiteral) {
          final list = fnBody.expression as ListLiteral;
          final insertOffset = list.rightBracket.offset;
          final needsLeadingComma =
              list.elements.isNotEmpty &&
              !source
                  .substring(list.elements.last.end, insertOffset)
                  .contains(',');
          final prefix = needsLeadingComma ? ', ' : '';
          final patched =
              '${source.substring(0, insertOffset)}'
              '$prefix$fieldEntryCode, '
              '${source.substring(insertOffset)}';
          _parseValidUnit(patched);
          return AstPatchResult(
            patchedSource: patched,
            changed: true,
            discoveredClasses: listClasses(patched),
          );
        }
      }
    }
    throw AstPatchException(
      'Expression-bodied getter `fields => [...]` not found in $targetClass',
    );
  }

  CompilationUnit _parseValidUnit(String source) {
    final parsed = parseString(
      content: source,
      throwIfDiagnostics: false,
    );
    final errors = parsed.errors.toList();
    if (errors.isNotEmpty) {
      throw AstPatchException(
        'Invalid Dart syntax: ${errors.first.message}',
      );
    }
    return parsed.unit;
  }
}
