import 'dart:convert';
import 'dart:io';

/// Extract v3 models using the pinned tool's own analyzer dependency graph.
Future<void> extractApiModels({
  required Directory sdkRoot,
  required File packageConfig,
  required Iterable<String> packages,
  required Directory output,
}) async {
  final installed = await Process.run(Platform.resolvedExecutable, [
    'pub',
    'global',
    'list',
  ]);
  final env = Platform.environment;
  final cache =
      env['PUB_CACHE'] ??
      (Platform.isWindows
          ? '${env['LOCALAPPDATA']}/Pub/Cache'
          : '${env['HOME']}/.pub-cache');
  final toolConfig = File(
    '$cache/global_packages/dart_apitool/.dart_tool/package_config.json',
  );
  if (installed.exitCode != 0 ||
      !(installed.stdout as String)
          .split(RegExp(r'\r?\n'))
          .contains('dart_apitool 0.23.2') ||
      !toolConfig.existsSync()) {
    throw const FormatException('Install pinned dart_apitool 0.23.2');
  }

  final graph =
      jsonDecode(packageConfig.readAsStringSync()) as Map<String, Object?>;
  final entries = (graph['packages']! as List<Object?>)
      .cast<Map<String, Object?>>();
  final temp = Directory.systemTemp.createTempSync('axioma-extractor-');
  try {
    final driver = File('${temp.path}/extract.dart')
      ..writeAsStringSync(_driver);
    final args = ['--packages=${toolConfig.absolute.path}', driver.path];
    for (final name in packages) {
      final source = Directory('${sdkRoot.path}/$name');
      final snapshot = Directory('${temp.path}/$name')..createSync();
      File(
        '${source.path}/pubspec.yaml',
      ).copySync('${snapshot.path}/pubspec.yaml');
      final lib = Directory('${source.path}/lib');
      for (final file in lib.listSync(recursive: true).whereType<File>()) {
        final relative = file.path.substring(lib.path.length + 1);
        final target = File('${snapshot.path}/lib/$relative');
        target.parent.createSync(recursive: true);
        file.copySync(target.path);
      }
      // package: and relative imports must resolve to the same element. The
      // upstream extract command can leave a relative root pointing back to
      // the original checkout when it analyzes a temporary copy.
      final config = File('${snapshot.path}/.dart_tool/package_config.json');
      config.parent.createSync();
      config.writeAsStringSync(
        jsonEncode({
          ...graph,
          'packages': [
            for (final entry in entries)
              {
                ...entry,
                'rootUri': entry['name'] == name
                    ? '../'
                    : packageConfig.absolute.uri
                          .resolve(entry['rootUri']! as String)
                          .toString(),
              },
          ],
        }),
      );
      args.addAll([snapshot.path, '${output.absolute.path}/$name.json']);
    }
    final result = await Process.run(Platform.resolvedExecutable, args);
    if (result.exitCode != 0 ||
        packages.any(
          (name) => !File('${output.path}/$name.json').existsSync(),
        )) {
      throw const FormatException('Public API extraction failed');
    }
  } finally {
    temp.deleteSync(recursive: true);
  }
}

// This small program is compiled under the globally activated dart_apitool
// graph. Keeping it with the CLI also supports standalone SDK consumers.
const _driver = """
import 'dart:io';
import 'package:dart_apitool/api_tool.dart';

Future<void> main(List<String> args) async {
  for (var i = 0; i < args.length; i += 2) {
    final api = await PackageApiAnalyzer(
      packagePath: args[i],
      doAnalyzePlatformConstraints: false,
    ).analyze();
    File(args[i + 1]).writeAsStringSync(PackageApiStorage.packageApitoStorageJson(api));
  }
}
""";

/// Shared extraction entry point for reviewed baseline regeneration.
Future<void> main(List<String> args) => extractApiModels(
  sdkRoot: Directory(args[0]),
  packageConfig: File(args[1]),
  output: Directory(args[2]),
  packages: args.skip(3),
);
