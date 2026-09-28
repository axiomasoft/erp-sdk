import 'dart:io';

import 'package:axioma_dev_sdk/axioma_dev_sdk.dart';
import 'package:test/test.dart';

void main() {
  test('one dependency exposes all four public SDK surfaces', () {
    final cli = AxiomaCli(output: StringBuffer(), error: StringBuffer());
    expect(cli, isNotNull);
    expect(developerSdkVersion, '0.1.0');
    final manifest = ModuleManifestParser().load({
      'manifestVersion': 1,
      'plugin_key': 'plg_test',
      'name': {'ru': 'Test'},
      'publisher': 'local',
      'version': '0.1.0',
      'host': {'aifina': '^0.1.0'},
      'targets': ['aifina'],
      'profiles': ['standalone'],
    });
    final ctx = FakeAxiomaContext(
      manifest: manifest,
      orgId: OrgId(Ulid.parse('01ARZ3NDEKTSV4RRFFQ69G5FAV')),
    );
    expect(ctx, isA<AxiomaContext>());
    expect(ctx.data, isA<DataAccess>());
  });
  test('meta package exact pins and public isolation', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();
    for (final package in [
      'axioma_cli',
      'axioma_contracts',
      'axioma_dev_runtime',
      'axioma_module_api',
    ]) {
      expect(pubspec, contains('$package: 0.1.0'));
    }
    final contracts = Directory('..');
    for (final file
        in contracts
            .listSync(recursive: true, followLinks: false)
            .whereType<File>()
            .where(
              (f) => f.path.contains('/lib/') && f.path.endsWith('.dart'),
            )) {
      final source = file.readAsStringSync();
      final forbidden = RegExp(
        r'''(?:import|export)\s+['"]package:axioma_(?:core|data|utils|plugins|ui|mcp)/''',
      );
      expect(source, isNot(matches(forbidden)), reason: file.path);
    }
  });
}
