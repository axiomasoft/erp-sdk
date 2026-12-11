import 'package:analyzer/analysis_rule/analysis_rule.dart';
import 'package:analyzer/analysis_rule/rule_context.dart';
import 'package:analyzer/analysis_rule/rule_visitor_registry.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/error/error.dart';
import 'package:axioma_lints/src/context.dart';
import 'package:path/path.dart' as p;

/// Raw SQL belongs in axioma_data/lib/src (ADR-006).
class AxiomaNoRawSql extends AnalysisRule {
  /// Creates the rule.
  AxiomaNoRawSql()
    : super(
        name: 'axioma_no_raw_sql',
        description: 'Raw SQL belongs in axioma_data/lib/src (ADR-006).',
      );

  static const _code = LintCode(
    'axioma_no_raw_sql',
    'Raw SQL belongs in axioma_data/lib/src (ADR-006).',
    severity: DiagnosticSeverity.ERROR,
  );

  @override
  DiagnosticCode get diagnosticCode => _code;

  @override
  void registerNodeProcessors(
    RuleVisitorRegistry registry,
    RuleContext context,
  ) {
    registry.addMethodInvocation(this, _Visitor(this, context));
  }
}

class _Visitor extends SimpleAstVisitor<void> {
  _Visitor(this.rule, this.context);
  final AnalysisRule rule;
  final RuleContext context;
  @override
  void visitMethodInvocation(MethodInvocation node) {
    const banned = {
      'customStatement',
      'customSelect',
      'customUpdate',
      'customInsert',
      'customWriteReturning',
    };
    if (!banned.contains(node.methodName.name)) return;
    final root = context.package?.root.path;
    final file = context.currentUnit?.file.path;
    if (packageName(context) == 'axioma_data' &&
        root != null &&
        file != null &&
        p.isWithin(p.join(root, 'lib', 'src'), file)) {
      return;
    }
    final uri = node.methodName.element?.library?.uri.toString() ?? '';
    if (uri.startsWith('package:drift/')) rule.reportAtNode(node.methodName);
  }
}
