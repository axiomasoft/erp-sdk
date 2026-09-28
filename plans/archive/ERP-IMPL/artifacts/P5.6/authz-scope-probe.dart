// Diagnostic of the current SDK boundary, not a reporting implementation.
import 'dart:convert';

import 'package:axioma_authz/axioma_authz.dart';

void main() {
  var refs = 0;
  final pdp = Pdp(
    [const Ability('doc.document.read', 'doc.document')],
    clock: () => 100,
    newRef: () => 'probe-${++refs}',
  );
  const own = Binary(
    'eq',
    Attr('resource.created_by'),
    Attr('subject.id'),
  );
  pdp.putRole(
    Role('employee', {
      'doc.document.read': [own],
    }),
  );
  pdp.putRole(Role('owner', {'doc.document.read': []}));
  final employee = Subject('employee', 'org', ['employee']);
  final owner = Subject('owner', 'org', ['owner']);
  pdp.putSubject(employee);
  pdp.putSubject(owner);
  final context = AuthzContext();
  Decision read(ResourceRef target) =>
      pdp.can(employee, 'doc.document.read', target, context);
  final type = read(ResourceRef('doc.document', null, 'org'));
  final self = read(
    ResourceRef('doc.document', 'own-row', 'org', {'created_by': 'employee'}),
  );
  final other = read(
    ResourceRef('doc.document', 'other-row', 'org', {'created_by': 'owner'}),
  );
  final foreign = read(
    ResourceRef('doc.document', 'foreign-row', 'foreign', {
      'created_by': 'employee',
    }),
  );
  final optimistic = pdp.effectiveAbilities(employee, context);
  final statements = compileRls(
    'probe',
    {
      '${employee.orgId}/${employee.id}': pdp.snapshot(employee).sources,
      '${owner.orgId}/${owner.id}': pdp.snapshot(owner).sources,
    },
    tenantTables: [const TableSpec('doc_document', 'doc.document')],
  );
  final selectPolicy = statements.singleWhere(
    (s) => s.startsWith('CREATE POLICY') && s.contains('axg_scope_select'),
  );
  final findings = {
    'typeLevel': type.effect.name,
    'typeReason': type.reason,
    'typeWarnings': type.trace.warnings,
    'ownRow': self.effect.name,
    'otherUserRow': other.effect.name,
    'foreignOrgRow': foreign.effect.name,
    'optimisticAbilityPresent': optimistic.contains('doc.document.read'),
    'orgWideRlsHasUnconditionalAlternative': selectPolicy.contains('(TRUE)'),
    'generatedSelectPolicy': selectPolicy,
  };
  if (type.effect != Effect.deny ||
      self.effect != Effect.allow ||
      other.effect != Effect.deny ||
      foreign.effect != Effect.deny ||
      !optimistic.contains('doc.document.read') ||
      !selectPolicy.contains('(TRUE)')) {
    throw StateError('Probe assumptions no longer hold: $findings');
  }
  print(const JsonEncoder.withIndent('  ').convert(findings));
}
