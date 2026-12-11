import 'dart:async';
import 'dart:collection';
import 'dart:math';

/// Disposable telemetry. The audit store is deliberately outside this interface.
enum Signal { log, metric, span }

enum Level { debug, info, error }

class TelemetryEvent {
  const TelemetryEvent({
    required this.signal,
    required this.level,
    required this.code,
    required this.correlationId,
    required this.fields,
  });
  final Signal signal;
  final Level level;
  final String code;
  final String correlationId;
  final Map<String, Object> fields;
}

abstract interface class ObservabilitySink {
  void record(TelemetryEvent event);
  List<TelemetryEvent> export();
  void purge();
}

/// Allow-list first. No arbitrary messages, document content, or raw amounts.
TelemetryEvent? sanitize(TelemetryEvent event, Set<String> allowedCodes) {
  if (!allowedCodes.contains(event.code) ||
      !CorrelationId.valid(event.correlationId)) {
    return null;
  }
  final fields = <String, Object>{};
  for (final entry in event.fields.entries) {
    switch (entry.key) {
      case 'duration_ms':
      case 'retry_count':
        if (entry.value is int && (entry.value as int) >= 0) {
          fields[entry.key] = entry.value;
        }
      case 'offline':
        if (entry.value is bool) fields[entry.key] = entry.value;
      case 'error_code':
        if (entry.value is String &&
            RegExp(r'^[A-Z][A-Z0-9_]{0,31}$').hasMatch(entry.value as String)) {
          fields[entry.key] = entry.value;
        }
    }
  }
  return TelemetryEvent(
    signal: event.signal,
    level: event.level,
    code: event.code,
    correlationId: event.correlationId,
    fields: Map.unmodifiable(fields),
  );
}

/// Per-signal bounded in-memory store; evicts oldest and drops debug first.
class RingBufferSink implements ObservabilitySink {
  RingBufferSink({
    required Map<Signal, int> quotas,
    required Set<String> allowedCodes,
  }) : _quotas = Map.unmodifiable(quotas),
       _allowedCodes = Set.unmodifiable(allowedCodes) {
    if (quotas.keys.toSet().length != Signal.values.length ||
        quotas.values.any((quota) => quota <= 0)) {
      throw ArgumentError('Positive quota required for every signal');
    }
    for (final signal in Signal.values) {
      _queues[signal] = Queue<TelemetryEvent>();
    }
  }

  final Map<Signal, int> _quotas;
  final Set<String> _allowedCodes;
  final Map<Signal, Queue<TelemetryEvent>> _queues = {};
  int dropped = 0;
  int evicted = 0;

  @override
  void record(TelemetryEvent event) {
    final safe = sanitize(event, _allowedCodes);
    if (safe == null) {
      dropped++;
      return;
    }
    final queue = _queues[safe.signal]!;
    if (queue.length == _quotas[safe.signal]) {
      if (safe.level == Level.debug) {
        dropped++;
        return;
      }
      final debug = queue
          .where((value) => value.level == Level.debug)
          .firstOrNull;
      if (debug == null) {
        queue.removeFirst();
      } else {
        queue.remove(debug);
      }
      evicted++;
    }
    queue.addLast(safe);
  }

  int length(Signal signal) => _queues[signal]!.length;

  @override
  List<TelemetryEvent> export() => [
    for (final queue in _queues.values)
      for (final event in queue)
        // Second pass also guards a future importer or library-produced event.
        if (sanitize(event, _allowedCodes) case final TelemetryEvent safe) safe,
  ];

  @override
  void purge() {
    for (final queue in _queues.values) {
      queue.clear();
    }
  }
}

/// ULID-backed 128-bit identifier: 48-bit millisecond timestamp + 80 random bits.
class CorrelationId {
  static final _random = Random.secure();
  static const _alphabet = '0123456789ABCDEFGHJKMNPQRSTVWXYZ';
  static final _pattern = RegExp(r'^[0-7][0-9A-HJKMNP-TV-Z]{25}$');

  static String mint({DateTime? now}) {
    final timestamp = (now ?? DateTime.now()).millisecondsSinceEpoch;
    if (timestamp < 0 || timestamp >= (1 << 48)) {
      throw RangeError('Timestamp outside ULID range');
    }
    var value = BigInt.from(timestamp) << 80;
    for (var i = 0; i < 10; i++) {
      value |= BigInt.from(_random.nextInt(256)) << (8 * (9 - i));
    }
    final chars = List<String>.filled(26, '0');
    for (var i = 25; i >= 0; i--) {
      chars[i] = _alphabet[(value & BigInt.from(31)).toInt()];
      value >>= 5;
    }
    return chars.join();
  }

  static bool valid(String value) => _pattern.hasMatch(value);

  static String traceHex(String value) {
    if (!valid(value)) throw FormatException('Invalid correlation ID');
    var number = BigInt.zero;
    for (final char in value.split('')) {
      number = (number << 5) | BigInt.from(_alphabet.indexOf(char));
    }
    if (number >= (BigInt.one << 128)) {
      throw FormatException('ULID overflow');
    }
    return number.toRadixString(16).padLeft(32, '0');
  }
}

class CommandEnvelope<T> {
  const CommandEnvelope({
    required this.commandId,
    required this.correlationId,
    required this.command,
    this.causationId,
  });
  final String commandId;
  final String correlationId;
  final String? causationId;
  final T command;
}

class EnvelopeFactory {
  CommandEnvelope<T> root<T>(T command) => CommandEnvelope(
    commandId: CorrelationId.mint(),
    correlationId: CorrelationId.mint(),
    command: command,
  );

  CommandEnvelope<T> child<T>(CommandEnvelope<Object> parent, T command) =>
      CommandEnvelope(
        commandId: CorrelationId.mint(),
        correlationId: parent.correlationId,
        causationId: parent.commandId,
        command: command,
      );
}

class CommandBus {
  CommandBus(this.sink);
  final ObservabilitySink sink;

  T dispatch<T>(CommandEnvelope<T> envelope, T Function(T) handler) {
    if (!CorrelationId.valid(envelope.correlationId) ||
        !CorrelationId.valid(envelope.commandId)) {
      throw FormatException('Command envelope lacks valid correlation');
    }
    // Sink failure is contained; business result and audit owner remain independent.
    try {
      sink.record(
        TelemetryEvent(
          signal: Signal.log,
          level: Level.info,
          code: 'command.dispatch',
          correlationId: envelope.correlationId,
          fields: const {},
        ),
      );
    } catch (_) {
      // Disposable telemetry must not break command execution.
    }
    return runZoned(
      () => handler(envelope.command),
      zoneValues: {#correlationId: envelope.correlationId},
    );
  }
}

String? get currentCorrelationId => Zone.current[#correlationId] as String?;
