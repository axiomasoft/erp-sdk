import 'package:analyzer/analysis_rule/analysis_rule.dart';
import 'package:analyzer/analysis_rule/rule_context.dart';
import 'package:analyzer/analysis_rule/rule_visitor_registry.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/error/error.dart';
import 'package:axioma_lints/src/context.dart';

/// Temporal tables require @Temporal and TemporalRepository writes (I3/I4).
class AxiomaNoTemporalUpdate extends AnalysisRule {
  /// Creates the rule.
  AxiomaNoTemporalUpdate()
    : super(
        name: 'axioma_no_temporal_update',
        description:
            'Temporal tables require @Temporal and TemporalRepository writes (I3/I4).',
      );

  static const _code = LintCode(
    'axioma_no_temporal_update',
    'Temporal tables require @Temporal and TemporalRepository writes (I3/I4).',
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
      ..addMethodInvocation(this, visitor)
      ..addClassDeclaration(this, visitor);
  }
}

class _Visitor extends SimpleAstVisitor<void> {
  _Visitor(this.rule, this.context);
  final AnalysisRule rule;
  final RuleContext context;
  Iterable<InterfaceElement> _chain(InterfaceElement element) => [
    element,
    ...element.allSupertypes.map((type) => type.element),
  ];

  bool _marked(InterfaceElement element) => _chain(element).any(
    (element) => element.metadata.annotations.any(
      (annotation) =>
          annotation.computeConstantValue()?.type?.element?.name == 'Temporal',
    ),
  );

  bool _hasPeriod(InterfaceElement element) {
    final names = _chain(
      element,
    ).expand((e) => e.fields).map((f) => f.name).toSet();
    return (names.contains('validFrom') && names.contains('validTo')) ||
        (names.contains('valid_from') && names.contains('valid_to'));
  }

  @override
  void visitClassDeclaration(ClassDeclaration node) {
    final element = node.declaredFragment?.element;
    if (element == null || _marked(element) || !_hasPeriod(element)) return;
    final isTable = _chain(element).any(
      (e) =>
          e.name == 'Table' &&
          e.library.uri.toString().startsWith('package:drift/'),
    );
    if (isTable) rule.reportAtNode(node);
  }

  @override
  void visitMethodInvocation(MethodInvocation node) {
    if (packageName(context) == 'axioma_data') return;
    if (!{'update', 'delete'}.contains(node.methodName.name)) return;
    final subject = node.argumentList.arguments.isNotEmpty
        ? node.argumentList.arguments.first.argumentExpression
        : node.realTarget;
    final element = subject?.staticType?.element;
    if (element is InterfaceElement &&
        (_marked(element) || _hasPeriod(element))) {
      rule.reportAtNode(node);
    }
  }
}
