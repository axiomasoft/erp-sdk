/// Correlated envelopes, ordered delivery and the single event catalog.
library;

export 'package:axioma_contracts/axioma_contracts.dart'
    show
        ActorKind,
        CorrelationId,
        DeliveryMode,
        EventBus,
        EventEnvelope,
        EventHandler,
        EventType,
        Initiator,
        OrgId,
        Subscription;
export 'src/bus/event_bus_impl.dart' show EventBusImpl;
export 'src/envelope/envelope_factory.dart' show EnvelopeFactory;
export 'src/journal/event_journal.dart' show EventJournal, NoopEventJournal;
export 'src/registry/event_type_registry.dart'
    show EventTypeRegistry, EventTypeSpec;
export 'src/testing/recording_event_bus.dart' show RecordingEventBus;
