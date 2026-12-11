import 'dart:io';

/// Executes the actual SDK composition/fault suite, never a fabricated receipt.
Future<void> main(List<String> args) async {
  if (args.length != 1 || args.single != '--emulator') {
    stderr.writeln('Usage: dart run tool/it8_integration.dart --emulator');
    exitCode = 64;
    return;
  }
  final result = await Process.start(
    Platform.resolvedExecutable,
    ['test', 'test/integration/it8_test.dart'],
    workingDirectory: 'packages/axioma_sync',
    mode: ProcessStartMode.inheritStdio,
  );
  exitCode = await result.exitCode;
}
