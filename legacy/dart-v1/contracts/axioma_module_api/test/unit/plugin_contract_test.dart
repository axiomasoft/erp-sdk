import 'package:axioma_contracts/axioma_contracts.dart';
import 'package:axioma_module_api/axioma_module_api.dart';
import 'package:test/test.dart';

void main() {
  test(
    'existing context adapters compile without registration methods',
    () async {
      final ctx = OldContext();
      final plugin = EmptyPlugin();
      await plugin.register(ctx);
      await plugin.unload(ctx);
      expect(
        () => ctx.removePluginContributions(plugin),
        throwsUnsupportedError,
      );
      final declaration = ModuleManifestParser()
          .load({
            'manifestVersion': 1,
            'plugin_key': 'plg_demo',
            'name': {'ru': 'Demo'},
            'publisher': 'local',
            'version': '0.1.0',
            'host': {'aifina': '^0.1.0'},
            'targets': ['aifina'],
            'profiles': ['standalone'],
            'contributes': {
              'screens': [
                {
                  'id': 'plg_demo.screen',
                  'axf': 'screen.axf',
                  'entity': 'plg_demo_item',
                },
              ],
            },
          })
          .contributions
          .single;
      expect(
        () => ctx.registerPluginContribution(
          ModuleBinding(declaration, Object()),
          owner: plugin,
        ),
        throwsUnsupportedError,
      );
    },
  );
}

final class EmptyPlugin extends AxiomaPlugin {
  @override
  PluginManifest get manifest => throw UnimplementedError();
  @override
  Future<void> register(AxiomaContext context) async {}
}

final class OldContext extends AxiomaContext {
  @override
  Authz get authz => throw UnimplementedError();
  @override
  CommandBus get commands => throw UnimplementedError();
  @override
  DataAccess get data => throw UnimplementedError();
  @override
  EventBus get events => throw UnimplementedError();
  @override
  McpRegistry get mcp => throw UnimplementedError();
  @override
  RouterRegistry get router => throw UnimplementedError();
  @override
  Scheduler get scheduler => throw UnimplementedError();
  @override
  Session get session => throw UnimplementedError();
  @override
  UiRegistry get ui => throw UnimplementedError();
}
