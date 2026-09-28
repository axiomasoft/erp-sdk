import 'dart:io';

import 'package:args/args.dart';
import 'package:axioma_cli/src/module_tools.dart';

/// CLI with injected streams and working directory for repeatable tests.
final class AxiomaCli {
  /// Defaults to caller streams and current directory.
  AxiomaCli({
    Directory? workingDirectory,
    StringSink? output,
    StringSink? error,
  }) : workingDirectory = workingDirectory ?? Directory.current,
       output = output ?? stdout,
       error = error ?? stderr;

  /// Module directory for validation/tests/packaging.
  final Directory workingDirectory;

  /// Human-readable results, without secrets or arbitrary exception text.
  final StringSink output;

  /// Diagnostics and usage.
  final StringSink error;

  /// Executes locally. Returns 64 for usage, 1 for validation failure.
  Future<int> run(List<String> arguments) async {
    final parser = ArgParser()
      ..addCommand(
        'create',
        ArgParser()..addCommand(
          'module',
          ArgParser()
            ..addOption('output')
            ..addOption('sdk-path'),
        ),
      )
      ..addCommand('manifest', ArgParser()..addCommand('validate'))
      ..addCommand('test')
      ..addCommand(
        'api-check',
        ArgParser()
          ..addOption('host')
          ..addOption('sdk-root')
          ..addOption('baselines'),
      )
      ..addCommand(
        'submit',
        ArgParser()..addOption('output'),
      );
    try {
      final result = parser.parse(arguments).command;
      if (result == null) return _usage();
      switch (result.name) {
        case 'create':
          final command = result.command;
          if (command?.name != 'module' || command!.rest.length != 1) {
            return _usage();
          }
          final key = command.rest.single;
          createModule(
            Directory(
              command['output'] as String? ?? '${workingDirectory.path}/$key',
            ),
            key,
            sdkPath: command['sdk-path'] as String?,
          );
          output.writeln('Created $key');
        case 'manifest':
          if (result.command?.name != 'validate' ||
              result.command!.rest.isNotEmpty) {
            return _usage();
          }
          validateModule(workingDirectory);
          validateModuleSources(workingDirectory);
          output.writeln('PASS: local manifest and source policy');
        case 'api-check':
          if ([
            'host',
            'sdk-root',
            'baselines',
          ].any((key) => result[key] == null)) {
            return _usage();
          }
          if (result.rest.isNotEmpty) return _usage();
          await checkModuleApi(
            workingDirectory,
            host: result['host']! as String,
            sdkRoot: Directory(result['sdk-root']! as String),
            baselines: Directory(result['baselines']! as String),
          );
          output.writeln('PASS: pinned public SDK API baseline');
        case 'test':
          if (result.rest.isNotEmpty) return _usage();
          final process = await Process.start(Platform.resolvedExecutable, [
            'test',
          ], workingDirectory: workingDirectory.path);
          await Future.wait([
            stdout.addStream(process.stdout),
            stderr.addStream(process.stderr),
          ]);
          return await process.exitCode;
        case 'submit':
          if (result['output'] == null) {
            return _usage();
          }
          if (result.rest.isNotEmpty) return _usage();
          final artifact = packageModule(workingDirectory);
          final destination = File(result['output']! as String);
          final parent = destination.absolute.parent.resolveSymbolicLinksSync();
          final root = workingDirectory.resolveSymbolicLinksSync();
          if (parent == root ||
              parent.startsWith('$root${Platform.pathSeparator}')) {
            throw const FormatException(
              'Artifact destination must be outside module',
            );
          }
          if (FileSystemEntity.typeSync(
                    '${destination.path}.sha256',
                    followLinks: false,
                  ) !=
                  FileSystemEntityType.notFound ||
              FileSystemEntity.typeSync(destination.path, followLinks: false) !=
                  FileSystemEntityType.notFound) {
            throw const FormatException('Destination exists');
          }
          destination.writeAsBytesSync(artifact.bytes);
          File(
            '${destination.path}.sha256',
          ).writeAsStringSync('${artifact.sha256}\n');
          output.writeln('PACKAGED: ${artifact.sha256}; upload pending');
        default:
          return _usage();
      }
      return 0;
    } on ArgParserException {
      return _usage();
    } on Object {
      error.writeln(
        'REJECTED: invalid module, unavailable baseline or unsafe artifact',
      );
      return 1;
    }
  }

  int _usage() {
    error.writeln(
      'Usage: axioma create module plg_name | manifest validate | test | '
      'api-check --host VERSION --sdk-root DIR --baselines DIR | '
      'submit --output FILE',
    );
    return 64;
  }
}
