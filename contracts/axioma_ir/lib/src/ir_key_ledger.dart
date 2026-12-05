import 'dart:convert';

import 'package:meta/meta.dart';

/// Canonical IR node kinds tracked in [IrKeyLedger] (`axioma.ir.keys.v2`).
enum IrKind {
  /// Reference catalog node.
  catalog('catalog'),

  /// Transactional document node.
  document('document'),

  /// Document tabular line collection node.
  lineCollection('line_collection'),

  /// Schema field inside a catalog, document, line collection, or register.
  field('field'),

  /// Declarative accounting posting rule inside a document.
  postingRule('posting_rule'),

  /// Accumulation register (balances/turnovers).
  accumulationRegister('accumulation_register'),

  /// Information register (periodic or non-periodic).
  infoRegister('info_register'),

  /// Calculation register.
  calculationRegister('calculation_register'),

  /// Analytical report node.
  report('report'),

  /// Authorization role / persona ability set.
  role('role'),

  /// UI page definition.
  page('page'),

  /// Multi-step compensating scenario specification.
  scenario('scenario'),

  /// Sandboxed pro-code hook contributor (`module_hooks.wasm`).
  hook('hook');

  const IrKind(this.wireValue);

  /// Wire string stored in `axioma.ir.keys.v2`.
  final String wireValue;

  /// Parses [IrKind] from its wire representation.
  static IrKind fromWire(String raw) {
    for (final kind in values) {
      if (kind.wireValue == raw) return kind;
    }
    throw FormatException('Unknown IR kind: $raw');
  }
}

/// Bundle-wide physical storage posture (`axioma-ir-v2.schema.json`).
enum StorageTier {
  /// Zero-DDL CST storage (default safe mode).
  zeroDdlCst('zero_ddl_cst'),

  /// Online expand/dual-write table promotion in progress.
  dualWritePromoting('dual_write_promoting'),

  /// Promoted physical plugin tables (`plg_<short>_<uid8>`).
  pluginPhysical('plugin_physical');

  const StorageTier(this.wireValue);

  /// Wire identifier matching `axioma-ir-v2.schema.json`.
  final String wireValue;

  /// Parses [StorageTier] from its wire string.
  static StorageTier fromWire(String raw) {
    for (final tier in values) {
      if (tier.wireValue == raw) return tier;
    }
    throw FormatException('Unknown storageTier: $raw');
  }
}

/// Lifecycle state of an [IrKeyEntry] inside [IrKeyLedger].
enum IrKeyState {
  /// Active live schema element.
  active('active'),

  /// Undergoing zero-downtime dual-write promotion to a physical table.
  dualWritePromoting('dual_write_promoting'),

  /// Deprecated read-only element retained for backward queries.
  deprecatedReadonly('deprecated_readonly'),

  /// Permanently retired element reserving `(parentUid, symbol)` against reuse.
  retiredTombstone('retired_tombstone');

  const IrKeyState(this.wireValue);

  /// Wire identifier matching `axioma-ir-v2.schema.json`.
  final String wireValue;

  /// Parses [IrKeyState] from wire string.
  static IrKeyState fromWire(String raw) {
    for (final state in values) {
      if (state.wireValue == raw) return state;
    }
    throw FormatException('Unknown IrKeyState: $raw');
  }
}

/// Physical promotion phase for an [IrKeyEntry].
enum IrPromotionPhase {
  /// Phase 1: expand physical table and enable dual-write.
  phase1ExpandDualWrite('phase1_expand_dual_write'),

  /// Phase 2: historical backfill verified equal to CST.
  phase2BackfillVerified('phase2_backfill_verified'),

  /// Phase 3: physical read/write cutover complete.
  phase3CutoverComplete('phase3_cutover_complete');

  const IrPromotionPhase(this.wireValue);

  /// Wire identifier matching `axioma-ir-v2.schema.json`.
  final String wireValue;

  /// Parses [IrPromotionPhase] from wire string.
  static IrPromotionPhase fromWire(String raw) {
    for (final phase in values) {
      if (phase.wireValue == raw) return phase;
    }
    throw FormatException('Unknown IrPromotionPhase: $raw');
  }
}

/// Strict lowercase RFC 9562 UUIDv7 pattern mandated by
/// `axioma-ir-v2.schema.json`.
final RegExp irUuidV7Pattern = RegExp(
  r'^[0-9a-f]{8}-[0-9a-f]{4}-7[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
);

/// Pattern for promoted physical PostgreSQL identifiers (`<= 63` ASCII bytes).
final RegExp irPhysicalTablePattern = RegExp(
  r'^plg_[a-z0-9_]{1,46}_[0-9a-f]{8}$',
);

/// Pattern for [IrKeyEntry.symbol] identifiers.
final RegExp irSymbolPattern = RegExp(r'^[A-Za-z][A-Za-z0-9_]{0,63}$');

/// Physical table promotion metadata attached to an [IrKeyEntry].
@immutable
final class IrPromotionSpec {
  /// Creates validated physical table promotion metadata.
  IrPromotionSpec({
    required this.phase,
    required this.physicalTableName,
  }) {
    if (utf8.encode(physicalTableName).length > 63 ||
        !irPhysicalTablePattern.hasMatch(physicalTableName)) {
      throw FormatException(
        'physicalTableName must match plg_<short>_<uid8> and <= 63 bytes: '
        '$physicalTableName',
      );
    }
  }

  /// Restores [IrPromotionSpec] from JSON.
  factory IrPromotionSpec.fromJson(Map<String, Object?> json) =>
      IrPromotionSpec(
        phase: IrPromotionPhase.fromWire(json['phase']! as String),
        physicalTableName: json['physicalTableName']! as String,
      );

  /// Current promotion phase.
  final IrPromotionPhase phase;

  /// Deterministic `<= 63` byte physical PostgreSQL identifier.
  final String physicalTableName;

  /// Serializes to JSON matching `axioma-ir-v2.schema.json`.
  Map<String, Object?> toJson() => {
    'phase': phase.wireValue,
    'physicalTableName': physicalTableName,
  };
}

/// Single entry inside an [IrKeyLedger] (`axioma.ir.keys.v2`).
@immutable
final class IrKeyEntry {
  /// Creates and validates an immutable key ledger entry.
  IrKeyEntry({
    required this.irUid,
    required this.kind,
    required this.symbol,
    this.parentUid,
    this.state = IrKeyState.active,
    this.promotion,
  }) {
    if (!irUuidV7Pattern.hasMatch(irUid)) {
      throw FormatException('Invalid UUIDv7 irUid in IrKeyLedger: $irUid');
    }
    if (!irSymbolPattern.hasMatch(symbol)) {
      throw FormatException('Invalid symbol in IrKeyLedger: $symbol');
    }
    if (parentUid != null && !irUuidV7Pattern.hasMatch(parentUid!)) {
      throw FormatException('Invalid parentUid UUIDv7: $parentUid');
    }
  }

  /// Restores an entry from decoded JSON (`irUid` supplied from enclosing map key).
  factory IrKeyEntry.fromJson(String irUid, Map<String, Object?> json) =>
      IrKeyEntry(
        irUid: irUid,
        kind: IrKind.fromWire(json['kind']! as String),
        symbol: json['symbol']! as String,
        parentUid: json['parentUid'] as String?,
        state: IrKeyState.fromWire(json['state']! as String),
        promotion: json['promotion'] is Map<String, Object?>
            ? IrPromotionSpec.fromJson(
                json['promotion']! as Map<String, Object?>,
              )
            : null,
      );

  /// Stable node UUIDv7.
  final String irUid;

  /// Immutable node kind bound permanently to [irUid].
  final IrKind kind;

  /// Developer-facing symbolic name within [parentUid] scope.
  final String symbol;

  /// Optional parent node UUIDv7 (or `null` for top-level entries).
  final String? parentUid;

  /// Lifecycle state (`active`, `dual_write_promoting`, `deprecated_readonly`,
  /// `retired_tombstone`).
  final IrKeyState state;

  /// Optional physical table promotion descriptor.
  final IrPromotionSpec? promotion;

  /// Returns a copy with updated mutable metadata while preserving [irUid]
  /// and [kind].
  IrKeyEntry copyWith({
    String? symbol,
    String? parentUid,
    bool clearParentUid = false,
    IrKeyState? state,
    IrPromotionSpec? promotion,
    bool clearPromotion = false,
  }) => IrKeyEntry(
    irUid: irUid,
    kind: kind,
    symbol: symbol ?? this.symbol,
    parentUid: clearParentUid ? null : (parentUid ?? this.parentUid),
    state: state ?? this.state,
    promotion: clearPromotion ? null : (promotion ?? this.promotion),
  );

  /// Serializes this entry to JSON matching `axioma-ir-v2.schema.json`.
  Map<String, Object?> toJson() => {
    'kind': kind.wireValue,
    'symbol': symbol,
    'parentUid': parentUid,
    'state': state.wireValue,
    if (promotion != null) 'promotion': promotion!.toJson(),
  };
}

/// Error thrown when an operation attempts an illegal key ledger mutation.
final class IrKeyLedgerException implements Exception {
  /// Creates a ledger exception with a descriptive reason.
  const IrKeyLedgerException(this.message);

  /// Failure description.
  final String message;

  @override
  String toString() => 'IrKeyLedgerException: $message';
}

/// Ledger mapping stable UUIDv7 identifiers to bounded symbols and physical
/// PostgreSQL table names (`axioma.ir.keys.v2`).
@immutable
final class IrKeyLedger {
  /// Creates an [IrKeyLedger] after validating unique UUIDv7s, immutable kinds,
  /// non-reused retired `(parentUid, symbol)` pairs, and physical table names.
  IrKeyLedger({
    required Map<String, IrKeyEntry> entries,
    this.schema = currentSchema,
  }) : entries = Map.unmodifiable(_validateEntries(entries)) {
    if (schema != currentSchema) {
      throw FormatException('Unsupported ledger schema: $schema');
    }
  }

  /// Creates an empty ledger.
  factory IrKeyLedger.empty() => IrKeyLedger(entries: const {});

  /// Restores a ledger from decoded JSON matching `axioma-ir-v2.schema.json`.
  factory IrKeyLedger.fromJson(Map<String, Object?> json) {
    final schema = json['schema'] as String? ?? '';
    final rawEntries = json['entries'] as Map<String, Object?>? ?? const {};
    final parsed = <String, IrKeyEntry>{};
    for (final item in rawEntries.entries) {
      parsed[item.key] = IrKeyEntry.fromJson(
        item.key,
        item.value! as Map<String, Object?>,
      );
    }
    return IrKeyLedger(schema: schema, entries: parsed);
  }

  /// Canonical schema constant (`axioma.ir.keys.v2`).
  static const String currentSchema = 'axioma.ir.keys.v2';

  /// Schema format identifier (`axioma.ir.keys.v2`).
  final String schema;

  /// Unmodifiable UUIDv7 -> [IrKeyEntry] mapping.
  final Map<String, IrKeyEntry> entries;

  static Map<String, IrKeyEntry> _validateEntries(
    Map<String, IrKeyEntry> raw,
  ) {
    final seenSymbolsByParent = <String, String>{};
    final seenPhysicalTables = <String>{};
    final copy = <String, IrKeyEntry>{};
    for (final item in raw.entries) {
      if (item.key != item.value.irUid) {
        throw const IrKeyLedgerException(
          'Entry map key must equal entry.irUid',
        );
      }
      final scopeKey =
          '${item.value.parentUid ?? ''}\x1f${item.value.symbol}';
      final prevUid = seenSymbolsByParent[scopeKey];
      if (prevUid != null && prevUid != item.key) {
        throw IrKeyLedgerException(
          'Symbol "${item.value.symbol}" under parent '
          '${item.value.parentUid} already claimed or tombstoned by $prevUid',
        );
      }
      seenSymbolsByParent[scopeKey] = item.key;

      final physicalName = item.value.promotion?.physicalTableName;
      if (physicalName != null && !seenPhysicalTables.add(physicalName)) {
        throw IrKeyLedgerException(
          'Duplicate physicalTableName: $physicalName',
        );
      }
      copy[item.key] = item.value;
    }
    return copy;
  }

  /// Derives a deterministic `<= 63`-byte PostgreSQL identifier
  /// `plg_<moduleShort>_<uid8>` from a canonical UUIDv7 [irUid].
  static String formatPhysicalTableName({
    required String moduleShort,
    required String irUid,
  }) {
    if (!RegExp(r'^[a-z][a-z0-9_]*$').hasMatch(moduleShort)) {
      throw FormatException('Invalid moduleShort: $moduleShort');
    }
    if (!irUuidV7Pattern.hasMatch(irUid)) {
      throw FormatException('Invalid UUIDv7 irUid: $irUid');
    }
    final uid8 = irUid.substring(irUid.length - 8);
    final name = 'plg_${moduleShort}_$uid8';
    if (utf8.encode(name).length > 63 ||
        !irPhysicalTablePattern.hasMatch(name)) {
      throw IrKeyLedgerException(
        'Physical table name exceeds PostgreSQL 63-byte NAMEDATALEN limit or '
        'pattern: $name',
      );
    }
    return name;
  }

  /// Registers a new node or updates `symbol`/`state`/`promotion` of an
  /// existing [irUid].
  ///
  /// Throws [IrKeyLedgerException] when:
  /// - [kind] differs from the existing immutable kind of [irUid]
  /// - attempting to modify or revive a `retired_tombstone` [irUid]
  /// - another live OR `retired_tombstone` entry already claims
  ///   `(parentUid, symbol)`.
  IrKeyLedger upsert({
    required String irUid,
    required IrKind kind,
    required String symbol,
    String? parentUid,
    IrKeyState state = IrKeyState.active,
    IrPromotionSpec? promotion,
  }) {
    final existing = entries[irUid];
    if (existing != null) {
      if (existing.kind != kind) {
        throw IrKeyLedgerException(
          'Immutable IR kind mismatch for $irUid: '
          'existing=${existing.kind.wireValue}, requested=${kind.wireValue}',
        );
      }
      if (existing.state == IrKeyState.retiredTombstone) {
        throw IrKeyLedgerException(
          'Cannot mutate retired_tombstone IR entry: $irUid',
        );
      }
      final updated = existing.copyWith(
        symbol: symbol,
        parentUid: parentUid,
        clearParentUid: parentUid == null,
        state: state,
        promotion: promotion ?? existing.promotion,
      );
      return IrKeyLedger(entries: {...entries, irUid: updated});
    }
    for (final other in entries.values) {
      if (other.parentUid == parentUid && other.symbol == symbol) {
        throw IrKeyLedgerException(
          'Cannot register $irUid with symbol "$symbol" under parent '
          '$parentUid: reserved by ${other.state.wireValue} entry ${other.irUid}',
        );
      }
    }
    final created = IrKeyEntry(
      irUid: irUid,
      kind: kind,
      symbol: symbol,
      parentUid: parentUid,
      state: state,
      promotion: promotion,
    );
    return IrKeyLedger(entries: {...entries, irUid: created});
  }

  /// Marks an existing [irUid] as `retired_tombstone`, permanently reserving
  /// its `(parentUid, symbol)` against future reuse.
  IrKeyLedger retire(String irUid) {
    final existing = entries[irUid];
    if (existing == null) {
      throw IrKeyLedgerException('Unknown IR entry to retire: $irUid');
    }
    if (existing.state == IrKeyState.retiredTombstone) {
      return this;
    }
    return IrKeyLedger(
      entries: {
        ...entries,
        irUid: existing.copyWith(state: IrKeyState.retiredTombstone),
      },
    );
  }

  /// Serializes this ledger to canonical JSON matching
  /// `axioma-ir-v2.schema.json`.
  Map<String, Object?> toJson() => {
    'schema': schema,
    'entries': {
      for (final key in entries.keys.toList()..sort())
        key: entries[key]!.toJson(),
    },
  };
}
