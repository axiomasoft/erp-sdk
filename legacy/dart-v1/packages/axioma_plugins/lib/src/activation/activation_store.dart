/// Durable ext_plugin and ext_plugin_org read port, implemented by data.
// ignore: one_member_abstracts
abstract base class ActivationStore {
  /// Reads both global installation and the selected organization's flag.
  Future<PluginActivation> read({
    required String pluginKey,
    required String orgId,
  });
}

/// Snapshot of the two durable activation flags; missing rows mean disabled.
final class PluginActivation {
  /// Creates the effective activation snapshot.
  const PluginActivation({required this.installed, required this.enabled});

  /// ext_plugin installation is enabled.
  final bool installed;

  /// ext_plugin_org enables this module for the selected organization.
  final bool enabled;
}
