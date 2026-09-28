import 'dart:async';
import 'dart:convert';

import 'package:axioma_contracts/axioma_contracts.dart';
import 'package:axioma_dev_runtime/src/fake_context.dart';
import 'package:axioma_module_api/axioma_module_api.dart';
import 'package:collection/collection.dart';

/// Owning-layer integration hooks. Present artifacts require corresponding
/// hooks;
/// a fake never claims to compile AXF or execute real database migrations.
final class PluginContractHooks {
  /// Supplies validation of files, rendering and forward-only migrations.
  const PluginContractHooks({
    this.validateFiles,
    this.validateAxf,
    this.validateMigrations,
  });

  /// Resolves manifest references within the reviewed module directory.
  final Future<void> Function()? validateFiles;

  /// Uses the real owning AXF compiler; rejects unknown nodes/commands.
  final Future<void> Function()? validateAxf;

  /// Applies migrations twice to clean storage and checks
  /// namespace/idempotence.
  final Future<void> Function()? validateMigrations;
}

/// Local SDK checks completed; this is not a RegHub acceptance receipt.
final class PluginContractReport {
  /// Freezes the checks actually performed.
  PluginContractReport(Iterable<String> checks)
    : checks = Set.unmodifiable(checks);

  /// Explicit coverage, including integration hooks when supplied.
  final Set<String> checks;
}

/// Executable contract kit independent of a specific test framework.
final class PluginContractTests {
  /// Verifies a fresh plugin/context pair; hooks provide real integration
  /// coverage.
  const PluginContractTests({
    required this.createPlugin,
    required this.createContext,
    this.hooks = const PluginContractHooks(),
  });

  /// Produces a new lifecycle instance for each run.
  final AxiomaPlugin Function() createPlugin;

  /// Binds a fresh context to the parsed manifest and one tenant.
  final FakeAxiomaContext Function(PluginManifest manifest) createContext;

  /// Explicit artifact validators supplied by owning packages/RegHub.
  final PluginContractHooks hooks;

  /// Runs registration, exact declarations, denial and teardown invariants.
  Future<PluginContractReport> run() async {
    final plugin = createPlugin();
    final manifest = ModuleManifestParser().load(
      plugin.manifest.document,
    );
    final checks = <String>{'manifest'};
    final references =
        manifest.contributions.any(
          (c) => c.document.keys.any(
            (k) => {'axf', 'params', 'paramsAxf'}.contains(k),
          ),
        ) ||
        manifest.document.containsKey('schema') ||
        manifest.document.containsKey('l10n');
    final hasAxf = manifest.contributions.any(
      (c) =>
          c.document.containsKey('axf') || c.document.containsKey('paramsAxf'),
    );
    final schema = manifest.document['schema'] as Map<String, Object?>?;
    await _hook(hooks.validateFiles, references, 'files', checks);
    await _hook(hooks.validateAxf, hasAxf, 'axf', checks);
    await _hook(
      hooks.validateMigrations,
      schema?.containsKey('migrations') ?? false,
      'migrations',
      checks,
    );
    final ctx = createContext(manifest);
    if (!const DeepCollectionEquality().equals(
      ctx.manifest.document,
      manifest.document,
    )) {
      throw StateError('Context manifest mismatch');
    }
    try {
      await plugin.register(ctx);
      final expected = manifest.contributions
          .map((c) => '${c.kind.name}:${c.id}')
          .toSet();
      final actual = ctx.bindings.map((b) => b.key).toSet();
      if (expected.length != actual.length || !actual.containsAll(expected)) {
        throw StateError('Contributions and handlers differ');
      }
      checks.add('exact-registration');
      // Probe runtime denial, rather than trusting manifest declarations.
      var deniedEntity = '${manifest.key}_contract_denied';
      final entities = manifest.permissions['entities'] as List<Object?>?;
      var entityProbe = 0;
      while (entities?.contains(deniedEntity) ?? false) {
        deniedEntity = '${manifest.key}_contract_denied${entityProbe++}';
      }
      await _denied(
        () => ctx.data.bind<_DeniedRepository>(
          deniedEntity,
          (_) => _DeniedRepository(),
        ),
      );
      var deniedPattern = 'contract_probe.denied';
      final permissions =
          manifest.permissions['events'] as Map<String, Object?>?;
      final patterns = permissions?['subscribe'] as List<Object?>?;
      var eventProbe = 0;
      while (patterns?.contains(deniedPattern) ?? false) {
        deniedPattern = 'contract_probe.denied${eventProbe++}';
      }
      await _denied(
        () => ctx.events.subscribe(
          deniedPattern,
          (_) async {},
          owner: plugin,
        ),
      );
      await _denied(() => ctx.events.publish(ctx.event('core.undeclared')));
      final denied = await ctx.commands.dispatch<Object?, Object?>(
        ctx.command('core.undeclared', null),
      );
      if (!denied.isErr) throw StateError('Undeclared command was permitted');
      checks.add('denied-capabilities');
      final snapshot = jsonEncode(ctx.data.snapshot);
      await plugin.unload(ctx);
      await ctx.events.drain();
      if (ctx.bindings.isNotEmpty ||
          ctx.events.listenerCount != 0 ||
          ctx.scheduler.taskCount != 0) {
        throw StateError('Unload leaked resources');
      }
      if (snapshot != jsonEncode(ctx.data.snapshot)) {
        throw StateError('Unload mutated data');
      }
      checks.add('unload-preserves-data');
      await plugin.register(ctx);
      await ctx.revoke();
      final revoked = await ctx.commands.dispatch<Object?, Object?>(
        ctx.command('core.undeclared', null),
      );
      if (!revoked.isErr ||
          ctx.bindings.isNotEmpty ||
          ctx.events.listenerCount != 0 ||
          ctx.scheduler.taskCount != 0) {
        throw StateError('Revocation retained resources');
      }
      // A contribution-free plugin may register as a no-op after revoke.
      try {
        await plugin.register(ctx);
      } on PermissionFailure {
        // Expected when register attempts to access a revoked capability.
      }
      if (ctx.bindings.isNotEmpty ||
          ctx.events.listenerCount != 0 ||
          ctx.scheduler.taskCount != 0) {
        throw StateError('Revoked plugin registered resources');
      }
      checks.add('revocation');
      return PluginContractReport(checks);
    } finally {
      await ctx.revoke();
    }
  }
}

Future<void> _hook(
  Future<void> Function()? hook,
  bool required,
  String name,
  Set<String> checks,
) async {
  if (required && hook == null) {
    throw StateError('Required contract validator missing: $name');
  }
  if (hook != null) {
    await hook();
    checks.add(name);
  }
}

Future<void> _denied(FutureOr<Object?> Function() operation) async {
  try {
    await operation();
  } on PermissionFailure {
    return;
  }
  throw StateError('Expected PermissionFailure');
}

final class _DeniedRepository {}
