import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'package:axioma_fiscal/src/adapters/ru_ffd/drivers/atol/bindings.g.dart';
import 'package:ffi/ffi.dart';

/// Finite native failure; driver messages/settings never cross this boundary.
final class AtolNativeFailure implements Exception {
  /// A failure after JSON submission cannot establish absence of an effect.
  const AtolNativeFailure(this.code);

  /// Reviewed machine code, not vendor diagnostic text.
  final String code;

  @override
  String toString() => 'AtolNativeFailure($code)';
}

/// One persistent handle and serial native worker per enrolled registrar.
final class AtolNativeSession {
  AtolNativeSession._(this._isolate, this._receive, this._commands);

  /// Creates a handle without opening a device or submitting fiscal commands.
  static Future<AtolNativeSession> create({
    required String libraryPath,
    required Map<String, Object?> settings,
    Duration deadline = const Duration(seconds: 30),
  }) async {
    if (!Platform.isLinux ||
        !libraryPath.startsWith('/') ||
        deadline <= Duration.zero) {
      throw ArgumentError('ATOL requires Linux and an absolute library path');
    }
    final input = jsonEncode(settings);
    if (input.length > 65536) throw ArgumentError('ATOL settings too large');
    final receive = ReceivePort();
    final ready = Completer<SendPort>();
    AtolNativeSession? session;
    final subscription = receive.listen((dynamic message) {
      if (message is SendPort) {
        ready.complete(message);
      } else if (message is List && message.length == 3) {
        final pending = session?._pending.remove(message[0]);
        if (pending == null) return;
        if (message[1] == true) {
          pending.complete(message[2]);
        } else {
          pending.completeError(AtolNativeFailure(message[2] as String));
        }
      } else if (!ready.isCompleted) {
        ready.completeError(
          AtolNativeFailure(
            message is String ? message : 'native_start_failed',
          ),
        );
      } else {
        session?._fail();
      }
    });
    Isolate? isolate;
    try {
      isolate = await Isolate.spawn(
        _worker,
        (receive.sendPort, libraryPath, input),
        onError: receive.sendPort,
        onExit: receive.sendPort,
      );
      final commands = await ready.future.timeout(deadline);
      session = AtolNativeSession._(isolate, receive, commands)
        .._subscription = subscription
        .._deadline = deadline;
      await session._call('version');
      return session;
    } on Object {
      isolate?.kill(priority: Isolate.immediate);
      await subscription.cancel();
      receive.close();
      rethrow;
    }
  }

  final Isolate _isolate;
  final ReceivePort _receive;
  final SendPort _commands;
  final _pending = <int, Completer<Object?>>{};
  late final StreamSubscription<dynamic> _subscription;
  late final Duration _deadline;
  var _sequence = 0;
  var _failed = false;
  var _disposed = false;

  void _fail() {
    _failed = true;
    for (final pending in _pending.values) {
      pending.completeError(const AtolNativeFailure('native_session_lost'));
    }
    _pending.clear();
  }

  Future<Object?> _call(String operation, [String? input]) async {
    if (_failed || _disposed) {
      throw const AtolNativeFailure('native_session_unavailable');
    }
    if (_pending.length >= 32) {
      throw const AtolNativeFailure('native_queue_full');
    }
    final sequence = ++_sequence;
    final completer = Completer<Object?>();
    _pending[sequence] = completer;
    _commands.send((sequence, operation, input));
    try {
      return await completer.future.timeout(_deadline);
    } on TimeoutException {
      // A native call may still finish: never restart/retry this session.
      _pending.remove(sequence);
      _fail();
      _isolate.kill(priority: Isolate.immediate);
      throw const AtolNativeFailure('native_deadline');
    }
  }

  /// Checked native build; settings and device details are not returned.
  Future<String> version() async => (await _call('version'))! as String;

  /// Explicit host-authorized device lifecycle.
  Future<void> connect() async => _call('connect');

  /// Explicit host-authorized device lifecycle.
  Future<void> disconnect() async => _call('disconnect');

  /// Executes exactly one already-reviewed ATOL JSON command, without retries.
  Future<Map<String, Object?>> execute(Map<String, Object?> command) async {
    final input = jsonEncode(command);
    if (input.length > 262144 || input.contains('\u0000')) {
      throw ArgumentError('Invalid ATOL JSON command');
    }
    final response = (await _call('json', input))! as String;
    final decoded = jsonDecode(response);
    if (command['type'] == 'validateMarks' && decoded is List) {
      return {'items': decoded};
    }
    if (decoded is! Map<String, dynamic>) {
      throw const AtolNativeFailure('native_response_invalid');
    }
    return decoded.cast<String, Object?>();
  }

  /// Frees the handle after preceding commands; no implicit fiscal operation.
  Future<void> dispose() async {
    if (_disposed) return;
    try {
      if (!_failed) await _call('dispose');
    } finally {
      _disposed = true;
      _fail();
      _isolate.kill(priority: Isolate.immediate);
      await _subscription.cancel();
      _receive.close();
    }
  }
}

Pointer<WChar> _wide(String text) {
  final runes = text.runes.toList();
  if (sizeOf<WChar>() != 4 || text.contains('\u0000')) {
    throw const AtolNativeFailure('native_wchar_unsupported');
  }
  final pointer = calloc<WChar>(runes.length + 1);
  for (var index = 0; index < runes.length; index++) {
    pointer[index] = runes[index];
  }
  return pointer;
}

String _readJson(AtolBindings api, libfptr_handle handle) {
  final param = libfptr_param.LIBFPTR_PARAM_JSON_DATA.value;
  var capacity = 4096;
  for (var attempt = 0; attempt < 2; attempt++) {
    final buffer = calloc<WChar>(capacity);
    try {
      final required = api.libfptr_get_param_str(
        handle,
        param,
        buffer,
        capacity,
      );
      if (required <= 0 || required > 262144) {
        throw const AtolNativeFailure('native_response_invalid');
      }
      if (required > capacity) {
        capacity = required;
        continue;
      }
      final runes = <int>[];
      for (var i = 0; i < capacity; i++) {
        final rune = buffer[i];
        if (rune == 0) return String.fromCharCodes(runes);
        if (rune < 0 || rune > 0x10ffff || rune >= 0xd800 && rune <= 0xdfff) {
          throw const AtolNativeFailure('native_response_invalid');
        }
        runes.add(rune);
      }
      throw const AtolNativeFailure('native_response_invalid');
    } finally {
      calloc.free(buffer);
    }
  }
  throw const AtolNativeFailure('native_response_invalid');
}

void _worker((SendPort, String, String) initialization) {
  final (reply, path, settings) = initialization;
  final api = AtolBindings(DynamicLibrary.open(path));
  final slot = calloc<libfptr_handle>();
  final commands = ReceivePort();
  try {
    final version = api
        .libfptr_get_version_string()
        .cast<Utf8>()
        .toDartString();
    if (version != '10.10.9.0' ||
        sizeOf<WChar>() != 4 ||
        api.libfptr_create(slot) < 0 ||
        slot.value == nullptr) {
      throw const AtolNativeFailure('native_build_mismatch');
    }
    // Empty settings are an ABI-only handle: connect is prohibited below.
    final configured = settings != '{}';
    if (configured) {
      final wide = _wide(settings);
      try {
        if (api.libfptr_set_settings(slot.value, wide) < 0) {
          throw const AtolNativeFailure('native_settings_invalid');
        }
      } finally {
        calloc.free(wide);
      }
    }
    reply.send(commands.sendPort);
    commands.listen((dynamic message) {
      final (sequence, operation, input) = message as (int, String, String?);
      try {
        Object? result;
        switch (operation) {
          case 'version':
            result = version;
          case 'connect':
            if (!configured) {
              throw const AtolNativeFailure('native_settings_unconfigured');
            }
            if (api.libfptr_open(slot.value) < 0) {
              throw const AtolNativeFailure('native_connect_failed');
            }
          case 'disconnect':
            if (api.libfptr_close(slot.value) < 0) {
              throw const AtolNativeFailure('native_disconnect_failed');
            }
          case 'json':
            if (api.libfptr_is_opened(slot.value) == 0) {
              throw const AtolNativeFailure('native_not_connected');
            }
            final wide = _wide(input!);
            try {
              api.libfptr_set_param_str(
                slot.value,
                libfptr_param.LIBFPTR_PARAM_JSON_DATA.value,
                wide,
              );
              if (api.libfptr_process_json(slot.value) < 0) {
                throw const AtolNativeFailure('native_command_uncertain');
              }
              result = _readJson(api, slot.value);
            } finally {
              calloc.free(wide);
            }
          case 'dispose':
            api.libfptr_destroy(slot);
            calloc.free(slot);
            commands.close();
          default:
            throw const AtolNativeFailure('native_operation_invalid');
        }
        reply.send([sequence, true, result]);
      } on Object catch (error) {
        reply.send([
          sequence,
          false,
          if (error is AtolNativeFailure)
            error.code
          else
            'native_command_failed',
        ]);
      }
    });
  } on Object catch (error) {
    if (slot.value != nullptr) api.libfptr_destroy(slot);
    calloc.free(slot);
    commands.close();
    reply.send(error is AtolNativeFailure ? error.code : 'native_start_failed');
  }
}
