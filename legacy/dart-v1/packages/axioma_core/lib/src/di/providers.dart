import 'package:axioma_contracts/axioma_contracts.dart';
import 'package:axioma_core/src/commands/command_bus_impl.dart';
import 'package:axioma_core/src/commands/command_envelope_factory.dart';
import 'package:axioma_core/src/commands/command_registry.dart';
import 'package:axioma_core/src/commands/middleware/audit_middleware.dart';
import 'package:axioma_core/src/commands/middleware/authz_middleware.dart';
import 'package:axioma_core/src/commands/middleware/correlation_middleware.dart';
import 'package:axioma_core/src/commands/middleware/idempotency_middleware.dart';
import 'package:axioma_core/src/context/axioma_context_impl.dart';
import 'package:axioma_core/src/context/context_scope.dart';
import 'package:axioma_core/src/lifecycle/kernel_readiness.dart';
import 'package:axioma_core/src/profiles/deploy_profile.dart';
import 'package:axioma_core/src/profiles/scheduler/in_process_scheduler.dart';
import 'package:axioma_events/axioma_events.dart';
import 'package:axioma_utils/axioma_utils.dart';
import 'package:riverpod/riverpod.dart';

T _missing<T>(String name) => throw StateError('$name override missing');

/// Deployment matrix selected by the product composition root.
final deployProfileProvider = Provider<DeployProfile>(
  (_) => _missing('deployProfileProvider'),
);

/// Current process/org/session scope.
final contextScopeProvider = Provider<ContextScope>(
  (_) => const ContextScope.system(),
);

/// Injected UTC time source.
final clockProvider = Provider<Clock>((_) => const SystemClock());

/// Injected monotonic-sortable identifier source.
final ulidProvider = Provider<UlidGenerator>(
  (ref) => UuidV7UlidGenerator(ref.watch(clockProvider)),
);

/// Shared event and correlation envelope factory.
final envelopeFactoryProvider = Provider<EnvelopeFactory>(
  (ref) => EnvelopeFactory(
    ids: ref.watch(ulidProvider),
    clock: ref.watch(clockProvider),
  ),
);

/// Shared factory for command entry points.
final commandEnvelopeFactoryProvider = Provider<CommandEnvelopeFactory>(
  (ref) => CommandEnvelopeFactory(
    ids: ref.watch(ulidProvider),
    roots: ref.watch(envelopeFactoryProvider),
  ),
);

/// Sanitized process observability facade.
final observabilityProvider = Provider<Observability>(
  (ref) => Observability(
    clock: ref.watch(clockProvider),
    allowedCodes: const {'events.subscriber_failed'},
  ),
);

/// Structured logger backed by [observabilityProvider].
final loggerProvider = Provider<AxiomaLogger>(
  (ref) => AxiomaLogger(ref.watch(observabilityProvider)),
);

/// Single event catalog.
final eventTypeRegistryProvider = Provider<EventTypeRegistry>(
  (_) => EventTypeRegistry(),
);

/// Process event bus.
final eventBusProvider = Provider<EventBus>(
  (ref) => EventBusImpl(
    registry: ref.watch(eventTypeRegistryProvider),
    log: ref.watch(loggerProvider),
  ),
);

/// Single command/MCP/AXF catalog.
final commandRegistryProvider = Provider<CommandRegistry>(
  (_) => CommandRegistry(),
);

/// Lifecycle readiness gate.
final kernelReadinessProvider = Provider<KernelReadiness>(
  (_) => KernelReadiness(),
);

/// Product authorization adapter.
final authzProvider = Provider<Authz>((_) => _missing('authzProvider'));

/// Trusted subject/resource preparation for command authorization.
final commandAuthzResolverProvider = Provider<CommandAuthzResolver>(
  (_) => _missing('commandAuthzResolverProvider'),
);

/// Durable trace recorder, required before command handlers execute.
final commandDecisionRecorderProvider = Provider<CommandDecisionRecorder>(
  (_) => _missing('commandDecisionRecorderProvider'),
);

/// Obligation execution supplied by the application host.
final commandObligationExecutorProvider = Provider<CommandObligationExecutor>(
  (_) => _missing('commandObligationExecutorProvider'),
);

/// Product denied-write audit adapter.
final authzDenySinkProvider = Provider<AuthzDenySink>(
  (_) => _missing('authzDenySinkProvider'),
);

/// Data-layer idempotency adapter.
final idempotencyStoreProvider = Provider<IdempotencyStore>(
  (_) => _missing('idempotencyStoreProvider'),
);

/// Data-layer successful-write audit adapter.
final auditSinkProvider = Provider<AuditSink>(
  (_) => _missing('auditSinkProvider'),
);

/// Current session facet.
final sessionProvider = Provider<Session>((_) => _missing('sessionProvider'));

/// Typed data facet.
final dataAccessProvider = Provider<DataAccess>(
  (_) => _missing('dataAccessProvider'),
);

/// Navigation contribution facet.
final routerRegistryProvider = Provider<RouterRegistry>(
  (_) => _missing('routerRegistryProvider'),
);

/// UI contribution facet.
final uiRegistryProvider = Provider<UiRegistry>(
  (_) => _missing('uiRegistryProvider'),
);

/// MCP contribution facet.
final mcpRegistryProvider = Provider<McpRegistry>(
  (_) => _missing('mcpRegistryProvider'),
);

/// Scheduler selected by the deployment composition root.
final schedulerProvider = Provider<Scheduler>((ref) {
  final profile = ref.watch(deployProfileProvider);
  if (profile.schedulerKind != SchedulerKind.inProcess) {
    return _missing('schedulerProvider');
  }
  return InProcessScheduler(
    envelopeFactory: ref.watch(envelopeFactoryProvider),
    clock: ref.watch(clockProvider),
  );
});

/// Command bus with the normative correlation→authz→idempotency→audit order.
final Provider<CommandBus> commandBusProvider = Provider<CommandBus>(
  (ref) => ref.watch(_commandRuntimeProvider).commands,
);

/// Fully assembled module context.
final Provider<AxiomaContext> axiomaContextProvider = Provider<AxiomaContext>(
  (ref) => ref.watch(_commandRuntimeProvider).context,
);

// Build the mutually referential objects in one composition step. Neither
// public provider depends back on the other through a dispatch callback.
final _commandRuntimeProvider =
    Provider<({CommandBus commands, AxiomaContext context})>((ref) {
      late final AxiomaContext context;
      final commands = CommandBusImpl(
        registry: ref.watch(commandRegistryProvider),
        chain: [
          const CorrelationMiddleware(),
          AuthzMiddleware(
            ref.watch(authzDenySinkProvider),
            resolve: ref.watch(commandAuthzResolverProvider),
            recordDecision: ref.watch(commandDecisionRecorderProvider),
            executeObligation: ref.watch(commandObligationExecutorProvider),
          ),
          IdempotencyMiddleware(ref.watch(idempotencyStoreProvider)),
          AuditMiddleware(
            ref.watch(auditSinkProvider),
            ref.watch(clockProvider),
          ),
        ],
        context: () => context,
        readiness: ref.watch(kernelReadinessProvider),
      );
      context = AxiomaContextImpl(
        data: ref.watch(dataAccessProvider),
        events: ref.watch(eventBusProvider),
        router: ref.watch(routerRegistryProvider),
        ui: ref.watch(uiRegistryProvider),
        mcp: ref.watch(mcpRegistryProvider),
        commands: commands,
        session: ref.watch(sessionProvider),
        scheduler: ref.watch(schedulerProvider),
        authz: ref.watch(authzProvider),
      );
      return (commands: commands, context: context);
    });
