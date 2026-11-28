import 'package:riverpod/riverpod.dart';

/// Organization identity supplied at the container boundary.
final orgIdProvider = Provider<String>(
  (ref) => throw StateError('orgId missing'),
);

/// Module identity supplied at the container boundary.
final moduleIdProvider = Provider<String>(
  (ref) => throw StateError('moduleId missing'),
);

/// Mutable state that must never leak across organization or module containers.
final counterProvider = NotifierProvider<Counter, int>(Counter.new);

/// Small application service backed by a container-owned notifier.
final class Counter extends Notifier<int> {
  @override
  int build() => 0;

  /// Increments only this container's state.
  void increment() => state++;
}

/// Builds a pure Dart container for one org/module scope.
/// The caller owns disposal at the end of its lifecycle.
ProviderContainer bootstrapContainer({
  required String orgId,
  required String moduleId,
}) {
  if (orgId.isEmpty || moduleId.isEmpty) {
    throw ArgumentError('orgId and moduleId must be non-empty');
  }
  return ProviderContainer(
    overrides: [
      orgIdProvider.overrideWithValue(orgId),
      moduleIdProvider.overrideWithValue(moduleId),
    ],
  );
}
