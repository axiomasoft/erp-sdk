import 'dart:io';

import 'package:axioma_cli/axioma_cli.dart';

Future<void> main() async {
  try {
    await checkModuleApi(
      Directory('examples/example_plugin'),
      host: '0.1.0',
      sdkRoot: Directory('contracts'),
      baselines: Directory('tools/api_baselines'),
    );
    stdout.writeln('PASS');
  } on FormatException catch (e) {
    stderr.writeln('API validation stage: ${e.message}');
    exitCode = 1;
  }
}
