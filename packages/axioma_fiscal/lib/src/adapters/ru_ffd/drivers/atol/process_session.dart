import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:axioma_fiscal/src/adapters/ru_ffd/drivers/atol/native_session.dart';

/// A dedicated native process; a DLL crash cannot terminate the POS process.
final class AtolProcessSession {
  AtolProcessSession._(this._process, this._deadline) {
    _stdout = _process.stdout.listen(
      _consume,
      onDone: _fail,
      onError: (Object error) => _fail(),
    );
    // Drain vendor stderr to avoid blocked pipes; never export PII/raw messages.
    _stderr = _process.stderr.listen(
      (_) {},
      onError: (Object error) => _fail(),
    );
    unawaited(
      _process.exitCode.then((_) {
        _exited = true;
      }),
    );
    unawaited(
      _process.stdin.done.catchError((Object _) {
        _fail();
      }),
    );
  }

  /// Starts only the host-enrolled binary; settings never appear in argv.
  static Future<AtolProcessSession> create({
    required String executable,
    required String libraryPath,
    required Map<String, Object?> settings,
    Duration deadline = const Duration(seconds: 30),
  }) async {
    if (!Platform.isLinux ||
        !executable.startsWith('/') ||
        !libraryPath.startsWith('/') ||
        deadline <= Duration.zero) {
      throw ArgumentError(
        'Enrolled absolute ATOL worker/library paths required',
      );
    }
    final session = AtolProcessSession._(
      await Process.start(executable, [libraryPath]),
      deadline,
    );
    try {
      if (await session._call('initialize', settings) != '10.10.9.0') {
        throw const AtolNativeFailure('native_build_mismatch');
      }
      return session;
    } on Object {
      await session.dispose();
      rethrow;
    }
  }

  final Process _process;
  final Duration _deadline;
  final _pending = <int, Completer<Object?>>{};
  final _frame = <int>[];
  late final StreamSubscription<List<int>> _stdout;
  late final StreamSubscription<List<int>> _stderr;
  var _sequence = 0;
  var _failed = false;
  var _disposed = false;
  var _exited = false;

  void _consume(List<int> chunk) {
    if (_failed) return;
    for (final byte in chunk) {
      if (byte != 10) {
        if (_frame.length >= 1048576) {
          _fail();
          return;
        }
        _frame.add(byte);
        continue;
      }
      try {
        final response = jsonDecode(utf8.decode(_frame));
        _frame.clear();
        if (response is! List ||
            response.length != 3 ||
            response[0] is! int ||
            response[1] is! bool) {
          _fail();
          return;
        }
        final pending = _pending.remove(response[0]);
        if (pending == null) {
          _fail();
          return;
        }
        if (response[1] == true) {
          pending.complete(response[2]);
        } else {
          // The worker emits finite classifications only.
          pending.completeError(
            const AtolNativeFailure('native_worker_failed'),
          );
        }
      } on Object {
        _fail();
        return;
      }
    }
  }

  void _fail() {
    _failed = true;
    if (!_exited) _process.kill(ProcessSignal.sigkill);
    for (final pending in _pending.values) {
      pending.completeError(const AtolNativeFailure('native_worker_lost'));
    }
    _pending.clear();
    _frame.clear();
  }

  Future<Object?> _call(String operation, [Object? input]) async {
    if (_failed || _disposed || _pending.length >= 32) {
      throw const AtolNativeFailure('native_worker_unavailable');
    }
    final sequence = ++_sequence;
    final frame = utf8.encode(jsonEncode([sequence, operation, input]));
    if (frame.length > 524288) {
      throw ArgumentError('Native worker frame too large');
    }
    final pending = Completer<Object?>();
    _pending[sequence] = pending;
    try {
      _process.stdin.add([...frame, 10]);
      return await pending.future.timeout(_deadline);
    } on Object {
      _pending.remove(sequence);
      _fail();
      rethrow;
    }
  }

  /// Verified SDK build, without device operations.
  Future<String> version() async => (await _call('version'))! as String;

  /// Explicit device lifecycle, serialized inside the native worker.
  Future<void> connect() async => _call('connect');

  /// Explicit device lifecycle, serialized inside the native worker.
  Future<void> disconnect() async => _call('disconnect');

  /// Exactly one reviewed JSON command; never retried here.
  Future<Map<String, Object?>> execute(Map<String, Object?> command) async =>
      Map<String, Object?>.from((await _call('json', command))! as Map);

  /// Releases a healthy handle or terminates a failed process.
  Future<void> dispose() async {
    if (_disposed) return;
    try {
      if (!_failed) await _call('dispose');
    } finally {
      _disposed = true;
      _fail();
      await _stdout.cancel();
      await _stderr.cancel();
      unawaited(_process.stdin.close().catchError((Object _) {}));
      await _process.exitCode;
    }
  }
}
