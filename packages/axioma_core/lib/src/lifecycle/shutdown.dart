import 'dart:async';

import 'package:axioma_contracts/axioma_contracts.dart';
import 'package:axioma_core/src/lifecycle/kernel_readiness.dart';
import 'package:riverpod/riverpod.dart';

/// One completed startup stage and its optional reverse operation.
final class CompletedKernelStage {
  /// Creates a completed stage record.
  const CompletedKernelStage({required this.name, this.stop});

  /// Stable stage label.
  final String name;

  /// Reverse operation, when the stage owns a resource.
  final Future<void> Function()? stop;
}

/// Idempotent reverse-order shutdown of a bootstrapped kernel.
final class KernelShutdown {
  /// Creates a shutdown controller.
  KernelShutdown({
    required this._scheduler,
    required this._readiness,
    required this._container,
    required List<CompletedKernelStage> completedStages,
    required this._closeStageStream,
  }) : _completedStages = List.unmodifiable(completedStages);

  final Scheduler _scheduler;
  final KernelReadiness _readiness;
  final ProviderContainer _container;
  final List<CompletedKernelStage> _completedStages;
  final Future<void> Function() _closeStageStream;
  Future<void>? _pending;

  /// Stops dispatch, scheduler and startup resources in reverse order.
  Future<void> run() => _pending ??= _run();

  Future<void> _run() async {
    _readiness.markNotReady();
    Object? firstError;
    StackTrace? firstStackTrace;
    Future<void> guard(Future<void> Function() operation) async {
      try {
        await operation();
      } on Object catch (error, stackTrace) {
        firstError ??= error;
        firstStackTrace ??= stackTrace;
      }
    }

    await guard(_scheduler.stop);
    for (final stage in _completedStages.reversed) {
      if (stage.stop case final stop?) await guard(stop);
    }
    _container.dispose();
    await _closeStageStream();
    if (firstError case final error?) {
      Error.throwWithStackTrace(error, firstStackTrace!);
    }
  }
}
