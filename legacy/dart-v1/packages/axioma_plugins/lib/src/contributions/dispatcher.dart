import 'package:axioma_contracts/axioma_contracts.dart';
import 'package:axioma_core/axioma_core.dart';
import 'package:axioma_plugins/src/manifest/manifest_loader.dart';
import 'package:axioma_plugins/src/permissions/enforcement.dart';

/// A declaration paired with compiled implementation by the module registry.
final class PluginContribution {
  /// Creates a host-owned extension point contribution.
  const PluginContribution({
    required this.kind,
    required this.key,
    required this.declaration,
    required this.handler,
  });

  /// Extension point, e.g. commands, screens, fields, tools or events.
  final String kind;

  /// Stable contribution key.
  final String key;

  /// Immutable declarative parameters from the manifest.
  final Map<String, Object?> declaration;

  /// Compiled payload interpreted by the typed owning adapter.
  final Object handler;
}

/// Registration boundary implemented by the owning package's adapter.
abstract base class ContributionTarget {
  /// Registers one contribution or throws; every mutation must carry [owner].
  void register(PluginContribution contribution, {required Object owner});

  /// Idempotently removes all state, including a partially failed registration.
  void unregisterOwner(Object owner);
}

/// Core command adapter using the single command registry.
final class CommandContributionTarget extends ContributionTarget {
  /// Uses the host's injected command catalog.
  CommandContributionTarget(this.registry);

  /// Host-owned command catalog.
  final CommandRegistry registry;

  @override
  void register(PluginContribution contribution, {required Object owner}) {
    final handler = contribution.handler;
    if (handler is! CommandSpec<Object?, Object?> ||
        handler.key != contribution.key ||
        handler.requiredAbility != contribution.declaration['permission'] ||
        handler.payloadJsonSchema.isEmpty ||
        (handler.mcpTool != null &&
            handler.mcpTool!.toolName != contribution.key) ||
        (contribution.declaration.containsKey('mcpTool') !=
            (handler.mcpTool != null))) {
      throw StateError('Command handler does not match ${contribution.key}');
    }
    registry.register(handler, owner: owner);
  }

  @override
  void unregisterOwner(Object owner) => registry.unregisterOwner(owner);
}

/// Event subscription adapter; unload cancels queued callbacks as well.
final class SubscriptionContributionTarget extends ContributionTarget {
  /// Uses the host's event bus and validation against its event catalog.
  SubscriptionContributionTarget(this.bus, {required this.isKnown});

  /// Host event delivery boundary.
  final EventBus bus;

  /// Host validates the declared subscription pattern against registered types.
  final bool Function(String pattern) isKnown;

  @override
  void register(PluginContribution contribution, {required Object owner}) {
    final handler = contribution.handler;
    if (handler is! EventHandler || !isKnown(contribution.key)) {
      throw StateError('Unknown event or missing handler: ${contribution.key}');
    }
    bus.subscribe(contribution.key, handler, owner: owner);
  }

  @override
  void unregisterOwner(Object owner) => bus.unsubscribeAll(owner);
}

/// Transactional fan-out into injected owners, with collision checks and
/// rollback.
final class ContributionDispatcher {
  /// Adapters preserve package boundaries: data/router/ui/mcp are not imported.
  ContributionDispatcher(Map<String, ContributionTarget> targets)
    : _targets = Map.unmodifiable(targets);

  final Map<String, ContributionTarget> _targets;
  final Map<String, Object> _owners = {};
  final Map<Object, List<ContributionTarget>> _installed = {};

  /// Checks every handler and key before changing any owner catalog.
  void activate(
    PluginManifest manifest,
    Map<String, Object> handlers, {
    required Object owner,
  }) {
    if (_installed.containsKey(owner)) throw StateError('Owner already active');
    final declarations = _declarations(manifest);
    final expected = declarations.map((c) => '${c.$1}:${c.$2}').toSet();
    if (handlers.keys.toSet().difference(expected).isNotEmpty) {
      throw StateError('Undeclared compiled handler');
    }
    final items = <PluginContribution>[];
    for (final (kind, key, declaration) in declarations) {
      final binding = '$kind:$key';
      final handler = handlers[binding];
      if (handler == null || !_targets.containsKey(kind)) {
        throw StateError('Missing handler or target: $binding');
      }
      // Subscriptions may share the same event; other contributions are unique.
      if (kind != 'subscribe' && _owners.containsKey(binding)) {
        throw StateError('Contribution already registered: $binding');
      }
      items.add(
        PluginContribution(
          kind: kind,
          key: key,
          declaration: declaration,
          handler: handler,
        ),
      );
    }
    // Validate ability syntax before exposing any contribution.
    if (PermissionEnforcement(manifest).abilities.abilities.any(
      (ability) => !ability.startsWith('${manifest.key}.'),
    )) {
      throw StateError('Foreign ability namespace');
    }
    final touched = <ContributionTarget>[];
    _installed[owner] = touched;
    for (final item in items.where((i) => i.kind != 'subscribe')) {
      _owners['${item.kind}:${item.key}'] = owner;
    }
    try {
      for (final item in items) {
        final target = _targets[item.kind]!;
        if (!touched.contains(target)) touched.add(target);
        target.register(item, owner: owner);
      }
    } catch (_) {
      deactivate(owner);
      rethrow;
    }
  }

  /// Whether retryable cleanup or active registrations still belong to [owner].
  bool owns(Object owner) => _installed.containsKey(owner);

  /// Removes every contribution in reverse installation order.
  void deactivate(Object owner) {
    final targets = _installed[owner];
    if (targets == null) return;
    final failed = <ContributionTarget>[];
    final errors = <Object>[];
    for (final target in targets.reversed.toList()) {
      try {
        target.unregisterOwner(owner);
      } on Object catch (error) {
        failed.add(target);
        errors.add(error);
      }
    }
    if (failed.isNotEmpty) {
      _installed[owner] = failed.reversed.toList();
      throw StateError('Contribution cleanup incomplete: $errors');
    }
    _installed.remove(owner);
    _owners.removeWhere((_, value) => identical(value, owner));
  }
}

List<(String, String, Map<String, Object?>)> _declarations(PluginManifest m) {
  final items = <(String, String, Map<String, Object?>)>[];
  for (final entry in m.contributes.entries) {
    for (final value in entry.value! as List<Object?>) {
      final doc = value! as Map<String, Object?>;
      final key = entry.key == 'fields'
          ? '${doc['entity']}.${doc['field_key']}'
          : doc['id']! as String;
      items.add((entry.key, key, doc));
      if (entry.key == 'commands' && doc.containsKey('mcpTool')) {
        if (!PermissionEnforcement(m).allows(PluginCapability.tool, key)) {
          throw StateError('Undeclared tool: $key');
        }
        items.add(('tools', key, doc));
      }
    }
  }
  for (final value in m.fields) {
    final doc = value! as Map<String, Object?>;
    items.add(('fields', '${doc['entity']}.${doc['field_key']}', doc));
  }
  final events = m.permissions['events'] as Map<String, Object?>? ?? const {};
  for (final kind in ['subscribe', 'emit']) {
    for (final name in events[kind] as List<Object?>? ?? const []) {
      items.add((kind, name! as String, Map.unmodifiable({'type': name})));
    }
  }
  final keys = items.map((c) => '${c.$1}:${c.$2}').toList();
  if (keys.toSet().length != keys.length) {
    throw StateError('Duplicate contribution key');
  }
  return items;
}
