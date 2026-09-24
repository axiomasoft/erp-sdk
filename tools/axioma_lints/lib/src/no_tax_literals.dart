import 'package:analyzer/analysis_rule/analysis_rule.dart';
import 'package:analyzer/analysis_rule/rule_context.dart';
import 'package:analyzer/analysis_rule/rule_visitor_registry.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/error/error.dart';
import 'package:axioma_lints/src/context.dart';

/// Tax parameters must arrive from signed content, never Dart constants.
class AxiomaNoTaxLiterals extends AnalysisRule {
  /// Creates the rule.
  AxiomaNoTaxLiterals()
    : super(
        name: 'axioma_no_tax_literals',
        description: 'Tax rates and thresholds must be content, not Dart code.',
      );

  static const _code = LintCode(
    'axioma_no_tax_literals',
    'Tax rates and thresholds must be content, not Dart code.',
    severity: DiagnosticSeverity.ERROR,
  );

  @override
  DiagnosticCode get diagnosticCode => _code;

  @override
  void registerNodeProcessors(
    RuleVisitorRegistry registry,
    RuleContext context,
  ) {
    if (!const {'axioma_tax', 'axioma_finance', 'axioma_fiscal'}.contains(
      packageName(context),
    )) {
      return;
    }
    final visitor = _Visitor(this);
    registry
      ..addEnumDeclaration(this, visitor)
      ..addVariableDeclaration(this, visitor);
  }
}

class _Visitor extends SimpleAstVisitor<void> {
  _Visitor(this.rule);
  final AnalysisRule rule;

  @override
  void visitEnumDeclaration(EnumDeclaration node) {
    if (const {
      'VatRate',
      'TaxSystem',
    }.contains(node.namePart.typeName.lexeme)) {
      rule.reportAtNode(node.namePart);
    }
  }

  @override
  void visitVariableDeclaration(VariableDeclaration node) {
    final parent = node.parent;
    if (parent is! VariableDeclarationList || !parent.isConst) return;
    if (!RegExp(
      'rate|vat|threshold',
      caseSensitive: false,
    ).hasMatch(node.name.lexeme)) {
      return;
    }
    final value = node.declaredFragment?.element.computeConstantValue();
    if (value?.toIntValue() != null || value?.toDoubleValue() != null) {
      rule.reportAtNode(node);
    }
  }
}
