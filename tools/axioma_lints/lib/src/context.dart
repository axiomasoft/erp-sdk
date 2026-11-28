import 'package:analyzer/analysis_rule/rule_context.dart';
import 'package:yaml/yaml.dart';

/// Reads the actual package identity, including for files outside lib/.
String? packageName(RuleContext context) {
  final file = context.package?.root.getFile('pubspec.yaml');
  if (file == null || !file.exists) return null;
  final yaml = loadYaml(file.readAsStringSync());
  return yaml is YamlMap ? yaml['name'] as String? : null;
}
