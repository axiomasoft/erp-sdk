import 'dart:async';

/// Lifecycle admission gate shared by the bootstrapper and command bus.
final class KernelReadiness {
  bool _isReady = false;
  int _active = 0;
  Completer<void>? _drained;

  /// Whether the kernel completed every startup stage.
  bool get isReady => _isReady;

  /// Opens dispatch after the ready transition.
  void markReady() {
    if (!_isReady && _active != 0) {
      throw StateError('Commands are still draining');
    }
    _isReady = true;
  }

  /// Closes dispatch before shutdown or after startup failure.
  void markNotReady() => _isReady = false;

  /// Tracks a command accepted while ready, including all middleware work.
  Future<T> run<T>(Future<T> Function() operation) {
    if (!_isReady) throw StateError('kernel not ready');
    _active++;
    void leave() {
      if (--_active == 0) {
        _drained?.complete();
        _drained = null;
      }
    }

    try {
      return operation().whenComplete(leave);
    } on Object {
      leave();
      rethrow;
    }
  }

  /// Closes admission and waits for existing commands. Timeout does not cancel
  /// an effect or permit the host to close its database; drain can be retried.
  Future<void> drain({Duration timeout = const Duration(seconds: 30)}) {
    if (timeout <= Duration.zero) throw ArgumentError.value(timeout, 'timeout');
    markNotReady();
    if (_active == 0) return Future.value();
    return (_drained ??= Completer<void>()).future.timeout(timeout);
  }
}
