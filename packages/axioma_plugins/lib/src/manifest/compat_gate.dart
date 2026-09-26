import 'package:axioma_plugins/src/manifest/manifest_loader.dart';
import 'package:pub_semver/pub_semver.dart';

/// Explicit host version lanes; supplied from the product's version registry.
final class CompatGate {
  /// Creates independent lane, target and deployment checks.
  const CompatGate({
    required this.manifestVersion,
    required this.product,
    required this.sdkVersion,
    required this.profile,
  });

  /// Supported pluginManifestVersion.
  final int manifestVersion;

  /// Product being bootstrapped.
  final String product;

  /// This product's SDK release train version.
  final Version sdkVersion;

  /// Active deployment profile.
  final String profile;

  /// Null means compatible; incompatibility disables only this module.
  String? disabledReason(PluginManifest manifest) {
    if (manifest.manifestVersion != manifestVersion) return 'manifest_lane';
    if (!manifest.targets.contains(product)) return 'product_target';
    final range = manifest.host[product];
    if (range is! String ||
        !VersionConstraint.parse(range).allows(sdkVersion)) {
      return 'sdk_constraint';
    }
    if (!manifest.profiles.contains(profile)) return 'deploy_profile';
    return null;
  }
}
