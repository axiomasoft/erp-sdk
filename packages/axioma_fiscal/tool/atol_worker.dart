import 'dart:convert';
import 'dart:io';

import 'package:axioma_fiscal/src/adapters/ru_ffd/drivers/atol/native_session.dart';

/// Private bounded pipe protocol. This executable has no network listener.
Future<void> main(List<String> arguments) async {
  if (arguments.length != 1) {
    exitCode = 64;
    return;
  }
  AtolNativeSession? native;
  final frame = <int>[];
  try {
    await for (final chunk in stdin) {
      for (final byte in chunk) {
        if (byte != 10) {
          if (frame.length >= 524288) {
            exitCode = 65;
            return;
          }
          frame.add(byte);
          continue;
        }
        final message = jsonDecode(utf8.decode(frame));
        frame.clear();
        if (message is! List ||
            message.length != 3 ||
            message[0] is! int ||
            message[1] is! String) {
          exitCode = 65;
          return;
        }
        final sequence = message[0]! as int;
        final operation = message[1]! as String;
        try {
          Object? result;
          if (operation == 'initialize') {
            if (native != null) throw StateError('Already initialized');
            native = await AtolNativeSession.create(
              libraryPath: arguments.single,
              settings: Map<String, Object?>.from(message[2]! as Map),
            );
            result = await native.version();
          } else if (native == null) {
            throw StateError('Not initialized');
          } else {
            switch (operation) {
              case 'version':
                result = await native.version();
              case 'connect':
                await native.connect();
              case 'disconnect':
                await native.disconnect();
              case 'json':
                result = await native.execute(
                  Map<String, Object?>.from(message[2]! as Map),
                );
              case 'dispose':
                await native.dispose();
              default:
                throw StateError('Unknown operation');
            }
          }
          stdout.writeln(jsonEncode([sequence, true, result]));
          await stdout.flush();
          if (operation == 'dispose') return;
        } on Object {
          stdout.writeln(jsonEncode([sequence, false, 'native_worker_failed']));
          await stdout.flush();
        }
      }
    }
  } on Object {
    exitCode = 65;
  } finally {
    await native?.dispose();
  }
}
