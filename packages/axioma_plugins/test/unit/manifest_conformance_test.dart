import 'dart:convert';
import 'package:axioma_module_api/axioma_module_api.dart';
import 'package:axioma_plugins/axioma_plugins.dart';
import 'package:test/test.dart';

void main() {
  test(
    'loader delegates normative acceptance and diagnostics to source owner',
    () {
      final source = <String, Object?>{
        'manifestVersion': 1,
        'plugin_key': 'plg_demo',
        'name': {'ru': 'Demo'},
        'publisher': 'vendor',
        'version': '1.0.0',
        'host': {'aifina': '^0.1.0'},
        'targets': ['aifina'],
        'profiles': ['standalone'],
      };
      final owner = ModuleManifestParser();
      final loader = ManifestLoader();
      expect(loader.load(source).document, owner.load(source).document);
      expect(
        loader.loadYaml(jsonEncode(source)).document,
        owner.loadJson(jsonEncode(source)).document,
      );
      source['sdkConstraint'] = 'any';
      Object? failure(Object Function() action) {
        try {
          action();
        } on FormatException catch (e) {
          return e.message;
        }
        return null;
      }

      expect(
        failure(() => loader.load(source)),
        failure(() => owner.load(source)),
      );
    },
  );
}
