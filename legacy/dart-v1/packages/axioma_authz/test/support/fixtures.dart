// Keep independently inspectable setup and mutation steps in security tests.
import 'package:axioma_authz/axioma_authz.dart';
import 'refs.dart';

abstract final class Keys {
  static const post = 'fin.entry.post';
  static const draftRead = 'doc.draft.read';
  static const draftCreate = 'doc.draft.create';
  static const taxRead = 'tax.rule.read';
  static const payment = 'payment.execute';
  static const partyRead = 'party.party.read';
  static const reopen = 'fin.period.reopen';
  static const documentRead = 'doc.document.read';
  static const orphan = 'doc.old.read';
}

const ownership = Binary('eq', Attr('resource.created_by'), Attr('subject.id'));
const center = Binary(
  'eq',
  Attr('resource.cost_center'),
  Attr('subject.cost_center'),
);
const draft = Binary('eq', Attr('resource.state'), Lit('draft'));
const limit = Ternary(
  Binary('eq', Attr('resource.currency'), Attr('subject.post_limit_currency')),
  Binary('le', Attr('resource.amount_minor'), Attr('subject.post_limit_minor')),
  Binary(
    'le',
    Attr('resource.amount_in_functional_minor'),
    Attr('subject.post_limit_minor'),
  ),
);
const builtinNames = [
  'owner',
  'org_admin',
  'chief_accountant',
  'accountant',
  'operator',
  'employee',
  'auditor',
  'instance_admin',
];
const goldenAbilities = [
  Ability(Keys.post, 'fin.entry'),
  Ability(Keys.draftRead, 'doc.draft'),
  Ability(Keys.draftCreate, 'doc.draft'),
  Ability(Keys.taxRead, 'tax.rule'),
  Ability(Keys.payment, 'payment', aiForbidden: true),
  Ability(Keys.partyRead, 'party.party'),
  Ability(Keys.reopen, 'fin.period'),
  Ability(Keys.documentRead, 'doc.document'),
  Ability(Keys.orphan, 'doc.old', orphaned: true),
];
List<Role> builtinRoles() => [
  Role('owner', {
    for (final a in goldenAbilities)
      if (!a.orphaned) a.key: [],
  }),
  Role('org_admin', {Keys.taxRead: []}),
  Role('chief_accountant', {
    Keys.post: [limit],
    Keys.reopen: [],
    Keys.taxRead: [],
  }),
  Role('accountant', {
    Keys.post: [limit],
    Keys.draftCreate: [draft],
    Keys.documentRead: [],
    Keys.taxRead: [],
    Keys.payment: [],
  }),
  Role('operator', {
    Keys.draftCreate: [draft],
    Keys.taxRead: [],
  }),
  Role('employee', {
    Keys.draftRead: [ownership],
    Keys.taxRead: [],
  }),
  Role('auditor', {Keys.partyRead: [], Keys.taxRead: []}),
  Role('instance_admin', {}),
];
List<Policy> goldenPolicies() => [
  Policy(
    'confirm',
    'ability',
    Keys.post,
    const Binary(
      'and',
      Binary('eq', Attr('context.actor_kind'), Lit('ai')),
      Not(Attr('context.confirmation_present')),
    ),
    obligation: 'confirm',
  ),
  Policy(
    'ai',
    'ability',
    Keys.post,
    const Binary('le', Attr('context.ai_tier'), Lit(2)),
  ),
  Policy(
    'audit',
    'ability',
    Keys.partyRead,
    const Lit(true),
    obligation: 'auditRead',
  ),
  Policy(
    'reason',
    'ability',
    Keys.reopen,
    const Lit(true),
    obligation: 'reasonRequired',
  ),
];
Pdp goldenPdp(int Function() clock) {
  final pdp = Pdp(goldenAbilities, newRef: newRef, clock: clock);
  builtinRoles().forEach(pdp.putRole);
  goldenPolicies().forEach(pdp.putPolicy);
  return pdp;
}
