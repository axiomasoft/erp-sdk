// Dynamic calls deliberately attempt to reach members absent from the
// restricted public interface, including members inherited from private bases.
// ignore_for_file: avoid_dynamic_calls
import 'package:axioma_contracts/axioma_contracts.dart';
import 'package:axioma_data/axioma_data.dart';
import 'package:test/test.dart';

import '../../../axioma_core/test/unit/fixtures.dart' as core;
import '../support/harness.dart';

void main() {
  for (final postgres in [false, true]) {
    test('restricted runtime graph refuses host escalation and writes '
        '${postgres ? 'PG' : 'SQLite'}', () async {
      final fixture = await (postgres ? Fixture.postgres() : Fixture.sqlite());
      addTearDown(fixture.close);
      final database = await fixture.open();
      final host = database.forOrganization(orgA);
      await host.parties.create(
        id: id(501),
        kind: 'legal',
        name: 'Own',
        createdAtEpoch: 0,
      );
      await database
          .forOrganization(orgB)
          .parties
          .create(
            id: id(502),
            kind: 'legal',
            name: 'Foreign',
            createdAtEpoch: 0,
          );
      final user = host.authorized(
        RepositoryReadAuthorization(
          authz: core.FakeAuthz(decision: core.testDecision(allowed: false)),
          subject: Subject(id(2).toString(), orgA.value.toString(), const []),
          context: AuthzContext(),
          auditRead: (_) async {},
        ),
      );
      expect(user, isNot(isA<OrgDataAccess>()));
      final dynamic exposed = user;
      expect(() => exposed.database, throwsA(isA<NoSuchMethodError>()));
      expect(() => exposed.finance, throwsA(isA<NoSuchMethodError>()));
      expect(() => exposed.authorized(null), throwsA(isA<NoSuchMethodError>()));
      for (final dynamic repository in [user.parties, user.documents]) {
        expect(() => repository.access, throwsA(isA<NoSuchMethodError>()));
        expect(() => repository.db, throwsA(isA<NoSuchMethodError>()));
        expect(() => repository.table, throwsA(isA<NoSuchMethodError>()));
      }
      expect(
        (await user.parties.get(id(501))).failureOrNull,
        isA<PermissionFailure>(),
      );
      expect((await user.parties.get(id(502))).valueOrNull, isNull);
      expect(
        (await user.parties.create(
          id: id(503),
          kind: 'legal',
          name: 'Denied',
          createdAtEpoch: 0,
        )).failureOrNull,
        isA<PermissionFailure>(),
      );
      expect(
        (await user.documents.createDraft(
          id: id(504),
          number: '1',
          date: const BusinessDate(2026, 1, 1),
          currency: 'RUB',
          totalMinor: 10,
          totalTaxMinor: 0,
          createdAtEpoch: 0,
        )).failureOrNull,
        isA<PermissionFailure>(),
      );
      expect((await host.parties.get(id(503))).valueOrNull, isNull);
      expect((await host.documents.get(id(504))).valueOrNull, isNull);
    }, tags: [if (postgres) 'pg' else 'sqlite']);
  }
}
