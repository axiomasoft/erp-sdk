import 'dart:convert';
import 'dart:io';

import 'package:axioma_dev_sdk/axioma_dev_sdk.dart';
import 'package:example_plugin/example_plugin.dart';
import 'package:test/test.dart';

OrgId get org => OrgId(Ulid.parse('01ARZ3NDEKTSV4RRFFQ69G5FAV'));
void main() {
  test('example runs contract kit with real file validator', () async {
    final disk = validateModule(Directory.current);
    expect(
      jsonEncode(disk.document),
      jsonEncode(ExamplePlugin().manifest.document),
    );
    final report = await PluginContractTests(
      createPlugin: ExamplePlugin.new,
      createContext: (manifest) =>
          FakeAxiomaContext(manifest: manifest, orgId: org),
      hooks: PluginContractHooks(
        validateFiles: () async {
          validateModule(Directory.current);
        },
      ),
    ).run();
    expect(
      report.checks,
      containsAll(['files', 'exact-registration', 'revocation']),
    );
  });
  test(
    'declared command intersects caller grant; unload keeps sample data',
    () async {
      final plugin = ExamplePlugin();
      final ctx = FakeAxiomaContext(
        manifest: plugin.manifest,
        orgId: org,
        abilities: {'plg_example.echo'},
      );
      ctx.data.bind<FakeRepository>('plg_example_item', (store) => store);
      final repo = ctx.data.repository<FakeRepository>()
        ..write('one', {'value': 42});
      await plugin.register(ctx);
      final success = await ctx.commands.dispatch<Object?, Object?>(
        ctx.command('plg_example.echo', {'text': 'hello'}),
      );
      expect(success.valueOrNull, {'text': 'hello'});
      ctx.authz.revokeAbility('plg_example.echo');
      expect(
        (await ctx.commands.dispatch<Object?, Object?>(
          ctx.command('plg_example.echo', null),
        )).isErr,
        isTrue,
      );
      await ctx.events.deliver(ctx.event('document.posted'));
      await ctx.events.drain();
      expect(plugin.receivedEvents, 1);
      await plugin.unload(ctx);
      await ctx.events.deliver(ctx.event('document.posted'));
      await ctx.events.drain();
      expect(plugin.receivedEvents, 1);
      expect(repo.read('one'), {'value': 42});
      await ctx.revoke();
      expect(() => repo.read('one'), throwsA(isA<PermissionFailure>()));
      expect(ctx.data.snapshot, isNotEmpty);
    },
  );
}
