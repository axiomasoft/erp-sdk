import 'package:analyzer/analysis_rule/analysis_rule.dart';
import 'package:analyzer/analysis_rule/rule_context.dart';
import 'package:analyzer/analysis_rule/rule_visitor_registry.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/error/error.dart';
import 'package:path/path.dart' as p;

/// Contracts may not depend on concrete SDK packages.
class AxiomaContractsIsolated extends AnalysisRule {
  /// Creates the rule.
  AxiomaContractsIsolated()
    : super(
        name: 'axioma_contracts_isolated',
        description: 'Contracts cannot import concrete packages.',
      );

  static const _code = LintCode(
    'axioma_contracts_isolated',
    'Contracts cannot import concrete packages.',
    severity: DiagnosticSeverity.ERROR,
  );

  @override
  DiagnosticCode get diagnosticCode => _code;

  @override
  void registerNodeProcessors(
    RuleVisitorRegistry registry,
    RuleContext context,
  ) {
    final root = context.package?.root.path;
    if (root == null || p.basename(p.dirname(root)) != 'contracts') return;
    final visitor = _Visitor(this);
    registry
      ..addImportDirective(this, visitor)
      ..addExportDirective(this, visitor);
  }
}

class _Visitor extends SimpleAstVisitor<void> {
  _Visitor(this.rule);
  final AnalysisRule rule;

  static const _concrete = {
    'axioma_utils',
    'axioma_events',
    'axioma_core',
    'axioma_plugins',
    'axioma_data',
    'axioma_sync',
    'axioma_authz',
    'axioma_tax',
    'axioma_regcontent',
    'axioma_finance',
    'axioma_router',
    'axioma_ui',
    'axioma_mcp',
    'axioma_assistant',
    'axioma_agentools',
    'axioma_fiscal',
    'axioma_receipt',
  };

  void _check(StringLiteral uri) {
    final package = RegExp(
      '^package:([^/]+)/',
    ).firstMatch(uri.stringValue ?? '')?.group(1);
    if (_concrete.contains(package)) rule.reportAtNode(uri);
  }

  @override
  void visitImportDirective(ImportDirective node) => _check(node.uri);

  @override
  void visitExportDirective(ExportDirective node) => _check(node.uri);
}
