import 'dart:async';

import 'package:axioma_contracts/axioma_contracts.dart';
import 'package:axioma_dev_runtime/axioma_dev_runtime.dart';
import 'package:axioma_module_api/axioma_module_api.dart';
import 'package:test/test.dart';

OrgId org(String last) => OrgId(Ulid.parse('01ARZ3NDEKTSV4RRFFQ69G5FA$last'));
PluginManifest manifest() => ModuleManifestParser().load({
  'manifestVersion': 1,
  'plugin_key': 'plg_test',
  'name': {'ru': 'Test'},
  'publisher': 'local',
  'version': '0.1.0',
  'host': {'aifina': '>=0.1.0 <0.2.0'},
  'targets': ['aifina'],
  'profiles': ['standalone'],
  'permissions': {
    'entities': ['plg_test_item'],
    'reads': ['party_party'],
    'writes_via_commands': ['core.save'],
    'events': {
      'subscribe': ['document.posted'],
      'emit': ['plg_test.changed'],
    },
    'tools': ['plg_test.echo'],
  },
});
FakeAxiomaContext context({Set<String> abilities = const {}}) =>
    FakeAxiomaContext(
      manifest: manifest(),
      orgId: org('V'),
      abilities: abilities,
    );
void main() {
  test(
    'all facets exist; clock and identities repeat for fresh hosts',
    () async {
      final a = context();
      final b = context();
      expect(a.nextId(), b.nextId());
      expect(
        a.command('core.save', null).correlationId,
        b.command('core.save', null).correlationId,
      );
      await a.advance(const Duration(seconds: 5));
      expect(a.now, DateTime.utc(2026).add(const Duration(seconds: 5)));
      expect(() => a.advance(const Duration(seconds: -1)), throwsArgumentError);
      expect(
        () => FakeAxiomaContext(
          manifest: manifest(),
          orgId: org('V'),
          now: DateTime(2026),
        ),
        throwsArgumentError,
      );
    },
  );
  test(
    'repository live handles deny foreign tenant and revoke; rollback is deep',
    () async {
      final ctx = context();
      ctx.data.bind<FakeRepository>('plg_test_item', (store) => store);
      final repo = ctx.data.repository<FakeRepository>()
        ..write('one', {
          'nested': {'value': 1},
        });
      final row = repo.read('one')!;
      expect(
        () => (row['nested']! as Map<String, Object?>)['value'] = 3,
        throwsUnsupportedError,
      );
      expect(
        () => repo.read('one', orgId: org('W')),
        throwsA(isA<PermissionFailure>()),
      );
      await expectLater(
        ctx.data.transaction(() async {
          repo.write('one', {'value': 99});
          throw StateError('rollback');
        }),
        throwsStateError,
      );
      expect(repo.read('one'), {
        'nested': {'value': 1},
      });
      expect(
        () => ctx.data.bind<Object>('plg_other_item', (store) => store),
        throwsA(isA<PermissionFailure>()),
      );
      final retained = ctx.data.snapshot;
      await ctx.revoke();
      expect(() => repo.write('two', {}), throwsA(isA<PermissionFailure>()));
      expect(ctx.data.snapshot, retained);
    },
  );
  test('core read binding cannot write; missing repository denied', () {
    final ctx = context();
    ctx.data.bind<FakeRepository>(
      'party_party',
      (store) => store,
      readOnly: true,
    );
    expect(
      () => ctx.data.repository<FakeRepository>().write('one', {}),
      throwsA(isA<PermissionFailure>()),
    );
    expect(
      () => ctx.data.repository<Object>(),
      throwsA(isA<PermissionFailure>()),
    );
    expect(
      () => ctx.router.registerRoute(Object()),
      throwsA(isA<PermissionFailure>()),
    );
    expect(
      () => ctx.ui.contribute(Object()),
      throwsA(isA<PermissionFailure>()),
    );
    expect(
      () => ctx.mcp.registerTool(Object()),
      throwsA(isA<PermissionFailure>()),
    );
  });
  test(
    'command requires manifest, grant, tenant, correlation and provenance',
    () async {
      final ctx = context(abilities: {'core.write'});
      var calls = 0;
      ctx.commands.bind('core.save', 'core.write', (_) async {
        calls++;
        return const Result.ok('saved');
      });
      expect(
        (await ctx.commands.dispatch<Object?, String>(
          ctx.command('core.save', null),
        )).valueOrNull,
        'saved',
      );
      expect(
        (await ctx.commands.dispatch<Object?, String>(
          ctx.command('core.save', null, orgId: org('W')),
        )).isErr,
        isTrue,
      );
      final uncorrelated = CommandEnvelope<Object?>(
        commandId: ctx.nextId(),
        commandKey: 'core.save',
        payload: null,
        orgId: org('V'),
        initiator: ctx.session.initiator,
      );
      expect(
        (await ctx.commands.dispatch<Object?, String>(uncorrelated)).isErr,
        isTrue,
      );
      final spoofed = CommandEnvelope<Object?>(
        commandId: ctx.nextId(),
        commandKey: 'core.save',
        payload: null,
        orgId: org('V'),
        initiator: const Initiator(actorKind: ActorKind.system),
        correlationId: CorrelationId.fromUlid(ctx.nextId()),
      );
      expect(
        (await ctx.commands.dispatch<Object?, String>(spoofed)).isErr,
        isTrue,
      );
      ctx.authz.revokeAbility('core.write');
      expect(
        (await ctx.commands.dispatch<Object?, String>(
          ctx.command('core.save', null),
        )).isErr,
        isTrue,
      );
      expect(calls, 1);
    },
  );
  test(
    'events deny undeclared/foreign, honor priority and owner cancellation',
    () async {
      final ctx = context();
      final owner = Object();
      final seen = <String>[];
      ctx.events.subscribe(
        'document.posted',
        (_) async {
          seen.add('low');
        },
        owner: owner,
        mode: DeliveryMode.sync,
      );
      ctx.events.subscribe(
        'document.posted',
        (_) async {
          seen.add('high');
        },
        owner: owner,
        priority: 10,
        mode: DeliveryMode.sync,
      );
      await ctx.events.deliver(ctx.event('document.posted'));
      expect(seen, ['high', 'low']);
      await expectLater(
        ctx.events.publish(ctx.event('document.posted')),
        throwsA(isA<PermissionFailure>()),
      );
      await expectLater(
        ctx.events.deliver(ctx.event('document.posted', orgId: org('W'))),
        throwsA(isA<PermissionFailure>()),
      );
      ctx.events.unsubscribeAll(owner);
      await ctx.events.deliver(ctx.event('document.posted'));
      expect(seen.length, 2);
      expect(ctx.events.listenerCount, 0);
    },
  );
  test('cancellation prevents queued async event handlers', () async {
    final ctx = context();
    final owner = Object();
    var calls = 0;
    final token = ctx.events.subscribe('document.posted', (_) async {
      calls++;
    }, owner: owner);
    final delivery = ctx.events.deliver(ctx.event('document.posted'));
    token.cancel();
    await delivery;
    await ctx.events.drain();
    expect(calls, 0);
  });
  test(
    'scheduler logical time, correlation, owner cleanup and revocation',
    () async {
      final ctx = context();
      final owner = Object();
      final ticks = <TaskContext>[];
      await ctx.scheduler.registerOwned(
        ScheduledTask(
          key: 'plg_test.tick',
          every: const Duration(seconds: 5),
          run: (tick) async {
            ticks.add(tick);
          },
        ),
        owner: owner,
      );
      await ctx.advance(const Duration(seconds: 5));
      expect(ticks, isEmpty);
      await ctx.scheduler.start();
      await ctx.advance(const Duration(seconds: 5));
      expect(ticks.single.tickAt, ctx.now);
      expect(ticks.single.orgId, org('V'));
      ctx.removeModuleBindings(owner);
      await ctx.advance(const Duration(seconds: 5));
      expect(ticks.length, 1);
      await expectLater(
        ctx.scheduler.register(
          ScheduledTask(
            key: 'other.tick',
            every: const Duration(seconds: 1),
            run: (_) async {},
          ),
        ),
        throwsA(isA<PermissionFailure>()),
      );
      await ctx.revoke();
      expect(ctx.scheduler.taskCount, 0);
    },
  );
  test(
    'PDP records denial evidence; batch and explanations remain deterministic',
    () {
      final ctx = context(abilities: {'read'});
      final subject = Subject('user', org('V').toString(), const []);
      final allowed = ctx.authz.can(
        subject,
        'read',
        ResourceRef('party', null, subject.orgId),
        AuthzContext(),
      );
      expect(allowed.effect, Effect.allow);
      expect(ctx.authz.explain(allowed.trace.ref), isA<RecordedExplanation>());
      expect(ctx.authz.explain('missing'), isA<ExplanationNotFound>());
      expect(
        ctx.authz
            .can(
              subject,
              'read',
              ResourceRef('party', null, org('W').toString()),
              AuthzContext(),
            )
            .reason,
        'deny.cross_org',
      );
      expect(
        ctx.authz
            .canBatch(subject, [
              ('unknown', ResourceRef('party', null, subject.orgId)),
            ], AuthzContext())
            .single
            .effect,
        Effect.deny,
      );
      expect(allowed.trace.hash().length, 64);
    },
  );
  test(
    'contract kit fails residual listeners and missing AXF/migration hooks',
    () async {
      final suite = PluginContractTests(
        createPlugin: LeakyPlugin.new,
        createContext: (manifest) =>
            FakeAxiomaContext(manifest: manifest, orgId: org('V')),
      );
      await expectLater(suite.run(), throwsStateError);
      final references = manifest().document.map(MapEntry.new)
        ..['schema'] = {
          'tables_prefix': 'plg_test_',
          'migrations': 'migrations/',
        };
      final hookSuite = PluginContractTests(
        createPlugin: () =>
            LeakyPlugin(custom: ModuleManifestParser().load(references)),
        createContext: (manifest) =>
            FakeAxiomaContext(manifest: manifest, orgId: org('V')),
      );
      await expectLater(hookSuite.run(), throwsStateError);
    },
  );
  test(
    'bindings ignore map order and deny permission changes or wrong handlers',
    () {
      final original = Map<String, Object?>.of(manifest().document)
        ..['contributes'] = {
          'commands': [
            {
              'id': 'plg_test.echo',
              'permission': 'plg_test.echo',
              'params': 'echo.json',
              'mcpTool': {'tier': 0},
            },
          ],
        };
      final reordered = Map<String, Object?>.of(original)
        ..['contributes'] = {
          'commands': [
            {
              'mcpTool': {'tier': 0},
              'params': 'echo.json',
              'permission': 'plg_test.echo',
              'id': 'plg_test.echo',
            },
          ],
        };
      final ctx = FakeAxiomaContext(
        manifest: ModuleManifestParser().load(original),
        orgId: org('V'),
      );
      final declaration = ModuleManifestParser()
          .load(reordered)
          .contributions
          .single;
      Future<Result<Object?>> handler(Object? payload) async =>
          Result.ok(payload);
      final binding = ModuleBinding(declaration, handler);
      ctx.registerModuleBinding(binding, owner: ctx);
      expect(ctx.bindings.length, 1);
      expect(
        () => ctx.registerModuleBinding(binding, owner: ctx),
        throwsStateError,
      );
      ctx.removeModuleBindings(ctx);
      expect(
        () => ctx.registerModuleBinding(
          ModuleBinding(declaration, Object()),
          owner: ctx,
        ),
        throwsStateError,
      );
      reordered['contributes'] = {
        'commands': [
          {
            'id': 'plg_test.echo',
            'permission': 'plg_test.other',
            'params': 'echo.json',
            'mcpTool': {'tier': 0},
          },
        ],
      };
      final altered = ModuleManifestParser()
          .load(reordered)
          .contributions
          .single;
      expect(
        () => ctx.registerModuleBinding(
          ModuleBinding(altered, handler),
          owner: ctx,
        ),
        throwsA(isA<PermissionFailure>()),
      );
    },
  );
}

final class LeakyPlugin extends AxiomaPlugin {
  LeakyPlugin({PluginManifest? custom})
    : manifest = custom ?? _defaultManifest();
  @override
  final PluginManifest manifest;
  @override
  Future<void> register(AxiomaContext context) async {
    context.events.subscribe('document.posted', (_) async {}, owner: this);
  }
}

PluginManifest _defaultManifest() => manifest();
