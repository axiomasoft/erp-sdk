import 'package:analyzer/analysis_rule/analysis_rule.dart';
import 'package:analyzer/analysis_rule/rule_context.dart';
import 'package:analyzer/analysis_rule/rule_visitor_registry.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/error/error.dart';

/// Use client-generated ULID TEXT primary keys (ADR-023).
class AxiomaNoAutoincrement extends AnalysisRule {
  /// Creates the rule.
  AxiomaNoAutoincrement()
    : super(
        name: 'axioma_no_autoincrement',
        description: 'Use client-generated ULID TEXT primary keys (ADR-023).',
      );

  static const _code = LintCode(
    'axioma_no_autoincrement',
    'Use client-generated ULID TEXT primary keys (ADR-023).',
    severity: DiagnosticSeverity.ERROR,
  );

  @override
  DiagnosticCode get diagnosticCode => _code;

  @override
  void registerNodeProcessors(
    RuleVisitorRegistry registry,
    RuleContext context,
  ) {
    registry.addMethodInvocation(this, _Visitor(this));
  }
}

class _Visitor extends SimpleAstVisitor<void> {
  _Visitor(this.rule);
  final AnalysisRule rule;

  @override
  void visitMethodInvocation(MethodInvocation node) {
    if (node.methodName.name != 'autoIncrement') return;
    final invoked = node.methodName.element?.library?.uri.toString() ?? '';
    final target =
        node.realTarget?.staticType?.element?.library?.uri.toString() ?? '';
    if (invoked.startsWith('package:drift/') ||
        target.startsWith('package:drift/')) {
      rule.reportAtNode(node.methodName);
    }
  }
}
