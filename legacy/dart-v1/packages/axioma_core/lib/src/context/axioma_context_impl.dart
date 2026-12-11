import 'package:axioma_contracts/axioma_contracts.dart';

/// Immutable assembly of the facets selected by product DI overrides.
final class AxiomaContextImpl extends AxiomaContext {
  /// Creates a complete module context.
  const AxiomaContextImpl({
    required this.data,
    required this.events,
    required this.router,
    required this.ui,
    required this.mcp,
    required this.commands,
    required this.session,
    required this.scheduler,
    required this.authz,
  });

  @override
  final DataAccess data;

  @override
  final EventBus events;

  @override
  final RouterRegistry router;

  @override
  final UiRegistry ui;

  @override
  final McpRegistry mcp;

  @override
  final CommandBus commands;

  @override
  final Session session;

  @override
  final Scheduler scheduler;

  @override
  final Authz authz;
}
