import 'package:axioma_module_api/axioma_module_api.dart';

export 'package:axioma_module_api/axioma_module_api.dart' show PluginManifest;

/// Compatibility facade over the normative module_api parser.
final class ManifestLoader {
  final _parser = ModuleManifestParser();

  /// Parses the canonical YAML transport.
  PluginManifest loadYaml(String source) => _parser.loadYaml(source);

  /// Parses canonical JSON.
  PluginManifest loadJson(String source) => _parser.loadJson(source);

  /// Validates a decoded declaration at its source owner.
  PluginManifest load(Object? source) => _parser.load(source);
}
