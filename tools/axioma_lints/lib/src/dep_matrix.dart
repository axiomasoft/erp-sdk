import 'package:analyzer/analysis_rule/analysis_rule.dart';
import 'package:analyzer/analysis_rule/rule_context.dart';
import 'package:analyzer/analysis_rule/rule_visitor_registry.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/error/error.dart';
import 'package:axioma_lints/src/context.dart';
import 'package:path/path.dart' as p;
import 'package:yaml/yaml.dart';

// Mirrors the approved direct graph in 02_Codebase_Architecture.md §3.1.
const _direct = <String, Set<String>>{
  'axioma_contracts': {},
  'axioma_ir': {'axioma_contracts'},
  'axioma_query_dsl': {'axioma_contracts', 'axioma_ir'},
  'axioma_module_api': {'axioma_contracts', 'axioma_ir', 'axioma_query_dsl'},
  'axioma_dev_runtime': {'axioma_contracts', 'axioma_module_api'},
  'axioma_cli': {'axioma_contracts', 'axioma_module_api'},
  'axioma_dev_mcp': {
    'axioma_contracts',
    'axioma_module_api',
    'axioma_ir',
    'axioma_query_dsl',
    'axioma_cli',
  },
  'axioma_dev_sdk': {
    'axioma_contracts',
    'axioma_module_api',
    'axioma_dev_runtime',
    'axioma_cli',
    'axioma_ir',
    'axioma_query_dsl',
    'axioma_dev_mcp',
  },
  'axioma_utils': {'axioma_contracts'},
  'axioma_events': {'axioma_utils'},
  'axioma_core': {'axioma_events', 'axioma_utils', 'axioma_module_api'},
  'axioma_plugins': {'axioma_core', 'axioma_module_api'},
  'axioma_router': {'axioma_core'},
  'axioma_data': {'axioma_core'},
  'axioma_sync': {'axioma_data'},
  'axioma_authz': {'axioma_data'},
  'axioma_tax': {'axioma_data'},
  'axioma_regcontent': {'axioma_tax', 'axioma_data'},
  'axioma_finance': {'axioma_tax', 'axioma_data'},
  'axioma_fiscal': {'axioma_tax', 'axioma_core'},
  'axioma_receipt': {'axioma_core', 'axioma_data'},
  'axioma_ui': {'axioma_router', 'axioma_core'},
  'axioma_agentools': {
    'axioma_core',
    'axioma_data',
    'axioma_authz',
    'axioma_utils',
  },
  'axioma_mcp': {'axioma_core', 'axioma_agentools'},
  'axioma_assistant': {
    'axioma_mcp',
    'axioma_core',
    'axioma_data',
    'axioma_agentools',
  },
};

Set<String> _allowed(String name, [Set<String> seen = const {}]) {
  final direct = _direct[name] ?? const <String>{};
  final result = <String>{};
  for (final dependency in direct) {
    if (seen.contains(dependency)) continue;
    result
      ..add(dependency)
      ..addAll(_allowed(dependency, {...seen, name}));
  }
  return result;
}

/// Identifies dependency edges outside the approved package matrix.
List<String> forbiddenDependencies(String name, Map<Object?, Object?> pubspec) {
  final dependencies = pubspec['dependencies'];
  if (dependencies is! Map) return const [];
  final allowed = _allowed(name);
  return dependencies.keys
      .whereType<String>()
      .where(
        (dependency) =>
            dependency.startsWith('axioma_') && !allowed.contains(dependency),
      )
      .toList();
}

/// IDE diagnostic duplicating dep_graph_check for SDK pubspec edges.
class AxiomaDepMatrix extends AnalysisRule {
  /// Creates the rule.
  AxiomaDepMatrix()
    : super(
        name: 'axioma_dep_matrix',
        description: 'Pubspec dependency is outside the approved SDK graph.',
      );

  static const _code = LintCode(
    'axioma_dep_matrix',
    'Pubspec dependency is outside the approved SDK graph.',
    severity: DiagnosticSeverity.ERROR,
  );

  @override
  DiagnosticCode get diagnosticCode => _code;

  @override
  void registerNodeProcessors(
    RuleVisitorRegistry registry,
    RuleContext context,
  ) {
    registry.addCompilationUnit(this, _Visitor(this, context));
  }
}

class _Visitor extends SimpleAstVisitor<void> {
  _Visitor(this.rule, this.context);
  final AnalysisRule rule;
  final RuleContext context;

  @override
  void visitCompilationUnit(CompilationUnit node) {
    final root = context.package?.root.path;
    final file = context.currentUnit?.file.path;
    final name = packageName(context);
    if (root == null ||
        file == null ||
        name == null ||
        !_direct.containsKey(name) ||
        p.normalize(file) != p.normalize(p.join(root, 'lib', '$name.dart'))) {
      return;
    }
    final pubspec = context.package!.root.getFile('pubspec.yaml');
    final yaml = loadYaml(pubspec.readAsStringSync());
    if (yaml is! YamlMap) return;
    final forbidden = forbiddenDependencies(
      name,
      yaml.value.cast<Object?, Object?>(),
    );
    for (var i = 0; i < forbidden.length; i++) {
      rule.reportAtNode(node);
    }
  }
}
