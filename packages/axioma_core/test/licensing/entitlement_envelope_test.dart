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

Future<SimpleKeyPair> _testKeyPair() => Ed25519().newKeyPairFromSeed(
  sha256Bytes(Uint8List.fromList(utf8.encode(_testSeedUtf8))),
);

Map<String, Object?> _onpremPayload({
  int envelopeSeq = 5,
  String issuedAt = '2026-12-03T18:00:00Z',
  String expiresAt = '2027-12-03T23:59:59Z',
  String? paidThroughPeriod = '2027-12',
  Map<String, String>? slotPaidThrough,
  int monotonicClockAnchorEpochSec = 1796320800,
}) => {
  'schema': 'axioma.entitlement.envelope.v1',
  'envelopeId': '01JEC9P0A4B8C2D6E1F5G9H3JK',
  'envelopeSeq': envelopeSeq,
  'accountId': '01JEC9Q7K1M4N8P2R6S9T3V5WX',
  'issuedAt': issuedAt,
  'planeAInstance': {
    'contour': 'onprem_enterprise',
    'instanceId': 'inst_01JEC9Q7K1M4N8P2R6S9T3V5WX',
    'leaseMode': 'annual_subscription',
    'expiresAt': expiresAt,
    'paidThroughPeriod': ?paidThroughPeriod,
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
    'tarifflerPolicyEpoch': 4,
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
      });

      final res1 = await verifier.verify(envelope: partnerVector);
      expect(res1.status, EnvelopeVerificationStatus.active);
      expect(partnerVector.planeAInstance.paidThroughPeriod, '2027-12');
      expect(
        partnerVector.planeCTariffler.quotas.maxStorageBytes,
        BigInt.parse('549755813888'),
      );

      final res2 = await verifier.verify(
        envelope: onpremVector,
        observedTraitDigests: _fiveTraits,
      );
      expect(res2.status, EnvelopeVerificationStatus.active);
      expect(res2.quorumResult?.matchedCount, 5);
    });

    test(
      'supports key rotation and K=3/5 hardware quorum vs 2/5 drift',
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
        );

        final quorum5 = await verifier.verify(
          envelope: envelope,
          observedTraitDigests: _fiveTraits,
        );
        expect(quorum5.status, EnvelopeVerificationStatus.active);
        expect(quorum5.quorumResult?.matchedCount, 5);

        final quorum3 = await verifier.verify(
          envelope: envelope,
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

        final drift2 = await verifier.verify(
          envelope: envelope,
          observedTraitDigests: [
            _fiveTraits[0],
            _fiveTraits[1],
            'cpu_topology:sha256:${'2' * 64}',
          ],
        );
        expect(drift2.status, EnvelopeVerificationStatus.driftReadOnly);
        expect(drift2.status.code, 'DRIFT_READ_ONLY');
        expect(drift2.quorumResult?.matchedCount, 2);
        expect(
          envelope.planeCTariffler.slotPaidThrough,
          {'app:accounting': '2027-12', 'conf:trade_warehouse': '2027-06'},
        );
      },
    );

    test(
      'enforces monotonic envelopeSeq 7 -> 8 -> 7, NOOP, and conflict',
      () async {
        final verifier = Ed25519EnvelopeVerifier.fromBase64Keys({
          _testKeyId: _testPublicKeyBase64,
        });

        final seq7 = await _signEnvelope(
          _onpremPayload(envelopeSeq: 7),
        );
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

        final accept7 = await verifier.verify(envelope: seq7);
        expect(accept7.status, EnvelopeVerificationStatus.active);

        final accept8 = await verifier.verify(
          envelope: seq8,
          storedEnvelopeSeq: 7,
          storedPayloadSha256Hex: accept7.payloadSha256Hex,
        );
        expect(accept8.status, EnvelopeVerificationStatus.active);

        // 7 -> 8 -> 7 rejected even with newer issuedAt, without TAMPER.
        final replay7 = await verifier.verify(
          envelope: seq7LaterClock,
          storedEnvelopeSeq: 8,
          storedPayloadSha256Hex: accept8.payloadSha256Hex,
        );
        expect(
          replay7.status,
          EnvelopeVerificationStatus.staleEnvelopeSeqRejected,
        );
        expect(replay7.status.code, 'STALE_ENVELOPE_SEQ');

        // Idempotent NOOP on matching hash at equal seq.
        final noop8 = await verifier.verify(
          envelope: seq8,
          storedEnvelopeSeq: 8,
          storedPayloadSha256Hex: accept8.payloadSha256Hex,
        );
        expect(noop8.status, EnvelopeVerificationStatus.idempotentNoop);
        expect(noop8.status.code, 'NOOP');

        // Different signed payload at equal seq enters quarantine, not TAMPER.
        final conflict8 = await verifier.verify(
          envelope: seq8Conflict,
          storedEnvelopeSeq: 8,
          storedPayloadSha256Hex: accept8.payloadSha256Hex,
        );
        expect(
          conflict8.status,
          EnvelopeVerificationStatus.envelopeConflictQuarantine,
        );
        expect(conflict8.status.code, 'ENVELOPE_CONFLICT_QUARANTINE');
      },
    );

    test(
      '1-bit payload or signature mutation enters TAMPER_FAIL_CLOSED',
      () async {
        final verifier = Ed25519EnvelopeVerifier.fromBase64Keys({
          _testKeyId: _testPublicKeyBase64,
        });
        final valid = await _signEnvelope(_onpremPayload(envelopeSeq: 9));

        // Flip 1 bit in signatureEd25519.
        final sigBytes = base64Decode(valid.signatureEd25519);
        sigBytes[0] ^= 0x01;
        final tamperedSig = AxiomaEntitlementEnvelope.fromJson({
          'envelopeVersion': valid.envelopeVersion,
          'keyId': valid.keyId,
          'payload': valid.toPayloadMap(),
          'signatureEd25519': base64Encode(sigBytes),
        });
        expect(
          (await verifier.verify(envelope: tamperedSig)).status,
          EnvelopeVerificationStatus.tamperFailClosed,
        );

        // Flip 1 bit in payload (tarifflerPolicyEpoch 4 -> 5) keeping old sig.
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
          (await verifier.verify(envelope: tamperedPayload)).status,
          EnvelopeVerificationStatus.tamperFailClosed,
        );
      },
    );

    test(
      'MonotonicClockGuard / TrustedImportClock detects 301s rollback '
      '(persistent & session) and recovers via reanchorAfterVerifiedRollback',
      () async {
        const baseWall = 1796400000;
        var currentWall = baseWall;
        var monotonicSec = 0;
        final wormAudit = <ClockReanchorAuditEvent>[];

        final guard = MonotonicClockGuard(
          initialMaxObservedUtcEpochSec: baseWall,
          nowWallUtcEpochSec: () => currentWall,
          monotonicElapsedSec: () => monotonicSec,
          onAuditEvent: wormAudit.add,
        );
        final trustedClock = TrustedImportClock(guard);

        // Advance session monotonic elapsed by 500s while wall clock stays at
        // baseWall + 500s.
        monotonicSec = 500;
        currentWall = baseWall + 500;
        expect(trustedClock.currentTrustedTime().isValid, isTrue);
        expect(trustedClock.maxObservedUtcEpochSec, baseWall + 500);

        // 300s skew is tolerated.
        currentWall = baseWall + 500 - 300;
        expect(trustedClock.currentTrustedTime().isValid, isTrue);

        // 301s rollback locks into READ_ONLY_DETERMINISTIC.
        currentWall = baseWall + 500 - 301;
        final rollbackResult = trustedClock.currentTrustedTime();
        expect(rollbackResult.isValid, isFalse);
        expect(rollbackResult.isRollbackDetected, isTrue);
        expect(
          rollbackResult.status,
          EnvelopeVerificationStatus.readOnlyDeterministic,
        );
        expect(trustedClock.isReadOnlyDeterministic, isTrue);

        final verifier = Ed25519EnvelopeVerifier.fromBase64Keys({
          _testKeyId: _testPublicKeyBase64,
        });
        final envelope = await _signEnvelope(
          _onpremPayload(
            envelopeSeq: 10,
            monotonicClockAnchorEpochSec: baseWall,
          ),
        );
        final blockedRes = await verifier.verify(
          envelope: envelope,
          clock: trustedClock,
        );
        expect(
          blockedRes.status,
          EnvelopeVerificationStatus.readOnlyDeterministic,
        );

        // Session monotonic rollback test on a fresh guard without higher
        // persistent HWM.
        var sessionWall = 1800000000;
        var sessionMono = 0;
        final sessionGuard = MonotonicClockGuard(
          nowWallUtcEpochSec: () => sessionWall,
          monotonicElapsedSec: () => sessionMono,
        );
        sessionMono = 400; // session floor is now 1800000400
        sessionWall = 1800000400 - 301;
        final sessionRollback = sessionGuard.evaluate();
        expect(sessionRollback.isRollbackDetected, isTrue);
        expect(
          sessionRollback.status,
          EnvelopeVerificationStatus.readOnlyDeterministic,
        );

        // Auditable recovery via reanchorAfterVerifiedRollback.
        const recoveredUtc = baseWall + 600;
        final kp = await _testKeyPair();
        final proofBytes = Rfc8785Jcs.encodeUtf8({
          'adminActorId': 'admin_01JEC9Q7',
          'previousMaxObservedUtcEpochSec': trustedClock.maxObservedUtcEpochSec,
          'reason': 'CMOS battery replaced and NTP verified',
          'verifiedUtcEpochSec': recoveredUtc,
        });
        final proofSig = await Ed25519().sign(proofBytes, keyPair: kp);

        final auditEvent = await trustedClock.reanchorAfterVerifiedRollback(
          adminActorId: 'admin_01JEC9Q7',
          adminConfirmed: true,
          verifiedUtcEpochSec: recoveredUtc,
          cryptographicProofSignature: Uint8List.fromList(proofSig.bytes),
          authorityPublicKey: base64Decode(_testPublicKeyBase64),
          reason: 'CMOS battery replaced and NTP verified',
        );
        expect(wormAudit, hasLength(1));
        expect(auditEvent.newAnchorUtcEpochSec, recoveredUtc);
        expect(trustedClock.isReadOnlyDeterministic, isFalse);

        currentWall = recoveredUtc;
        final resumed = await verifier.verify(
          envelope: envelope,
          clock: trustedClock,
          observedTraitDigests: _fiveTraits,
        );
        expect(resumed.status, EnvelopeVerificationStatus.active);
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
