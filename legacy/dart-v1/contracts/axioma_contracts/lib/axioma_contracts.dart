/// Value types and adapter contracts shared by the Axioma SDK and modules.
library;

export 'src/commands/command_envelope.dart' show CommandEnvelope;
export 'src/context/authz.dart';
export 'src/context/axioma_context.dart' show AxiomaContext;
export 'src/context/command_bus.dart' show CommandBus;
export 'src/context/event_bus.dart'
    show DeliveryMode, EventBus, EventHandler, Subscription;
export 'src/context/facets.dart'
    show DataAccess, McpRegistry, RouterRegistry, UiRegistry;
export 'src/context/locale_context.dart' show LocaleContext;
export 'src/context/scheduler.dart' show ScheduledTask, Scheduler, TaskContext;
export 'src/context/semantic_services.dart' show HostSemanticServices;
export 'src/context/session.dart' show Session;
export 'src/context/shell.dart' show ShellCapabilities, ShellRuntimeState;
export 'src/data/pagination.dart' show Pagination;
export 'src/events/correlation.dart' show CorrelationId;
export 'src/events/event_envelope.dart' show EventEnvelope, EventType;
export 'src/events/initiator.dart' show ActorKind, Initiator;
export 'src/obs/observability_sink.dart'
    show ObservabilitySink, TelemetryEvent, TelemetryLevel, TelemetrySignal;
export 'src/obs/telemetry_context.dart' show TelemetryContext;
export 'src/result/failure.dart'
    show
        ConflictFailure,
        ContentPackRejected,
        Failure,
        FieldViolation,
        InfraFailure,
        NotFoundFailure,
        PeriodClosedFailure,
        PermissionFailure,
        PluginIncompatible,
        ValidationFailure;
export 'src/result/failure_codes.dart' show FailureCodes;
export 'src/result/result.dart' show Err, FutureResultX, Ok, Result;
export 'src/sync/sync.dart';
export 'src/values/business_date.dart' show BusinessDate;
export 'src/values/date_range.dart' show DateRange;
export 'src/values/money.dart'
    show CurrencyMismatchError, Money, MoneyOverflowError, checkedToInt;
export 'src/values/org_id.dart' show OrgId;
export 'src/values/quantity.dart' show Quantity, UnitMismatchError;
export 'src/values/rounding_mode.dart' show RoundingMode;
export 'src/values/ulid.dart' show Ulid;
