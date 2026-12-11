import 'package:axioma_authz/axioma_authz.dart';
import 'package:axioma_utils/axioma_utils.dart';
import 'package:test/test.dart';

void main() {
  test(
    'builtin installation seeds retain exact rights and global ownership',
    () {
      const catalog = [
        Ability('doc.document.read', 'doc.document'),
        Ability('doc.document.create', 'doc.document'),
        Ability('doc.document.update', 'doc.document'),
        Ability('fin.entry.post', 'fin.entry'),
        Ability('tax.rule.read', 'tax.rule'),
        Ability('rpt.pos.read', 'rpt.pos'),
        Ability('sale.return', 'sale'),
        Ability('shift.open', 'shift'),
        Ability('shift.close', 'shift'),
        Ability('core.org.manage', 'core.org'),
        Ability('sys.instance.manage', 'sys.instance'),
        Ability('doc.old.read', 'doc.old', orphaned: true),
      ];
      final roles = builtinRoleTemplates(catalog, standalone: true);
      expect(
        roles.singleWhere((r) => r.id == 'builtin.owner').abilities,
        isNot(contains('sys.instance.manage')),
      );
      expect(
        roles
            .singleWhere((r) => r.id == 'builtin.instance_admin')
            .abilities
            .keys,
        ['sys.instance.manage'],
      );
      expect(
        roles.every((r) => !r.abilities.containsKey('doc.old.read')),
        isTrue,
      );
      final identities = {
        for (final (index, a) in catalog.indexed)
          a.key: (index + 100).toString().padLeft(26, '0'),
      };
      FixedUlidGenerator ids() => FixedUlidGenerator(
        Iterable.generate(
          1000,
          (i) => Ulid.parse((i + 1000).toString().padLeft(26, '0')),
        ),
      );
      final first = builtinRoleSeeds(
        catalog: catalog,
        abilityIds: identities,
        orgId: 'org-a',
        ids: ids(),
        standalone: true,
      );
      expect(first.where((s) => s.table == 'authz_role'), hasLength(9));
      expect(
        first
            .where((s) => s.table == 'authz_role')
            .every((s) => s.values['org_id'] == null),
        isTrue,
      );
      expect(
        first
            .where((s) => s.table == 'authz_role_ability')
            .every((s) => s.values['org_id'] == 'org-a'),
        isTrue,
      );
      expect(
        first.where(
          (s) =>
              s.table == 'authz_policy' &&
              (s.values['obligations'] as String? ?? '').contains(
                'dualControl',
              ),
        ),
        isNotEmpty,
      );
      final second = builtinRoleSeeds(
        catalog: catalog,
        abilityIds: identities,
        orgId: 'org-b',
        ids: ids(),
        includeGlobals: false,
      );
      expect(
        second.every(
          (s) =>
              s.table == 'authz_role_ability' && s.values['org_id'] == 'org-b',
        ),
        isTrue,
      );
      expect(
        () => builtinRoleSeeds(
          catalog: catalog,
          abilityIds: const {},
          orgId: 'org-a',
          ids: ids(),
        ),
        throwsArgumentError,
      );
    },
  );
}
