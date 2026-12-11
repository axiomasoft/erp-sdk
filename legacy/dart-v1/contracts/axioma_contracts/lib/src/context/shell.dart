/// Deployment capabilities and organization entitlements, independent of
/// network.
final class ShellCapabilities {
  /// Products supply the structural axis and organization entitlement set.
  ShellCapabilities({
    this.multiOrg = false,
    this.remoteSync = false,
    this.instanceAdmin = false,
    this.offlineNative = true,
    this.licenseKind = 'offlineLease',
    Iterable<String> entitlements = const [],
  }) : entitlements = Set.unmodifiable(entitlements);

  /// Multiple selectable organizations.
  final bool multiOrg;

  /// Remote synchronization is available.
  final bool remoteSync;

  /// Instance administration belongs to this host.
  final bool instanceAdmin;

  /// Native offline operation.
  final bool offlineNative;

  /// License presentation, without exposing deployment topology.
  final String licenseKind;

  /// Organization plan axis, separate from structural capabilities.
  final Set<String> entitlements;

  /// Closed structural names plus explicit entitlement keys.
  bool allows(String name) => switch (name) {
    'multiOrg' => multiOrg,
    'remoteSync' => remoteSync,
    'instanceAdmin' => instanceAdmin,
    'offlineNative' => offlineNative,
    _ => entitlements.contains(name),
  };
}

/// Frequently changing connectivity and content state, separate from
/// capabilities.
final class ShellRuntimeState {
  /// Creates a validated runtime snapshot.
  ShellRuntimeState({
    required this.connected,
    this.syncBacklog = 0,
    this.contentStaleness = Duration.zero,
  }) {
    if (syncBacklog < 0 || contentStaleness < Duration.zero) {
      throw ArgumentError('Negative runtime state');
    }
  }

  /// Current connectivity.
  final bool connected;

  /// Pending synchronization work.
  final int syncBacklog;

  /// Age beyond the expected content freshness.
  final Duration contentStaleness;
}
