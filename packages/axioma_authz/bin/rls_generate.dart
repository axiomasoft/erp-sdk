import 'dart:convert';
import 'dart:io';
import 'package:axioma_authz/src/rls/manifest.dart';

/// Emits deterministic SQL for the reviewed manifest supplied by the host.
void main(List<String> args) {
  final input = args.isEmpty ? 'policies/sources.json' : args.single;
  stdout.write(
    compileRlsManifest(
      jsonDecode(File(input).readAsStringSync()) as Map<String, Object?>,
    ),
  );
}
