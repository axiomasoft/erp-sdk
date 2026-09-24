import 'package:analyzer/analysis_rule/analysis_rule.dart';
import 'package:analyzer/analysis_rule/rule_context.dart';
import 'package:analyzer/analysis_rule/rule_visitor_registry.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/error/error.dart';
import 'package:path/path.dart' as p;

/// Domain source stays independent of Flutter UI libraries.
class AxiomaNoFlutterInDomain extends AnalysisRule {
  /// Creates the rule.
  AxiomaNoFlutterInDomain()
    : super(
        name: 'axioma_no_flutter_in_domain',
        description: 'Domain code cannot import Flutter.',
      );

  static const _code = LintCode(
    'axioma_no_flutter_in_domain',
    'Domain code cannot import Flutter.',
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

  void _check(StringLiteral uri) {
    final root = context.package?.root.path;
    final file = context.currentUnit?.file.path;
    if (root != null &&
        file != null &&
        p.isWithin(p.join(root, 'lib', 'src', 'domain'), file) &&
        (uri.stringValue ?? '').startsWith('package:flutter/')) {
      rule.reportAtNode(uri);
    }
  }

  @override
  void visitImportDirective(ImportDirective node) => _check(node.uri);

  @override
  void visitExportDirective(ExportDirective node) => _check(node.uri);
}
