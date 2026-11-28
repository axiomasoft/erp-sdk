import 'package:analyzer/analysis_rule/analysis_rule.dart';
import 'package:analyzer/analysis_rule/rule_context.dart';
import 'package:analyzer/analysis_rule/rule_visitor_registry.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/error/error.dart';
import 'package:axioma_lints/src/context.dart';

/// Import the public barrel of another axioma package.
class AxiomaNoSrcImport extends AnalysisRule {
  /// Creates the rule.
  AxiomaNoSrcImport()
    : super(
        name: 'axioma_no_src_import',
        description: 'Import the public barrel of another axioma package.',
      );

  static const _code = LintCode(
    'axioma_no_src_import',
    'Import the public barrel of another axioma package.',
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
      ..addImportDirective(this, visitor)
      ..addExportDirective(this, visitor);
  }
}

class _Visitor extends SimpleAstVisitor<void> {
  _Visitor(this.rule, this.context);
  final AnalysisRule rule;
  final RuleContext context;
  void _check(StringLiteral node) {
    final uri = node.stringValue;
    if (uri == null) return;
    final match = RegExp('^package:(axioma_[a-z0-9_]+)/src/').firstMatch(uri);
    if (match != null && match.group(1) != packageName(context)) {
      rule.reportAtNode(node);
    }
  }

  @override
  void visitImportDirective(ImportDirective node) => _check(node.uri);

  @override
  void visitExportDirective(ExportDirective node) => _check(node.uri);
}
