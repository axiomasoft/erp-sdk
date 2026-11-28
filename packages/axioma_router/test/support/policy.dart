import 'package:axioma_contracts/axioma_contracts.dart';

final class Trace extends DecisionTrace {
  Trace(this.version, {required bool allowed})
    : super('trace', [
        TraceLine(
          step: 'ability',
          kind: 'policy',
          refId: 'policy',
          recordVersion: version,
          outcome: allowed,
        ),
      ], []);
  final int version;
  @override
  String hash() => '$version:${lines.single.outcome}';
}

final class Policy implements Authz {
  bool allowed = true;
  bool auditRead = false;
  int version = 1;
  @override
  Decision can(Subject s, String a, ResourceRef r, AuthzContext c) {
    final permitted = allowed && s.orgId == r.orgId;
    return Decision(
      permitted ? Effect.allow : Effect.deny,
      permitted ? 'allow' : 'deny.no_ability',
      Trace(version, allowed: permitted),
      [
        if (permitted && auditRead) const AuditReadObligation(),
        if (permitted && c.aiTier >= 2) const ConfirmObligation(),
      ],
    );
  }

  @override
  List<Decision> canBatch(
    Subject s,
    List<(String, ResourceRef)> pairs,
    AuthzContext c,
  ) => [for (final p in pairs) can(s, p.$1, p.$2, c)];
  @override
  Set<String> effectiveAbilities(Subject s, AuthzContext c) =>
      allowed ? {'read', 'write', 'payment.execute'} : {};
  @override
  AuthzExplanation explain(String ref) => ExplanationNotFound(ref);
}
