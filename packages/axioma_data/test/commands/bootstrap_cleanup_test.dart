@Tags(['sqlite'])
library;

import 'package:axioma_contracts/axioma_contracts.dart';
import 'package:axioma_core/axioma_core.dart';
import 'package:test/test.dart';

import '../../../axioma_core/test/unit/fixtures.dart' as core;
import '../support/harness.dart';

void main() {
  test(
    'failed migration releases SQLite connection and instance lock',
    () async {
      final fixture = await Fixture.sqlite();
      addTearDown(fixture.close);
      final bootstrap = KernelBootstrap(
        profile: DeployProfile.standalone,
        container: createBootstrapContainer(profile: DeployProfile.standalone),
        steps: [
          for (final stage in [
            KernelStage.configLoaded,
            KernelStage.dbOpened,
            KernelStage.migrated,
            KernelStage.pluginsActivated,
            KernelStage.projectionsReady,
          ])
            KernelLifecycleStep(
              stage: stage,
              start: () async {
                if (stage == KernelStage.dbOpened) await fixture.open();
                if (stage == KernelStage.migrated) {
                  throw StateError('migration');
                }
                return const Result.ok(null);
              },
              stop: stage == KernelStage.dbOpened
                  ? () => fixture.db!.close()
                  : null,
            ),
        ],
        buildContext: () => core.testContext(authz: core.FakeAuthz()),
        scheduler: core.TestScheduler(),
        readiness: KernelReadiness(),
      );
      await expectLater(bootstrap.run(), throwsStateError);
      expect(bootstrap.cleanupErrors, isEmpty);
      expect(bootstrap.cleanupPending, isFalse);
      final reopened = await fixture.open();
      expect(
        (await reopened.forOrganization(orgA).parties.list(Pagination())).isOk,
        isTrue,
      );
    },
  );
}
