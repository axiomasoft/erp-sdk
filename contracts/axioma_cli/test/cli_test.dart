import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:archive/archive.dart';
import 'package:axioma_cli/axioma_cli.dart';
import 'package:crypto/crypto.dart';
import 'package:test/test.dart';

Future<void> main() async {
  final library = await Isolate.resolvePackageUri(
    Uri.parse('package:axioma_cli/axioma_cli.dart'),
  );
  final repo = File.fromUri(library!).parent.parent.parent.parent;
  late Directory temp;
  late Directory module;
  late StringBuffer output;
  late StringBuffer error;
  late AxiomaCli cli;
  setUp(() {
    temp = Directory.systemTemp.createTempSync('axioma-cli-test-');
    module = Directory('${temp.path}/plg_demo');
    createModule(module, 'plg_demo', sdkPath: '${repo.path}/contracts');
    output = StringBuffer();
    error = StringBuffer();
    cli = AxiomaCli(workingDirectory: module, output: output, error: error);
  });
  tearDown(() {
    temp.deleteSync(recursive: true);
  });
  test(
    'create, validate, standalone resolution, contract tests and compilation',
    () async {
      expect(await cli.run(['manifest', 'validate']), 0);
      final resolution = await Process.run(Platform.resolvedExecutable, [
        'pub',
        'get',
        '--offline',
      ], workingDirectory: module.path);
      expect(
        resolution.exitCode,
        0,
        reason: '${resolution.stdout}\n${resolution.stderr}',
      );
      final tests = await Process.run(Platform.resolvedExecutable, [
        'test',
      ], workingDirectory: module.path);
      expect(tests.exitCode, 0, reason: '${tests.stdout}\n${tests.stderr}');
      final main = File('${module.path}/bin/main.dart')
        ..parent.createSync()
        ..writeAsStringSync(
          "import 'package:plg_demo/plg_demo.dart';\nvoid main() { print(DemoPlugin().manifest.key); }\n",
        );
      final build = await Process.run(Platform.resolvedExecutable, [
        'compile',
        'exe',
        main.path,
        '-o',
        '${temp.path}/module',
      ], workingDirectory: module.path);
      expect(build.exitCode, 0, reason: '${build.stdout}\n${build.stderr}');
      final executed = await Process.run('${temp.path}/module', []);
      expect(executed.exitCode, 0);
      expect(executed.stdout, contains('plg_demo'));
    },
    timeout: const Timeout(Duration(minutes: 3)),
  );
  test(
    'invalid command or manifest fails without echoing untrusted contents',
    () async {
      expect(await cli.run([]), 64);
      expect(await cli.run(['create', 'module']), 64);
      expect(await cli.run(['submit']), 64);
      File(
        '${module.path}/manifest.yaml',
      ).writeAsStringSync('password: hidden-secret');
      expect(await cli.run(['manifest', 'validate']), 1);
      expect(error.toString(), isNot(contains('hidden-secret')));
    },
  );
  test(
    'archive is stable ZIP with normalized metadata and per-file hashes',
    () async {
      final first = packageModule(module);
      final second = packageModule(module);
      expect(first.bytes, second.bytes);
      expect(first.sha256, second.sha256);
      final zip = ZipDecoder().decodeBytes(first.bytes);
      expect(zip.files.map((f) => f.name), contains('artifact.json'));
      final metadata =
          jsonDecode(utf8.decode(zip.findFile('artifact.json')!.content))
              as Map<String, Object?>;
      expect(metadata['uploaded'], false);
      expect(first.sha256, sha256.convert(first.bytes).toString());
      final destination = '${temp.path}/review.zip';
      expect(await cli.run(['submit', '--output', destination]), 0);
      expect(File(destination).readAsBytesSync(), first.bytes);
      expect(await cli.run(['submit', '--output', destination]), 1);
      expect(
        await cli.run(['submit', '--output', '${module.path}/review.zip']),
        1,
      );
    },
  );
  test('secret/root/binary entries and symlinks are rejected', () {
    final secret = File('${module.path}/lib/credentials.dart')
      ..writeAsStringSync("const apiKey = 'secret-value-123456';");
    expect(() => packageModule(module), throwsFormatException);
    secret.deleteSync();
    final outside = File('${temp.path}/outside.dart')
      ..writeAsStringSync('const hidden = 1;');
    final link = Link('${module.path}/lib/linked.dart')
      ..createSync(outside.path);
    expect(() => packageModule(module), throwsFormatException);
    link.deleteSync();
    final env = File('${module.path}/.env')..writeAsStringSync('secret');
    expect(() => packageModule(module), throwsFormatException);
    env.deleteSync();
    File('${module.path}/lib/storage.db').writeAsBytesSync([0, 255]);
    expect(() => packageModule(module), throwsFormatException);
  });
  test(
    'public boundary covers comment, raw, conditional and relative imports',
    () {
      final code = File('${module.path}/lib/bad.dart');
      for (final source in [
        "import /*comment*/ r'package:axioma_core/axioma_core.dart';",
        "export 'package:axioma_contracts/src/values/ulid.dart';",
        "import 'dart:convert' if (dart.library.io) 'dart:io';",
        "import '../../outside.dart';",
        "import 'dart:ffi';",
        "import 'dart:mirrors';",
        "void bad() { Process.start('cmd', []); }",
      ]) {
        code.writeAsStringSync(source);
        expect(
          () => validateModuleSources(module),
          throwsA(isA<Object>()),
          reason: source,
        );
      }
    },
  );
  test(
    'references cannot traverse directories or symlink to external schemas',
    () {
      final source =
          jsonDecode(File('${module.path}/manifest.yaml').readAsStringSync())
              as Map<String, Object?>;
      source['contributes'] = {
        'commands': [
          {
            'id': 'plg_demo.run',
            'permission': 'plg_demo.run',
            'params': '../outside.json',
          },
        ],
      };
      final manifest = File('${module.path}/manifest.yaml')
        ..writeAsStringSync(jsonEncode(source));
      expect(() => validateModule(module), throwsA(isA<Object>()));
      (source['contributes']! as Map<String, Object?>)['commands'] = [
        {
          'id': 'plg_demo.run',
          'permission': 'plg_demo.run',
          'params': 'schemas/run.json',
        },
      ];
      manifest.writeAsStringSync(jsonEncode(source));
      Directory('${module.path}/schemas').createSync();
      final outside = File('${temp.path}/outside.json')
        ..writeAsStringSync('{}');
      Link('${module.path}/schemas/run.json').createSync(outside.path);
      expect(() => validateModule(module), throwsFormatException);
    },
  );
  test(
    'standalone SDK matches its baseline and rejects contract changes',
    () async {
      // A standalone consumer resolves this SDK through path dependencies.
      // Its own package_config is the only package graph in the temp tree.
      final sdk = Directory('${temp.path}/sdk');
      for (final package in Directory(
        '${repo.path}/contracts',
      ).listSync().whereType<Directory>()) {
        final copy = Directory(
          '${sdk.path}/${package.uri.pathSegments.where((s) => s.isNotEmpty).last}',
        )..createSync(recursive: true);
        File(
          '${package.path}/pubspec.yaml',
        ).copySync('${copy.path}/pubspec.yaml');
        for (final file in Directory(
          '${package.path}/lib',
        ).listSync(recursive: true).whereType<File>()) {
          final relative = file.path.substring(package.path.length + 1);
          final target = File('${copy.path}/$relative');
          target.parent.createSync(recursive: true);
          file.copySync(target.path);
        }
      }
      final consumer = Directory('${temp.path}/plg_external');
      createModule(consumer, 'plg_external', sdkPath: sdk.path);
      final apiCli = AxiomaCli(
        workingDirectory: consumer,
        output: output,
        error: error,
      );
      final baseline = Directory('${repo.path}/tools/api_baselines');
      final arguments = [
        'api-check',
        '--host',
        '0.1.0',
        '--sdk-root',
        sdk.path,
        '--baselines',
        baseline.path,
      ];
      final resolution = await Process.run(Platform.resolvedExecutable, [
        'pub',
        'get',
        '--offline',
      ], workingDirectory: consumer.path);
      expect(resolution.exitCode, 0);
      expect(await apiCli.run(arguments), 0, reason: error.toString());
      expect(
        await apiCli.run([...arguments.take(2), '9.9.9', ...arguments.skip(3)]),
        1,
      );
      final invalidApi = File('${consumer.path}/lib/invalid_api.dart')
        ..writeAsStringSync(
          "import 'package:axioma_dev_sdk/axioma_dev_sdk.dart';\nvoid invalid() { Money.doesNotExist(); }\n",
        );
      expect(await apiCli.run(arguments), 1);
      invalidApi.deleteSync();
      final contracts = '${sdk.path}/axioma_contracts/lib/src';
      for (final (path, original, changed) in [
        (
          'events/initiator.dart',
          'required this.actorKind,',
          'this.actorKind = ActorKind.system,',
        ),
        (
          'values/business_date.dart',
          'this.year, this.month, this.day',
          'this.year, this.day, this.month',
        ),
      ]) {
        final file = File('$contracts/$path');
        final source = file.readAsStringSync();
        expect(source, contains(original));
        file.writeAsStringSync(source.replaceFirst(original, changed));
        await expectLater(
          checkModuleApi(
            consumer,
            host: '0.1.0',
            sdkRoot: sdk,
            baselines: baseline,
          ),
          throwsA(
            isA<FormatException>().having(
              (e) => e.message,
              'reason',
              'Public API baseline changed',
            ),
          ),
        );
        file.writeAsStringSync(source);
      }
      final copy = Directory('${temp.path}/baselines')..createSync();
      for (final file in baseline.listSync().whereType<File>().where(
        (f) => f.path.endsWith('.json'),
      )) {
        file.copySync('${copy.path}/${file.uri.pathSegments.last}');
      }
      final indexFile = File('${copy.path}/index.json');
      final index =
          jsonDecode(indexFile.readAsStringSync()) as Map<String, Object?>;
      final packages = index['packages']! as Map<String, Object?>;
      final entry = packages['axioma_contracts']! as Map<String, Object?>;
      final modelFile = File('${copy.path}/${entry['path']}');
      final model =
          jsonDecode(modelFile.readAsStringSync()) as Map<String, Object?>;
      final api = model['packageApi']! as Map<String, Object?>;
      (api['interfaceDeclarations']! as List<Object?>).clear();
      modelFile.writeAsStringSync(jsonEncode(model));
      entry['sha256'] = sha256.convert(modelFile.readAsBytesSync()).toString();
      indexFile.writeAsStringSync(jsonEncode(index));
      final bad = [...arguments.take(arguments.length - 1), copy.path];
      expect(await apiCli.run(bad), 1);
    },
    timeout: const Timeout(Duration(minutes: 3)),
  );
}
