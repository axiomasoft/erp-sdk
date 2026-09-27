import 'dart:math';
import 'package:axioma_contracts/axioma_contracts.dart';
import 'package:axioma_ui/axioma_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import '../support/policy.dart';

void main() {
  final items = List.generate(
    50,
    (n) => SlotContribution(
      id: 'c${n.toString().padLeft(2, '0')}',
      slotId: 'shell#nav',
      target: ContributionTarget.nav,
      artifactId: 'screen$n',
      ability: 'read',
      resource: ResourceRef('document', null, 'a'),
      order: n % 3,
    ),
  );
  HostUiRegistry create(List<SlotContribution> contributions) {
    final r = HostUiRegistry()
      ..publishSlot(
        SlotDefinition(
          id: 'shell#nav',
          registry: SlotRegistryKind.shell,
          targets: [ContributionTarget.nav],
          capacity: 9,
        ),
      );
    contributions.forEach(r.contribute);
    return r;
  }

  ComposedLayout compose(
    HostUiRegistry r, {
    Policy? policy,
    String org = 'a',
    ShellPersona persona = ShellPersona.accountant,
  }) => r.compose(
    subject: Subject('u', org, const []),
    authz: policy ?? Policy(),
    context: AuthzContext(),
    capabilities: ShellCapabilities(),
    persona: persona,
  );
  test(
    'shuffle 50 contributions preserves placement and searchable overflow',
    () {
      final expected = compose(create(items));
      final random = Random(7202);
      for (var n = 0; n < 100; n++) {
        final shuffled = List<SlotContribution>.of(items)..shuffle(random);
        final actual = compose(create(shuffled));
        expect(actual.ids, expected.ids);
        expect(
          actual.catalog.map((c) => c.id),
          expected.catalog.map((c) => c.id),
        );
      }
      expect(expected.ids.length, 9);
      expect(expected.catalog.length, 41);
      expect(compose(create(items), persona: ShellPersona.owner).ids.length, 5);
    },
  );
  test('host core stays first and cannot be replaced by a module', () {
    final r = create(items);
    final core = SlotContribution(
      id: 'host-home',
      slotId: 'shell#nav',
      target: ContributionTarget.nav,
      artifactId: 'home',
      ability: 'read',
      resource: ResourceRef('document', null, 'a'),
      order: 1000,
    );
    r.registerCore(core);
    expect(compose(r).ids.first, 'host-home');
    expect(() => r.contribute(core), throwsStateError);
  });
  test('typed target and cardinality conflicts fail before composition', () {
    final registry = HostUiRegistry();
    expect(
      () => registry.publishSlot(
        SlotDefinition(
          id: 'bad',
          registry: SlotRegistryKind.shell,
          targets: [ContributionTarget.dashboardGrid],
          capacity: 9,
        ),
      ),
      throwsArgumentError,
    );
    registry.publishSlot(
      SlotDefinition(
        id: 'single',
        registry: SlotRegistryKind.screen,
        targets: [ContributionTarget.action],
        capacity: 1,
        single: true,
      ),
    );
    SlotContribution c(String id) => SlotContribution(
      id: id,
      slotId: 'single',
      target: ContributionTarget.action,
      artifactId: 'x',
      ability: 'read',
      resource: ResourceRef('document', null, 'a'),
    );
    registry.contribute(c('a'));
    expect(() => registry.contribute(c('b')), throwsStateError);
    expect(() => registry.contribute(items.first), throwsArgumentError);
  });
  test('persona cannot expand denied tenant or capability visibility', () {
    final r = create(items);
    final policy = Policy()..allowed = false;
    expect(compose(r, policy: policy).ids, isEmpty);
    expect(compose(r, org: 'b').ids, isEmpty);
    final billing = SlotContribution(
      id: 'billing',
      slotId: 'shell#nav',
      target: ContributionTarget.nav,
      artifactId: 'billing',
      ability: 'read',
      resource: ResourceRef('document', null, 'a'),
      requiredCapability: 'hostedBilling',
    );
    expect(compose(create([billing])).ids, isEmpty);
  });
}
