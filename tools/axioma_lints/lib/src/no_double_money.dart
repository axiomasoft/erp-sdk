import 'package:analyzer/analysis_rule/analysis_rule.dart';
import 'package:analyzer/analysis_rule/rule_context.dart';
import 'package:analyzer/analysis_rule/rule_visitor_registry.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/dart/element/type.dart';
import 'package:analyzer/error/error.dart';
import 'package:axioma_lints/src/context.dart';

/// Use integer minor units or exact rates instead of double (I7).
class AxiomaNoDoubleMoney extends AnalysisRule {
  /// Creates the rule.
  AxiomaNoDoubleMoney()
    : super(
        name: 'axioma_no_double_money',
        description:
            'Use integer minor units or exact rates instead of double (I7).',
      );

  static const _code = LintCode(
    'axioma_no_double_money',
    'Use integer minor units or exact rates instead of double (I7).',
    severity: DiagnosticSeverity.ERROR,
  );

  @override
  DiagnosticCode get diagnosticCode => _code;

  @override
  void registerNodeProcessors(
    RuleVisitorRegistry registry,
    RuleContext context,
  ) {
    final name = packageName(context);
    if (name == null || !name.startsWith('axioma_') || name == 'axioma_ui') {
      return;
    }
    final visitor = _Visitor(this);
    registry
      ..addVariableDeclaration(this, visitor)
      ..addRegularFormalParameter(this, visitor)
      ..addMethodDeclaration(this, visitor)
      ..addFunctionDeclaration(this, visitor);
  }
}

class _Visitor extends SimpleAstVisitor<void> {
  _Visitor(this.rule);
  final AnalysisRule rule;

  bool _isDouble(DartType? type) =>
      type is InterfaceType &&
      type.element.name == 'double' &&
      type.element.library.uri.toString() == 'dart:core';

  @override
  void visitVariableDeclaration(VariableDeclaration node) {
    if (_isDouble(node.declaredFragment?.element.type)) rule.reportAtNode(node);
  }

  @override
  void visitRegularFormalParameter(RegularFormalParameter node) {
    if (_isDouble(node.declaredFragment?.element.type)) rule.reportAtNode(node);
  }

  @override
  void visitMethodDeclaration(MethodDeclaration node) {
    if (_isDouble(node.returnType?.type)) rule.reportAtNode(node.returnType);
  }

  @override
  void visitFunctionDeclaration(FunctionDeclaration node) {
    if (_isDouble(node.returnType?.type)) rule.reportAtNode(node.returnType);
  }
}
