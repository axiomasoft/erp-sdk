/// axioma_sync — offline-first синхронизация (идемпотентная очередь).
///
/// Единственная точка экспорта пакета: баррел = контракт (канон §3.3).
/// Поддерживаемая публичная поверхность пакета.
library;

export 'package:axioma_contracts/axioma_contracts.dart'
    show ConflictPolicy, SyncInboundItem, SyncableEntity;

export 'src/engine.dart';
export 'src/http_transport.dart';
export 'src/protocol.dart';
export 'src/schema.dart';
