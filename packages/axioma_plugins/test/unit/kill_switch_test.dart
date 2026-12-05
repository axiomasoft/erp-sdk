import 'dart:async';

import 'package:axioma_contracts/axioma_contracts.dart';
import 'package:axioma_core/axioma_core.dart';
import 'package:axioma_plugins/axioma_plugins.dart';
import 'package:pub_semver/pub_semver.dart';
import 'package:test/test.dart';

final class _FakeActivationStore extends ActivationStore {
  @override
  Future<PluginActivation> read({
    required String pluginKey,
    required String orgId,
  }) async => const PluginActivation(installed: true, enabled: true);
}

final class _FakeContributionTarget extends ContributionTarget {
  final Map<Object, List<String>> active = {};

  @override
  void register(PluginContribution contribution, {required Object owner}) {
    active.putIfAbsent(owner, () => []).add(contribution.key);
  }

  @override
  void unregisterOwner(Object owner) {
    active.remove(owner);
  }
}

final class _InMemoryEpochPort implements PluginEpochPort {
  final Map<String, PluginEpochRecord> records = {};
  final List<({String moduleId, String status, int attemptCount})> jobs = [
    (moduleId: 'plg_acme_inv', status: 'queued', attemptCount: 2),
    (moduleId: 'plg_acme_inv', status: 'running', attemptCount: 0),
    (moduleId: 'plg_other_mod', status: 'queued', attemptCount: 1),
  ];

  @override
  Future<PluginEpochRecord> readEpoch({
    required String orgId,
    required String moduleId,
  }) async =>
      records['$orgId::$moduleId'] ??
      PluginEpochRecord(
        orgId: orgId,
        moduleId: moduleId,
        epoch: 0,
        killSwitched: false,
      );

  @override
  Future<PluginEpochRecord> bumpEpoch({
    required String orgId,
    required String moduleId,
    bool killSwitched = false,
    String? reason,
  }) async {
    final prev = await readEpoch(orgId: orgId, moduleId: moduleId);
    final updated = PluginEpochRecord(
      orgId: orgId,
      moduleId: moduleId,
      epoch: prev.epoch + 1,
      killSwitched: prev.killSwitched || killSwitched,
      reason: reason ?? prev.reason,
    );
    records['$orgId::$moduleId'] = updated;
    return updated;
  }

  @override
  Future<int> parkJobs({
    required String orgId,
    required String moduleId,
    required String parkState,
  }) async {
    var parked = 0;
    for (var i = 0; i < jobs.length; i++) {
      final job = jobs[i];
      if (job.moduleId == moduleId &&
          (job.status == 'queued' || job.status == 'running')) {
        jobs[i] = (
          moduleId: job.moduleId,
          status: parkState,
          attemptCount: job.attemptCount, // attempt_count preserved!
        );
        parked++;
      }
    }
    return parked;
  }
}

final class _FakeWorkerHandle implements KillSwitchWorkerHandle {
  bool interrupted = false;
  String? reason;

  @override
  void interrupt(String reason) {
    interrupted = true;
    this.reason = reason;
  }
}

final class _FakeTufVerifier implements TufVerifierPort {
  _FakeTufVerifier(this.revokedTargets);

  final Set<String> revokedTargets;

  @override
  Future<Result<Set<String>>> listSecurityRevokedTargets({
    required String channel,
  }) async => Result.ok(revokedTargets);

  @override
  Future<Result<TufVerificationOutcome>> verifyTargetMetadata({
    required String channel,
    required String targetKey,
    required String expectedSha256Hex,
    required int nowEpochMs,
  }) async => const Result.ok(
    TufVerificationOutcome(
      isValid: true,
      targetSha256Hex: '',
      targetVersion: 1,
      isSecurityRevoked: false,
      verifiedAtEpochMs: 0,
    ),
  );
}

void main() {
  test(
    '4-barrier KillSwitchSnapshot cuts off HTTP/MCP/Command/Worker in < 5ms '
    'and parks jobs without incrementing attempt_count',
    () async {
      final epochPort = _InMemoryEpochPort();
      final killSwitch = KillSwitchCoordinator(
        orgId: 'org-1',
        epochPort: epochPort,
      );
      final routesTarget = _FakeContributionTarget();
      final registry = PluginRegistry(
        orgId: 'org-1',
        activationStore: _FakeActivationStore(),
        compatGate: CompatGate(
          manifestVersion: 1,
          product: 'airesto',
          sdkVersion: Version.parse('0.1.0'),
          profile: 'standalone',
        ),
        dispatcher: ContributionDispatcher({'screens': routesTarget}),
        killSwitch: killSwitch,
      );

      final loaded = await registry.load(
        CompiledPlugin(
          manifest: const {
            'manifestVersion': 1,
            'plugin_key': 'plg_acme_inv',
            'name': {'en': 'Inventory'},
            'publisher': 'acme',
            'version': '1.0.0',
            'host': {'airesto': '>=0.1.0 <1.0.0'},
            'targets': ['airesto'],
            'profiles': ['standalone'],
            'contributes': {
              'screens': [
                {
                  'id': 'plg_acme_inv.screen',
                  'axf': 'screen.axf',
                  'entity': 'plg_acme_inv_item',
                },
              ],
            },
          },
          handlers: {'screens:plg_acme_inv.screen': Object()},
        ),
      );
      expect(loaded.status, PluginStatus.active);
      expect(routesTarget.active, isNotEmpty);

      final worker = _FakeWorkerHandle();
      killSwitch.registerWorkerHandle('plg_acme_inv', worker);

      // Warm JIT before timing the atomic 4-barrier cutoff (< 5ms SLA).
      await killSwitch.activateKillSwitch(
        moduleKey: 'plg_warmup',
        reason: 'warmup',
      );

      final sw = Stopwatch()..start();
      final parked = await killSwitch.activateKillSwitch(
        moduleKey: 'plg_acme_inv',
        reason: 'cve_2026_0001',
      );
      sw.stop();

      // SLA: < 5ms cutoff.
      expect(sw.elapsedMilliseconds, lessThan(5));

      // Barrier 1: HTTP edge 503 PluginIncompatible, retryable: false.
      final http = killSwitch.snapshot.checkHttpRoute('plg_acme_inv');
      expect(http.allowed, isFalse);
      expect(http.statusCode, 503);
      expect(http.errorCode, 'PluginIncompatible');
      expect(http.retryable, isFalse);

      // Barrier 2: MCP edge `Mcp-Name` rejects
      // plg_<vendor>__<module>__<action>.
      expect(
        () => killSwitch.snapshot.assertMcpToolAllowed(
          'plg_acme__inv__create_draft',
        ),
        throwsA(isA<KillSwitchTriggeredException>()),
      );

      // Barrier 3: CommandBus / plg_module_epoch bump fenced.
      expect(
        () => killSwitch.snapshot.assertCommandAllowed(
          'plg_acme_inv',
          observedEpoch: 0,
        ),
        throwsA(isA<KillSwitchTriggeredException>()),
      );
      final ep = await epochPort.readEpoch(
        orgId: 'org-1',
        moduleId: 'plg_acme_inv',
      );
      expect(ep.epoch, 1);
      expect(ep.killSwitched, isTrue);

      // Barrier 4: Worker interrupted & jobs parked without incrementing
      // attempt_count.
      expect(worker.interrupted, isTrue);
      expect(parked, 2);
      expect(epochPort.jobs[0].status, 'PARKED_BY_KILL_SWITCH');
      expect(epochPort.jobs[0].attemptCount, 2); // unchanged!
      expect(epochPort.jobs[1].status, 'PARKED_BY_KILL_SWITCH');
      expect(epochPort.jobs[1].attemptCount, 0); // unchanged!
      expect(epochPort.jobs[2].status, 'queued'); // other module unaffected!

      // Registry unloaded contributions cleanly and prevents re-loading killed
      // plugin.
      expect(routesTarget.active, isEmpty);
      final reloadAttempt = await registry.load(
        CompiledPlugin(
          manifest: const {
            'manifestVersion': 1,
            'plugin_key': 'plg_acme_inv',
            'name': {'en': 'Inventory'},
            'publisher': 'acme',
            'version': '1.0.0',
            'host': {'airesto': '>=0.1.0 <1.0.0'},
            'targets': ['airesto'],
            'profiles': ['standalone'],
          },
          handlers: const {},
        ),
      );
      expect(reloadAttempt.status, PluginStatus.disabled);
      expect(reloadAttempt.reason, 'security_kill_switch');
    },
  );

  test(
    'KillSwitchCoordinator syncs security revocations from TufVerifierPort '
    'cleanly',
    () async {
      final epochPort = _InMemoryEpochPort();
      final killSwitch = KillSwitchCoordinator(
        orgId: 'org-1',
        epochPort: epochPort,
      );
      final tuf = _FakeTufVerifier({'plg_tuf_bad'});

      final revoked = await killSwitch.syncFromTuf(tuf, channel: 'stable');
      expect(revoked, {'plg_tuf_bad'});
      expect(killSwitch.snapshot.isKilled('plg_tuf_bad'), isTrue);
      expect(killSwitch.isDurablyPersisted('plg_tuf_bad'), isTrue);
    },
  );

  test(
    'syncFromTuf retries durable epochPort/unload when first attempt throws '
    'after in-memory snapshot swap',
    () async {
      final epochPort = _FlakyEpochPort()..failNext = true;
      final killSwitch = KillSwitchCoordinator(
        orgId: 'org-1',
        epochPort: epochPort,
      );
      final tuf = _FakeTufVerifier({'plg_tuf_flaky'});

      // First attempt fails on DB bumpEpoch after swapping in-memory snapshot.
      await expectLater(
        killSwitch.syncFromTuf(tuf, channel: 'stable'),
        throwsStateError,
      );
      expect(killSwitch.snapshot.isKilled('plg_tuf_flaky'), isTrue);
      expect(killSwitch.isDurablyPersisted('plg_tuf_flaky'), isFalse);

      // Subsequent sync retries unload + DB bump + parkJobs cleanly.
      epochPort.failNext = false;
      final retried = await killSwitch.syncFromTuf(tuf, channel: 'stable');
      expect(retried, {'plg_tuf_flaky'});
      expect(killSwitch.isDurablyPersisted('plg_tuf_flaky'), isTrue);
      final persisted = await epochPort.readEpoch(
        orgId: 'org-1',
        moduleId: 'plg_tuf_flaky',
      );
      expect(persisted.killSwitched, isTrue);
      expect(persisted.epoch, 1);
    },
  );

  test(
    'worker interrupt exception does not drop remaining workers or lose '
    'failing handle on retry',
    () async {
      final epochPort = _InMemoryEpochPort();
      final killSwitch = KillSwitchCoordinator(
        orgId: 'org-1',
        epochPort: epochPort,
      );
      final failingWorker = _FlakyWorkerHandle()..failNext = true;
      final healthyWorkerA = _FakeWorkerHandle();
      final healthyWorkerB = _FakeWorkerHandle();
      killSwitch
        ..registerWorkerHandle('plg_multi_worker', failingWorker)
        ..registerWorkerHandle('plg_multi_worker', healthyWorkerA)
        ..registerWorkerHandle('plg_multi_worker', healthyWorkerB);

      final tuf = _FakeTufVerifier({'plg_multi_worker'});

      // First attempt fails on failingWorker, yet still interrupts both healthy
      // workers, bumps durable epoch, parks jobs, and keeps failingWorker for
      // retry.
      await expectLater(
        killSwitch.syncFromTuf(tuf, channel: 'stable'),
        throwsStateError,
      );
      expect(failingWorker.interrupted, isFalse);
      expect(healthyWorkerA.interrupted, isTrue);
      expect(healthyWorkerB.interrupted, isTrue);
      expect(killSwitch.isDurablyPersisted('plg_multi_worker'), isFalse);
      expect(
        (await epochPort.readEpoch(
          orgId: 'org-1',
          moduleId: 'plg_multi_worker',
        )).killSwitched,
        isTrue,
      );

      // Subsequent retry still holds failingWorker handle and finishes barrier.
      failingWorker.failNext = false;
      final retried = await killSwitch.syncFromTuf(tuf, channel: 'stable');
      expect(retried, {'plg_multi_worker'});
      expect(failingWorker.interrupted, isTrue);
      expect(killSwitch.isDurablyPersisted('plg_multi_worker'), isTrue);
    },
  );
}

final class _FlakyWorkerHandle implements KillSwitchWorkerHandle {
  bool failNext = false;
  bool interrupted = false;

  @override
  void interrupt(String reason) {
    if (failNext) {
      throw StateError('Worker interrupt failed transiently');
    }
    interrupted = true;
  }
}

final class _FlakyEpochPort extends _InMemoryEpochPort {
  bool failNext = false;

  @override
  Future<PluginEpochRecord> bumpEpoch({
    required String orgId,
    required String moduleId,
    bool killSwitched = false,
    String? reason,
  }) async {
    if (failNext) {
      throw StateError('Transient DB outage during kill-switch');
    }
    return super.bumpEpoch(
      orgId: orgId,
      moduleId: moduleId,
      killSwitched: killSwitched,
      reason: reason,
    );
  }
}
