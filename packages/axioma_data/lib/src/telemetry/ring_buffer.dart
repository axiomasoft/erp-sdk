import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:axioma_contracts/axioma_contracts.dart';
import 'package:axioma_data/src/db/axioma_database.dart'
    show SettingsRepository;
import 'package:axioma_utils/axioma_utils.dart';
import 'package:sqlite3/sqlite3.dart' as sqlite;

/// Closed scalar field classes prevent documents/amounts/free text by
/// construction.
enum TelemetryFieldKind {
  /// Operational nonnegative bounded count, not a monetary amount.
  count,

  /// Operational microsecond duration.
  durationMicros,

  /// A boolean operational flag.
  flag,

  /// A member of a finite reviewed code vocabulary.
  code,

  /// Opaque installation/device digest, never raw user identifiers.
  pseudonym,
}

/// Reviewed schema for one operational scalar.
final class TelemetryField {
  /// Code fields require a finite dictionary; other string fields are hashes.
  TelemetryField(this.kind, {Iterable<String> codes = const []})
    : codes = Set.unmodifiable(codes) {
    if ((kind == TelemetryFieldKind.code && this.codes.isEmpty) ||
        this.codes.length > 128 ||
        this.codes.any(
          (c) => !RegExp(r'^[a-z][a-z0-9_.-]{0,63}$').hasMatch(c),
        )) {
      throw ArgumentError('Invalid telemetry vocabulary');
    }
  }

  /// Scalar semantics, excluding raw financial/user data.
  final TelemetryFieldKind kind;

  /// Finite operational codes for this field.
  final Set<String> codes;

  /// Fail-closed scalar validation is repeated during export.
  bool accepts(Object value) => switch (kind) {
    TelemetryFieldKind.count =>
      value is int && value >= 0 && value <= 0x7fffffff,
    TelemetryFieldKind.durationMicros =>
      value is int && value >= 0 && value <= 86400000000,
    TelemetryFieldKind.flag => value is bool,
    TelemetryFieldKind.code => value is String && codes.contains(value),
    TelemetryFieldKind.pseudonym =>
      value is String && RegExp(r'^[0-9a-f]{64}$').hasMatch(value),
  };
}

/// Allow-list-first operational policy. Unknown library events are dropped.
final class TelemetryPolicy {
  /// The trusted host installs reviewed event schemas, never the producer.
  TelemetryPolicy(Map<String, Map<String, TelemetryField>> schemas)
    : schemas = Map.unmodifiable(
        schemas.map(
          (k, v) => MapEntry(k, Map<String, TelemetryField>.unmodifiable(v)),
        ),
      ) {
    if (schemas.length > 256 ||
        schemas.keys.any(
          (k) => !RegExp(r'^[a-z][a-z0-9_.]{0,63}$').hasMatch(k),
        ) ||
        schemas.values.any((v) => v.length > 16)) {
      throw ArgumentError('Invalid telemetry policy');
    }
  }

  /// Frozen code-to-field schema, not a blacklist of guessed PII patterns.
  final Map<String, Map<String, TelemetryField>> schemas;

  /// Returns a detached event only when all supplied values match the schema.
  TelemetryEvent? sanitize(TelemetryEvent event) {
    final schema = schemas[event.code];
    if (schema == null ||
        event.fields.keys.any((k) => !schema.containsKey(k)) ||
        event.fields.entries.any((e) => !schema[e.key]!.accepts(e.value))) {
      return null;
    }
    return TelemetryEvent(
      signal: event.signal,
      level: event.level,
      code: event.code,
      context: event.context,
      occurredAt: event.occurredAt,
      fields: event.fields,
    );
  }
}

/// Consent belongs to host installation settings, outside disposable telemetry.
abstract class TelemetryConsent {
  /// Reads the installation opt-in (default false at its owning settings
  /// schema).
  Future<bool> read();

  /// Persists the explicitly selected installation consent.
  Future<void> write({required bool allowed});
}

/// Concrete integration with the existing durable installation setting owner.
final class SettingsTelemetryConsent extends TelemetryConsent {
  /// Settings must register `telemetry_opt_in` with boolean default false.
  SettingsTelemetryConsent(this.settings);

  /// Installation settings capability, separate from telemetry eviction.
  final SettingsRepository settings;
  @override
  Future<bool> read() async => (await settings.get('telemetry_opt_in')) as bool;
  @override
  Future<void> write({required bool allowed}) =>
      settings.set('telemetry_opt_in', allowed);
}

/// Persistent contours; standalone at-rest always requires actual SQLCipher.
enum TelemetryContour {
  /// User-owned file deployment, requiring encrypted at-rest telemetry.
  standalone,

  /// Local authority installation.
  local,

  /// Tenant-isolated server deployment.
  cloud,
}

/// No plaintext fallback when an encrypted standalone store is requested.
final class TelemetryCipherUnavailable implements Exception {
  /// The host must install its reviewed SQLCipher runtime before enabling
  /// storage.
  const TelemetryCipherUnavailable();
}

/// Bounded disposable SQLite sink in a dedicated database, never the audit
/// store.
final class TelemetryRingBuffer extends ObservabilitySink {
  TelemetryRingBuffer._(
    this._db, {
    required this.orgId,
    required this.policy,
    required this.consent,
    required this.clock,
    required this.ids,
    required bool enabled,
    required this.doNotTrack,
    required this.capacity,
    required this.maxBytes,
    required this.retention,
    required this.signalQuotas,
  }) : _enabled = enabled && !doNotTrack {
    if (capacity < 1 ||
        capacity > 100000 ||
        maxBytes < 1024 ||
        retention <= Duration.zero ||
        signalQuotas.values.any((v) => v < 1)) {
      throw ArgumentError('Invalid telemetry budgets');
    }
    Ulid.parse(orgId);
    final existing = _db.select(
      "SELECT name FROM sqlite_master WHERE type='table'",
    );
    if (existing.any(
      (r) => r['name'] != 'obs_event' && r['name'] != 'obs_owner',
    )) {
      throw StateError('Telemetry cannot use a business/audit database');
    }
    _db
      ..execute(
        'CREATE TABLE IF NOT EXISTS obs_event ( '
        'id TEXT PRIMARY KEY, org_id TEXT NOT NULL, occurred_at INTEGER NOT '
        'NULL, '
        'signal TEXT NOT NULL, level INTEGER NOT NULL, payload TEXT NOT NULL, '
        'byte_size INTEGER NOT NULL)',
      )
      ..execute(
        'CREATE INDEX IF NOT EXISTS obs_event_time ON '
        'obs_event(occurred_at,id)',
      )
      ..execute(
        'CREATE TABLE IF NOT EXISTS obs_owner ( '
        'singleton INTEGER PRIMARY KEY CHECK(singleton=1), org_id TEXT NOT '
        'NULL)',
      );
    final owner = _db.select('SELECT org_id FROM obs_owner');
    if ((owner.isNotEmpty && owner.single['org_id'] != orgId) ||
        _db.select('SELECT 1 FROM obs_event WHERE org_id<>? LIMIT 1', [
          orgId,
        ]).isNotEmpty) {
      throw StateError('Telemetry file belongs to another tenant');
    }
    _db.execute('INSERT OR IGNORE INTO obs_owner VALUES (1,?)', [orgId]);

    if (!_enabled) purge();
  }
  final sqlite.Database _db;

  /// Immutable tenant for this dedicated operational database.
  final String orgId;

  /// Reviewed event allow-list; applied on write and again on export.
  final TelemetryPolicy policy;

  /// Durable installation consent owner, unaffected by disposable purge.
  final TelemetryConsent consent;

  /// Injected UTC source for retention and export manifests.
  final Clock clock;

  /// Existing ULID identity source.
  final UlidGenerator ids;

  /// Host-provided operating system/user privacy preference.
  final bool doNotTrack;

  /// Maximum in-memory and persisted row count.
  final int capacity;

  /// Maximum persisted encoded payload bytes.
  final int maxBytes;

  /// Disposable telemetry age horizon.
  final Duration retention;

  /// Per-signal quotas, independent of overall byte/count ceilings.
  final Map<TelemetrySignal, int> signalQuotas;
  final Queue<TelemetryEvent> _pending = Queue();
  var _enabled = false;
  var _scheduled = false;
  var _closed = false;
  var _dropped = 0;
  var _storeFailed = false;
  var _purgePending = false;
  var _consentGeneration = 0;
  Future<void> _consentTail = Future.value();

  /// Number of events dropped due to schema/budget/store failures.
  int get dropped => _dropped;

  /// Consent and DO_NOT_TRACK jointly determine collection.
  bool get enabled => _enabled && !_closed;

  /// Ephemeral SQLite backend for tests/volatile diagnostics; no at-rest
  /// plaintext.
  static Future<TelemetryRingBuffer> memory({
    required String orgId,
    required TelemetryPolicy policy,
    required TelemetryConsent consent,
    required Clock clock,
    required UlidGenerator ids,
    bool doNotTrack = false,
    int capacity = 1024,
    int maxBytes = 1048576,
    Duration retention = const Duration(days: 7),
    Map<TelemetrySignal, int> signalQuotas = const {},
  }) async {
    final allowed = await consent.read();
    final db = sqlite.sqlite3.openInMemory();
    try {
      return TelemetryRingBuffer._(
        db,
        orgId: orgId,
        policy: policy,
        consent: consent,
        clock: clock,
        ids: ids,
        enabled: allowed,
        doNotTrack: doNotTrack,
        capacity: capacity,
        maxBytes: maxBytes,
        retention: retention,
        signalQuotas: Map.unmodifiable(signalQuotas),
      );
    } on Object {
      db.close();
      rethrow;
    }
  }

  /// Opens only a dedicated telemetry file; standalone requires an actual
  /// cipher.
  static Future<TelemetryRingBuffer> open({
    required String path,
    required TelemetryContour contour,
    required String orgId,
    required TelemetryPolicy policy,
    required TelemetryConsent consent,
    required Clock clock,
    required UlidGenerator ids,
    Uint8List? encryptionKey,
    bool recreateCorrupt = true,
    bool doNotTrack = false,
    int capacity = 1024,
    int maxBytes = 1048576,
    Duration retention = const Duration(days: 7),
    Map<TelemetrySignal, int> signalQuotas = const {},
  }) async {
    if (!path.endsWith('.telemetry.sqlite')) {
      throw ArgumentError('Dedicated telemetry filename required');
    }
    if (contour == TelemetryContour.standalone) {
      final probe = sqlite.sqlite3.openInMemory();
      try {
        if (encryptionKey?.length != 32 ||
            probe.select('PRAGMA cipher_version').isEmpty) {
          throw const TelemetryCipherUnavailable();
        }
      } finally {
        probe.close();
      }
    }
    final allowed = await consent.read();
    sqlite.Database? db;
    try {
      db = sqlite.sqlite3.open(path);
      if (contour == TelemetryContour.standalone) {
        final key = encryptionKey!
            .map((v) => v.toRadixString(16).padLeft(2, '0'))
            .join();
        // SQLCipher key material is never included in forwarded diagnostics.
        db.execute("PRAGMA key = \"x'$key'\"");
      }
      final integrity = db.select('PRAGMA quick_check');
      if (integrity.length != 1 || integrity.single.values.single != 'ok') {
        throw StateError('Telemetry integrity check failed');
      }
      final result = TelemetryRingBuffer._(
        db,
        orgId: orgId,
        policy: policy,
        consent: consent,
        clock: clock,
        ids: ids,
        enabled: allowed,
        doNotTrack: doNotTrack,
        capacity: capacity,
        maxBytes: maxBytes,
        retention: retention,
        signalQuotas: Map.unmodifiable(signalQuotas),
      );
      // This marker is created only after verifying the owned schema and
      // tenant.
      // The host must keep this directory private and fence concurrent writers.
      await File('$path.owner.json').writeAsString(
        CanonicalJson.canonicalize({
          'schema': 'axioma-telemetry-store/1',
          'orgId': orgId,
        }),
        flush: true,
      );
      return result;
    } on sqlite.SqliteException catch (error) {
      db?.close();
      if (recreateCorrupt &&
          contour != TelemetryContour.standalone &&
          (error.resultCode == 11 || error.resultCode == 26)) {
        var owned = false;
        try {
          final marker = jsonDecode(
            await File('$path.owner.json').readAsString(),
          );
          owned =
              marker is Map &&
              marker.length == 2 &&
              marker['schema'] == 'axioma-telemetry-store/1' &&
              marker['orgId'] == orgId;
        } on Object {
          /* No verified marker means no destructive recovery. */
        }
        if (owned) {
          // Only the disposable file and its SQLite sidecars can be reset.
          // Wrong SQLCipher keys never take this branch.
          for (final suffix in ['', '-wal', '-shm']) {
            final disposable = File('$path$suffix');
            if (disposable.existsSync()) await disposable.delete();
          }
          return open(
            path: path,
            contour: contour,
            orgId: orgId,
            policy: policy,
            consent: consent,
            clock: clock,
            ids: ids,
            encryptionKey: encryptionKey,
            recreateCorrupt: false,
            doNotTrack: doNotTrack,
            capacity: capacity,
            maxBytes: maxBytes,
            retention: retention,
            signalQuotas: signalQuotas,
          );
        }
      }
      throw StateError(
        'Telemetry storage unavailable; collection remains disabled',
      );
    } on Object {
      db?.close();
      // Never forward SQL/keys, and never delete an unverified foreign
      // database.
      throw StateError(
        'Telemetry storage unavailable; collection remains disabled',
      );
    }
  }

  @override
  void record(TelemetryEvent event) {
    if (!enabled) return;
    final sanitized = policy.sanitize(event);
    if (sanitized == null) {
      _dropped++;
      return;
    }
    if (_pending.length >= capacity) {
      final minimum = _pending
          .map((e) => e.level.index)
          .reduce((a, b) => a < b ? a : b);
      if (sanitized.level.index < minimum) {
        _dropped++;
        return;
      }
      _pending.remove(_pending.firstWhere((e) => e.level.index == minimum));
      _dropped++;
    }
    _pending.add(sanitized);
    if (!_scheduled) {
      _scheduled = true;
      scheduleMicrotask(() {
        _scheduled = false;
        flush();
      });
    }
  }

  /// Background/batched persistence. Store failure never escapes the business
  /// path.
  void flush() {
    if (!enabled) {
      _pending.clear();
      return;
    }
    final batchCount = _pending.length;
    final priorDropped = _dropped;
    try {
      _db.execute('BEGIN IMMEDIATE');
      while (_pending.isNotEmpty) {
        final event = _pending.removeFirst();
        final json = _encode(event);
        final size = utf8.encode(json).length;
        if (size > maxBytes) {
          _dropped++;
          continue;
        }
        _db.execute('INSERT INTO obs_event VALUES (?,?,?,?,?,?,?)', [
          ids.next().toString(),
          orgId,
          event.occurredAt.millisecondsSinceEpoch,
          event.signal.name,
          event.level.index,
          json,
          size,
        ]);
      }
      _db.execute('DELETE FROM obs_event WHERE org_id=? AND occurred_at<?', [
        orgId,
        clock.nowUtc().subtract(retention).millisecondsSinceEpoch,
      ]);
      for (final quota in signalQuotas.entries) {
        _trim(signal: quota.key.name, rowLimit: quota.value);
      }
      _trim(rowLimit: capacity, byteLimit: maxBytes);
      _db.execute('COMMIT');
      _storeFailed = false;
    } on Object {
      _storeFailed = true;
      try {
        _db.execute('ROLLBACK');
      } on Object {
        /* Disposable failure only. */
      }
      _dropped = priorDropped + batchCount;
      _pending.clear();
    }
  }

  void _trim({required int rowLimit, String? signal, int? byteLimit}) {
    final clause = signal == null ? 'org_id=?' : 'org_id=? AND signal=?';
    final parameters = <Object?>[orgId, ?signal];
    final rows = _db.select(
      'SELECT id,byte_size FROM obs_event WHERE $clause '
      'ORDER BY level ASC,occurred_at ASC,id ASC',
      parameters,
    );
    var bytes = rows.fold<int>(0, (a, r) => a + (r['byte_size']! as int));
    var count = rows.length;
    for (final row in rows) {
      if (count <= rowLimit && (byteLimit == null || bytes <= byteLimit)) break;
      _db.execute('DELETE FROM obs_event WHERE org_id=? AND id=?', [
        orgId,
        row['id'],
      ]);
      count--;
      bytes -= row['byte_size']! as int;
      _dropped++;
    }
  }

  String _encode(TelemetryEvent e) => CanonicalJson.canonicalize({
    'signal': e.signal.name,
    'level': e.level.name,
    'code': e.code,
    'correlationId': CorrelationId.fromUlid(
      e.context.correlationId,
    ).toOtlpTraceId(),
    'causationId': e.context.causationId?.toString(),
    'occurredAt': e.occurredAt.toIso8601String(),
    'fields': e.fields,
  });
  TelemetryEvent? _decode(String wire) {
    try {
      final json = jsonDecode(wire) as Map;
      final fields = Map<String, Object>.from(json['fields']! as Map);
      final event = TelemetryEvent(
        signal: TelemetrySignal.values.byName(json['signal']! as String),
        level: TelemetryLevel.values.byName(json['level']! as String),
        code: json['code']! as String,
        context: TelemetryContext(
          correlationId: CorrelationId.parse(
            json['correlationId']! as String,
          ).toUlid(),
          causationId: json['causationId'] == null
              ? null
              : Ulid.parse(json['causationId']! as String),
        ),
        occurredAt: DateTime.parse(json['occurredAt']! as String),
        fields: fields,
      );
      return policy.sanitize(event);
    } on Object {
      return null;
    }
  }

  @override
  List<TelemetryEvent> export() {
    if (!enabled) return const [];
    flush();
    try {
      return [
        for (final row in _db.select(
          'SELECT payload FROM obs_event WHERE org_id=? '
          'ORDER BY occurred_at,id',
          [orgId],
        ))
          if (_decode(row['payload']! as String)
              case final TelemetryEvent event)
            event,
      ];
    } on Object {
      return const [];
    }
  }

  /// Explicit user-initiated support export with an allow-listed
  /// manifest/window.
  /// Contains only disposable operational events, never business/audit tables.
  Uint8List supportBundle({
    required DateTime from,
    required DateTime until,
    required String appVersion,
    Set<String>? selectedCodes,
  }) {
    if (!enabled) {
      throw StateError('Support export requires active telemetry consent');
    }
    if (!from.isUtc ||
        !until.isUtc ||
        from.isAfter(until) ||
        appVersion.length > 64 ||
        (selectedCodes != null &&
            (selectedCodes.isEmpty ||
                selectedCodes.any(
                  (code) => !policy.schemas.containsKey(code),
                ))) ||
        !RegExp(r'^\d+\.\d+\.\d+([+-][a-zA-Z0-9.-]+)?$').hasMatch(appVersion)) {
      throw ArgumentError('Invalid support export window/metadata');
    }
    flush();
    if (_storeFailed) throw StateError('Support export storage unavailable');
    final events = <Object?>[];
    var omitted = 0;
    try {
      for (final row in _db.select(
        'SELECT payload FROM obs_event WHERE org_id=? '
        'AND occurred_at>=? AND occurred_at<=? ORDER BY occurred_at,id',
        [orgId, from.millisecondsSinceEpoch, until.millisecondsSinceEpoch],
      )) {
        final event = _decode(row['payload']! as String);
        if (event == null ||
            (selectedCodes != null && !selectedCodes.contains(event.code)) ||
            event.occurredAt.isBefore(from) ||
            event.occurredAt.isAfter(until)) {
          omitted++;
        } else {
          events.add(jsonDecode(_encode(event)));
        }
      }
    } on Object {
      throw StateError('Support export storage unavailable');
    }
    final payload = utf8.encode(CanonicalJson.canonicalize(events));
    final json = CanonicalJson.canonicalize({
      'manifest': {
        'schema': 'axioma-support/1',
        'appVersion': appVersion,
        'generatedAt': clock.nowUtc().toIso8601String(),
        'from': from.toIso8601String(),
        'until': until.toIso8601String(),
        'components': ['obs_event'],
        'selectedCodes': (selectedCodes ?? policy.schemas.keys.toSet()).toList()
          ..sort(),
        'redactionPolicy': 'allow-list-first/1',
        'entries': [
          {
            'name': 'obs_event.json',
            'count': events.length,
            'length': payload.length,
            'sha256': sha256Hex(payload),
          },
        ],
        'omittedCount': omitted,
        'droppedCount': dropped,
      },
      'events': events,
    });
    return Uint8List.fromList(gzip.encode(utf8.encode(json)));
  }

  /// Standard tar.gz for local air-gap delivery, with two fixed safe filenames.
  /// The JSON/gzip [supportBundle] envelope remains available to existing hosts.
  /// No upload is performed.
  /// The host owns user initiation and PDP authorization.
  Uint8List supportArchive({
    required DateTime from,
    required DateTime until,
    required String appVersion,
    Set<String>? selectedCodes,
  }) {
    final bundle =
        jsonDecode(
              utf8.decode(
                gzip.decode(
                  supportBundle(
                    from: from,
                    until: until,
                    appVersion: appVersion,
                    selectedCodes: selectedCodes,
                  ),
                ),
              ),
            )
            as Map<String, Object?>;
    final tar = BytesBuilder();
    for (final entry in {
      'manifest.json': bundle['manifest'],
      'obs_event.json': bundle['events'],
    }.entries) {
      final payload = utf8.encode(CanonicalJson.canonicalize(entry.value));
      final header = Uint8List(512);
      void field(int offset, String value) =>
          header.setRange(offset, offset + value.length, ascii.encode(value));
      field(0, entry.key);
      field(100, '0000600\u0000');
      field(108, '0000000\u0000');
      field(116, '0000000\u0000');
      field(124, '${payload.length.toRadixString(8).padLeft(11, '0')}\u0000');
      field(136, '00000000000\u0000');
      field(148, '        ');
      field(156, '0');
      field(257, 'ustar\u0000');
      field(263, '00');
      final checksum = header.fold<int>(0, (sum, byte) => sum + byte);
      field(148, '${checksum.toRadixString(8).padLeft(6, '0')}\u0000 ');
      tar
        ..add(header)
        ..add(payload)
        ..add(Uint8List((512 - payload.length % 512) % 512));
    }
    tar.add(Uint8List(1024));
    return Uint8List.fromList(gzip.encode(tar.takeBytes()));
  }

  /// Disable stops collection immediately and purges queue/disk before
  /// returning.
  Future<void> setEnabled({required bool allowed}) {
    if (_closed) throw StateError('Telemetry store closed');
    final generation = ++_consentGeneration;
    // Every change suspends collection until durable consent is established.
    _enabled = false;
    if (!allowed) purge();
    final operation = _consentTail.then((_) async {
      if (allowed && _purgePending) {
        purge();
        if (_purgePending) {
          throw StateError('Telemetry purge incomplete; collection disabled');
        }
      }
      await consent.write(allowed: allowed && !doNotTrack);
      if (!_closed && generation == _consentGeneration) {
        _enabled = allowed && !doNotTrack;
      }
    });
    // A failed persistence never re-enables collection or poisons later
    // changes.
    _consentTail = operation.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return operation;
  }

  @override
  void purge() {
    _pending.clear();
    if (_closed) return;
    try {
      _db.execute('DELETE FROM obs_event WHERE org_id=?', [orgId]);
      _purgePending = false;
    } on Object {
      _purgePending = true;
      /* A disposable-store failure never changes audit/business state. */
    }
  }

  /// Stops disposable collection and releases the dedicated engine.
  void close() {
    if (_closed) return;
    flush();
    _closed = true;
    _pending.clear();
    _db.close();
  }
}
