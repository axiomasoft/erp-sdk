import 'package:axioma_contracts/axioma_contracts.dart';
import 'package:axioma_module_api/src/module_manifest.dart';

/// Compile-time module lifecycle; hosts never download code through this API.
abstract base class AxiomaPlugin {
  /// Creates a compiled plugin.
  const AxiomaPlugin();

  /// Normatively parsed, immutable declarations.
  PluginManifest get manifest;

  /// Registers only declared contributions through the host context.
  Future<void> register(AxiomaContext context);

  /// Removes owned registrations and listeners; never deletes tenant data.
  Future<void> unload(AxiomaContext context) async {}
}

/// Associates a validated declaration with its compiled, host-owned handler.
final class ModuleBinding {
  /// Keeps declaration identity separate from executable code.
  const ModuleBinding(this.declaration, this.handler);

  /// Declaration obtained from PluginManifest.contributions.
  final ModuleContribution declaration;

  /// Handler interpreted by the owning host surface.
  final Object handler;

  /// Stable registration identity.
  String get key => '${declaration.kind.name}:${declaration.id}';
}

/// Optional host adapter for compiled registration, separate from context
/// facets.
abstract interface class ModuleRegistration {
  /// Installs a declaration/handler pair under lifecycle ownership.
  void registerModuleBinding(ModuleBinding binding, {required Object owner});

  /// Removes the owner's contributions, subscriptions and scheduled work.
  void removeModuleBindings(Object owner);
}

/// Compatible opt-in registration without changing existing abstract methods.
extension PluginRegistration on AxiomaContext {
  /// Registers against a host supporting the compiled registration adapter.
  void registerPluginContribution(
    ModuleBinding binding, {
    required Object owner,
  }) {
    final host = this;
    if (host is! ModuleRegistration) {
      throw UnsupportedError('Host has no compiled registration adapter');
    }
    (host as ModuleRegistration).registerModuleBinding(binding, owner: owner);
  }

  /// Releases lifecycle resources through the host adapter.
  void removePluginContributions(Object owner) {
    final host = this;
    if (host is! ModuleRegistration) {
      throw UnsupportedError('Host has no compiled registration adapter');
    }
    (host as ModuleRegistration).removeModuleBindings(owner);
  }
}
