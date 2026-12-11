// Keep independently inspectable setup and mutation steps in security tests.
import 'package:axioma_authz/axioma_authz.dart';
import 'package:axioma_data/axioma_data.dart';
import 'package:axioma_utils/axioma_utils.dart';
import 'package:test/test.dart';
import 'support/storage_fixture.dart';

void main() {
  for (final pg in [false, true]) {
    group(pg ? 'postgres authz storage' : 'sqlite authz storage', () {
      late Fixture fixture;
      late AxiomaDatabase db;
      late RoleRepository repo;
      late Pdp pdp;
      late Subject subject;
      setUp(() async {
        fixture = await (pg ? Fixture.postgres() : Fixture.sqlite());
        db = await fixture.open(
          schema: modules(
            extra: [
              AuthzSchemaModule(
                seeds: [
                  SchemaSeed('authz_ability', {
                    'id': id(21).toString(),
                    'created_at': 0,
                    'version': 1,
                    'key': 'doc.document.read',
                    'source': 'doc',
                    'resource_type': 'doc.document',
                    'action': 'read',
                    'sensitivity': 'internal',
                    'risk_class': 'low',
                    'ai_forbidden': false,
                    'title': 'Read',
                    'status': 'active',
                  }),
                ],
              ),
            ],
          ),
        );
        final ids = FixedUlidGenerator(
          Iterable.generate(500, (i) => id(i + 100)),
        );
        subject = Subject(id(30).toString(), orgA.value.toString(), const []);
        pdp = Pdp([], clock: () => 100, newRef: () => ids.next().toString());
        repo = RoleRepository(
          db.authzStorage(orgA),
          pdp: pdp,
          clock: () => 100,
          ids: ids,
          loadSubject: (user) async =>
              Subject(user, orgA.value.toString(), const []),
          loadOrgAttributes: () async => {
            'sod_enforcement': 'strict',
            'ai_tier3_enabled': false,
          },
        );
      });
      tearDown(() async => fixture.close());
      test(
        'durable delegated rights revoke immediately and cannot be reissued',
        () async {
          await repo.storage.transaction(() async {
            final ability = (await repo.storage.rows('authz_ability')).single;
            await repo.storage.save('authz_ability', {
              ...ability,
              'id': id(22).toString(),
              'key': 'doc.document.read.delegate',
              'action': 'delegate',
            });
          });
          final role = Role(id(31).toString(), {
            'doc.document.read': [],
          }, orgId: subject.orgId);
          final manager = Role(id(32).toString(), {
            'doc.document.read.delegate': [],
          }, orgId: subject.orgId);
          for (final value in [role, manager]) {
            await repo.saveRole(value, title: 'Test role', actor: subject.id);
            await repo.assign(
              subject.id,
              value.id,
              actor: subject.id,
              reason: 'Test',
            );
          }
          await repo.prepare(subject);
          final recipient = Subject(id(33).toString(), subject.orgId, const []);
          final target = ResourceRef('doc.document', 'r', subject.orgId);
          final edge = Delegation(
            id(34).toString(),
            keyOf(subject),
            keyOf(recipient),
            200,
            action: 'doc.document.read',
            resourceId: 'r',
          );
          await repo.delegate(
            edge,
            issuer: subject,
            context: AuthzContext(),
            target: target,
            reason: 'Temporary read',
          );
          await repo.prepare(recipient);
          expect(
            pdp
                .can(recipient, 'doc.document.read', target, AuthzContext())
                .effect,
            Effect.allow,
          );
          expect(
            pdp
                .can(
                  recipient,
                  'doc.document.read',
                  ResourceRef('doc.document', 'other', subject.orgId),
                  AuthzContext(),
                )
                .effect,
            Effect.deny,
          );
          await repo.changeSubject(subject.id, () async {});
          await repo.revokeDelegation(edge.id, actor: subject.id);
          expect(
            pdp
                .can(recipient, 'doc.document.read', target, AuthzContext())
                .effect,
            Effect.deny,
          );
          await expectLater(
            repo.delegate(
              edge,
              issuer: subject,
              context: AuthzContext(),
              target: target,
              reason: 'Reuse',
            ),
            throwsStateError,
          );
          await expectLater(
            repo.delegate(
              Delegation(
                id(35).toString(),
                keyOf(subject),
                keyOf(recipient),
                100,
                action: 'doc.document.read',
              ),
              issuer: subject,
              context: AuthzContext(),
              target: target,
              reason: 'Expired',
            ),
            throwsArgumentError,
          );
          final roleEdge = Delegation(
            id(36).toString(),
            keyOf(subject),
            keyOf(recipient),
            200,
            roleId: role.id,
          );
          await repo.delegate(
            roleEdge,
            issuer: subject,
            context: AuthzContext(),
            target: target,
            reason: 'Temporary role',
          );
          await repo.prepare(recipient);
          expect(
            pdp
                .can(recipient, 'doc.document.read', target, AuthzContext())
                .effect,
            Effect.allow,
          );
          await repo.archiveRole(role.id);
          expect(
            pdp
                .can(recipient, 'doc.document.read', target, AuthzContext())
                .effect,
            Effect.deny,
          );
        },
      );

      test(
        'resource grants, policy obligations and SoD edits persist atomically',
        () async {
          final target = ResourceRef('doc.document', 'r', subject.orgId);
          final grant = ResourceGrant(
            id(31).toString(),
            keyOf(subject),
            'doc.document.read',
            'r',
            expiresAt: 200,
          );
          await repo.grant(
            grant,
            resourceType: 'doc.document',
            actor: subject.id,
            reason: 'Read one document',
          );
          await repo.prepare(subject);
          expect(
            pdp
                .can(subject, 'doc.document.read', target, AuthzContext())
                .effect,
            Effect.allow,
          );
          await repo.savePolicy(
            Policy(
              id(32).toString(),
              'ability',
              'doc.document.read',
              const Lit(true),
              obligation: 'auditRead',
              orgId: subject.orgId,
            ),
          );
          expect(
            pdp
                .can(subject, 'doc.document.read', target, AuthzContext())
                .obligations,
            hasLength(1),
          );
          await repo.revokeGrant(grant.id);
          expect(
            pdp
                .can(subject, 'doc.document.read', target, AuthzContext())
                .effect,
            Effect.deny,
          );
          await expectLater(
            repo.grant(
              ResourceGrant(
                id(33).toString(),
                (orgB.value.toString(), subject.id),
                'doc.document.read',
                'r',
              ),
              resourceType: 'doc.document',
              actor: subject.id,
              reason: 'Foreign',
            ),
            throwsArgumentError,
          );
          await expectLater(
            repo.grant(
              ResourceGrant(
                id(34).toString(),
                keyOf(subject),
                'unknown.read',
                'r',
              ),
              resourceType: 'doc.document',
              actor: subject.id,
              reason: 'Unknown',
            ),
            throwsArgumentError,
          );
          await repo.storage.transaction(() async {
            final ability = (await repo.storage.rows('authz_ability')).single;
            await repo.storage.save('authz_ability', {
              ...ability,
              'id': id(22).toString(),
              'key': 'doc.document.update',
              'action': 'update',
            });
          });
          await repo.saveSodRule(
            id: id(35).toString(),
            abilityA: 'doc.document.read',
            abilityB: 'doc.document.update',
            severity: 'block',
            scope: 'same-user',
            rationale: 'Four eyes',
          );
          await repo.saveSodRule(
            id: id(35).toString(),
            abilityA: 'doc.document.read',
            abilityB: 'doc.document.update',
            severity: 'warn',
            scope: 'same-user',
            rationale: 'Review required',
          );
          final rules = await repo.storage.transaction(
            () => repo.storage.rows('authz_sod_rule'),
          );
          expect(rules.single['version'], 2);
          expect(rules.single['severity'], 'warn');
          await expectLater(
            repo.prepare(Subject(subject.id, orgB.value.toString(), const [])),
            throwsArgumentError,
          );
        },
      );
      test(
        'schema, assignment/revocation, org-policy bump and immutable scope',
        () async {
          final role = Role(id(31).toString(), {
            'doc.document.read': [],
          }, orgId: orgA.value.toString());
          await repo.saveRole(role, title: 'Reader', actor: subject.id);
          await repo.assign(
            subject.id,
            role.id,
            actor: subject.id,
            reason: 'Test',
          );
          await repo.prepare(subject);
          final target = ResourceRef('doc.document', 'r', subject.orgId);
          final ctx = AuthzContext(attrs: const {'now': 100});
          expect(
            pdp.can(subject, 'doc.document.read', target, ctx).effect,
            Effect.allow,
          );
          final assignments = await repo.storage.transaction(
            () => repo.storage.rows('authz_user_role'),
          );
          await repo.revokeAssignment(assignments.single['id']! as String);
          expect(
            pdp.can(subject, 'doc.document.read', target, ctx).effect,
            Effect.deny,
          );
          expect(
            await db
                .authzStorage(orgB)
                .transaction(
                  () => db.authzStorage(orgB).rows('authz_user_role'),
                ),
            isEmpty,
          );
          await expectLater(
            repo.storage.transaction(
              () => repo.storage.save('authz_user_role', {
                ...assignments.single,
                'org_id': orgB.value.toString(),
              }),
            ),
            throwsArgumentError,
          );
        },
      );
      test('SoD role mutation rolls back links and version together', () async {
        final role = Role(id(31).toString(), {
          'doc.document.read': [],
        }, orgId: subject.orgId);
        await repo.saveRole(role, title: 'Reader', actor: subject.id);
        await repo.assign(
          subject.id,
          role.id,
          actor: subject.id,
          reason: 'Test',
        );
        await repo.storage.transaction(() async {
          final ability = (await repo.storage.rows('authz_ability')).single;
          await repo.storage.save('authz_ability', {
            ...ability,
            'id': id(22).toString(),
            'key': 'doc.document.update',
            'action': 'update',
          });
          await repo.storage.save('authz_sod_rule', {
            'id': id(23).toString(),
            'created_at': 0,
            'version': 1,
            'org_id': subject.orgId,
            'ability_a_id': id(21).toString(),
            'ability_b_id': id(22).toString(),
            'severity': 'block',
            'scope': 'same-user',
            'rationale': 'four eyes',
            'source': 'org',
          });
        });
        final before = await repo.storage.transaction(
          () => repo.storage.rows('authz_rules_version'),
        );
        await expectLater(
          repo.saveRole(
            Role(role.id, {
              'doc.document.read': [],
              'doc.document.update': [],
            }, orgId: subject.orgId),
            title: 'Conflicting',
            actor: subject.id,
            reason: 'cannot bypass block',
          ),
          throwsStateError,
        );
        expect(
          await repo.storage.transaction(
            () => repo.storage.rows('authz_rules_version'),
          ),
          before,
        );
        final links = await repo.storage.transaction(
          () => repo.storage.rows('authz_role_ability'),
        );
        expect(links, hasLength(1));
        expect(links.single['ability_id'], id(21).toString());
      });
      test(
        'org attributes refresh atomically; failed settings roll back',
        () async {
          final role = Role(id(31).toString(), {
            'doc.document.read': [],
          }, orgId: subject.orgId);
          await repo.saveRole(role, title: 'Reader', actor: subject.id);
          await repo.assign(
            subject.id,
            role.id,
            actor: subject.id,
            reason: 'Test',
          );
          await repo.prepare(subject);
          final before = pdp.snapshot(subject);
          await repo.changeOrgSettings(() async {});
          expect(identical(pdp.snapshot(subject), before), isFalse);
          final committed = await repo.storage.transaction(
            () => repo.storage.rows('authz_rules_version'),
          );
          await expectLater(
            repo.changeOrgSettings(() async {
              throw Exception('setting failure');
            }),
            throwsException,
          );
          expect(
            await repo.storage.transaction(
              () => repo.storage.rows('authz_rules_version'),
            ),
            committed,
          );
        },
      );
      test('durable anchor survives rollback of the wall clock', () async {
        final first = await repo.storage.transaction(
          () => repo.storage.advanceAnchor(900, id(88).toString()),
        );
        final second = await repo.storage.transaction(
          () => repo.storage.advanceAnchor(10, id(89).toString()),
        );
        expect(first, 900);
        expect(second, 900);
        await repo.prepare(subject);
        expect(pdp.now, 900);
      });
      test('write trace survives restart; read audit is append-only', () async {
        final clock = FixedClock(DateTime.utc(2026));
        final ids = FixedUlidGenerator(
          Iterable.generate(100, (i) => id(i + 700)),
        );
        final audit = AuthzAudit(repo.storage, clock: clock, ids: ids);
        final resource = ResourceRef(
          'doc.document',
          id(80).toString(),
          subject.orgId,
        );
        final ctx = AuthzContext();
        final decision = pdp.can(subject, 'doc.document.read', resource, ctx);
        await audit.recordWrite(
          decision,
          subject: subject,
          context: ctx,
          action: 'doc.document.read',
          resource: resource,
          correlation: id(81).toString(),
        );
        final restarted = AuthzAudit(repo.storage, clock: clock, ids: ids);
        await restarted.load(decision.trace.ref);
        expect(
          restarted.find(decision.trace.ref)!.hash(),
          decision.trace.hash(),
        );
        await audit.read(subject: subject, context: ctx, resource: resource);
        final rows = await repo.storage.transaction(
          () => repo.storage.rows('authz_read_audit'),
        );
        expect(rows, hasLength(1));
        await expectLater(
          fixture.raw('DELETE FROM authz_read_audit', orgA),
          throwsA(anything),
        );
        expect(
          await repo.storage.transaction(
            () => repo.storage.rows('authz_read_audit'),
          ),
          hasLength(1),
        );
      });
      test(
        'repository PEP audits before release and refuses audit failure',
        () async {
          final role = Role(id(31).toString(), {
            'doc.document.read': [],
          }, orgId: subject.orgId);
          await repo.saveRole(role, title: 'Reader', actor: subject.id);
          await repo.assign(
            subject.id,
            role.id,
            actor: subject.id,
            reason: 'Test',
          );
          await repo.savePolicy(
            Policy(
              'audit-read',
              'ability',
              'doc.document.read',
              const Lit(true),
              orgId: subject.orgId,
              obligation: 'auditRead',
            ),
          );
          await repo.prepare(subject);
          final trusted = db.forOrganization(orgA);
          final created = await trusted.documents.createDraft(
            id: id(80),
            number: '1',
            date: BusinessDate.ofUtc(DateTime.utc(2026)),
            currency: 'RUB',
            totalMinor: 10,
            totalTaxMinor: 0,
            createdAtEpoch: 0,
          );
          expect(created.valueOrNull != null, isTrue);
          var audited = 0;
          final access = trusted.authorized(
            RepositoryReadAuthorization(
              authz: pdp,
              subject: subject,
              context: AuthzContext(),
              auditRead: (_) async {
                audited++;
              },
            ),
          );
          expect((await access.documents.get(id(80))).valueOrNull, isNotNull);
          expect(audited, 1);
          final failing = trusted.authorized(
            RepositoryReadAuthorization(
              authz: pdp,
              subject: subject,
              context: AuthzContext(),
              auditRead: (_) async {
                throw Exception('storage unavailable');
              },
            ),
          );
          expect(
            (await failing.documents.get(id(80))).failureOrNull != null,
            isTrue,
          );
          await repo.archiveRole(role.id);
          expect(
            (await access.documents.get(id(80))).failureOrNull != null,
            isTrue,
          );
        },
      );
      test(
        'dual control requires distinct authorized approvers and consumes once',
        () async {
          final role = Role(id(31).toString(), {
            'doc.document.read': [],
          }, orgId: subject.orgId);
          await repo.saveRole(role, title: 'Reader', actor: subject.id);
          final second = Subject(id(32).toString(), subject.orgId, const []);
          for (final user in [subject, second]) {
            await repo.assign(
              user.id,
              role.id,
              actor: subject.id,
              reason: 'Test',
            );
          }
          await repo.prepare(subject);
          final approvals = ApprovalRepository(
            repo.storage,
            authz: pdp,
            clock: FixedClock(DateTime.utc(2026)),
            ids: FixedUlidGenerator(Iterable.generate(10, (i) => id(i + 800))),
          );
          Future<bool> approve(Subject who) => approvals.approve(
            subject: who,
            action: 'doc.document.read',
            resource: ResourceRef('doc.document', 'r', subject.orgId),
            context: AuthzContext(),
            reason: 'verified',
          );
          expect(await approve(subject), isFalse);
          expect(await approve(subject), isFalse);
          expect(await approve(second), isTrue);
          expect(await approve(second), isFalse);
        },
      );
      test(
        'data and version rollback together; no nested publication',
        () async {
          final storage = repo.storage;
          await expectLater(
            storage.transaction(() async {
              await storage.save('authz_rules_version', {
                'id': id(90).toString(),
                'created_at': 0,
                'org_id': subject.orgId,
                'version': 99,
                'subject_user_id': subject.id,
                'bumped_at': 100,
                'cause': 'rollback',
              });
              throw StateError('late failure');
            }),
            throwsStateError,
          );
          expect(
            await storage.transaction(
              () => storage.rows('authz_rules_version'),
            ),
            isEmpty,
          );
          await expectLater(
            db.transaction(() => repo.prepare(subject)),
            throwsStateError,
          );
        },
      );
    }, tags: pg ? 'pg' : 'sqlite');
  }
}
