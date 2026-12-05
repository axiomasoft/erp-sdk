/// Snapshot of a tenant's durable epoch fence and kill-switch state for a
/// module.
final class PluginEpochRecord {
  /// Creates an immutable module epoch state record.
  const PluginEpochRecord({
    required this.orgId,
    required this.moduleId,
    required this.epoch,
    required this.killSwitched,
    this.reason,
  });

  /// Active tenant identifier.
  final String orgId;

  /// Canonical plugin/module identifier.
  final String moduleId;

  /// Strictly monotonic fence generation (`>= 0`).
  final int epoch;

  /// True when an administrative or security kill switch latched this module.
  final bool killSwitched;

  /// Optional non-sensitive revocation reason tag.
  final String? reason;
}

/// Durable storage port for `plg_module_epoch` fencing and job parking.
abstract interface class PluginEpochPort {
  /// Reads current durable fence state for `(orgId, moduleId)`.
  Future<PluginEpochRecord> readEpoch({
    required String orgId,
    required String moduleId,
  });

  /// Atomically increments epoch and optionally marks kill-switch state.
  Future<PluginEpochRecord> bumpEpoch({
    required String orgId,
    required String moduleId,
    bool killSwitched = false,
    String? reason,
  });

  /// Moves pending background jobs for [moduleId] into [parkState] without
  /// incrementing `attempt_count`. Returns count of parked jobs.
  Future<int> parkJobs({
    required String orgId,
    required String moduleId,
    required String parkState,
  });
}

/// Fast synchronous edge gate blocking kill-switched plugins/tools without
/// coupling host packages to `axioma_plugins`.
abstract interface class KillSwitchGatePort {
  /// Throws when [mcpToolName] or its owning module is currently kill-switched.
  void assertMcpToolAllowed(String mcpToolName);

  /// Returns `true` when [moduleKey] has an active kill-switch entry.
  bool isModuleKilled(String moduleKey);
}
