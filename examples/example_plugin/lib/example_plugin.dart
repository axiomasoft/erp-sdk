import 'package:axioma_dev_sdk/axioma_dev_sdk.dart';

/// Minimal compiled module using only the pinned public developer kit.
final class ExamplePlugin extends AxiomaPlugin {
  /// Parses the same normative document shipped in manifest.yaml.
  ExamplePlugin() : manifest = ModuleManifestParser().loadJson(_manifest);
  @override
  final PluginManifest manifest;

  /// Number of delivered host fixture events.
  int receivedEvents = 0;
  @override
  Future<void> register(AxiomaContext context) async {
    Future<Result<Object?>> handler(Object? payload) async =>
        Result.ok(payload);
    for (final declaration in manifest.contributions) {
      context.registerPluginContribution(
        ModuleBinding(declaration, handler),
        owner: this,
      );
    }
    context.events.subscribe('document.posted', (_) async {
      receivedEvents++;
    }, owner: this);
  }

  @override
  Future<void> unload(AxiomaContext context) async {
    context.removePluginContributions(this);
  }
}

// JSON transport is shared with manifest.yaml; parity is tested.
const _manifest = '''
{"manifestVersion":1,"plugin_key":"plg_example","name":{"ru":"Пример SDK"},"publisher":"sdk-example","version":"0.1.0","host":{"aifina":">=0.1.0 <0.2.0"},"targets":["aifina"],"profiles":["standalone"],"permissions":{"entities":["plg_example_item"],"tools":["plg_example.echo"],"events":{"subscribe":["document.posted"],"emit":["plg_example.changed"]}},"contributes":{"commands":[{"id":"plg_example.echo","permission":"plg_example.echo","params":"schemas/echo.json","mcpTool":{"tier":0}}]}}
''';
