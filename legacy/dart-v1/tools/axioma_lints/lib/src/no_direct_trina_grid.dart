import 'package:analyzer/analysis_rule/analysis_rule.dart';
import 'package:analyzer/analysis_rule/rule_context.dart';
import 'package:analyzer/analysis_rule/rule_visitor_registry.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/error/error.dart';
import 'package:axioma_lints/src/context.dart';
import 'package:path/path.dart' as p;

/// Forbids direct imports of `trina_grid` or `trina_grid_lean` outside
/// `packages/axioma_ui/lib/catalog/adapters/`. Use `AxDataGrid` instead.
class AxiomaNoDirectTrinaGrid extends AnalysisRule {
  /// Creates the rule.
  AxiomaNoDirectTrinaGrid()
    : super(
        name: 'axioma_no_direct_trina_grid',
        description:
            'Use AxDataGrid; direct TrinaGrid imports are allowed only in '
            'packages/axioma_ui/lib/catalog/adapters/.',
      );

  static const _code = LintCode(
    'axioma_no_direct_trina_grid',
    'Direct TrinaGrid imports are forbidden outside axioma_ui/lib/catalog/adapters/. '
        'Use AxDataGrid.',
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
    final pkg = packageName(context);
    if (pkg == 'trina_grid_lean') return;
    final root = context.package?.root.path;
    final file = context.currentUnit?.file.path;
    if (pkg == 'axioma_ui' &&
        root != null &&
        file != null &&
        p.isWithin(p.join(root, 'lib', 'catalog', 'adapters'), file)) {
      return;
    }
    final value = uri.stringValue ?? '';
    if (value.startsWith('package:trina_grid/') ||
        value.startsWith('package:trina_grid_lean/')) {
      rule.reportAtNode(uri);
    }
  }

  @override
  void visitImportDirective(ImportDirective node) => _check(node.uri);

  @override
  void visitExportDirective(ExportDirective node) => _check(node.uri);
}
