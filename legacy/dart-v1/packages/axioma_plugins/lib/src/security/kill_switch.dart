import 'package:axioma_contracts/axioma_contracts.dart';
import 'package:axioma_core/axioma_core.dart';
import 'package:meta/meta.dart';

/// Revocation severity mode controlling job parking status.
enum KillSwitchMode {
  /// Confirmed security revocation -> jobs transition to
  /// `PARKED_BY_KILL_SWITCH`.
  revoked('PARKED_BY_KILL_SWITCH'),

  /// Suspected compromise / metadata doubt -> jobs transition to `PARKED_IN_DOUBT`.
  inDoubt('PARKED_IN_DOUBT');

  const KillSwitchMode(this.parkState);

  /// Durable queue park state (`attempt_count` is never incremented).
  final String parkState;
}

/// Immutable kill-switch entry inside a swapped [KillSwitchSnapshot].
@immutable
final class KillSwitchEntry {
  /// Creates an entry fencing [moduleKey] at [epoch].
  const KillSwitchEntry({
    required this.moduleKey,
    required this.epoch,
    required this.mode,
    required this.revokedAtEpochMs,
    this.reason,
  });

  /// Canonical plugin/module identifier (e.g. `plg_vendor_mod` or `com.acme.mod`).
  final String moduleKey;

  /// Monotonic `plg_module_epoch` counter.
  final int epoch;

  /// Parking mode (`revoked` vs `inDoubt`).
  final KillSwitchMode mode;

  /// UTC millisecond timestamp when activated.
  final int revokedAtEpochMs;

  /// Non-sensitive reason tag.
  final String? reason;
}

/// Exception thrown at Barrier 2 (MCP), Barrier 3 (CommandBus/PDP/DB epoch),
/// or Barrier 4 (worker interrupt) when an active kill switch blocks execution.
final class KillSwitchTriggeredException implements Exception {
  /// Creates a fail-closed kill-switch cutoff exception.
  const KillSwitchTriggeredException({
    required this.moduleKey,
    required this.barrier,
    required this.parkState,
    this.errorCode = 'PluginIncompatible',
    this.retryable = false,
    this.reason,
  });

  /// Triggered module key.
  final String moduleKey;

  /// Enforcing barrier identifier (`http`, `mcp`, `command_epoch`, `worker`).
  final String barrier;

  /// Durable parking status applied to queued work.
  final String parkState;

  /// Standard public error code (`PluginIncompatible`).
  final String errorCode;

  /// Always `false` so clients stop retrying terminated module endpoints.
  final bool retryable;

  /// Optional reason tag.
  final String? reason;

  @override
  String toString() =>
      'KillSwitchTriggeredException($moduleKey barrier=$barrier '
      'code=$errorCode retryable=$retryable park=$parkState)';
}

/// Result returned synchronously by Barrier 1 (HTTP edge) checks.
@immutable
final class HttpKillSwitchResult {
  /// Permitted request.
  const HttpKillSwitchResult.allow()
    : allowed = true,
      statusCode = 200,
      errorCode = null,
      retryable = true,
      body = const {},
      _blockedModule = null,
      _reason = null;

  /// Blocked HTTP edge response (`503`, `PluginIncompatible`,
  /// `retryable: false`).
  const HttpKillSwitchResult.blocked(String moduleKey, String? reason)
    : allowed = false,
      statusCode = 503,
      errorCode = 'PluginIncompatible',
      retryable = false,
      body = const {
        'error': 'PluginIncompatible',
        'retryable': false,
      },
      _blockedModule = moduleKey,
      _reason = reason;

  final String? _blockedModule;
  final String? _reason;

  /// True when module is active and permitted.
  final bool allowed;

  /// HTTP status code (`200` when allowed, `503` when kill-switched).
  final int statusCode;

  /// `PluginIncompatible` when blocked, else `null`.
  final String? errorCode;

  /// `false` on kill-switch cutoff so edge proxies do not retry.
  final bool retryable;

  /// Response JSON payload
  /// (`{'error': 'PluginIncompatible', 'retryable': false}`).
  final Map<String, Object?> body;

  /// Module key blocked (when [allowed] is `false`).
  String? get blockedModule => _blockedModule;

  /// Optional revocation reason.
  String? get reason => _reason;
}

/// Active worker / WASM isolate handle interrupted immediately by Barrier 4.
// ignore: one_member_abstracts
abstract interface class KillSwitchWorkerHandle {
  /// Synchronously aborts or interrupts in-flight module execution.
  void interrupt(String reason);
}

/// Lock-free O(1) immutable read snapshot shared across all 4 enforcement
/// barriers (`HTTP`, `MCP`, `CommandBus/PDP/plg_module_epoch`, `WASM/worker`).
@immutable
final class KillSwitchSnapshot implements KillSwitchGatePort {
  /// Creates an immutable kill-switch snapshot at [generation].
  KillSwitchSnapshot({
    required this.generation,
    Map<String, KillSwitchEntry> entries = const {},
  }) : entries = Map.unmodifiable(entries);

  /// Empty initial snapshot.
  factory KillSwitchSnapshot.empty() => KillSwitchSnapshot(generation: 0);

  /// Monotonic global snapshot generation.
  final int generation;

  /// Active kill-switched entries keyed by `moduleKey`.
  final Map<String, KillSwitchEntry> entries;

  @override
  bool isModuleKilled(String moduleKey) => isKilled(moduleKey);

  /// O(1) check whether [moduleKey] is currently kill-switched.
  bool isKilled(String moduleKey) => entries.containsKey(moduleKey);

  /// Extracts plugin module key (`plg_<vendor>_<module>`) or returns input if
  /// formatted directly, mapping MCP `plg_<vendor>__<module>__<action>`.
  static String? extractModuleFromMcpTool(String mcpToolName) {
    if (!mcpToolName.startsWith('plg_')) return null;
    final parts = mcpToolName.split('__');
    if (parts.length >= 2) {
      return '${parts[0]}_${parts[1].replaceFirst('plg_', '')}'.startsWith(
            'plg_',
          )
          ? '${parts[0]}__${parts[1]}'
          : parts[0];
    }
    return mcpToolName;
  }

  /// Barrier 1 (HTTP edge): returns `503` (`PluginIncompatible`,
  /// `retryable: false`).
  HttpKillSwitchResult checkHttpRoute(String moduleKey) {
    final entry = entries[moduleKey];
    if (entry == null) return const HttpKillSwitchResult.allow();
    return HttpKillSwitchResult.blocked(moduleKey, entry.reason);
  }

  /// Barrier 2 (MCP edge `Mcp-Name`): rejects killed plugin tools fail-closed.
  @override
  void assertMcpToolAllowed(String mcpToolName) {
    final candidateKeys = <String>{
      mcpToolName,
      ?extractModuleFromMcpTool(mcpToolName),
    };
    if (mcpToolName.startsWith('plg_')) {
      final parts = mcpToolName.split('__');
      if (parts.length >= 2) {
        final vendorPart = parts[0].substring(4);
        candidateKeys.add('plg_${vendorPart}_${parts[1]}');
        candidateKeys.add('$vendorPart.${parts[1]}');
      }
    }
    for (final key in candidateKeys) {
      final entry = entries[key];
      if (entry != null) {
        throw KillSwitchTriggeredException(
          moduleKey: key,
          barrier: 'mcp',
          parkState: entry.mode.parkState,
          reason: entry.reason,
        );
      }
    }
  }

  /// Barrier 3 (CommandBus / PDP + `plg_module_epoch`): rejects killed modules
  /// or stale caller epoch `< entry.epoch`.
  void assertCommandAllowed(
    String moduleKey, {
    required int observedEpoch,
  }) {
    final entry = entries[moduleKey];
    if (entry != null || observedEpoch < 0) {
      throw KillSwitchTriggeredException(
        moduleKey: moduleKey,
        barrier: 'command_epoch',
        parkState: entry?.mode.parkState ?? KillSwitchMode.revoked.parkState,
        reason: entry?.reason ?? 'invalid_epoch',
      );
    }
  }

  /// Returns a new snapshot with [entry] added or updated.
  KillSwitchSnapshot withEntry(KillSwitchEntry entry) => KillSwitchSnapshot(
    generation: generation + 1,
    entries: {...entries, entry.moduleKey: entry},
  );
}

/// Callback invoked when [KillSwitchCoordinator] needs a host registry cleanup.
typedef KillSwitchRegistryUnloadHook = Future<void> Function(String moduleKey);

/// Atomic 4-barrier kill-switch coordinator backed by `plg_module_epoch`
/// ([PluginEpochPort]) and `TufVerifierPort` (zero dependency on
/// `axioma_regcontent`).
final class KillSwitchCoordinator implements KillSwitchGatePort {
  /// Creates a kill-switch coordinator for one tenant [orgId].
  KillSwitchCoordinator({
    required this.orgId,
    this.epochPort,
    KillSwitchSnapshot? initialSnapshot,
  }) : _snapshot = initialSnapshot ?? KillSwitchSnapshot.empty();

  /// Active tenant identifier.
  final String orgId;

  /// Optional durable `plg_module_epoch` storage port from `axioma_core`.
  final PluginEpochPort? epochPort;

  KillSwitchSnapshot _snapshot;
  final Map<String, List<KillSwitchWorkerHandle>> _workers = {};
  final List<KillSwitchRegistryUnloadHook> _unloadHooks = [];
  final Set<String> _durablyPersisted = {};

  /// Lock-free current atomic snapshot.
  KillSwitchSnapshot get snapshot => _snapshot;

  @override
  bool isModuleKilled(String moduleKey) => _snapshot.isKilled(moduleKey);

  @override
  void assertMcpToolAllowed(String mcpToolName) =>
      _snapshot.assertMcpToolAllowed(mcpToolName);

  /// Whether [moduleKey] completed both unload hooks and durable DB persistence
  /// (`bumpEpoch` + `parkJobs`).
  bool isDurablyPersisted(String moduleKey) =>
      _durablyPersisted.contains(moduleKey);

  /// Registers a WASM / background worker handle for Barrier 4 interruption.
  void registerWorkerHandle(String moduleKey, KillSwitchWorkerHandle handle) {
    _workers.putIfAbsent(moduleKey, () => []).add(handle);
  }

  /// Registers an internal registry cleanup callback when kill switch fires.
  void addUnloadHook(KillSwitchRegistryUnloadHook hook) {
    _unloadHooks.add(hook);
  }

  /// Atomically activates the 4-barrier kill switch in `< 5ms`:
  /// 1. Swaps immutable [KillSwitchSnapshot] in memory (HTTP + MCP + Command).
  /// 2. Interrupts active worker/WASM handles (Barrier 4).
  /// 3. Deactivates registry contributions synchronously/immediately.
  /// 4. Persists durable `plg_module_epoch` bump + parks queued jobs in
  ///    `PARKED_BY_KILL_SWITCH` / `PARKED_IN_DOUBT` without incrementing
  ///    `attempt_count`.
  Future<int> activateKillSwitch({
    required String moduleKey,
    KillSwitchMode mode = KillSwitchMode.revoked,
    String? reason,
  }) async {
    final nowMs = DateTime.now().toUtc().millisecondsSinceEpoch;
    final nextEpoch = (_snapshot.entries[moduleKey]?.epoch ?? 0) + 1;

    // 1. Atomic reference swap covers Barriers 1, 2, and 3 instantaneously.
    _snapshot = _snapshot.withEntry(
      KillSwitchEntry(
        moduleKey: moduleKey,
        epoch: nextEpoch,
        mode: mode,
        revokedAtEpochMs: nowMs,
        reason: reason,
      ),
    );

    _durablyPersisted.remove(moduleKey);

    // 2. Barrier 4: interrupt all active workers immediately.
    // Retain handles that fail to interrupt so subsequent retries can still
    // reach them, and continue interrupting remaining workers + hooks + DB.
    Object? firstWorkerError;
    StackTrace? firstWorkerStack;
    final workers = _workers[moduleKey];
    if (workers != null) {
      final snapshot = List<KillSwitchWorkerHandle>.of(workers);
      for (final worker in snapshot) {
        try {
          worker.interrupt(reason ?? mode.parkState);
          workers.remove(worker);
        } catch (err, st) {
          firstWorkerError ??= err;
          firstWorkerStack ??= st;
        }
      }
      if (workers.isEmpty) {
        _workers.remove(moduleKey);
      }
    }

    // 3. Deactivate host SDK contributions (commands/routes/tools).
    for (final hook in _unloadHooks) {
      await hook(moduleKey);
    }

    // 4. Durable plg_module_epoch bump + park queued jobs without bumping
    // attempts. Only record durable completion once workers and both DB calls
    // succeed so `syncFromTuf` can retry transient worker/unload/DB failures.
    var parked = 0;
    final port = epochPort;
    if (port != null) {
      await port.bumpEpoch(
        orgId: orgId,
        moduleId: moduleKey,
        killSwitched: true,
        reason: reason ?? mode.parkState,
      );
      parked = await port.parkJobs(
        orgId: orgId,
        moduleId: moduleKey,
        parkState: mode.parkState,
      );
    }
    if (firstWorkerError != null) {
      Error.throwWithStackTrace(firstWorkerError, firstWorkerStack!);
    }
    _durablyPersisted.add(moduleKey);
    return parked;
  }

  /// Synchronizes security revocations published via [TufVerifierPort]
  /// (`axioma_core`) without importing `axioma_regcontent`.
  ///
  /// Retries modules whose in-memory snapshot was set earlier if registry unload
  /// hooks or durable `PluginEpochPort` writes had previously failed.
  Future<Set<String>> syncFromTuf(
    TufVerifierPort verifier, {
    required String channel,
  }) async {
    final result = await verifier.listSecurityRevokedTargets(channel: channel);
    final revoked = switch (result) {
      Ok(:final value) => value,
      Err() => throw StateError('Failed to read TUF security revocations'),
    };
    final newlyKilled = <String>{};
    for (final moduleKey in revoked) {
      if (!_snapshot.isKilled(moduleKey) ||
          !_durablyPersisted.contains(moduleKey)) {
        await activateKillSwitch(
          moduleKey: moduleKey,
          reason: 'tuf_security_revoke',
        );
        newlyKilled.add(moduleKey);
      }
    }
    return Set.unmodifiable(newlyKilled);
  }
}
