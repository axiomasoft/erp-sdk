import 'package:axioma_contracts/src/context/authz.dart';
import 'package:axioma_contracts/src/context/command_bus.dart';
import 'package:axioma_contracts/src/context/event_bus.dart';
import 'package:axioma_contracts/src/context/facets.dart';
import 'package:axioma_contracts/src/context/scheduler.dart';
import 'package:axioma_contracts/src/context/session.dart';

/// The sole zero-framework gateway exposed to modules and plugins.
abstract base class AxiomaContext {
  /// Creates a context implementation.
  const AxiomaContext();

  /// Typed data access.
  DataAccess get data;

  /// Domain event dispatch.
  EventBus get events;

  /// Semantic route contributions.
  RouterRegistry get router;

  /// UI slot contributions.
  UiRegistry get ui;

  /// MCP tool contributions.
  McpRegistry get mcp;

  /// Single application write path.
  CommandBus get commands;

  /// Current authenticated session.
  Session get session;

  /// Scheduled work boundary.
  Scheduler get scheduler;

  /// Authorization decision port.
  Authz get authz;
}
