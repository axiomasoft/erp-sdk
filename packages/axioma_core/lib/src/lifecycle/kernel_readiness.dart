/// Mutable lifecycle gate shared by the bootstrapper and command bus.
final class KernelReadiness {
  bool _isReady = false;

  /// Whether the kernel completed every startup stage.
  bool get isReady => _isReady;

  /// Opens dispatch after the ready transition.
  void markReady() => _isReady = true;

  /// Closes dispatch before shutdown or after startup failure.
  void markNotReady() => _isReady = false;
}
