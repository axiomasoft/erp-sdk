import 'dart:io';

import 'package:dep_graph_check/ci_contracts.dart';
import 'package:dep_graph_check/dep_graph_check.dart';

void main(List<String> args) {
  // Resolve from this script, independent of the caller's working directory.
  final root = args.isEmpty
      ? Directory.fromUri(Platform.script.resolve('../../../'))
      : Directory(args.single);
  final violations = [
    ...checkWorkspace(root),
    ...checkLintMatrix(root),
    ...checkTaggedLanes(root),
  ];
  if (violations.isEmpty) {
    stdout.writeln(
      'dep_graph_check: $expectedCorePackages core packages, '
      '${kAllowedDirect.length - expectedCorePackages} contracts, '
      'dependencies OK',
    );
  } else {
    violations.forEach(stderr.writeln);
    exitCode = 1;
  }
}
