import 'dart:async';

import 'package:axioma_contracts/axioma_contracts.dart';
import 'package:axioma_core/axioma_core.dart';
import 'package:axioma_plugins/axioma_plugins.dart';
import 'package:pub_semver/pub_semver.dart';
import 'package:test/test.dart';

Map<String, Object?> manifest({String key = 'plg_demo', int lane = 1}) => {
  'manifestVersion': lane,
  'plugin_key': key,
  'name': {'ru': 'Demo'},
  'publisher': 'vendor',
  'version': '1.0.0',
  'host': {'aifina': '>=0.1.0 <1.0.0', 'airesto': '>=2.0.0 <3.0.0'},
  'targets': ['aifina', 'airesto'],
  'profiles': ['standalone'],
};

void main() {
  late Store store;
  late Target routes;
  late Target tools;
  late CommandRegistry commands;
  late Bus bus;
  late PluginRegistry registry;
  setUp(() {
    store = Store();
    routes = Target();
    tools = Target();
    commands = CommandRegistry();
    bus = Bus();
    registry = PluginRegistry(
      orgId: 'org_a',
      activationStore: store,
      compatGate: CompatGate(
        manifestVersion: 1,
        product: 'aifina',
        sdkVersion: Version.parse('0.1.0'),
        profile: 'standalone',
      ),
      dispatcher: ContributionDispatcher({
        'screens': routes,
        'tools': tools,
        'commands': CommandContributionTarget(commands),
        'subscribe': SubscriptionContributionTarget(
          bus,
          isKnown: (pattern) => pattern == 'document.posted',
        ),
      }),
    );
  });

  test('strict schema rejects root and nested unknowns and freezes input', () {
    final source = manifest()..['unknown'] = true;
    expect(() => ManifestLoader().load(source), throwsFormatException);
    source.remove('unknown');
    source['permissions'] = {
      'events': {'subscribe': <String>[], 'unknown': true},
    };
    expect(() => ManifestLoader().load(source), throwsFormatException);
    source['permissions'] = {
      'reads': ['party_party'],
    };
    final loaded = ManifestLoader().load(source);
    (source['permissions']! as Map<String, Object?>)['reads'] = [
      'doc_document',
    ];
    expect(
      PermissionEnforcement(
        loaded,
      ).allows(PluginCapability.read, 'party_party'),
      isTrue,
    );
    expect(() => loaded.document['version'] = '2.0.0', throwsUnsupportedError);
    expect(
      () => ManifestLoader().load(manifest()..['host'] = '>=1.0.0'),
      throwsFormatException,
    );
  });

  test(
    'deny-by-default on every capability; abilities derive from declarations',
    () {
      final m = manifest()
        ..['permissions'] = {
          'entities': ['plg_demo_item'],
          'reads': ['party_party'],
          'writes_via_commands': ['core.saveDocument'],
          'events': {
            'subscribe': ['document.posted'],
            'emit': ['plg_demo.changed'],
          },
          'tools': ['plg_demo.post'],
          'network': {
            'allowedDomains': ['api.example'],
          },
        }
        ..['contributes'] = {
          'commands': [
            {
              'id': 'plg_demo.post',
              'permission': 'plg_demo.item.post',
              'params': 'post.json',
            },
          ],
        };
      final enforcement = PermissionEnforcement(ManifestLoader().load(m));
      final allowed = {
        PluginCapability.entity: 'plg_demo_item',
        PluginCapability.read: 'party_party',
        PluginCapability.command: 'core.saveDocument',
        PluginCapability.subscribe: 'document.posted',
        PluginCapability.emit: 'plg_demo.changed',
        PluginCapability.tool: 'plg_demo.post',
        PluginCapability.network: 'api.example',
        PluginCapability.ability: 'plg_demo.item.post',
      };
      for (final capability in PluginCapability.values) {
        expect(enforcement.allows(capability, allowed[capability]!), isTrue);
        expect(enforcement.allows(capability, 'undeclared'), isFalse);
        expect(enforcement.require(capability, 'undeclared'), isA<Err<void>>());
      }
      final empty = PermissionEnforcement(ManifestLoader().load(manifest()));
      for (final capability in PluginCapability.values) {
        expect(empty.allows(capability, allowed[capability]!), isFalse);
      }
    },
  );

  test(
    'compiled startup continues after incompatible lane, before schema parsing',
    () async {
      final future = manifest(key: 'plg_future', lane: 2)
        ..['futureField'] = true;
      final outcomes = await registry.loadCompiled(
        CompiledRegistry([
          CompiledPlugin(manifest: future, handlers: {}),
          CompiledPlugin(manifest: manifest(), handlers: {}),
        ]),
      );
      expect(outcomes.map((p) => p.status), [
        PluginStatus.active,
        PluginStatus.disabled,
      ]);
      expect(outcomes.last.reason, 'manifest_lane');
      expect(store.calls, ['org_a:plg_demo']);
      expect(
        () => registry.load(CompiledPlugin(manifest: future, handlers: {})),
        throwsStateError,
      );
    },
  );

  test(
    'host uses only current product range; profile and flags disable',
    () async {
      final bad = manifest()
        ..['host'] = {'aifina': '>=2.0.0', 'airesto': '>=0.1.0'};
      expect(
        (await registry.load(
          CompiledPlugin(manifest: bad, handlers: {}),
        )).reason,
        'sdk_constraint',
      );
      await registry.unload('plg_demo');
      final profile = manifest()..['profiles'] = ['cloud'];
      expect(
        (await registry.load(
          CompiledPlugin(manifest: profile, handlers: {}),
        )).reason,
        'deploy_profile',
      );
      await registry.unload('plg_demo');
      store.state = const PluginActivation(installed: true, enabled: false);
      expect(
        (await registry.load(
          CompiledPlugin(manifest: manifest(), handlers: {}),
        )).reason,
        'activation_disabled',
      );
      await registry.unload('plg_demo');
      store.state = const PluginActivation(installed: false, enabled: true);
      expect(
        (await registry.load(
          CompiledPlugin(manifest: manifest(), handlers: {}),
        )).status,
        PluginStatus.disabled,
      );
    },
  );

  test(
    'concurrent duplicate load and unload serialize across durable read',
    () async {
      store.wait = Completer<void>();
      final p = CompiledPlugin(manifest: manifest(), handlers: {});
      final first = registry.load(p);
      final duplicate = registry.load(p);
      final assertion = expectLater(duplicate, throwsStateError);
      final unload = registry.unload('plg_demo');
      await Future<void>.delayed(Duration.zero);
      expect(store.calls.length, 1);
      store.wait!.complete();
      await first;
      await assertion;
      await unload;
      expect(registry.plugins, isEmpty);
    },
  );

  test(
    'missing and undeclared handlers fail before any registration',
    () async {
      final m = richManifest();
      await expectLater(
        registry.load(CompiledPlugin(manifest: m, handlers: {})),
        throwsStateError,
      );
      expect(routes.entries, isEmpty);
      expect(commands.all, isEmpty);
      expect(registry.plugins, isEmpty);
      await expectLater(
        registry.load(
          CompiledPlugin(
            manifest: manifest(),
            handlers: {'screens:plg_demo.hidden': Object()},
          ),
        ),
        throwsStateError,
      );
    },
  );

  test(
    'unload removes commands, subscriptions, routes and tools; reload succeeds',
    () async {
      final p = CompiledPlugin(
        manifest: richManifest(),
        handlers: richHandlers(),
      );
      await registry.load(p);
      expect(commands.all.length, 1);
      expect(routes.entries.length, 1);
      expect(tools.entries.length, 1);
      expect(bus.handlers.length, 1);
      await registry.unload('plg_demo');
      expect(commands.all, isEmpty);
      expect(routes.entries, isEmpty);
      expect(tools.entries, isEmpty);
      expect(bus.handlers, isEmpty);
      expect(bus.unsubscribed, hasLength(1));
      await registry.unload('plg_demo');
      await registry.load(p);
      expect(commands.all.length, 1);
    },
  );

  test('partial registration failure rolls back and permits retry', () async {
    tools.fail = true;
    final p = CompiledPlugin(
      manifest: richManifest(),
      handlers: richHandlers(),
    );
    await expectLater(registry.load(p), throwsStateError);
    expect(commands.all, isEmpty);
    expect(routes.entries, isEmpty);
    expect(tools.entries, isEmpty);
    expect(bus.handlers, isEmpty);
    expect(registry.plugins, isEmpty);
    tools.fail = false;
    await registry.load(p);
    expect(registry.plugins.single.status, PluginStatus.active);
  });

  test(
    'contribution collision preserves existing owner and unload isolation',
    () async {
      final target = Target();
      final dispatcher = ContributionDispatcher({'fields': target});
      final first = Object();
      final second = Object();
      PluginManifest fields(String key) => ManifestLoader().load(
        manifest(key: key)
          ..['contributes'] = {
            'fields': [
              {
                'entity': 'party_party',
                'field_key': 'shared',
                'value_type': 'text',
              },
            ],
          },
      );
      dispatcher.activate(fields('plg_one'), {
        'fields:party_party.shared': Object(),
      }, owner: first);
      expect(
        () => dispatcher.activate(fields('plg_two'), {
          'fields:party_party.shared': Object(),
        }, owner: second),
        throwsStateError,
      );
      dispatcher.deactivate(second);
      expect(target.entries.length, 1);
      dispatcher.deactivate(first);
      expect(target.entries, isEmpty);
    },
  );

  test('MCP alias cannot bypass the declared tool namespace', () async {
    final handlers = richHandlers();
    handlers['commands:plg_demo.post'] = CommandSpec<Object?, Object?>(
      key: 'plg_demo.post',
      requiredAbility: 'plg_demo.item.post',
      payloadJsonSchema: const {'type': 'object'},
      mcpTool: const McpToolBinding(
        toolName: 'core.hidden',
        description: 'Bad',
      ),
      handler: (_, _) async => const Result.ok(null),
    );
    await expectLater(
      registry.load(
        CompiledPlugin(manifest: richManifest(), handlers: handlers),
      ),
      throwsStateError,
    );
    expect(commands.mcpTools, isEmpty);
    expect(routes.entries, isEmpty);
  });

  test(
    'failed rollback keeps owner, cleans other targets and retries unload',
    () async {
      tools
        ..fail = true
        ..cleanupFail = true;
      final p = CompiledPlugin(
        manifest: richManifest(),
        handlers: richHandlers(),
      );
      await expectLater(registry.load(p), throwsStateError);
      expect(commands.all, isEmpty);
      expect(routes.entries, isEmpty);
      expect(tools.entries.length, 1);
      await expectLater(registry.load(p), throwsStateError);
      tools.cleanupFail = false;
      await registry.unload('plg_demo');
      expect(tools.entries, isEmpty);
      tools.fail = false;
      await registry.load(p);
      tools.cleanupFail = true;
      await expectLater(registry.unload('plg_demo'), throwsStateError);
      expect(commands.all, isEmpty);
      expect(routes.entries, isEmpty);
      expect(bus.handlers, isEmpty);
      tools.cleanupFail = false;
      await registry.unload('plg_demo');
      expect(registry.plugins, isEmpty);
    },
  );

  test('canonical YAML transport and field values are validated', () {
    final loaded = ManifestLoader().loadYaml('''
manifestVersion: 1
plugin_key: plg_demo
name: {ru: Demo}
publisher: vendor
version: 1.0.0
host: {aifina: '>=0.1.0 <1.0.0'}
targets: [aifina]
profiles: [standalone]
permissions:
  reads: [party_party]
''');
    expect(loaded.key, 'plg_demo');
    expect(
      PermissionEnforcement(
        loaded,
      ).allows(PluginCapability.read, 'party_party'),
      isTrue,
    );
  });
  test(
    'undeclared MCP tool and mismatched command permission reject activation',
    () async {
      final source = richManifest();
      source['permissions'] = {'tools': <String>[]};
      await expectLater(
        registry.load(
          CompiledPlugin(manifest: source, handlers: richHandlers()),
        ),
        throwsStateError,
      );
      final handlers = richHandlers();
      handlers['commands:plg_demo.post'] = CommandSpec<Object?, Object?>(
        key: 'plg_demo.post',
        requiredAbility: 'core.admin',
        payloadJsonSchema: const {'type': 'object'},
        handler: (_, _) async => const Result.ok(null),
      );
      await expectLater(
        registry.load(
          CompiledPlugin(manifest: richManifest(), handlers: handlers),
        ),
        throwsStateError,
      );
      expect(routes.entries, isEmpty);
    },
  );
  test(
    'activation refresh removes every contribution and allows cleanup retry',
    () async {
      await registry.load(
        CompiledPlugin(manifest: richManifest(), handlers: richHandlers()),
      );
      expect(commands.all, isNotEmpty);
      store.state = const PluginActivation(installed: true, enabled: false);
      tools.cleanupFail = true;
      await expectLater(registry.refreshActivation(), throwsStateError);
      expect(registry.plugins.single.status, PluginStatus.disabled);
      expect(registry.plugins.single.reason, 'activation_disabled');
      expect(commands.all, isEmpty);
      expect(routes.entries, isEmpty);
      expect(bus.handlers, isEmpty);
      tools.cleanupFail = false;
      await registry.refreshActivation();
      expect(tools.entries, isEmpty);
      store.state = const PluginActivation(installed: true, enabled: true);
      await registry.refreshActivation();
      expect(registry.plugins.single.status, PluginStatus.disabled);
      await registry.unload('plg_demo');
      await registry.load(
        CompiledPlugin(manifest: richManifest(), handlers: richHandlers()),
      );
      expect(registry.plugins.single.status, PluginStatus.active);
    },
  );
  test('compatible N-1 manifest and unknown product remain isolated', () {
    final loaded = ManifestLoader().load(manifest());
    expect(
      CompatGate(
        manifestVersion: 1,
        product: 'aifina',
        sdkVersion: Version.parse('0.2.0'),
        profile: 'standalone',
      ).disabledReason(loaded),
      isNull,
    );
    expect(
      CompatGate(
        manifestVersion: 1,
        product: 'unknown',
        sdkVersion: Version.parse('0.1.0'),
        profile: 'standalone',
      ).disabledReason(loaded),
      'product_target',
    );
  });
}

Map<String, Object?> richManifest() => manifest()
  ..['permissions'] = {
    'tools': ['plg_demo.post'],
    'events': {
      'subscribe': ['document.posted'],
    },
  }
  ..['contributes'] = {
    'screens': [
      {'id': 'plg_demo.screen', 'axf': 'screen.axf', 'entity': 'plg_demo_item'},
    ],
    'commands': [
      {
        'id': 'plg_demo.post',
        'permission': 'plg_demo.item.post',
        'params': 'post.json',
        'mcpTool': {'tier': 1},
      },
    ],
  };
Map<String, Object> richHandlers() => {
  'screens:plg_demo.screen': Object(),
  'commands:plg_demo.post': CommandSpec<Object?, Object?>(
    key: 'plg_demo.post',
    requiredAbility: 'plg_demo.item.post',
    payloadJsonSchema: const {'type': 'object'},
    mcpTool: const McpToolBinding(
      toolName: 'plg_demo.post',
      description: 'Post',
    ),
    handler: (_, _) async => const Result.ok(null),
  ),
  'tools:plg_demo.post': Object(),
  'subscribe:document.posted': (EventEnvelope _) async {},
};

final class Store extends ActivationStore {
  PluginActivation state = const PluginActivation(
    installed: true,
    enabled: true,
  );
  final List<String> calls = [];
  Completer<void>? wait;
  @override
  Future<PluginActivation> read({
    required String pluginKey,
    required String orgId,
  }) async {
    calls.add('$orgId:$pluginKey');
    await wait?.future;
    return state;
  }
}

final class Target extends ContributionTarget {
  final Map<String, Object> entries = {};
  bool fail = false;
  bool cleanupFail = false;
  @override
  void register(PluginContribution contribution, {required Object owner}) {
    if (entries.containsKey(contribution.key)) throw StateError('collision');
    entries[contribution.key] = owner;
    if (fail) throw StateError('failure after mutation');
  }

  @override
  void unregisterOwner(Object owner) {
    if (cleanupFail) throw StateError('cleanup unavailable');
    entries.removeWhere((_, v) => identical(v, owner));
  }
}

final class Bus extends EventBus {
  final Map<Object, EventHandler> handlers = {};
  final List<Object> unsubscribed = [];
  @override
  Future<void> publish(EventEnvelope envelope) async {
    for (final handler in handlers.values.toList()) {
      await handler(envelope);
    }
  }

  @override
  Subscription subscribe(
    String pattern,
    EventHandler handler, {
    required Object owner,
    DeliveryMode mode = DeliveryMode.async,
    int priority = 0,
  }) {
    handlers[owner] = handler;
    return Token(() => handlers.remove(owner));
  }

  @override
  void unsubscribeAll(Object owner) {
    handlers.remove(owner);
    unsubscribed.add(owner);
  }
}

final class Token implements Subscription {
  Token(this.cancelCallback);
  final void Function() cancelCallback;
  @override
  void cancel() => cancelCallback();
}
