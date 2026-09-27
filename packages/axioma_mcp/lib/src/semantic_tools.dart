import 'package:axioma_contracts/axioma_contracts.dart';
import 'host_registry.dart';
import 'tool_tier.dart';

/// Registers owner-supplied semantic/explanation callbacks via ctx.mcp.
/// Request schemas are supplied by the same catalog owner as the callbacks.
void registerSemanticTools(
  AxiomaContext context,
  HostSemanticServices services, {
  required Map<String, Map<String, Object?>> schemas,
  required Map<String, String> permissions,
  required Future<ToolTarget> Function(Map<String, Object?>, ToolActor) target,
}) {
  final callbacks =
      <
        String,
        Future<Map<String, Object?>> Function(Map<String, Object?>, ToolActor)
      >{
        'list_metrics': (_, _) => services.describe(),
        'describe_metric': (args, _) async {
          final catalog = await services.describe();
          final metrics = catalog['metrics'] as List? ?? const [];
          final selected = metrics.whereType<Map<String, Object?>>().where(
            (m) => m['key'] == args['metric'],
          );
          return selected.length == 1
              ? selected.single
              : {'kind': 'reject', 'reason': 'unknown_metric'};
        },
        'validate_query': (args, a) =>
            services.validate(args, a.subject, a.context),
        'run_query': (args, a) => services.run(args, a.subject, a.context),
        'explain_tax': (args, a) =>
            services.explainTax(args, a.subject, a.context),
        'explain_access': (args, a) =>
            services.explainAccess(args, a.subject, a.context),
      };
  // Validate every definition before mutating the registry.
  final tools = [
    for (final entry in callbacks.entries)
      HostTool(
        name: entry.key,
        permission: permissions[entry.key] ?? '',
        tier: ToolTier.readOnly,
        schema: schemas[entry.key] ?? const {},
        resolveTarget: target,
        read: entry.value,
      ),
  ];
  final registry = context.mcp;
  if (registry is! HostMcpRegistry) {
    throw StateError('Semantic tools require the host authorization registry');
  }
  registry.registerTools(tools);
}
