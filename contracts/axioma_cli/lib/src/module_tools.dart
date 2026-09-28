import 'dart:convert';
import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:archive/archive.dart';
import 'package:axioma_module_api/axioma_module_api.dart';
import 'package:crypto/crypto.dart';
import 'package:pub_semver/pub_semver.dart';
import 'package:yaml/yaml.dart';

/// SDK package train; product host baselines require their own receipts.
const developerSdkVersion = '0.1.0';

/// Review artifact; uploading and release signing are external operations.
final class ModuleArtifact {
  /// Retains only deterministic metadata and archive bytes.
  ModuleArtifact(this.bytes, this.sha256, this.files);

  /// Standard ZIP bytes with normalized timestamps and modes.
  final List<int> bytes;

  /// SHA-256 of the entire ZIP.
  final String sha256;

  /// Sorted reviewed file paths.
  final List<String> files;
}

/// Reads the normative parser, resolves safe file references and checks
/// schemas.
PluginManifest validateModule(Directory directory) {
  final root = directory.resolveSymbolicLinksSync();
  final manifestFile = _file(root, 'manifest.yaml');
  if (manifestFile.lengthSync() > 1024 * 1024) {
    throw const FormatException('Oversized manifest');
  }
  final manifest = ModuleManifestParser().loadYaml(
    manifestFile.readAsStringSync(),
  );
  if (manifest.manifestVersion != 1) {
    throw const FormatException('Unsupported manifest lane');
  }
  for (final contribution in manifest.contributions) {
    for (final key in ['axf', 'params', 'paramsAxf']) {
      final path = contribution.document[key];
      if (path == null) continue;
      if (path is! String) {
        throw const FormatException('Invalid artifact reference');
      }
      final file = _file(root, path);
      if (file.lengthSync() > 1024 * 1024) {
        throw const FormatException('Oversized referenced artifact');
      }
      if (key == 'params') {
        final schema = jsonDecode(file.readAsStringSync());
        if (schema is! Map<String, Object?> ||
            schema['type'] != 'object' ||
            schema['properties'] is! Map<String, Object?> ||
            schema['additionalProperties'] != false) {
          throw const FormatException(
            'Command requires a closed object argsSchema',
          );
        }
      }
    }
  }
  final schema = manifest.document['schema'] as Map<String, Object?>?;
  final migrations = schema?['migrations'];
  if (migrations is String) _directory(root, migrations);
  final l10n = manifest.document['l10n'] as Map<String, Object?>?;
  if (l10n != null) {
    final path = l10n['dir']! as String;
    _directory(root, path);
    for (final locale in l10n['supported']! as List<Object?>) {
      final arb = jsonDecode(
        _file(root, '$path/${manifest.key}_$locale.arb').readAsStringSync(),
      );
      if (arb is! Map<String, Object?>) {
        throw const FormatException('Invalid ARB');
      }
    }
  }
  return manifest;
}

String _safe(String relative) {
  final path = relative.endsWith('/')
      ? relative.substring(0, relative.length - 1)
      : relative;
  if (path.isEmpty ||
      !RegExp(r'^[a-zA-Z0-9_./-]+$').hasMatch(path) ||
      path.split('/').any((s) => s.isEmpty || s == '.' || s == '..')) {
    throw const FormatException('Unsafe relative path');
  }
  return path;
}

File _file(String root, String path) {
  final file = File('$root/${_safe(path)}');
  if (FileSystemEntity.typeSync(file.path, followLinks: false) !=
          FileSystemEntityType.file ||
      !file.resolveSymbolicLinksSync().startsWith(
        '$root${Platform.pathSeparator}',
      )) {
    throw const FormatException('Missing or escaped file');
  }
  return file;
}

void _directory(String root, String path) {
  final directory = Directory('$root/${_safe(path)}');
  if (FileSystemEntity.typeSync(directory.path, followLinks: false) !=
          FileSystemEntityType.directory ||
      !directory.resolveSymbolicLinksSync().startsWith(
        '$root${Platform.pathSeparator}',
      )) {
    throw const FormatException('Missing or escaped directory');
  }
}

/// Narrow source policy, deliberately conservative. RegHub still owns the full
/// dependency/CVE/security review; local source scans are not an OS sandbox.
void validateModuleSources(Directory directory) {
  final pubspec = loadYaml(
    _file(
      directory.resolveSymbolicLinksSync(),
      'pubspec.yaml',
    ).readAsStringSync(),
  );
  if (pubspec is! YamlMap) throw const FormatException('Invalid pubspec');
  for (final group in [
    'dependencies',
    'dev_dependencies',
    'dependency_overrides',
  ]) {
    final deps = pubspec[group];
    if (deps != null && deps is! YamlMap) {
      throw const FormatException('Invalid dependencies');
    }
    if (deps is YamlMap) {
      for (final dependency in deps.keys) {
        if (dependency is! String) {
          throw const FormatException('Invalid dependency name');
        }
        if (dependency.startsWith('axioma_') &&
            !_publicPackages.contains(dependency)) {
          throw const FormatException('Private SDK dependency');
        }
      }
    }
  }
  for (final file in _reviewFiles(directory)) {
    if (!file.path.endsWith('.dart')) continue;
    final source = file.readAsStringSync();
    final parsed = parseString(
      content: source,
      path: file.path,
      throwIfDiagnostics: false,
    );
    if (parsed.errors.isNotEmpty) {
      throw const FormatException('Malformed Dart source');
    }
    final root = directory.resolveSymbolicLinksSync();
    final production = file.path.startsWith('$root/lib/');
    for (final directive in parsed.unit.directives) {
      final uris = switch (directive) {
        ImportDirective() => <String?>[
          directive.uri.stringValue,
          ...directive.configurations.map((c) => c.uri.stringValue),
        ],
        ExportDirective() => <String?>[
          directive.uri.stringValue,
          ...directive.configurations.map((c) => c.uri.stringValue),
        ],
        PartDirective() => <String?>[directive.uri.stringValue],
        _ => const <String?>[],
      };
      for (final uri in uris) {
        if (uri == null) throw const FormatException('Invalid source URI');
        final parsedUri = Uri.parse(uri);
        if (parsedUri.scheme == 'package') {
          final segments = parsedUri.path.split('/');
          final package = segments.first;
          if (package.startsWith('axioma_') &&
              (!_publicPackages.contains(package) ||
                  parsedUri.path != '$package/$package.dart')) {
            throw const FormatException('Private SDK import');
          }
        } else if (parsedUri.scheme == 'dart') {
          if (production &&
              {'io', 'ffi', 'mirrors', 'isolate'}.contains(parsedUri.path)) {
            throw const FormatException('Forbidden module API');
          }
        } else if (parsedUri.hasScheme || parsedUri.hasAuthority) {
          throw const FormatException('External source URI');
        } else {
          final target = File.fromUri(file.uri.resolveUri(parsedUri));
          if (!target.resolveSymbolicLinksSync().startsWith('$root/')) {
            throw const FormatException('Escaped source import');
          }
        }
      }
    }
    if (production &&
        RegExp(
          r'\b(?:Process|Isolate|HttpClient|Socket|customStatement|customSelect|executeSql)\b',
        ).hasMatch(source)) {
      throw const FormatException('Forbidden module API');
    }
  }
}

const _publicPackages = {
  'axioma_contracts',
  'axioma_module_api',
  'axioma_dev_runtime',
  'axioma_cli',
  'axioma_dev_sdk',
};
const _trees = {'lib', 'test', 'axf', 'schemas', 'migrations', 'l10n'};
const _rootFiles = {
  'manifest.yaml',
  'pubspec.yaml',
  'pubspec.lock',
  'README.md',
  'CHANGELOG.md',
  'LICENSE',
  'analysis_options.yaml',
};
List<File> _reviewFiles(Directory directory) {
  final root = directory.resolveSymbolicLinksSync();
  final files = <File>[];
  void collect(Directory dir, [int depth = 0]) {
    if (depth > 32) throw const FormatException('Excessive source nesting');
    for (final entity in dir.listSync(followLinks: false)) {
      if (entity is Link) {
        throw const FormatException('Symlinks are not reviewable source');
      }
      if (entity is Directory) {
        collect(entity, depth + 1);
      } else if (entity is File) {
        files.add(_file(root, entity.path.substring(root.length + 1)));
        if (files.length > 10000) throw const FormatException('Too many files');
      }
    }
  }

  for (final entity in Directory(root).listSync(followLinks: false)) {
    final name = entity.uri.pathSegments.where((s) => s.isNotEmpty).last;
    if (_trees.contains(name)) {
      if (entity is! Directory) {
        throw const FormatException('Source tree must be a directory');
      }
      collect(entity);
    } else if (_rootFiles.contains(name)) {
      if (entity is! File) {
        throw const FormatException('Source entry must be a file');
      }
      files.add(_file(root, name));
    } else if (!{
      '.dart_tool',
      '.git',
      'build',
      '.idea',
      '.vscode',
    }.contains(name)) {
      // Reject, do not silently include credentials or hide them in an archive.
      throw const FormatException('Unreviewed root entry');
    }
  }
  files.sort((a, b) => a.path.compareTo(b.path));
  if (files.length > 10000) {
    throw const FormatException('Too many source files');
  }
  var total = 0;
  for (final file in files) {
    total += file.lengthSync();
    if (file.lengthSync() > 8 * 1024 * 1024 || total > 32 * 1024 * 1024) {
      throw const FormatException('Oversized source package');
    }
    final name = file.path.substring(root.length + 1);
    if (RegExp(
      r'(?:^|/)(?:\.[^/]+|[^/]*\.(?:pem|key|p12|pfx|zip|gz|sqlite|db))$',
      caseSensitive: false,
    ).hasMatch(name)) {
      throw const FormatException('Sensitive/unreviewed source file');
    }
    final text = utf8.decode(file.readAsBytesSync());
    if (RegExp(
      r'-----BEGIN (?:RSA |EC |OPENSSH )?PRIVATE KEY-----|AKIA[0-9A-Z]{16}|(?:ghp_|github_pat_)[a-zA-Z0-9_]{20,}|(?:password|api[_-]?key|secret|access[_-]?token)\s*[:=]\s*["\x27][^"\x27\s]{8,}["\x27]',
      caseSensitive: false,
    ).hasMatch(text)) {
      throw const FormatException('Potential credential in source');
    }
  }
  return files;
}

/// Packs only reviewed sources. No network operation is performed.
ModuleArtifact packageModule(Directory directory) {
  final manifest = validateModule(directory);
  validateModuleSources(directory);
  final root = directory.resolveSymbolicLinksSync();
  final archive = Archive();
  final names = <String>[];
  final fileHashes = <String, String>{};
  for (final file in _reviewFiles(directory)) {
    final name = file.path
        .substring(root.length + 1)
        .replaceAll(Platform.pathSeparator, '/');
    final bytes = file.readAsBytesSync();
    names.add(name);
    fileHashes[name] = sha256.convert(bytes).toString();
    archive.addFile(
      ArchiveFile(name, bytes.length, bytes)
        ..lastModTime = 315532800
        ..mode = 0x81a4,
    );
  }
  final metadata = utf8.encode(
    jsonEncode({
      'schema_version': 'axioma-source-artifact/v1',
      'plugin_key': manifest.key,
      'version': manifest.version.toString(),
      'sdk': developerSdkVersion,
      'files': fileHashes,
      'uploaded': false,
    }),
  );
  archive.addFile(
    ArchiveFile('artifact.json', metadata.length, metadata)
      ..lastModTime = 315532800
      ..mode = 0x81a4,
  );
  final bytes = ZipEncoder().encode(archive, modified: DateTime.utc(1980));
  return ModuleArtifact(
    List.unmodifiable(bytes),
    sha256.convert(bytes).toString(),
    List.unmodifiable(names),
  );
}

/// Creates a minimal headless plugin and executable contract test.
/// sdkPath opts into local public-package overrides for the unpublished SDK.
void createModule(Directory destination, String key, {String? sdkPath}) {
  if (!RegExp(r'^plg_[a-z][a-z0-9_]*$').hasMatch(key)) {
    throw const FormatException('Invalid plugin key');
  }
  if (destination.existsSync()) {
    throw const FileSystemException('Destination already exists');
  }
  final suffix = key.substring(4);
  final words = suffix
      .split('_')
      .map(
        (part) => '${part[0].toUpperCase()}${part.substring(1)}',
      );
  final className = '${words.join()}Plugin';
  final overrides = <String, Object?>{};
  if (sdkPath != null) {
    final publicRoot = Directory(sdkPath).resolveSymbolicLinksSync();
    for (final package in _publicPackages.toList()..sort()) {
      final path = '$publicRoot/$package';
      if (!File('$path/pubspec.yaml').existsSync()) {
        throw const FormatException('Missing public SDK package');
      }
      overrides[package] = {'path': path};
    }
  }
  final pubspec = {
    'name': key,
    'version': '0.1.0',
    'publish_to': 'none',
    'environment': {'sdk': '^3.12.0'},
    'dependencies': {'axioma_dev_sdk': developerSdkVersion},
    'dev_dependencies': {'test': 'any'},
    if (overrides.isNotEmpty) 'dependency_overrides': overrides,
  };
  final manifest = {
    'manifestVersion': 1,
    'plugin_key': key,
    'name': {'ru': suffix},
    'publisher': 'local-developer',
    'version': '0.1.0',
    'host': {'aifina': '>=0.1.0 <0.2.0'},
    'targets': ['aifina'],
    'profiles': ['standalone'],
    'permissions': <String, Object?>{},
    'contributes': <String, Object?>{},
  };
  final manifestJson = jsonEncode(manifest);
  destination.createSync(recursive: true);
  void write(String path, String content) {
    final file = File('${destination.path}/$path');
    file.parent.createSync(recursive: true);
    file.writeAsStringSync(content);
  }

  // JSON is a strict YAML subset, without shell/yaml quoting interpolation.
  write(
    'pubspec.yaml',
    '${const JsonEncoder.withIndent('  ').convert(pubspec)}\n',
  );
  write(
    'manifest.yaml',
    '${const JsonEncoder.withIndent('  ').convert(manifest)}\n',
  );
  write(
    'lib/$key.dart',
    """
import 'package:axioma_dev_sdk/axioma_dev_sdk.dart';

final class $className extends AxiomaPlugin {
  @override
  PluginManifest get manifest =>
      ModuleManifestParser().loadJson(r'''$manifestJson''');
  @override
  Future<void> register(AxiomaContext context) async {
    for (final declaration in manifest.contributions) {
      context.registerPluginContribution(
        ModuleBinding(declaration, Object()), owner: this,
      );
    }
  }
  @override
  Future<void> unload(AxiomaContext context) async =>
      context.removePluginContributions(this);
}
""",
  );
  write(
    'test/contract_test.dart',
    """
import 'package:axioma_dev_sdk/axioma_dev_sdk.dart';
import 'package:$key/$key.dart';
import 'package:test/test.dart';

void main() {
  test('plugin contracts', () async {
    final report = await PluginContractTests(
      createPlugin: $className.new,
      createContext: (manifest) => FakeAxiomaContext(manifest: manifest,
        orgId: OrgId(Ulid.parse('01ARZ3NDEKTSV4RRFFQ69G5FAV'))),
    ).run();
    expect(report.checks, contains('unload-preserves-data'));
  });
}
""",
  );
  write(
    'README.md',
    '# $key\n\nHeadless SDK module. Add declarations, handlers and '
        'owning-layer validators together.\nRun dart pub get, dart test and '
        'axioma manifest validate.\nSource packaging does not publish '
        'to RegHub.\n',
  );
  write('CHANGELOG.md', '# 0.1.0\n\nInitial local module.\n');
}

/// Checks only an explicitly known SDK host baseline. Equality is conservative:
/// any public model drift requires baseline review, including additive changes.
Future<void> checkModuleApi(
  Directory module, {
  required String host,
  required Directory sdkRoot,
  required Directory baselines,
}) async {
  final version = Version.parse(host);
  final manifest = validateModule(module);
  if (!manifest.targets.every(
    (product) => VersionConstraint.parse(
      manifest.host[product]! as String,
    ).allows(version),
  )) {
    throw const FormatException('Host outside declared ranges');
  }
  validateModuleSources(module);
  final indexFile = File('${baselines.path}/index.json');
  final index =
      jsonDecode(indexFile.readAsStringSync()) as Map<String, Object?>;
  if (index['schema_version'] != 'axioma-api-baselines/v1' ||
      index['tool'] != 'dart_apitool/0.23.2' ||
      index['host'] != host) {
    throw const FormatException('Unknown host/tool baseline');
  }
  final packages = index['packages']! as Map<String, Object?>;
  if (packages.keys.toSet().difference(_publicPackages).isNotEmpty ||
      packages.length != _publicPackages.length) {
    throw const FormatException('Incomplete baseline');
  }
  // Type checking is meaningful only against the same SDK whose API is pinned.
  var configRoot = module.absolute;
  while (!File(
    '${configRoot.path}/.dart_tool/package_config.json',
  ).existsSync()) {
    if (configRoot.parent.path == configRoot.path) {
      throw const FormatException(
        'Resolve module dependencies before api-check',
      );
    }
    configRoot = configRoot.parent;
  }
  final configFile = File('${configRoot.path}/.dart_tool/package_config.json');
  final config =
      jsonDecode(configFile.readAsStringSync()) as Map<String, Object?>;
  final resolved = config['packages']! as List<Object?>;
  for (final name in _publicPackages) {
    final matches = resolved.cast<Map<String, Object?>>().where(
      (p) => p['name'] == name,
    );
    if (matches.length != 1 ||
        matches.single['rootUri'] is! String ||
        matches.single['packageUri'] != 'lib/') {
      throw const FormatException('Incomplete public SDK resolution');
    }
    final actual = Directory.fromUri(
      configFile.uri.resolve(matches.single['rootUri']! as String),
    );
    if (actual.resolveSymbolicLinksSync() !=
        Directory('${sdkRoot.path}/$name').resolveSymbolicLinksSync()) {
      throw const FormatException('Module resolved a different SDK');
    }
  }
  final analysis = await Process.run(Platform.resolvedExecutable, [
    'analyze',
    '--fatal-warnings',
    'lib',
  ], workingDirectory: module.path);
  if (analysis.exitCode != 0) {
    throw const FormatException('Module uses invalid APIs');
  }
  final installed = await Process.run(Platform.resolvedExecutable, [
    'pub',
    'global',
    'list',
  ]);
  if (installed.exitCode != 0 ||
      !(installed.stdout as String)
          .split('\n')
          .contains('dart_apitool 0.23.2')) {
    throw const FormatException('Install pinned dart_apitool 0.23.2');
  }
  final temp = Directory.systemTemp.createTempSync('axioma-api-');
  try {
    for (final entry in packages.entries) {
      final row = entry.value! as Map<String, Object?>;
      final baseline = _file(
        baselines.resolveSymbolicLinksSync(),
        row['path']! as String,
      );
      if (sha256.convert(baseline.readAsBytesSync()).toString() !=
          row['sha256']) {
        throw const FormatException('Baseline digest mismatch');
      }
      final output = File('${temp.path}/${entry.key}.json');
      final process = await Process.run(Platform.resolvedExecutable, [
        'pub',
        'global',
        'run',
        'dart_apitool:main',
        'extract',
        '--input',
        '${sdkRoot.path}/${entry.key}',
        '--output',
        output.path,
        '--no-analyze-platform-constraints',
      ]);
      if (process.exitCode != 0 || !output.existsSync()) {
        throw const FormatException('Public API extraction failed');
      }
      if (canonicalApiModel(jsonDecode(baseline.readAsStringSync())) !=
          canonicalApiModel(jsonDecode(output.readAsStringSync()))) {
        throw const FormatException('Public API baseline changed');
      }
    }
  } finally {
    temp.deleteSync(recursive: true);
  }
}

/// Stable dart_apitool model representation, excluding machine-local package
/// path.
String canonicalApiModel(Object? value) => jsonEncode(_normalize(value));
Object? _normalize(Object? value) => switch (value) {
  Map<String, Object?>() => {
    for (final key in value.keys.toList()..sort())
      if (key != 'packagePath') key: _normalize(value[key]),
  },
  List<Object?>() => value.map(_normalize).toList(),
  _ => value,
};
