import 'package:axioma_contracts/axioma_contracts.dart';
import 'package:axioma_data/axioma_data.dart';
import 'package:test/test.dart';

import '../support/harness.dart';

final class _UnusedAuthz implements Authz {
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw StateError('Host-only storage must not invoke user authorization');
}

void main() {
  test(
    'payer state storage is unavailable on authorized user facets',
    () async {
      final fixture = await Fixture.sqlite();
      addTearDown(fixture.close);
      final db = await fixture.open();
      final host = db.forOrganization(orgA);
      expect(host.taxPayerStates.orgId, orgA);
      final user = host.authorized(
        RepositoryReadAuthorization(
          authz: _UnusedAuthz(),
          subject: Subject('user', orgA.value.toString(), const []),
          context: AuthzContext(),
          auditRead: (_) async {},
        ),
      );
      expect(() => user.taxPayerStates, throwsStateError);
      expect(host.taxPayerStates.orgId, orgA);
    },
    tags: ['sqlite'],
  );
}
