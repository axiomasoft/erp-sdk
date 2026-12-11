import 'package:axioma_contracts/axioma_contracts.dart';
import 'package:axioma_core/axioma_core.dart';
import 'package:riverpod/misc.dart' show ProviderListenable;
import 'package:riverpod/riverpod.dart';
import 'package:test/test.dart';

import 'fixtures.dart';

void main() {
  test('composition root requires every security and product adapter', () {
    final root = ProviderContainer();
    addTearDown(root.dispose);
    final ports = <String, ProviderListenable<Object?>>{
      'deployProfileProvider': deployProfileProvider,
      'authzProvider': authzProvider,
      'commandAuthzResolverProvider': commandAuthzResolverProvider,
      'commandDecisionRecorderProvider': commandDecisionRecorderProvider,
      'commandObligationExecutorProvider': commandObligationExecutorProvider,
      'authzDenySinkProvider': authzDenySinkProvider,
      'idempotencyStoreProvider': idempotencyStoreProvider,
      'auditSinkProvider': auditSinkProvider,
      'sessionProvider': sessionProvider,
      'dataAccessProvider': dataAccessProvider,
      'routerRegistryProvider': routerRegistryProvider,
      'uiRegistryProvider': uiRegistryProvider,
      'mcpRegistryProvider': mcpRegistryProvider,
    };
    for (final port in ports.entries) {
      expect(
        () => root.read(port.value),
        throwsA(
          predicate<Object>(
            (error) =>
                error.toString().contains('${port.key} override missing'),
          ),
        ),
        reason: port.key,
      );
    }
    final server = createBootstrapContainer(profile: DeployProfile.cloud);
    addTearDown(server.dispose);
    expect(
      () => server.read(schedulerProvider),
      throwsA(
        predicate<Object>(
          (error) =>
              error.toString().contains('schedulerProvider override missing'),
        ),
      ),
    );
  });

  test(
    'assembled command path gates readiness, retries and fresh denial',
    () async {
      final authz = FakeAuthz();
      final deny = RecordingDenySink();
      final audit = RecordingAuditSink();
      final decisions = <Decision>[];
      final session = SessionImpl(
        isAuthenticated: true,
        orgId: tenant,
        initiator: actor,
        locale: locale,
      );
      final root = createBootstrapContainer(
        profile: DeployProfile.standalone,
        productOverrides: [
          authzProvider.overrideWithValue(authz),
          authzDenySinkProvider.overrideWithValue(deny),
          commandAuthzResolverProvider.overrideWithValue(
            (context) async => CommandAuthorization(
              Subject(
                actor.userId.toString(),
                tenant.value.toString(),
                const [],
              ),
              ResourceRef('test', null, tenant.value.toString()),
              AuthzContext(),
            ),
          ),
          commandDecisionRecorderProvider.overrideWithValue((
            _,
            decision,
          ) async {
            decisions.add(decision);
          }),
          commandObligationExecutorProvider.overrideWithValue(
            (_, _, _) async => false,
          ),
          idempotencyStoreProvider.overrideWithValue(MemoryIdempotencyStore()),
          auditSinkProvider.overrideWithValue(audit),
          sessionProvider.overrideWithValue(session),
          dataAccessProvider.overrideWithValue(const UnusedDataAccess()),
          routerRegistryProvider.overrideWithValue(
            const UnusedRouterRegistry(),
          ),
          uiRegistryProvider.overrideWithValue(const UnusedUiRegistry()),
          mcpRegistryProvider.overrideWithValue(const UnusedMcpRegistry()),
        ],
      );
      addTearDown(root.dispose);
      final context = root.read(axiomaContextProvider);
      expect(context.session, same(session));
      expect(context.scheduler, isA<InProcessScheduler>());
      expect(context.events, same(root.read(eventBusProvider)));
      expect(
        root.read(commandEnvelopeFactoryProvider),
        isA<CommandEnvelopeFactory>(),
      );
      var handled = 0;
      root
          .read(commandRegistryProvider)
          .register<Object?, int>(
            CommandSpec(
              key: 'test.run',
              requiredAbility: 'test.run',
              payloadJsonSchema: const {},
              handler: (command, payload) async {
                expect(command.context, same(context));
                expect(command.envelope.correlationId, isNotNull);
                handled++;
                return const Result.ok(42);
              },
            ),
          );
      final command = envelope(
        idempotencyKey: 'composition',
        correlationId: CorrelationId.fromUlid(id(9)),
      );
      expect(
        () => context.commands.dispatch<Object?, int>(command),
        throwsStateError,
      );
      expect(handled, 0);
      final gate = root.read(kernelReadinessProvider)..markReady();
      expect(
        (await context.commands.dispatch<Object?, int>(command)).valueOrNull,
        42,
      );
      expect(
        (await context.commands.dispatch<Object?, int>(command)).valueOrNull,
        42,
      );
      expect(handled, 1);
      expect(audit.records, hasLength(1));
      expect(decisions, hasLength(2));
      authz.decision = testDecision(allowed: false);
      expect(
        (await context.commands.dispatch<Object?, int>(command)).isErr,
        isTrue,
      );
      expect(deny.records, hasLength(1));
      expect(handled, 1);
      gate.markNotReady();
      expect(
        () => context.commands.dispatch<Object?, int>(command),
        throwsStateError,
      );
    },
  );

  test('module unload removes its MCP and AXF projections only', () {
    final registry = CommandRegistry();
    final owner = Object();
    CommandSpec<Object?, int> spec(String key, {bool projected = false}) =>
        CommandSpec(
          key: key,
          requiredAbility: 'test.run',
          payloadJsonSchema: const {},
          handler: (_, _) async => const Result.ok(1),
          mcpTool: projected
              ? const McpToolBinding(toolName: 'test', description: 'test')
              : null,
          axfAction: projected
              ? const AxfActionBinding(actionId: 'test')
              : null,
        );
    registry
      ..register(spec('test.run', projected: true), owner: owner)
      ..register(spec('other.run'));
    expect(registry.mcpTools.map((entry) => entry.key), ['test.run']);
    expect(registry.axfActions.map((entry) => entry.key), ['test.run']);
    expect(() => registry.register(spec('test.run')), throwsStateError);
    expect(() => registry.register(spec('')), throwsArgumentError);
    final snapshot = registry.all.toList();
    registry.unregisterOwner(owner);
    expect(registry.spec('test.run'), isNull);
    expect(registry.mcpTools, isEmpty);
    expect(registry.axfActions, isEmpty);
    expect(registry.all.map((entry) => entry.key), ['other.run']);
    expect(snapshot, hasLength(2));
  });

  test('manifest permissions reject malformed and repeated declarations', () {
    final source = ['invoice.read'];
    final permissions = ManifestPermissions.fromAbilities(source);
    source.add('invoice.write');
    expect(permissions.allows('invoice.read'), isTrue);
    expect(permissions.allows('invoice.write'), isFalse);
    expect(
      () => permissions.abilities.add('invoice.write'),
      throwsUnsupportedError,
    );
    expect(
      () => ManifestPermissions.fromAbilities(['Invoice.read']),
      throwsFormatException,
    );
    expect(
      () => ManifestPermissions.fromAbilities(['invoice.read', 'invoice.read']),
      throwsFormatException,
    );
  });

  test(
    'infrastructure boundary maps exceptions and preserves programming errors',
    () async {
      expect(
        (await guardInfra(() async => 42, retryable: true)).valueOrNull,
        42,
      );
      final exception = Exception('private transport detail');
      final result = await guardInfra<int>(
        () async => throw exception,
        retryable: false,
      );
      final failure = result.failureOrNull! as InfraFailure;
      expect(failure.retryable, isFalse);
      expect(failure.cause, same(exception));
      expect(failure.message, isNot(contains('private transport detail')));
      final error = StateError('programming defect');
      await expectLater(
        guardInfra<int>(() async => throw error, retryable: true),
        throwsA(same(error)),
      );
    },
  );
}
