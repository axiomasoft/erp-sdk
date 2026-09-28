import 'dart:io';

// Workspace validation consumes the public SDK developer tool.
// ignore: depend_on_referenced_packages
import 'package:axioma_cli/axioma_cli.dart';

/// Checks the reviewed SDK API against the compiled example module.
Future<void> main() async {
  try {
    await checkModuleApi(
      Directory('examples/example_plugin'),
      host: '0.1.0',
      sdkRoot: Directory('contracts'),
      baselines: Directory('tools/api_baselines'),
    );
    stdout.writeln('PASS: public SDK API baseline and example compatibility');
  } on Object {
    stderr.writeln('REJECTED: public SDK API or example compatibility changed');
    exitCode = 1;
  }
}
