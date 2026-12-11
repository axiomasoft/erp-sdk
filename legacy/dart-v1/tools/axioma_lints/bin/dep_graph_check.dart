import 'dart:io';

/// Compatibility entry point retained for executable plan Validation carriers.
Future<void> main() async {
  final result = await Process.start(
    Platform.resolvedExecutable,
    const ['run', 'tools/dep_graph_check/bin/dep_graph_check.dart'],
    mode: ProcessStartMode.inheritStdio,
  );
  exitCode = await result.exitCode;
}
