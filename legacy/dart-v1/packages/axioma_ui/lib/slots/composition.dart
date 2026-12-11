import 'package:axioma_contracts/axioma_contracts.dart';

/// Registry classes are intentionally disjoint.
enum SlotRegistryKind {
  /// Host chrome and navigation.
  shell,

  /// A screen-owned content surface.
  screen,
}

/// Closed destination vocabulary shared by the two registries.
enum ContributionTarget {
  /// Shell navigation region.
  nav,

  /// Shell command palette.
  commandPalette,

  /// Screen dashboard region.
  dashboardGrid,

  /// Screen tab region.
  tab,

  /// Screen section region.
  section,

  /// Screen extension-field region.
  field,

  /// Semantic operation on the object.
  action,

  /// Screen report region.
  report,
}

/// Visibility presets; personas never grant authorization.
enum ShellPersona {
  /// Business-owner signal view.
  owner,

  /// Accounting work-queue view.
  accountant,

  /// Operational station view.
  operator,

  /// Administration view.
  administrator,
}

/// Host-owned target vocabulary and cardinality contract.
final class SlotDefinition {
  /// Creates a slot definition from host inputs.
  SlotDefinition({
    required this.id,
    required this.registry,
    required Iterable<ContributionTarget> targets,
    required this.capacity,
    this.single = false,
  }) : targets = Set.unmodifiable(targets) {
    if (id.isEmpty ||
        capacity < 1 ||
        single && capacity != 1 ||
        this.targets.isEmpty) {
      throw ArgumentError('Invalid slot definition');
    }
    if (registry == SlotRegistryKind.shell &&
        this.targets.any(
          (t) =>
              t != ContributionTarget.nav &&
              t != ContributionTarget.commandPalette,
        )) {
      throw ArgumentError('Screen target in shell registry');
    }
    if (registry == SlotRegistryKind.screen &&
        this.targets.any(
          (t) =>
              t == ContributionTarget.nav ||
              t == ContributionTarget.commandPalette,
        )) {
      throw ArgumentError('Shell target in screen registry');
    }
  }

  /// Stable identifier used for registration and deterministic ordering.
  final String id;

  /// Registered commands or slots owned by the host.
  final SlotRegistryKind registry;

  /// Destination classes accepted by this slot.
  final Set<ContributionTarget> targets;

  /// Host density ceiling for this slot.
  final int capacity;

  /// Whether more than one declared contribution is a conflict.
  final bool single;
}

/// Immutable reference contributed to a published typed slot.
final class SlotContribution {
  /// Creates a slot contribution from host inputs.
  SlotContribution({
    required this.id,
    required this.slotId,
    required this.target,
    required this.artifactId,
    required this.ability,
    required this.resource,
    Iterable<ShellPersona> personas = const [],
    this.requiredCapability,
    this.order = 0,
    this.depth = 1,
  }) : personas = Set.unmodifiable(personas);

  /// Stable identifier used for registration and deterministic ordering.
  final String id;

  /// Stable published slot identifier; no XPath or positional placement.
  final String slotId;

  /// Typed destination class validated against the selected registry.
  final ContributionTarget target;

  /// Reference to an artifact definition, separate from placement.
  final String artifactId;

  /// PDP ability required for this action.
  final String ability;

  /// Authoritative tenant-scoped authorization target.
  final ResourceRef resource;

  /// Additional visibility filter; empty means all authorized personas.
  final Set<ShellPersona> personas;

  /// Optional structural capability or organization entitlement.
  final String? requiredCapability;

  /// Declared deterministic order within the ownership group.
  final int order;

  /// Navigation depth, constrained to the two-level ceiling.
  final int depth;
}

/// Stable placement references; overflow stays discoverable in the catalog.
final class ComposedLayout {
  /// Creates a composed layout from host inputs.
  ComposedLayout(
    Map<String, List<SlotContribution>> slots,
    Iterable<SlotContribution> catalog,
  ) : slots = Map.unmodifiable(
        slots.map(
          (k, v) => MapEntry(k, List<SlotContribution>.unmodifiable(v)),
        ),
      ),
      catalog = List.unmodifiable(catalog);

  /// Immutable placement lists grouped by stable slot ID.
  final Map<String, List<SlotContribution>> slots;

  /// Authorized overflow, discoverable outside the primary navigation.
  final List<SlotContribution> catalog;

  /// Visible contribution IDs in deterministic placement order.
  List<String> get ids => [
    for (final slot in slots.values) ...slot.map((c) => c.id),
  ];
}

/// Two typed registries and a deterministic, deny-by-default composer.
final class HostUiRegistry extends UiRegistry {
  /// Creates a registry with host-curated priorities keyed by contribution ID.
  HostUiRegistry({Map<String, int> priorities = const {}})
    : _priorities = Map.unmodifiable(priorities);

  final Map<String, int> _priorities;
  final Set<String> _coreIds = {};

  /// Registers host-owned chrome before exposing the registry to modules.
  void registerCore(SlotContribution contribution) {
    contribute(contribution);
    _coreIds.add(contribution.id);
  }

  final Map<String, SlotDefinition> _shell = {};
  final Map<String, SlotDefinition> _screen = {};
  final Map<String, SlotContribution> _contributions = {};

  /// Publishes a unique typed slot; invalid target classes fail immediately.
  void publishSlot(SlotDefinition slot) {
    if (_shell.containsKey(slot.id) || _screen.containsKey(slot.id)) {
      throw StateError('Duplicate slot');
    }
    (slot.registry == SlotRegistryKind.shell ? _shell : _screen)[slot.id] =
        slot;
  }

  /// Removes one owner's contribution during idempotent module cleanup.
  void removeContribution(String id) {
    _contributions.remove(id);
    _coreIds.remove(id);
  }

  /// Removes a host slot after all contributions have been cleaned up.
  void removeSlot(String id) {
    if (_contributions.values.any((c) => c.slotId == id)) {
      throw StateError('Slot still has contributions');
    }
    _shell.remove(id);
    _screen.remove(id);
  }

  @override
  void contribute(Object contribution) {
    if (contribution is! SlotContribution ||
        contribution.id.isEmpty ||
        contribution.artifactId.isEmpty ||
        contribution.ability.isEmpty) {
      throw ArgumentError('Invalid contribution');
    }
    final slot = _shell[contribution.slotId] ?? _screen[contribution.slotId];
    if (slot == null ||
        !slot.targets.contains(contribution.target) ||
        contribution.depth < 1 ||
        contribution.depth > 2) {
      throw ArgumentError('Unknown slot, target conflict or navigation depth');
    }
    if (_contributions.containsKey(contribution.id)) {
      throw StateError('Duplicate contribution');
    }
    if (slot.single && _contributions.values.any((c) => c.slotId == slot.id)) {
      throw StateError('Slot cardinality conflict');
    }
    _contributions[contribution.id] = contribution;
  }

  /// Filters a fresh PDP batch and deterministically applies persona and
  /// density budgets.
  ComposedLayout compose({
    required Subject subject,
    required Authz authz,
    required AuthzContext context,
    required ShellCapabilities capabilities,
    required ShellPersona persona,
  }) {
    final candidates = _contributions.values.toList()..sort(_compare);
    final decisions = authz.canBatch(
      subject,
      candidates.map((c) => (c.ability, c.resource)).toList(),
      context,
    );
    if (decisions.length != candidates.length) {
      throw StateError('Incomplete PDP batch');
    }
    final slots = <String, List<SlotContribution>>{};
    final catalog = <SlotContribution>[];
    for (var i = 0; i < candidates.length; i++) {
      final c = candidates[i];
      if (c.resource.orgId != null && c.resource.orgId != subject.orgId ||
          decisions[i].effect != Effect.allow ||
          c.personas.isNotEmpty && !c.personas.contains(persona) ||
          c.requiredCapability != null &&
              !capabilities.allows(c.requiredCapability!)) {
        continue;
      }
      final slot = _shell[c.slotId] ?? _screen[c.slotId]!;
      final placement = slots.putIfAbsent(slot.id, () => []);
      final personaCap = c.target == ContributionTarget.nav
          ? (persona == ShellPersona.owner ? 5 : 9)
          : slot.capacity;
      final cap = personaCap < slot.capacity ? personaCap : slot.capacity;
      if (placement.length < cap) {
        placement.add(c);
      } else {
        catalog.add(c);
      }
    }
    return ComposedLayout(slots, catalog);
  }

  int _compare(SlotContribution a, SlotContribution b) {
    var comparison = a.slotId.compareTo(b.slotId);
    if (comparison != 0) return comparison;
    comparison = (_coreIds.contains(a.id) ? 0 : 1).compareTo(
      _coreIds.contains(b.id) ? 0 : 1,
    );
    if (comparison != 0) return comparison;
    if (_coreIds.contains(a.id)) {
      comparison = a.order.compareTo(b.order);
      if (comparison != 0) return comparison;
    }
    comparison = (_priorities[b.id] ?? 0).compareTo(_priorities[a.id] ?? 0);
    if (comparison != 0) return comparison;
    comparison = a.order.compareTo(b.order);
    return comparison != 0 ? comparison : a.id.compareTo(b.id);
  }
}
