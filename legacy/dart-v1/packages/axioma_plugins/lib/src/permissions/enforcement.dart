import 'package:axioma_contracts/axioma_contracts.dart';
import 'package:axioma_core/axioma_core.dart';
import 'package:axioma_plugins/src/manifest/manifest_loader.dart';

/// Operation planes declared by document 03's permission manifest.
enum PluginCapability {
  /// Access to a module-owned entity.
  entity,

  /// Read a named external entity.
  read,

  /// Invoke the core command write path.
  command,

  /// Subscribe to an event.
  subscribe,

  /// Publish an event.
  emit,

  /// Expose a declared MCP tool.
  tool,

  /// Connect to an exact allowed domain.
  network,

  /// Ability attached to a contributed command or menu item.
  ability,
}

/// Rejects every capability absent from the immutable manifest.
final class PermissionEnforcement {
  /// Captures permission declarations at manifest loading time.
  PermissionEnforcement(this.manifest);

  /// Validated immutable declaration.
  final PluginManifest manifest;

  /// Abilities derive from declared command/menu permissions, not invented
  /// fields.
  ManifestPermissions get abilities => ManifestPermissions.fromAbilities({
    for (final kind in ['commands', 'menu'])
      for (final item
          in manifest.contributes[kind] as List<Object?>? ?? const [])
        (item! as Map<String, Object?>)['permission']! as String,
  });

  /// Returns the shared permission diagnostic for an undeclared operation.
  Result<void> require(PluginCapability capability, String key) =>
      allows(capability, key)
      ? const Result.ok(null)
      : Result.failure(
          PermissionFailure(
            message: 'Plugin did not declare this capability',
            action: key,
            details: {'plugin': manifest.key, 'capability': capability.name},
          ),
        );

  /// Exact membership: permission patterns never broaden runtime authority.
  bool allows(PluginCapability capability, String key) {
    if (capability == PluginCapability.ability) return abilities.allows(key);
    final permissions = manifest.permissions;
    final Object? values;
    switch (capability) {
      case PluginCapability.entity:
        values = permissions['entities'];
      case PluginCapability.read:
        values = permissions['reads'];
      case PluginCapability.command:
        values = permissions['writes_via_commands'];
      case PluginCapability.tool:
        values = permissions['tools'];
      case PluginCapability.subscribe:
        values = (permissions['events'] as Map<String, Object?>?)?['subscribe'];
      case PluginCapability.emit:
        values = (permissions['events'] as Map<String, Object?>?)?['emit'];
      case PluginCapability.network:
        values =
            (permissions['network']
                as Map<String, Object?>?)?['allowedDomains'];
      case PluginCapability.ability:
        return false;
    }
    return values is List<Object?> && values.contains(key);
  }
}
