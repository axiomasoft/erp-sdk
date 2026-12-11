/// Kernel lifecycle, dependency injection and the single command write path.
library;

export 'package:axioma_contracts/axioma_contracts.dart'
    show
        Authz,
        AxiomaContext,
        CommandBus,
        CommandEnvelope,
        DataAccess,
        Decision,
        LocaleContext,
        McpRegistry,
        RouterRegistry,
        ScheduledTask,
        Scheduler,
        Session,
        TaskContext,
        UiRegistry;
export 'src/commands/command_bus_impl.dart' show CommandBusImpl;
export 'src/commands/command_envelope_factory.dart' show CommandEnvelopeFactory;
export 'src/commands/command_registry.dart'
    show
        AxfActionBinding,
        CommandCompletion,
        CommandHandler,
        CommandRegistry,
        CommandResultCodec,
        CommandSpec,
        McpToolBinding;
export 'src/commands/middleware/audit_middleware.dart'
    show AuditMiddleware, AuditRecord, AuditSink;
export 'src/commands/middleware/authz_middleware.dart'
    show
        AuthzDenySink,
        AuthzMiddleware,
        CommandAuthorization,
        CommandAuthzResolver,
        CommandDecisionRecorder,
        CommandObligationExecutor;
export 'src/commands/middleware/command_middleware.dart'
    show CommandContext, CommandMiddleware, CommandNext;
export 'src/commands/middleware/correlation_middleware.dart'
    show CorrelationMiddleware;
export 'src/commands/middleware/idempotency_middleware.dart'
    show IdempotencyMiddleware, IdempotencyStore, StoredResult;
export 'src/context/axioma_context_impl.dart' show AxiomaContextImpl;
export 'src/context/context_scope.dart' show ContextScope;
export 'src/di/bootstrap_container.dart'
    show createBootstrapContainer, orgScope;
export 'src/di/providers.dart'
    show
        auditSinkProvider,
        authzDenySinkProvider,
        authzProvider,
        axiomaContextProvider,
        clockProvider,
        commandAuthzResolverProvider,
        commandBusProvider,
        commandDecisionRecorderProvider,
        commandEnvelopeFactoryProvider,
        commandObligationExecutorProvider,
        commandRegistryProvider,
        contextScopeProvider,
        dataAccessProvider,
        deployProfileProvider,
        envelopeFactoryProvider,
        eventBusProvider,
        eventTypeRegistryProvider,
        idempotencyStoreProvider,
        kernelReadinessProvider,
        loggerProvider,
        mcpRegistryProvider,
        observabilityProvider,
        routerRegistryProvider,
        schedulerProvider,
        sessionProvider,
        uiRegistryProvider,
        ulidProvider;
export 'src/errors/infra_failure_mapper.dart' show guardInfra, mapInfraFailure;
export 'src/licensing/entitlement_envelope.dart'
    show
        AccountEntitlementRecord,
        AxiomaEntitlementEnvelope,
        ClockCheckResult,
        ClockGuardState,
        ClockReanchorAuditEvent,
        ClockStateStore,
        Ed25519EnvelopeVerifier,
        EntitlementQuotas,
        EnvelopeStateStore,
        EnvelopeVerificationResult,
        EnvelopeVerificationStatus,
        HardwareBindingSpec,
        HardwareQuorumEvaluator,
        HardwareQuorumResult,
        InMemoryClockStateStore,
        InMemoryEnvelopeStateStore,
        MonotonicClockGuard,
        PlaneAInstanceEntitlement,
        PlaneBRegcontentEntitlement,
        PlaneCTarifflerEntitlement,
        TrustedImportClock;
export 'src/licensing/entitlement_state_machine.dart'
    show EntitlementState, EntitlementStateMachine;
export 'src/licensing/license_verifier.dart'
    show Ed25519LicenseVerifier, LicenseVerifier;
export 'src/licensing/offline_lease.dart' show OfflineLease;
export 'src/lifecycle/kernel_bootstrap.dart'
    show
        AxiomaKernel,
        KernelBootstrap,
        KernelLifecycleStep,
        KernelStage,
        KernelStageEvent,
        KernelStageFailure;
export 'src/lifecycle/kernel_readiness.dart' show KernelReadiness;
export 'src/lifecycle/shutdown.dart' show CompletedKernelStage, KernelShutdown;
export 'src/profiles/deploy_profile.dart'
    show DbDialect, DeployKind, DeployProfile, SchedulerKind;
export 'src/profiles/scheduler/in_process_scheduler.dart'
    show InProcessScheduler;
export 'src/security/manifest_permissions.dart' show ManifestPermissions;
export 'src/security/plugin_epoch_port.dart'
    show KillSwitchGatePort, PluginEpochPort, PluginEpochRecord;
export 'src/security/session_impl.dart' show SessionImpl;
export 'src/security/tuf_verifier_port.dart'
    show TufRoleKind, TufVerificationOutcome, TufVerifierPort;
