import 'package:axioma_contracts/axioma_contracts.dart';
import 'package:axioma_mcp/axioma_mcp.dart';
import 'package:axioma_utils/axioma_utils.dart';

String uid(int n) => n.toString().padLeft(26, '0');
const schema = <String, Object?>{
  'type': 'object',
  'properties': <String, Object?>{
    'text': <String, Object?>{'type': 'string'},
  },
  'additionalProperties': false,
};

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

final class Bus extends CommandBus {
  int writes = 0;
  final List<CommandEnvelope<Object?>> envelopes = [];
  final Map<String, Object?> receipts = {};
  @override
  Future<Result<R>> dispatch<P, R>(CommandEnvelope<P> envelope) async {
    envelopes.add(envelope);
    final key = envelope.idempotencyKey!;
    if (!receipts.containsKey(key)) {
      writes++;
      receipts[key] = <String, Object?>{'kind': 'written'};
    }
    return Result.ok(receipts[key]! as R);
  }
}

final class HostFixture {
  HostFixture({String? organization}) {
    if (organization != null) {
      current = ToolActor(
        Subject(uid(2), organization, const []),
        AuthzContext(),
      );
      targetOrg = organization;
    }
    registry = HostMcpRegistry(
      orgId: current.subject.orgId,
      actor: () => current,
      authz: policy,
      clock: clock,
      commands: bus,
      postHocReview: (review) async {
        reviews.add(review);
        await onReview?.call(review);
      },
      audit: (record) async {
        audits.add(record);
        await onAudit?.call(record);
      },
      satisfyObligation: (o, a, t, d) async => obligationsAllowed,
      envelope: (i) => CommandEnvelope(
        commandId: Ulid.parse(uid(99)),
        commandKey: i.tool.commandKey!,
        payload: i.args,
        orgId: OrgId(Ulid.parse(i.actor.subject.orgId)),
        initiator: Initiator(
          actorKind: ActorKind.ai,
          userId: Ulid.parse(i.actor.subject.id),
        ),
        correlationId: CorrelationId.fromUlid(Ulid.parse(uid(77))),
        idempotencyKey: i.idempotencyKey,
      ),
    );
  }
  final clock = FixedClock(DateTime.utc(2026, 9, 27));
  final policy = Policy();
  final bus = Bus();
  ToolActor current = ToolActor(
    Subject(uid(2), uid(1), const []),
    AuthzContext(),
  );
  String targetOrg = uid(1);
  String revision = '3';
  int reads = 0;
  bool obligationsAllowed = true;
  Future<void> Function(ToolAudit)? onAudit;
  final audits = <ToolAudit>[];
  final reviews = <ToolPostHocReview>[];
  Future<void> Function(ToolPostHocReview)? onReview;
  Future<ToolConfirmation> signoff(ConfirmationProposal package) async {
    if (registry.catalog().singleWhere((t) => t.name == package.tool).tier ==
        ToolTier.standingPreAuth) {
      return (await registry.authorizeStanding([
        package,
      ])).confirmationFor(package.tool, {})!;
    }
    return registry.confirm(package);
  }

  late final HostMcpRegistry registry;
  HostTool tool({
    String name = 'tool',
    ToolTier tier = ToolTier.readOnly,
    String? permission,
    Future<Map<String, Object?>> Function(Map<String, Object?>, ToolActor)?
    read,
  }) => HostTool(
    name: name,
    permission: permission ?? (tier == ToolTier.readOnly ? 'read' : 'write'),
    tier: tier,
    schema: schema,
    resolveTarget: (args, actor) async => ToolTarget(
      ResourceRef('document', 'doc', targetOrg, const {'state': 'draft'}),
      revision,
    ),
    read: tier == ToolTier.readOnly
        ? (read ??
              (args, actor) async {
                reads++;
                return {
                  'rows': [args['text'] ?? 'ok'],
                  'org': actor.subject.orgId,
                };
              })
        : null,
    commandKey: tier == ToolTier.readOnly ? null : 'document.save',
    summary: tier.level >= 2 ? 'Save document' : null,
    inspectChanges: tier.level >= 2
        ? (args, actor) async => [
            {'before': 'draft', 'after': 'saved', 'reason': 'trace'},
          ]
        : null,
  );
}
