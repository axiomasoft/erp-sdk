import 'package:axioma_plugins/src/activation/activation_store.dart';
import 'package:axioma_plugins/src/activation/entitlement_gate.dart';
import 'package:axioma_plugins/src/contributions/dispatcher.dart';
import 'package:axioma_plugins/src/manifest/compat_gate.dart';
import 'package:axioma_plugins/src/manifest/manifest_loader.dart';
import 'package:axioma_plugins/src/registry/compiled_registry.dart';
import 'package:axioma_plugins/src/security/kill_switch.dart';

/// Observable org-local activation outcome.
enum PluginStatus {
  /// All contributions are installed.
  active,

  /// Incompatible or disabled for the organization; host startup continues.
  disabled,
}

/// Module status and actionable disable reason.
final class RegisteredPlugin {
  const RegisteredPlugin._(this.key, this.status, this.reason, this.manifest);

  /// Module namespace.
  final String key;

  /// Effective org-local state.
  final PluginStatus status;

  /// Null for an active plugin.
  final String? reason;

  /// Null when the unsupported manifest lane prevents schema interpretation.
  final PluginManifest? manifest;
}

/// Injectable org-scoped registry. Each instance owns isolated contribution
/// ports.
final class PluginRegistry {
  /// [dispatcher] must refer to this org's catalogs, never another org's
  /// registry.
  PluginRegistry({
    required this.orgId,
    required this.activationStore,
    required this.compatGate,
    required this.dispatcher,
    this.entitlementGate = const EntitlementGate(),
    this.killSwitch,
  }) {
    killSwitch?.addUnloadHook(unload);
  }

  /// Organization whose durable activation flags are consulted on every load.
  final String orgId;

  /// Durable activation source, supplied by data.
  final ActivationStore activationStore;

  /// Host compatibility lanes.
  final CompatGate compatGate;

  /// Host-owned contribution catalogs.
  final ContributionDispatcher dispatcher;

  /// v1 enabled flag gate.
  final EntitlementGate entitlementGate;

  /// Optional atomic 4-barrier kill-switch coordinator.
  final KillSwitchCoordinator? killSwitch;
  final Map<String, RegisteredPlugin> _plugins = {};
  final Map<String, Object> _owners = {};
  Future<void> _tail = Future.value();

  /// Immutable snapshot of loaded and disabled modules.
  List<RegisteredPlugin> get plugins => List.unmodifiable(_plugins.values);

  /// Loads once. Duplicate IDs are programmer errors, including disabled
  /// modules.
  Future<RegisteredPlugin> load(CompiledPlugin plugin) => _serial(() async {
    final key = plugin.manifest['plugin_key'];
    if (key is! String || !RegExp(r'^plg_[a-z][a-z0-9_]*$').hasMatch(key)) {
      throw const FormatException('Invalid plugin_key');
    }
    if (_plugins.containsKey(key) || _owners.containsKey(key)) {
      throw StateError('Plugin already loaded: $key');
    }
    // Inspect only the envelope before attempting a future manifest schema.
    final lane = plugin.manifest['manifestVersion'];
    if (lane is! int || lane < 1) {
      throw const FormatException('Invalid manifestVersion');
    }
    if (lane != compatGate.manifestVersion) {
      return _plugins[key] = RegisteredPlugin._(
        key,
        PluginStatus.disabled,
        'manifest_lane',
        null,
      );
    }
    if (killSwitch?.snapshot.isKilled(key) ?? false) {
      return _plugins[key] = RegisteredPlugin._(
        key,
        PluginStatus.disabled,
        'security_kill_switch',
        null,
      );
    }
    final manifest = ManifestLoader().load(plugin.manifest);
    var reason = compatGate.disabledReason(manifest);
    if (reason == null &&
        !entitlementGate.allows(
          await activationStore.read(pluginKey: key, orgId: orgId),
        )) {
      reason = 'activation_disabled';
    }
    if (reason != null) {
      return _plugins[key] = RegisteredPlugin._(
        key,
        PluginStatus.disabled,
        reason,
        manifest,
      );
    }
    final owner = Object();
    _owners[key] = owner;
    try {
      dispatcher.activate(manifest, plugin.handlers, owner: owner);
    } catch (_) {
      if (!dispatcher.owns(owner)) _owners.remove(key);
      rethrow;
    }
    return _plugins[key] = RegisteredPlugin._(
      key,
      PluginStatus.active,
      null,
      manifest,
    );
  });

  /// Removes subscriptions, commands, routes, tools and every other
  /// contribution.
  Future<void> unload(String key) => _serial(() async {
    final owner = _owners[key];
    if (owner != null) dispatcher.deactivate(owner);
    _owners.remove(key);
    _plugins.remove(key);
  });

  /// Re-reads durable flags after a host receives an activation change.
  /// Security revoke additionally requires host process/worker shutdown; this
  /// removes SDK contributions and never deletes module data or loads code.
  /// Re-enabling requires an explicit unload/load on an approved image.
  Future<void> refreshActivation() => _serial(() async {
    for (final entry in _plugins.entries.toList()) {
      if (entry.value.status != PluginStatus.active) continue;
      final state = await activationStore.read(
        pluginKey: entry.key,
        orgId: orgId,
      );
      if (entitlementGate.allows(state)) continue;
      // Mark denied before cleanup. A failing target keeps ownership for retry.
      _plugins[entry.key] = RegisteredPlugin._(
        entry.key,
        PluginStatus.disabled,
        'activation_disabled',
        entry.value.manifest,
      );
      final owner = _owners[entry.key];
      if (owner != null) {
        dispatcher.deactivate(owner);
        _owners.remove(entry.key);
      }
    }
    // Retry incomplete cleanup from a previous flag refresh.
    for (final entry in _owners.entries.toList()) {
      if (_plugins[entry.key]?.status != PluginStatus.disabled) continue;
      dispatcher.deactivate(entry.value);
      _owners.remove(entry.key);
    }
  });

  /// Consumes the build-time catalog without disabling host startup for bad
  /// lanes.
  Future<List<RegisteredPlugin>> loadCompiled(CompiledRegistry registry) async {
    final sorted = registry.plugins.toList()
      ..sort(
        (a, b) => (a.manifest['plugin_key']! as String).compareTo(
          b.manifest['plugin_key']! as String,
        ),
      );
    return [for (final plugin in sorted) await load(plugin)];
  }

  Future<T> _serial<T>(Future<T> Function() action) {
    final result = _tail.then((_) => action());
    _tail = result.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return result;
  }
}
