import 'dart:io';

import 'package:axioma_cli/axioma_cli.dart';

Future<void> main(List<String> arguments) async {
  exitCode = await AxiomaCli().run(arguments);
}
