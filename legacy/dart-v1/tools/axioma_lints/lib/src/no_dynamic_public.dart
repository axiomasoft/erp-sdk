import 'package:analyzer/analysis_rule/analysis_rule.dart';
import 'package:analyzer/analysis_rule/rule_context.dart';
import 'package:analyzer/analysis_rule/rule_visitor_registry.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/dart/element/type.dart';
import 'package:analyzer/error/error.dart';
import 'package:axioma_lints/src/context.dart';
import 'package:path/path.dart' as p;

/// Checks the resolved public namespace, including transitive reexports/parts.
class AxiomaNoDynamicPublic extends AnalysisRule {
  /// Creates the rule.
  AxiomaNoDynamicPublic()
    : super(
        name: 'axioma_no_dynamic_public',
        description: 'Exported API signatures cannot use dynamic.',
      );

  static const _code = LintCode(
    'axioma_no_dynamic_public',
    'Exported API {0} contains dynamic.',
    severity: DiagnosticSeverity.ERROR,
  );
  @override
  DiagnosticCode get diagnosticCode => _code;
  @override
  void registerNodeProcessors(
    RuleVisitorRegistry registry,
    RuleContext context,
  ) {
    registry.addCompilationUnit(this, _Visitor(this, context));
  }
}

class _Visitor extends SimpleAstVisitor<void> {
  _Visitor(this.rule, this.context);
  final AnalysisRule rule;
  final RuleContext context;

  @override
  void visitCompilationUnit(CompilationUnit node) {
    final root = context.package?.root.path;
    final file = context.currentUnit?.file.path;
    final name = packageName(context);
    final library = context.libraryElement;
    if (root == null ||
        file == null ||
        name == null ||
        library == null ||
        p.normalize(file) != p.normalize(p.join(root, 'lib', '$name.dart'))) {
      return;
    }
    final reported = <String>{};
    for (final entry in library.exportNamespace.definedNames2.entries) {
      final element = entry.value;
      final member = _offender(element);
      final symbol = entry.key.replaceFirst(RegExp(r'=$'), '');
      if (member == null || !reported.add(symbol)) continue;
      // Export diagnostics belong to the exposing barrel, so show/hide and
      // explicit per-export exceptions remain visible to an API reviewer.
      final export = node.directives.whereType<ExportDirective>().where((d) {
        for (final combinator in d.combinators) {
          if (combinator is ShowCombinator &&
              !combinator.shownNames.any((n) => n.name == symbol)) {
            return false;
          }
          if (combinator is HideCombinator &&
              combinator.hiddenNames.any((n) => n.name == symbol)) {
            return false;
          }
        }
        return d
                .libraryExport
                ?.exportedLibrary
                ?.exportNamespace
                .definedNames2
                .values
                .contains(element) ??
            false;
      }).firstOrNull;
      final description = member == symbol ? symbol : '$symbol.$member';
      if (export != null) {
        rule.reportAtNode(export, arguments: [description]);
      } else {
        rule.reportAtOffset(
          element.firstFragment.nameOffset ?? 0,
          symbol.length,
          arguments: [description],
        );
      }
    }
  }
}

String? _offender(Element element) {
  if (element.isPrivate) return null;
  bool bad(DartType type) => _dynamic(type, {});
  if (element is TypeParameterizedElement &&
      element.typeParameters.any((p) => p.bound != null && bad(p.bound!))) {
    return element.displayName;
  }
  if (element is FunctionTypedElement && bad(element.type)) {
    return element.displayName;
  }
  if (element is VariableElement && bad(element.type)) {
    return element.displayName;
  }
  if (element is TypeAliasElement && bad(element.aliasedType)) {
    return element.displayName;
  }
  if (element is ExtensionElement && bad(element.extendedType)) {
    return element.displayName;
  }
  if (element is InstanceElement) {
    final members = <Element>[
      ...element.fields,
      ...element.getters,
      ...element.setters,
      ...element.methods,
      if (element is InterfaceElement) ...[
        ...element.constructors,
        ...element.interfaceMembers.values.where(
          (m) => m.library.uri.toString() != 'dart:core',
        ),
      ],
    ];
    for (final member in members) {
      final result = _offender(member);
      if (result != null) return result;
    }
    if (element is InterfaceElement && element.allSupertypes.any(bad)) {
      return element.displayName;
    }
  }
  return null;
}

bool _dynamic(DartType type, Set<DartType> seen) {
  if (!seen.add(type)) return false;
  if (type is DynamicType) return true;
  bool nested(DartType t) => _dynamic(t, seen);
  if (type is InterfaceType) return type.typeArguments.any(nested);
  if (type is FunctionType) {
    return nested(type.returnType) ||
        type.formalParameters.any((p) => nested(p.type)) ||
        type.typeParameters.any((p) => p.bound != null && nested(p.bound!));
  }
  if (type is RecordType) {
    return type.positionalFields.any((f) => nested(f.type)) ||
        type.namedFields.any((f) => nested(f.type));
  }
  if (type is TypeParameterType) {
    final bound = type.element.bound;
    return bound != null && nested(bound);
  }
  return false;
}
