import 'package:analyzer/analysis_rule/analysis_rule.dart';
import 'package:analyzer/analysis_rule/rule_context.dart';
import 'package:analyzer/analysis_rule/rule_visitor_registry.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/error/error.dart';
import 'package:axioma_lints/src/context.dart';
import 'package:path/path.dart' as p;

/// Public barrel signatures must carry meaningful types.
class AxiomaNoDynamicPublic extends AnalysisRule {
  /// Creates the rule.
  AxiomaNoDynamicPublic()
    : super(
        name: 'axioma_no_dynamic_public',
        description: 'Public barrel signatures cannot use dynamic.',
      );

  static const _code = LintCode(
    'axioma_no_dynamic_public',
    'Public barrel signatures cannot use dynamic.',
    severity: DiagnosticSeverity.ERROR,
  );

  @override
  DiagnosticCode get diagnosticCode => _code;

  @override
  void registerNodeProcessors(
    RuleVisitorRegistry registry,
    RuleContext context,
  ) {
    final visitor = _Visitor(this, context);
    registry
      ..addFunctionDeclaration(this, visitor)
      ..addMethodDeclaration(this, visitor)
      ..addConstructorDeclaration(this, visitor)
      ..addGenericTypeAlias(this, visitor)
      ..addTopLevelVariableDeclaration(this, visitor)
      ..addFieldDeclaration(this, visitor);
  }
}

class _Visitor extends SimpleAstVisitor<void> {
  _Visitor(this.rule, this.context);
  final AnalysisRule rule;
  final RuleContext context;
  static final _dynamic = RegExp(r'\bdynamic\b');

  bool get _isBarrel {
    final root = context.package?.root.path;
    final file = context.currentUnit?.file.path;
    final name = packageName(context);
    return root != null &&
        file != null &&
        name != null &&
        p.normalize(file) == p.normalize(p.join(root, 'lib', '$name.dart'));
  }

  void _check(TypeAnnotation? type) {
    if (type != null && _dynamic.hasMatch(type.toSource())) {
      rule.reportAtNode(type);
    }
  }

  void _parameters(FormalParameterList? parameters) {
    for (final parameter
        in parameters?.parameters ?? const <FormalParameter>[]) {
      if (_dynamic.hasMatch(parameter.toSource())) {
        rule.reportAtNode(parameter);
      }
    }
  }

  @override
  void visitFunctionDeclaration(FunctionDeclaration node) {
    if (!_isBarrel || node.name.lexeme.startsWith('_')) return;
    _check(node.returnType);
    _parameters(node.functionExpression.parameters);
  }

  @override
  void visitMethodDeclaration(MethodDeclaration node) {
    if (!_isBarrel || node.name.lexeme.startsWith('_')) return;
    _check(node.returnType);
    _parameters(node.parameters);
  }

  @override
  void visitConstructorDeclaration(ConstructorDeclaration node) {
    if (!_isBarrel || (node.name?.lexeme.startsWith('_') ?? false)) return;
    _parameters(node.parameters);
  }

  @override
  void visitGenericTypeAlias(GenericTypeAlias node) {
    if (_isBarrel &&
        !node.name.lexeme.startsWith('_') &&
        _dynamic.hasMatch(node.functionType?.toSource() ?? '')) {
      rule.reportAtNode(node);
    }
  }

  @override
  void visitTopLevelVariableDeclaration(TopLevelVariableDeclaration node) {
    if (_isBarrel &&
        node.variables.variables.any(
          (variable) => !variable.name.lexeme.startsWith('_'),
        )) {
      _check(node.variables.type);
    }
  }

  @override
  void visitFieldDeclaration(FieldDeclaration node) {
    if (_isBarrel &&
        node.fields.variables.any(
          (variable) => !variable.name.lexeme.startsWith('_'),
        )) {
      _check(node.fields.type);
    }
  }
}
