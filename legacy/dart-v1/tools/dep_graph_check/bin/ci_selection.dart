import 'dart:io';

import 'package:dep_graph_check/ci_selection.dart';

void main(List<String> arguments) {
  final root = Directory.current;
  Set<String>? selected;
  if (Platform.environment['GITHUB_EVENT_NAME'] == 'pull_request') {
    final base = Platform.environment['GITHUB_BASE_REF'];
    if (base == null || base.isEmpty) throw StateError('Missing PR base ref');
    final diff = Process.runSync('git', [
      'diff',
      '--name-only',
      'origin/$base...HEAD',
      '--',
    ]);
    if (diff.exitCode != 0) {
      stderr.write(diff.stderr);
      exitCode = diff.exitCode;
      return;
    }
    selected = affectedPackages(
      workspacePackages(root),
      (diff.stdout as String).split('\n').where((line) => line.isNotEmpty),
    );
  }
  final flags = melosSelection(selected);
  final environment = Platform.environment['GITHUB_ENV'];
  if (environment != null) {
    File(
      environment,
    ).writeAsStringSync('MELOS_DIFF=$flags\n', mode: FileMode.append);
  }
  stdout.writeln(
    selected == null ? 'Full workspace selected' : 'Selected: $flags',
  );
}
