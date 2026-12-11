import 'dart:convert';
import 'dart:typed_data';

import 'package:axioma_contracts/axioma_contracts.dart';
import 'package:axioma_core/axioma_core.dart';
import 'package:axioma_utils/axioma_utils.dart';
import 'package:cryptography_plus/cryptography_plus.dart';
import 'package:test/test.dart';

const String _testKeyId = 'axioma-lic-ed25519-2026-q4';
const String _testPublicKeyBase64 =
    'F9Hg7VbhXvAxW3kvhHR79vCTn16ZQqgtNS7CN2biCnE=';
const String _testSeedUtf8 = 'axioma-lic-ed25519-2026-q4-test-seed-v1';

const String _t0 =
    'os_machine_id:sha256:'
    '9f867d75b99dac5910637772fe33ab4eb9936501a28f7363a5a8f2257e8aa053';
const String _t1 =
    'smbios_uuid:sha256:'
    'fa224747238eaed025103740eaf82a51d3da4e6c4c8c54553c3f2058ac407963';
const String _t2 =
    'cpu_topology:sha256:'
    '3a5e55179105221b1d016bf92d5f32f54b1f3e8fa70a4f1f1d926b009c5b3f3d';
const String _t3 =
    'boot_volume_uuid:sha256:'
    '764be05e143f104258aa97ae67a90d06664721afb3bcca82fdb971b0b79a95b1';
const String _t4 =
    'primary_nic_pcie:sha256:'
    '47a1169885a6bb27ec2b6fb556bf9078dd3060c07a9dd6f5de36afb1e76054f5';

const List<String> _fiveTraits = [_t0, _t1, _t2, _t3, _t4];

// 2026-12-04T00:00:00Z: after issuedAt (1796320800), well before expiresAt.
const int _validWallUtc = 1796342400;

Future<SimpleKeyPair> _testKeyPair() => Ed25519().newKeyPairFromSeed(
  sha256Bytes(Uint8List.fromList(utf8.encode(_testSeedUtf8))),
);

Future<TrustedImportClock> _openClock({
  ClockStateStore? stateStore,
  int Function()? nowWallUtcEpochSec,
  int Function()? monotonicElapsedSec,
  Future<void> Function(ClockReanchorAuditEvent event)? onAuditEvent,
  Map<String, Uint8List>? recoveryKeys,
}) async {
  final guard = await MonotonicClockGuard.open(
    stateStore: stateStore ?? InMemoryClockStateStore(),
    recoveryAuthorityKeysById:
        recoveryKeys ?? {_testKeyId: base64Decode(_testPublicKeyBase64)},
    onAuditEvent: onAuditEvent ?? (_) async {},
    nowWallUtcEpochSec: nowWallUtcEpochSec ?? () => _validWallUtc,
    monotonicElapsedSec: monotonicElapsedSec,
  );
  return TrustedImportClock(guard);
}

Map<String, Object?> _onpremPayload({
  int envelopeSeq = 5,
  String accountId = '01JEC9Q7K1M4N8P2R6S9T3V5WX',
  String instanceId = 'inst_01JEC9Q7K1M4N8P2R6S9T3V5WX',
  String issuedAt = '2026-12-03T18:00:00Z',
  String? expiresAt = '2027-12-03T23:59:59Z',
  bool includePaidThroughKey = true,
  String? paidThroughPeriod = '2027-12',
  Map<String, String>? slotPaidThrough,
  int tarifflerPolicyEpoch = 4,
  int monotonicClockAnchorEpochSec = 1796320800,
}) => {
  'schema': 'axioma.entitlement.envelope.v1',
  'envelopeId': '01JEC9P0A4B8C2D6E1F5G9H3JK',
  'envelopeSeq': envelopeSeq,
  'accountId': accountId,
  'issuedAt': issuedAt,
  'planeAInstance': {
    'contour': 'onprem_enterprise',
    'instanceId': instanceId,
    'leaseMode': 'annual_subscription',
    'expiresAt': expiresAt,
    if (includePaidThroughKey) 'paidThroughPeriod': paidThroughPeriod,
    'graceDays': 14,
    'warnBeforeDays': 14,
    'monotonicClockAnchorEpochSec': monotonicClockAnchorEpochSec,
    'hwBinding': {
      'installSaltHex': '9f86d081884c7d659a2feaa0c55ad015',
      'thresholdK': 3,
      'totalN': 5,
      'traitDigests': _fiveTraits,
    },
  },
  'planeBRegcontent': {
    'channels': [
      'ru-federal-2026+',
      'ru-regional-77',
      'fsbu-pack-2025-2027',
    ],
    'updatesUntil': '2027-12-03T23:59:59Z',
    'lawWatchDeltasEnabled': true,
    'tksSubmissionProvider': 'offline_xml_pdf417_only',
    'tksSubmissionOrgsQuota': 10,
    'stalePackReadWriteAllowed': true,
  },
  'planeCTariffler': {
    'assignmentRevisionId': 'trf_rev_01JEC9R2T5V8W1X4Y7Z0A3B6C9',
    'tarifflerPolicyEpoch': tarifflerPolicyEpoch,
    'fundingMode': 'direct',
    'activeSlots': [
      'app:accounting',
      'conf:trade_warehouse',
      'addon:local_ai_airgap',
    ],
    'slotPaidThrough': ?slotPaidThrough,
    'airgapLocalAiEd25519Pub': 'F+f/1VMF/CdnWY6flYpC7QEVLwKNaEO6vS8RIaugFV0=',
    'quotas': {
      'maxActiveOrgs': 10,
      'maxConcurrentSeats': 25,
      'maxStorageBytes': '107374182400',
      'monthlyAiCreditsMinor': '0',
    },
  },
};

Future<AxiomaEntitlementEnvelope> _signEnvelope(
  Map<String, Object?> payload, {
  String keyId = _testKeyId,
  SimpleKeyPair? keyPair,
}) async {
  final kp = keyPair ?? await _testKeyPair();
  final sig = await Ed25519().sign(Rfc8785Jcs.encodeUtf8(payload), keyPair: kp);
  return AxiomaEntitlementEnvelope.fromJson({
    'envelopeVersion': 1,
    'keyId': keyId,
    'payload': payload,
    'signatureEd25519': base64Encode(sig.bytes),
  });
}

void main() {
  group('AxiomaEntitlementEnvelope (.axlic) verification', () {
    test('verifies normative schema test vectors over Rfc8785Jcs', () async {
      final partnerVector = AxiomaEntitlementEnvelope.fromJson({
        'envelopeVersion': 1,
        'keyId': _testKeyId,
        'payload': {
          'schema': 'axioma.entitlement.envelope.v1',
          'envelopeId': '01JEC9P0A4B8C2D6E1F5G9H3JM',
          'envelopeSeq': 8,
          'accountId': '01JEC9M4R8W2X7K5N3P6Q1V8YZ',
          'issuedAt': '2026-12-03T18:00:00Z',
          'planeAInstance': {
            'contour': 'partner_b2b2c',
            'instanceId': null,
            'leaseMode': 'partner_wholesale_pool',
            'expiresAt': '2027-12-03T23:59:59Z',
            'paidThroughPeriod': '2027-12',
            'graceDays': 14,
            'warnBeforeDays': 14,
            'monotonicClockAnchorEpochSec': 1796320800,
            'hwBinding': null,
          },
          'planeBRegcontent': {
            'channels': [
              'ru-federal-2026+',
              'ru-regional-77',
              'ru-regional-78',
              'fsbu-pack-2025-2027',
              'edo-fns-5-03',
              'cbr-classifiers',
            ],
            'updatesUntil': '2027-12-03T23:59:59Z',
            'lawWatchDeltasEnabled': true,
            'tksSubmissionProvider': 'astral_oem_primary',
            'tksSubmissionOrgsQuota': 500,
            'stalePackReadWriteAllowed': true,
          },
          'planeCTariffler': {
            'assignmentRevisionId': 'trf_rev_01JEC9N8Z1A2B3C4D5E6F7G8H9',
            'tarifflerPolicyEpoch': 12,
            'fundingMode': 'hybrid_partner_sponsored',
            'activeSlots': [
              'app:accounting',
              'conf:trade_warehouse',
              'conf:marketplace_sellers',
              'conf:payroll_zup',
              'addon:ai_autopilot',
            ],
            'airgapLocalAiEd25519Pub': null,
            'quotas': {
              'maxActiveOrgs': 500,
              'maxConcurrentSeats': 40,
              'maxStorageBytes': '549755813888',
              'monthlyAiCreditsMinor': '25000000',
            },
          },
        },
        'signatureEd25519':
            'j43aofOOgmAknyYNwQaNdA6RdNMKve/uYr6Zu/'
            'Dejg9Rolg1AbzIWmVNtJKHUJe9SIysyZWwIzMs3/suWfAgBA==',
      });

      final onpremVector = AxiomaEntitlementEnvelope.fromJson({
        'envelopeVersion': 1,
        'keyId': _testKeyId,
        'payload': {
          'schema': 'axioma.entitlement.envelope.v1',
          'envelopeId': '01JEC9P0A4B8C2D6E1F5G9H3JK',
          'envelopeSeq': 5,
          'accountId': '01JEC9Q7K1M4N8P2R6S9T3V5WX',
          'issuedAt': '2026-12-03T18:00:00Z',
          'planeAInstance': {
            'contour': 'onprem_enterprise',
            'instanceId': 'inst_01JEC9Q7K1M4N8P2R6S9T3V5WX',
            'leaseMode': 'annual_subscription',
            'expiresAt': '2027-12-03T23:59:59Z',
            'graceDays': 14,
            'warnBeforeDays': 14,
            'monotonicClockAnchorEpochSec': 1796320800,
            'hwBinding': {
              'installSaltHex': '9f86d081884c7d659a2feaa0c55ad015',
              'thresholdK': 3,
              'totalN': 5,
              'traitDigests': _fiveTraits,
            },
          },
          'planeBRegcontent': {
            'channels': [
              'ru-federal-2026+',
              'ru-regional-77',
              'fsbu-pack-2025-2027',
              'edo-fns-5-03',
              'cbr-classifiers',
            ],
            'updatesUntil': '2027-12-03T23:59:59Z',
            'lawWatchDeltasEnabled': true,
            'tksSubmissionProvider': 'offline_xml_pdf417_only',
            'tksSubmissionOrgsQuota': 10,
            'stalePackReadWriteAllowed': true,
          },
          'planeCTariffler': {
            'assignmentRevisionId': 'trf_rev_01JEC9R2T5V8W1X4Y7Z0A3B6C9',
            'tarifflerPolicyEpoch': 4,
            'fundingMode': 'direct',
            'activeSlots': [
              'app:accounting',
              'conf:trade_warehouse',
              'conf:payroll_zup',
              'conf:construction',
              'conf:holding_vgo',
              'addon:local_ai_airgap',
            ],
            'airgapLocalAiEd25519Pub':
                'F+f/1VMF/CdnWY6flYpC7QEVLwKNaEO6vS8RIaugFV0=',
            'quotas': {
              'maxActiveOrgs': 10,
              'maxConcurrentSeats': 25,
              'maxStorageBytes': '107374182400',
              'monthlyAiCreditsMinor': '0',
            },
          },
        },
        'signatureEd25519':
            'npkqnnIeUF0TJSK0uMoliQm5HsHls0FiWUk6JdnN4BF7moezgsvWZCyJiFqIBAUl'
            'JtIOFz6UknzoMCNqM9XrBg==',
      });

      final verifier = Ed25519EnvelopeVerifier.fromBase64Keys({
        _testKeyId: _testPublicKeyBase64,
      }, stateStore: InMemoryEnvelopeStateStore());
      final clock = await _openClock();

      final res1 = await verifier.verify(envelope: partnerVector, clock: clock);
      expect(res1.status, EnvelopeVerificationStatus.active);
      expect(partnerVector.planeAInstance.paidThroughPeriod, '2027-12');
      expect(
        partnerVector.planeCTariffler.quotas.maxStorageBytes,
        BigInt.parse('549755813888'),
      );

      final res2 = await verifier.verify(
        envelope: onpremVector,
        clock: clock,
        observedTraitDigests: _fiveTraits,
      );
      expect(res2.status, EnvelopeVerificationStatus.active);
      expect(res2.quorumResult?.matchedCount, 5);
    });

    test(
      'fails closed when observedTraitDigests is omitted for hwBinding and '
      'enforces explicit paidThroughPeriod null preservation and strict schema',
      () async {
        final verifier = Ed25519EnvelopeVerifier.fromBase64Keys({
          _testKeyId: _testPublicKeyBase64,
        }, stateStore: InMemoryEnvelopeStateStore());
        final clock = await _openClock();

        final onpremWithNullPaidThrough = await _signEnvelope(
          _onpremPayload(paidThroughPeriod: null),
        );
        // Missing observed traits on hwBinding envelope must NOT return ACTIVE.
        final missingTraits = await verifier.verify(
          envelope: onpremWithNullPaidThrough,
          clock: clock,
        );
        expect(missingTraits.status, EnvelopeVerificationStatus.driftReadOnly);
        expect(missingTraits.quorumResult?.matchedCount, 0);

        // With traits present, explicit null paidThroughPeriod round-trips
        // identically to the signed JCS payload.
        final accepted = await verifier.verify(
          envelope: onpremWithNullPaidThrough,
          clock: clock,
          observedTraitDigests: _fiveTraits,
        );
        expect(accepted.status, EnvelopeVerificationStatus.active);

        // Missing required keys (even nullable ones like expiresAt) must fail.
        final payloadMissingExpiresAt = _onpremPayload();
        (payloadMissingExpiresAt['planeAInstance']! as Map<String, Object?>)
            .remove('expiresAt');
        expect(
          () => AxiomaEntitlementEnvelope.fromJson({
            'envelopeVersion': 1,
            'keyId': _testKeyId,
            'payload': payloadMissingExpiresAt,
            'signatureEd25519': onpremWithNullPaidThrough.signatureEd25519,
          }),
          throwsFormatException,
        );

        // Unknown extra keys are rejected (additionalProperties: false).
        final payloadExtraKey = _onpremPayload()..['unexpected'] = true;
        expect(
          () => AxiomaEntitlementEnvelope.fromJson({
            'envelopeVersion': 1,
            'keyId': _testKeyId,
            'payload': payloadExtraKey,
            'signatureEd25519': onpremWithNullPaidThrough.signatureEd25519,
          }),
          throwsFormatException,
        );
      },
    );

    test(
      'supports key rotation and K=3/5 hardware quorum vs 2/5 drift, and '
      'rejects duplicate trait kinds',
      () async {
        final rotatedKp = await Ed25519().newKeyPair();
        final rotatedPub = await rotatedKp.extractPublicKey();
        const rotatedKeyId = 'axioma-lic-ed25519-2027-q1';

        final envelope = await _signEnvelope(
          _onpremPayload(
            slotPaidThrough: {
              'app:accounting': '2027-12',
              'conf:trade_warehouse': '2027-06',
            },
          ),
          keyId: rotatedKeyId,
          keyPair: rotatedKp,
        );
        final verifier = Ed25519EnvelopeVerifier(
          publicKeysById: {
            _testKeyId: base64Decode(_testPublicKeyBase64),
            rotatedKeyId: Uint8List.fromList(rotatedPub.bytes),
          },
          stateStore: InMemoryEnvelopeStateStore(),
        );
        final clock = await _openClock();

        final quorum5 = await verifier.verify(
          envelope: envelope,
          clock: clock,
          observedTraitDigests: _fiveTraits,
        );
        expect(quorum5.status, EnvelopeVerificationStatus.active);
        expect(quorum5.quorumResult?.matchedCount, 5);

        final quorum3 = await verifier.evaluateActive(
          envelope: envelope,
          clock: clock,
          observedTraitDigests: [
            _fiveTraits[0],
            _fiveTraits[1],
            _fiveTraits[2],
            'boot_volume_uuid:sha256:${'0' * 64}',
            'primary_nic_pcie:sha256:${'1' * 64}',
          ],
        );
        expect(quorum3.status, EnvelopeVerificationStatus.active);
        expect(quorum3.quorumResult?.matchedCount, 3);

        final drift2 = await verifier.evaluateActive(
          envelope: envelope,
          clock: clock,
          observedTraitDigests: [
            _fiveTraits[0],
            _fiveTraits[1],
            'cpu_topology:sha256:${'2' * 64}',
          ],
        );
        expect(drift2.status, EnvelopeVerificationStatus.driftReadOnly);
        expect(drift2.status.code, 'DRIFT_READ_ONLY');
        expect(drift2.quorumResult?.matchedCount, 2);

        // 5 distinct digests of the SAME trait kind must be rejected.
        expect(
          () => HardwareBindingSpec(
            installSaltHex: '9f86d081884c7d659a2feaa0c55ad015',
            traitDigests: [
              for (var i = 0; i < 5; i++) 'os_machine_id:sha256:${'$i' * 64}',
            ],
          ),
          throwsFormatException,
        );

        // Conflicting observed digests for the same trait kind are rejected.
        expect(
          () => HardwareQuorumEvaluator.verifyKOfN(
            expected: envelope.planeAInstance.hwBinding!,
            observedTraitDigests: [
              _fiveTraits[0],
              'os_machine_id:sha256:${'a' * 64}',
              _fiveTraits[1],
              _fiveTraits[2],
            ],
          ),
          throwsFormatException,
        );
      },
    );

    test(
      'enforces stateful (accountId, instanceId) anti-rollback, policyEpoch '
      'monotonicity, NOOP, and conflict quarantine without optional args',
      () async {
        final stateStore = InMemoryEnvelopeStateStore();
        final verifier = Ed25519EnvelopeVerifier.fromBase64Keys({
          _testKeyId: _testPublicKeyBase64,
        }, stateStore: stateStore);
        final clock = await _openClock();

        final seq7 = await _signEnvelope(_onpremPayload(envelopeSeq: 7));
        final seq8 = await _signEnvelope(
          _onpremPayload(envelopeSeq: 8, issuedAt: '2026-12-03T19:00:00Z'),
        );
        final seq7LaterClock = await _signEnvelope(
          _onpremPayload(envelopeSeq: 7, issuedAt: '2026-12-05T19:00:00Z'),
        );
        final seq8Conflict = await _signEnvelope(
          _onpremPayload(
            envelopeSeq: 8,
            issuedAt: '2026-12-03T19:00:00Z',
            paidThroughPeriod: '2028-03',
          ),
        );
        final seq9LowerPolicyEpoch = await _signEnvelope(
          _onpremPayload(
            envelopeSeq: 9,
            tarifflerPolicyEpoch: 3,
          ),
        );
        final otherAccountSeq1 = await _signEnvelope(
          _onpremPayload(
            envelopeSeq: 1,
            accountId: '01JEC9M4R8W2X7K5N3P6Q1V8YZ',
            instanceId: 'inst_01JEC9M4R8W2X7K5N3P6Q1V8YZ',
          ),
        );

        expect(
          (await verifier.verify(
            envelope: seq7,
            clock: clock,
            observedTraitDigests: _fiveTraits,
          )).status,
          EnvelopeVerificationStatus.active,
        );
        expect(
          (await verifier.verify(
            envelope: seq8,
            clock: clock,
            observedTraitDigests: _fiveTraits,
          )).status,
          EnvelopeVerificationStatus.active,
        );

        // 7 -> 8 -> 7 rejected automatically without caller passing storedSeq.
        final replay7 = await verifier.verify(
          envelope: seq7LaterClock,
          clock: clock,
          observedTraitDigests: _fiveTraits,
        );
        expect(
          replay7.status,
          EnvelopeVerificationStatus.staleEnvelopeSeqRejected,
        );
        expect(replay7.status.code, 'STALE_ENVELOPE_SEQ');

        // Idempotent NOOP on matching hash at equal seq.
        final noop8 = await verifier.verify(
          envelope: seq8,
          clock: clock,
          observedTraitDigests: _fiveTraits,
        );
        expect(noop8.status, EnvelopeVerificationStatus.idempotentNoop);
        expect(noop8.status.code, 'NOOP');

        // Different signed payload at equal seq enters persistent quarantine.
        final conflict8 = await verifier.verify(
          envelope: seq8Conflict,
          clock: clock,
          observedTraitDigests: _fiveTraits,
        );
        expect(
          conflict8.status,
          EnvelopeVerificationStatus.envelopeConflictQuarantine,
        );
        expect(conflict8.status.code, 'ENVELOPE_CONFLICT_QUARANTINE');

        // Quarantine persists across evaluateActive, re-verify, and restarts.
        expect(
          (await verifier.evaluateActive(
            envelope: seq8,
            clock: clock,
            observedTraitDigests: _fiveTraits,
          )).status,
          EnvelopeVerificationStatus.envelopeConflictQuarantine,
        );
        expect(
          (await verifier.verify(
            envelope: seq8,
            clock: clock,
            observedTraitDigests: _fiveTraits,
          )).status,
          EnvelopeVerificationStatus.envelopeConflictQuarantine,
        );
        final restartedVerifier = Ed25519EnvelopeVerifier.fromBase64Keys({
          _testKeyId: _testPublicKeyBase64,
        }, stateStore: stateStore);
        expect(
          (await restartedVerifier.evaluateActive(
            envelope: seq8,
            clock: clock,
            observedTraitDigests: _fiveTraits,
          )).status,
          EnvelopeVerificationStatus.envelopeConflictQuarantine,
        );

        // Higher envelopeSeq with rolled-back tarifflerPolicyEpoch is rejected
        // and leaves quarantine intact.
        final staleEpoch = await verifier.verify(
          envelope: seq9LowerPolicyEpoch,
          clock: clock,
          observedTraitDigests: _fiveTraits,
        );
        expect(
          staleEpoch.status,
          EnvelopeVerificationStatus.staleEnvelopeSeqRejected,
        );

        // A valid higher monotonic revision resolves quarantine cleanly.
        final seq9Valid = await _signEnvelope(
          _onpremPayload(envelopeSeq: 9, tarifflerPolicyEpoch: 5),
        );
        expect(
          (await restartedVerifier.verify(
            envelope: seq9Valid,
            clock: clock,
            observedTraitDigests: _fiveTraits,
          )).status,
          EnvelopeVerificationStatus.active,
        );
        expect(
          (await restartedVerifier.evaluateActive(
            envelope: seq9Valid,
            clock: clock,
            observedTraitDigests: _fiveTraits,
          )).status,
          EnvelopeVerificationStatus.active,
        );

        // Independent (accountId, instanceId) starts cleanly at seq=1.
        final otherAccepted = await verifier.verify(
          envelope: otherAccountSeq1,
          clock: clock,
          observedTraitDigests: _fiveTraits,
        );
        expect(otherAccepted.status, EnvelopeVerificationStatus.active);
      },
    );

    test(
      'evaluates expiresAt, warn, grace, and slotPaidThrough after grace',
      () async {
        final verifier = Ed25519EnvelopeVerifier.fromBase64Keys({
          _testKeyId: _testPublicKeyBase64,
        }, stateStore: InMemoryEnvelopeStateStore());
        // expiresAt = 2027-12-03T23:59:59Z (epoch 1827878399), graceDays=14
        final envelope = await _signEnvelope(
          _onpremPayload(
            includePaidThroughKey: false,
            slotPaidThrough: {
              'app:accounting': '2027-12',
              'conf:trade_warehouse': '2027-06',
            },
          ),
        );
        final expiresSec =
            envelope.planeAInstance.expiresAtUtc!.millisecondsSinceEpoch ~/
            1000;

        // Within warn window (5 days before expiry): WARN_EXPIRING.
        final warnClock = await _openClock(
          nowWallUtcEpochSec: () => expiresSec - 5 * 86400,
        );
        expect(
          (await verifier.verify(
            envelope: envelope,
            clock: warnClock,
            observedTraitDigests: _fiveTraits,
          )).status,
          EnvelopeVerificationStatus.warnExpiring,
        );

        // Inside 14-day grace: GRACE.
        final graceClock = await _openClock(
          nowWallUtcEpochSec: () => expiresSec + 5 * 86400,
        );
        expect(
          (await verifier.evaluateActive(
            envelope: envelope,
            clock: graceClock,
            observedTraitDigests: _fiveTraits,
          )).status,
          EnvelopeVerificationStatus.grace,
        );

        // Past grace (15 days after expiry): slotPaidThrough enables
        // LEGACY_STATUTORY_COMPLETION even without global paidThroughPeriod.
        final postGraceClock = await _openClock(
          nowWallUtcEpochSec: () => expiresSec + 15 * 86400,
        );
        final slotCompletion = await verifier.evaluateActive(
          envelope: envelope,
          clock: postGraceClock,
          observedTraitDigests: _fiveTraits,
          activePeriod: '2027-06',
          targetSlot: 'conf:trade_warehouse',
        );
        expect(
          slotCompletion.status,
          EnvelopeVerificationStatus.legacyStatutoryCompletion,
        );
        expect(slotCompletion.completableSlots, ['conf:trade_warehouse']);

        // Without targetSlot, eligible slots cover activePeriod 2027-08.
        final anySlotCompletion = await verifier.evaluateActive(
          envelope: envelope,
          clock: postGraceClock,
          observedTraitDigests: _fiveTraits,
          activePeriod: '2027-08',
        );
        expect(
          anySlotCompletion.status,
          EnvelopeVerificationStatus.legacyStatutoryCompletion,
        );
        expect(anySlotCompletion.completableSlots, ['app:accounting']);

        // Past slotPaidThrough (2027-07 > 2027-06) -> READ_ONLY_DETERMINISTIC.
        final expiredSlot = await verifier.evaluateActive(
          envelope: envelope,
          clock: postGraceClock,
          observedTraitDigests: _fiveTraits,
          activePeriod: '2027-07',
          targetSlot: 'conf:trade_warehouse',
        );
        expect(
          expiredSlot.status,
          EnvelopeVerificationStatus.readOnlyDeterministic,
        );

        // Unpaid slot (not in slotPaidThrough) -> READ_ONLY_DETERMINISTIC.
        final unpaidSlot = await verifier.evaluateActive(
          envelope: envelope,
          clock: postGraceClock,
          observedTraitDigests: _fiveTraits,
          activePeriod: '2027-06',
          targetSlot: 'conf:payroll_zup',
        );
        expect(
          unpaidSlot.status,
          EnvelopeVerificationStatus.readOnlyDeterministic,
        );
      },
    );

    test(
      '1-bit payload or signature mutation enters TAMPER_FAIL_CLOSED',
      () async {
        final verifier = Ed25519EnvelopeVerifier.fromBase64Keys({
          _testKeyId: _testPublicKeyBase64,
        }, stateStore: InMemoryEnvelopeStateStore());
        final clock = await _openClock();
        final valid = await _signEnvelope(_onpremPayload(envelopeSeq: 9));

        final sigBytes = base64Decode(valid.signatureEd25519);
        sigBytes[0] ^= 0x01;
        final tamperedSig = AxiomaEntitlementEnvelope.fromJson({
          'envelopeVersion': valid.envelopeVersion,
          'keyId': valid.keyId,
          'payload': valid.toPayloadMap(),
          'signatureEd25519': base64Encode(sigBytes),
        });
        expect(
          (await verifier.verify(
            envelope: tamperedSig,
            clock: clock,
            observedTraitDigests: _fiveTraits,
          )).status,
          EnvelopeVerificationStatus.tamperFailClosed,
        );

        final mutatedPayload = Map<String, Object?>.from(valid.toPayloadMap());
        final mutatedC = Map<String, Object?>.from(
          mutatedPayload['planeCTariffler']! as Map<String, Object?>,
        )..['tarifflerPolicyEpoch'] = 5;
        mutatedPayload['planeCTariffler'] = mutatedC;
        final tamperedPayload = AxiomaEntitlementEnvelope.fromJson({
          'envelopeVersion': valid.envelopeVersion,
          'keyId': valid.keyId,
          'payload': mutatedPayload,
          'signatureEd25519': valid.signatureEd25519,
        });
        expect(
          (await verifier.verify(
            envelope: tamperedPayload,
            clock: clock,
            observedTraitDigests: _fiveTraits,
          )).status,
          EnvelopeVerificationStatus.tamperFailClosed,
        );
      },
    );

    test(
      'catches 301s lag vs signed anchor on first import, persists HWM and '
      'rollback lock across restarts, and keeps lock if audit fails',
      () async {
        const anchorSec = 1796400000;
        final clockStore = InMemoryClockStateStore();
        final verifier = Ed25519EnvelopeVerifier.fromBase64Keys({
          _testKeyId: _testPublicKeyBase64,
        }, stateStore: InMemoryEnvelopeStateStore());

        // 1. Local clock lags signed anchor by 301s -> FIRST import fails
        // closed immediately with READ_ONLY_DETERMINISTIC.
        final laggingClock = await _openClock(
          stateStore: clockStore,
          nowWallUtcEpochSec: () => anchorSec - 301,
        );
        final envelope = await _signEnvelope(
          _onpremPayload(
            envelopeSeq: 10,
            monotonicClockAnchorEpochSec: anchorSec,
          ),
        );
        final firstImport = await verifier.verify(
          envelope: envelope,
          clock: laggingClock,
          observedTraitDigests: _fiveTraits,
        );
        expect(
          firstImport.status,
          EnvelopeVerificationStatus.readOnlyDeterministic,
        );
        expect(laggingClock.isReadOnlyDeterministic, isTrue);

        // 2. Restarting MonotonicClockGuard with persisted store keeps rollback
        // lock even if wall clock moves forward.
        final restartedLocked = await _openClock(
          stateStore: clockStore,
          nowWallUtcEpochSec: () => anchorSec + 100,
        );
        expect(restartedLocked.isReadOnlyDeterministic, isTrue);
        expect(restartedLocked.maxObservedUtcEpochSec, anchorSec);
        expect((await restartedLocked.currentTrustedTime()).isValid, isFalse);

        // 3. Re-opening on rolled-back clock without prior lock detects
        // rollback against persisted max_observed_utc.
        final freshStore = InMemoryClockStateStore();
        final runningGuard = await _openClock(
          stateStore: freshStore,
          nowWallUtcEpochSec: () => anchorSec,
        );
        expect((await runningGuard.currentTrustedTime()).isValid, isTrue);
        final restartedRolledBack = await _openClock(
          stateStore: freshStore,
          nowWallUtcEpochSec: () => anchorSec - 301,
        );
        expect(restartedRolledBack.isReadOnlyDeterministic, isTrue);

        // 4. If WORM audit fails during reanchor, lock MUST NOT be cleared.
        final wormAudit = <ClockReanchorAuditEvent>[];
        var shouldFailAudit = true;
        final guardedForRecovery = await _openClock(
          stateStore: freshStore,
          nowWallUtcEpochSec: () => anchorSec + 600,
          onAuditEvent: (event) async {
            if (shouldFailAudit) {
              throw StateError('WORM audit unavailable');
            }
            wormAudit.add(event);
          },
        );
        const recoveredUtc = anchorSec + 600;
        final kp = await _testKeyPair();
        final proofBytes = Rfc8785Jcs.encodeUtf8({
          'adminActorId': 'admin_01JEC9Q7',
          'authorityKeyId': _testKeyId,
          'previousMaxObservedUtcEpochSec':
              guardedForRecovery.maxObservedUtcEpochSec,
          'reason': 'CMOS battery replaced and NTP verified',
          'verifiedUtcEpochSec': recoveredUtc,
        });
        final proofSig = await Ed25519().sign(proofBytes, keyPair: kp);

        await expectLater(
          guardedForRecovery.reanchorAfterVerifiedRollback(
            adminActorId: 'admin_01JEC9Q7',
            adminConfirmed: true,
            verifiedUtcEpochSec: recoveredUtc,
            authorityKeyId: _testKeyId,
            cryptographicProofSignature: Uint8List.fromList(proofSig.bytes),
            reason: 'CMOS battery replaced and NTP verified',
          ),
          throwsStateError,
        );
        expect(guardedForRecovery.isReadOnlyDeterministic, isTrue);
        expect((await freshStore.read())?.isRollbackDetected, isTrue);

        // Unknown authorityKeyId is rejected.
        shouldFailAudit = false;
        await expectLater(
          guardedForRecovery.reanchorAfterVerifiedRollback(
            adminActorId: 'admin_01JEC9Q7',
            adminConfirmed: true,
            verifiedUtcEpochSec: recoveredUtc,
            authorityKeyId: 'axioma-lic-ed25519-2099-q4',
            cryptographicProofSignature: Uint8List.fromList(proofSig.bytes),
            reason: 'CMOS battery replaced and NTP verified',
          ),
          throwsStateError,
        );

        // Successful auditable recovery unlocks guard and persists state.
        final auditEvent = await guardedForRecovery
            .reanchorAfterVerifiedRollback(
              adminActorId: 'admin_01JEC9Q7',
              adminConfirmed: true,
              verifiedUtcEpochSec: recoveredUtc,
              authorityKeyId: _testKeyId,
              cryptographicProofSignature: Uint8List.fromList(proofSig.bytes),
              reason: 'CMOS battery replaced and NTP verified',
            );
        expect(wormAudit, hasLength(1));
        expect(auditEvent.newAnchorUtcEpochSec, recoveredUtc);
        expect(guardedForRecovery.isReadOnlyDeterministic, isFalse);
        expect((await freshStore.read())?.isRollbackDetected, isFalse);

        final resumed = await verifier.verify(
          envelope: envelope,
          clock: guardedForRecovery,
          observedTraitDigests: _fiveTraits,
        );
        expect(resumed.status, EnvelopeVerificationStatus.active);
      },
    );

    test(
      'MonotonicClockGuard detects session monotonic rollback beyond 300s',
      () async {
        var sessionWall = 1800000000;
        var sessionMono = 0;
        final guard = await MonotonicClockGuard.open(
          stateStore: InMemoryClockStateStore(),
          recoveryAuthorityKeysById: {
            _testKeyId: base64Decode(_testPublicKeyBase64),
          },
          onAuditEvent: (_) async {},
          nowWallUtcEpochSec: () => sessionWall,
          monotonicElapsedSec: () => sessionMono,
        );
        sessionMono = 400; // session floor is now 1800000400
        sessionWall = 1800000400 - 300;
        expect((await guard.evaluate()).isValid, isTrue);

        sessionWall = 1800000400 - 301;
        final sessionRollback = await guard.evaluate();
        expect(sessionRollback.isRollbackDetected, isTrue);
        expect(
          sessionRollback.status,
          EnvelopeVerificationStatus.readOnlyDeterministic,
        );
      },
    );

    test(
      'evaluateActive never imports new revisions or advances state/clock',
      () async {
        final store = InMemoryEnvelopeStateStore();
        final verifier = Ed25519EnvelopeVerifier.fromBase64Keys({
          _testKeyId: _testPublicKeyBase64,
        }, stateStore: store);
        final clock = await _openClock();
        final seq7 = await _signEnvelope(
          _onpremPayload(
            envelopeSeq: 7,
            monotonicClockAnchorEpochSec: _validWallUtc + 100,
          ),
        );
        final seq8 = await _signEnvelope(
          _onpremPayload(
            envelopeSeq: 8,
            monotonicClockAnchorEpochSec: _validWallUtc + 500,
          ),
        );

        // Empty store: evaluateActive must fail closed without storing seq7 or
        // bumping clock anchor.
        final emptyEval = await verifier.evaluateActive(
          envelope: seq7,
          clock: clock,
          observedTraitDigests: _fiveTraits,
        );
        expect(
          emptyEval.status,
          EnvelopeVerificationStatus.readOnlyDeterministic,
        );
        expect(
          await store.read(
            accountId: seq7.accountId,
            instanceId: seq7.planeAInstance.instanceId,
          ),
          isNull,
        );
        expect(clock.maxObservedUtcEpochSec, _validWallUtc);

        // Import seq7 explicitly, then call evaluateActive with unimported
        // seq8.
        expect(
          (await verifier.verify(
            envelope: seq7,
            clock: clock,
            observedTraitDigests: _fiveTraits,
          )).status,
          EnvelopeVerificationStatus.active,
        );
        expect(
          (await verifier.evaluateActive(
            envelope: seq8,
            clock: clock,
            observedTraitDigests: _fiveTraits,
          )).status,
          EnvelopeVerificationStatus.readOnlyDeterministic,
        );
        final persisted = await store.read(
          accountId: seq7.accountId,
          instanceId: seq7.planeAInstance.instanceId,
        );
        expect(persisted?.envelopeSeq, 7);
        expect(clock.maxObservedUtcEpochSec, _validWallUtc + 100);

        // Previously accepted seq7 remains active (not marked stale by eval).
        expect(
          (await verifier.evaluateActive(
            envelope: seq7,
            clock: clock,
            observedTraitDigests: _fiveTraits,
          )).status,
          EnvelopeVerificationStatus.active,
        );
      },
    );

    test(
      'statutory completion excludes addons and unlisted slots unless signed '
      'in slotPaidThrough',
      () async {
        final store = InMemoryEnvelopeStateStore();
        final verifier = Ed25519EnvelopeVerifier.fromBase64Keys({
          _testKeyId: _testPublicKeyBase64,
        }, stateStore: store);

        final payload = _onpremPayload(
          slotPaidThrough: {'conf:holding_vgo': '2027-06'},
        );
        (payload['planeCTariffler']! as Map<String, Object?>)['activeSlots'] = [
          'app:accounting',
          'conf:trade_warehouse',
          'addon:ai_autopilot',
          'addon:local_ai_airgap',
        ];
        final envelope = await _signEnvelope(payload);
        final expiresSec =
            envelope.planeAInstance.expiresAtUtc!.millisecondsSinceEpoch ~/
            1000;
        final importClock = await _openClock();
        expect(
          (await verifier.verify(
            envelope: envelope,
            clock: importClock,
            observedTraitDigests: _fiveTraits,
          )).status,
          EnvelopeVerificationStatus.active,
        );

        final postGraceClock = await _openClock(
          nowWallUtcEpochSec: () => expiresSec + 20 * 86400,
        );

        // Active completable slot without explicit slotPaidThrough uses global
        // paidThroughPeriod.
        final activeTrade = await verifier.evaluateActive(
          envelope: envelope,
          clock: postGraceClock,
          observedTraitDigests: _fiveTraits,
          activePeriod: '2027-08',
          targetSlot: 'conf:trade_warehouse',
        );
        expect(
          activeTrade.status,
          EnvelopeVerificationStatus.legacyStatutoryCompletion,
        );
        expect(activeTrade.completableSlots, ['conf:trade_warehouse']);

        // Addon slots are excluded even when present in activeSlots and global
        // paidThroughPeriod is still open.
        final addonAttempt = await verifier.evaluateActive(
          envelope: envelope,
          clock: postGraceClock,
          observedTraitDigests: _fiveTraits,
          activePeriod: '2027-06',
          targetSlot: 'addon:ai_autopilot',
        );
        expect(
          addonAttempt.status,
          EnvelopeVerificationStatus.readOnlyDeterministic,
        );

        // Unlisted inactive slot cannot piggyback on global paidThroughPeriod.
        final unlistedInactive = await verifier.evaluateActive(
          envelope: envelope,
          clock: postGraceClock,
          observedTraitDigests: _fiveTraits,
          activePeriod: '2027-06',
          targetSlot: 'conf:payroll_zup',
        );
        expect(
          unlistedInactive.status,
          EnvelopeVerificationStatus.readOnlyDeterministic,
        );

        // Deactivated slot with explicit signed slotPaidThrough IS allowed up
        // to its signed horizon, and denied past it.
        final signedDeactivatedOk = await verifier.evaluateActive(
          envelope: envelope,
          clock: postGraceClock,
          observedTraitDigests: _fiveTraits,
          activePeriod: '2027-06',
          targetSlot: 'conf:holding_vgo',
        );
        expect(
          signedDeactivatedOk.status,
          EnvelopeVerificationStatus.legacyStatutoryCompletion,
        );
        expect(signedDeactivatedOk.completableSlots, ['conf:holding_vgo']);

        final signedDeactivatedExpired = await verifier.evaluateActive(
          envelope: envelope,
          clock: postGraceClock,
          observedTraitDigests: _fiveTraits,
          activePeriod: '2027-07',
          targetSlot: 'conf:holding_vgo',
        );
        expect(
          signedDeactivatedExpired.status,
          EnvelopeVerificationStatus.readOnlyDeterministic,
        );

        // targetSlot == null collects eligible completable slots without
        // addons.
        final allEligible = await verifier.evaluateActive(
          envelope: envelope,
          clock: postGraceClock,
          observedTraitDigests: _fiveTraits,
          activePeriod: '2027-06',
        );
        expect(
          allEligible.status,
          EnvelopeVerificationStatus.legacyStatutoryCompletion,
        );
        expect(allEligible.completableSlots, [
          'conf:holding_vgo',
          'app:accounting',
          'conf:trade_warehouse',
        ]);
      },
    );

    test(
      'concurrent envelope imports and clock updates are atomic and monotonic',
      () async {
        // Delayed envelope store forces concurrent read-before-write overlap
        // across two independent verifier instances.
        final delayedEnvelopeStore = _DelayedEnvelopeStateStore();
        final verifierA = Ed25519EnvelopeVerifier.fromBase64Keys({
          _testKeyId: _testPublicKeyBase64,
        }, stateStore: delayedEnvelopeStore);
        final verifierB = Ed25519EnvelopeVerifier.fromBase64Keys({
          _testKeyId: _testPublicKeyBase64,
        }, stateStore: delayedEnvelopeStore);
        final clockA = await _openClock();
        final clockB = await _openClock();

        final seq7 = await _signEnvelope(_onpremPayload(envelopeSeq: 7));
        final seq8 = await _signEnvelope(
          _onpremPayload(envelopeSeq: 8, issuedAt: '2026-12-03T19:00:00Z'),
        );

        final results = await Future.wait([
          verifierA.verify(
            envelope: seq8,
            clock: clockA,
            observedTraitDigests: _fiveTraits,
          ),
          verifierB.verify(
            envelope: seq7,
            clock: clockB,
            observedTraitDigests: _fiveTraits,
          ),
        ]);

        final stored = await delayedEnvelopeStore.read(
          accountId: seq8.accountId,
          instanceId: seq8.planeAInstance.instanceId,
        );
        expect(stored?.envelopeSeq, 8);
        expect(
          results.where((r) => r.status == EnvelopeVerificationStatus.active),
          isNotEmpty,
        );

        // Concurrent clock timestamp updates never lower max_observed_utc, and
        // never drop a concurrent rollback lock.
        final delayedClockStore = _DelayedClockStateStore();
        final guard = await MonotonicClockGuard.open(
          stateStore: delayedClockStore,
          recoveryAuthorityKeysById: {
            _testKeyId: base64Decode(_testPublicKeyBase64),
          },
          onAuditEvent: (_) async {},
          nowWallUtcEpochSec: () => 1800000000,
        );
        await Future.wait([
          guard.observeSignedTimestamp(1800005000),
          guard.observeSignedTimestamp(1800002000),
        ]);
        expect(guard.maxObservedUtcEpochSec, 1800005000);
        expect(
          (await delayedClockStore.read())?.maxObservedUtcEpochSec,
          1800005000,
        );

        await Future.wait([
          guard.observeSignedTimestamp(1800006000),
          guard.evaluate(wallUtcEpochSec: 1800000000),
        ]);
        expect(guard.isRollbackDetected, isTrue);
        final persistedClock = await delayedClockStore.read();
        expect(persistedClock?.isRollbackDetected, isTrue);
        expect(persistedClock?.maxObservedUtcEpochSec, 1800006000);
      },
    );

    test(
      'sibling MonotonicClockGuard syncs anchor generation after '
      'reanchorAfterVerifiedRollback without re-locking store',
      () async {
        final store = InMemoryClockStateStore();
        var wallSec = 1800001000;
        final guard1 = await MonotonicClockGuard.open(
          stateStore: store,
          recoveryAuthorityKeysById: {
            _testKeyId: base64Decode(_testPublicKeyBase64),
          },
          onAuditEvent: (_) async {},
          nowWallUtcEpochSec: () => wallSec,
        );
        final guard2 = await MonotonicClockGuard.open(
          stateStore: store,
          recoveryAuthorityKeysById: {
            _testKeyId: base64Decode(_testPublicKeyBase64),
          },
          onAuditEvent: (_) async {},
          nowWallUtcEpochSec: () => wallSec,
        );

        // Both guards observe rollback beyond 300s and lock locally & in store.
        wallSec = 1800000000;
        expect((await guard1.evaluate()).isRollbackDetected, isTrue);
        expect((await guard2.evaluate()).isRollbackDetected, isTrue);
        expect((await store.read())?.isRollbackDetected, isTrue);

        // Admin recovers via guard1 (even re-anchoring to a verified UTC lower
        // than the pre-rollback HWM, e.g., after an erroneous future jump).
        const verifiedUtc = 1800000500;
        final kp = await _testKeyPair();
        final proofBytes = Rfc8785Jcs.encodeUtf8({
          'adminActorId': 'admin_01JEC9Q7',
          'authorityKeyId': _testKeyId,
          'previousMaxObservedUtcEpochSec': guard1.maxObservedUtcEpochSec,
          'reason': 'Verified NTP recovery across multi-instance store',
          'verifiedUtcEpochSec': verifiedUtc,
        });
        final proofSig = await Ed25519().sign(proofBytes, keyPair: kp);

        wallSec = verifiedUtc;
        await guard1.reanchorAfterVerifiedRollback(
          adminActorId: 'admin_01JEC9Q7',
          adminConfirmed: true,
          verifiedUtcEpochSec: verifiedUtc,
          authorityKeyId: _testKeyId,
          cryptographicProofSignature: Uint8List.fromList(proofSig.bytes),
          reason: 'Verified NTP recovery across multi-instance store',
        );
        expect(guard1.isRollbackDetected, isFalse);
        expect((await store.read())?.isRollbackDetected, isFalse);

        // Sibling guard2 must adopt the new anchor generation on evaluate(),
        // clear its local rollback flag, and NOT re-persist true to store.
        final eval2 = await guard2.evaluate();
        expect(eval2.isValid, isTrue);
        expect(eval2.isRollbackDetected, isFalse);
        expect(guard2.isRollbackDetected, isFalse);
        expect(guard2.maxObservedUtcEpochSec, verifiedUtc);
        expect((await store.read())?.isRollbackDetected, isFalse);

        // Restarting a fresh guard3 sees unlocked state.
        final guard3 = await MonotonicClockGuard.open(
          stateStore: store,
          recoveryAuthorityKeysById: {
            _testKeyId: base64Decode(_testPublicKeyBase64),
          },
          onAuditEvent: (_) async {},
          nowWallUtcEpochSec: () => wallSec,
        );
        expect(guard3.isRollbackDetected, isFalse);
        expect((await guard3.evaluate()).isValid, isTrue);

        // Also verify observeSignedTimestamp on a stale sibling after a second
        // rollback + reanchor does not overwrite the cleared rollback lock.
        wallSec = 1799999000;
        expect((await guard2.evaluate()).isRollbackDetected, isTrue);
        expect((await guard3.evaluate()).isRollbackDetected, isTrue);

        const secondVerifiedUtc = 1800000800;
        final proofBytes2 = Rfc8785Jcs.encodeUtf8({
          'adminActorId': 'admin_01JEC9Q7',
          'authorityKeyId': _testKeyId,
          'previousMaxObservedUtcEpochSec': guard2.maxObservedUtcEpochSec,
          'reason': 'Second verified recovery',
          'verifiedUtcEpochSec': secondVerifiedUtc,
        });
        final proofSig2 = await Ed25519().sign(proofBytes2, keyPair: kp);
        wallSec = secondVerifiedUtc;
        await guard2.reanchorAfterVerifiedRollback(
          adminActorId: 'admin_01JEC9Q7',
          adminConfirmed: true,
          verifiedUtcEpochSec: secondVerifiedUtc,
          authorityKeyId: _testKeyId,
          cryptographicProofSignature: Uint8List.fromList(proofSig2.bytes),
          reason: 'Second verified recovery',
        );
        await guard3.observeSignedTimestamp(secondVerifiedUtc + 10);
        expect(guard3.isRollbackDetected, isFalse);
        expect((await store.read())?.isRollbackDetected, isFalse);
      },
    );
  });

  group('TufVerifierPort contract', () {
    test('exposes 4 roles and Result-based verification outcome', () async {
      expect(TufRoleKind.values, hasLength(4));
      final port = _FakeTufVerifierPort();
      final outcome = await port.verifyTargetMetadata(
        channel: 'stable',
        targetKey: 'plg_sample_1.0.0.zip',
        expectedSha256Hex: 'a' * 64,
        nowEpochMs: 1796400000000,
      );
      expect(outcome.valueOrNull?.isValid, isTrue);
      expect(outcome.valueOrNull?.targetVersion, 3);
      final revoked = await port.listSecurityRevokedTargets(channel: 'stable');
      expect(revoked.valueOrNull, {'plg_bad_0.1.0.zip'});
    });
  });
}

final class _FakeTufVerifierPort implements TufVerifierPort {
  @override
  Future<Result<Set<String>>> listSecurityRevokedTargets({
    required String channel,
  }) async => const Ok({'plg_bad_0.1.0.zip'});

  @override
  Future<Result<TufVerificationOutcome>> verifyTargetMetadata({
    required String channel,
    required String targetKey,
    required String expectedSha256Hex,
    required int nowEpochMs,
  }) async => Ok(
    TufVerificationOutcome(
      isValid: true,
      targetSha256Hex: expectedSha256Hex,
      targetVersion: 3,
      isSecurityRevoked: false,
      verifiedAtEpochMs: nowEpochMs,
    ),
  );
}

final class _DelayedEnvelopeStateStore implements EnvelopeStateStore {
  final InMemoryEnvelopeStateStore _inner = InMemoryEnvelopeStateStore();

  @override
  Future<AccountEntitlementRecord?> read({
    required String accountId,
    required String? instanceId,
  }) async {
    await Future<void>.delayed(const Duration(milliseconds: 5));
    return _inner.read(accountId: accountId, instanceId: instanceId);
  }

  @override
  Future<bool> compareAndSet({
    required AccountEntitlementRecord? expected,
    required AccountEntitlementRecord next,
  }) async {
    await Future<void>.delayed(const Duration(milliseconds: 5));
    return _inner.compareAndSet(expected: expected, next: next);
  }
}

final class _DelayedClockStateStore implements ClockStateStore {
  final InMemoryClockStateStore _inner = InMemoryClockStateStore();

  @override
  Future<ClockGuardState?> read() async {
    await Future<void>.delayed(const Duration(milliseconds: 5));
    return _inner.read();
  }

  @override
  Future<bool> compareAndSet({
    required ClockGuardState? expected,
    required ClockGuardState next,
  }) async {
    await Future<void>.delayed(const Duration(milliseconds: 5));
    return _inner.compareAndSet(expected: expected, next: next);
  }
}
