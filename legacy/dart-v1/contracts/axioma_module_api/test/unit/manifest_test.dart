import 'dart:convert';
import 'dart:io';
import 'package:axioma_module_api/axioma_module_api.dart';
import 'package:test/test.dart';

Map<String, Object?> manifest() => {
  'manifestVersion': 1,
  'plugin_key': 'plg_demo',
  'name': {'ru': 'Demo'},
  'publisher': 'vendor',
  'version': '1.0.0',
  'host': {'aifina': '>=0.1.0 <1.0.0'},
  'targets': ['aifina'],
  'profiles': ['standalone'],
  'contributes': {
    'commands': [
      {
        'id': 'plg_demo.read',
        'permission': 'plg_demo.read',
        'params': 'schemas/read.json',
        'mcpTool': {'tier': 0},
        'targetClass': 'command',
        'requiresCapability': 'reports',
      },
    ],
  },
};
void main() {
  test('normative schema has a closed structural contribution catalog', () {
    final schema =
        jsonDecode(File('schema/manifest.schema.json').readAsStringSync())
            as Map<String, Object?>;
    expect(schema['additionalProperties'], false);
    final props = schema['properties']! as Map<String, Object?>;
    final contributes = props['contributes']! as Map<String, Object?>;
    expect(
      (contributes['properties']! as Map).keys,
      ModuleContributionKind.values.map((k) => k.name),
    );
  });
  test('typed JSON/YAML roundtrip and deeply immutable data', () {
    final parser = ModuleManifestParser();
    final source = manifest();
    final parsed = parser.load(source);
    expect(
      parser.loadJson(jsonEncode(parsed.document)).document,
      parsed.document,
    );
    final c = parsed.contributions.single;
    expect(c.mcpTier, 0);
    expect(c.targetClass, 'command');
    expect(c.requiredCapability, 'reports');
    expect(() => c.document['permission'] = 'other', throwsUnsupportedError);
    expect(parser.loadYaml(jsonEncode(source)).document, parsed.document);
  });
  test(
    'unknown fields, unsafe namespace and missing tool tier are rejected',
    () {
      final parser = ModuleManifestParser();
      for (final root in ['tools', 'sdkConstraint', 'abilities']) {
        expect(
          () => parser.load(manifest()..[root] = []),
          throwsFormatException,
        );
      }
      final source = manifest();
      final commands = (source['contributes']! as Map)['commands'] as List;
      final command = commands.single as Map;
      command['mcpTool'] = <String, Object?>{};
      expect(() => parser.load(source), throwsFormatException);
      command['mcpTool'] = {'tier': 0};
      command['id'] = 'core.foreign';
      expect(() => parser.load(source), throwsFormatException);
      command['id'] = 'plg_demo.read';
      command['targetClass'] = 'nav';
      expect(() => parser.load(source), throwsFormatException);
    },
  );
}
