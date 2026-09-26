import 'package:axioma_plugins/src/activation/activation_store.dart';

/// v1 entitlement uses only the existing activation flags (ADR-030).
final class EntitlementGate {
  /// No marketplace licensing model is embedded in this gate.
  const EntitlementGate();

  /// Missing or disabled global/org flags deny activation.
  bool allows(PluginActivation state) => state.installed && state.enabled;
}
