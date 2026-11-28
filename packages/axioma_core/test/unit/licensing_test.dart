import 'dart:typed_data';

import 'package:axioma_core/axioma_core.dart';
import 'package:cryptography_plus/cryptography_plus.dart';
import 'package:test/test.dart';

void main() {
  group('offline licensing', () {
    test(
      'Ed25519 verifies canonical lease bytes and rejects mutation',
      () async {
        final algorithm = Ed25519();
        final keyPair = await algorithm.newKeyPair();
        final publicKey = await keyPair.extractPublicKey();
        final lease = _lease(expiry: DateTime.utc(2027, 7, 8));
        final signature = await algorithm.sign(
          lease.canonicalBytes(),
          keyPair: keyPair,
        );
        final verifier = Ed25519LicenseVerifier();

        expect(
          await verifier.verify(
            canonicalPayload: lease.canonicalBytes(),
            signature: Uint8List.fromList(signature.bytes),
            publisherKey: Uint8List.fromList(publicKey.bytes),
          ),
          isTrue,
        );
        expect(
          await verifier.verify(
            canonicalPayload: Uint8List.fromList([
              ...lease.canonicalBytes(),
              0,
            ]),
            signature: Uint8List.fromList(signature.bytes),
            publisherKey: Uint8List.fromList(publicKey.bytes),
          ),
          isFalse,
        );
      },
    );

    test('canonical boundary retains exact signed bytes', () {
      final canonical = _lease().canonicalBytes();
      final parsed = OfflineLease.fromCanonicalBytes(canonical);

      expect(parsed.signedPayload(), canonical);
      expect(
        () => OfflineLease.fromCanonicalBytes(
          Uint8List.fromList([32, ...canonical]),
        ),
        throwsFormatException,
      );
    });

    test('expiry moves active→grace→readOnly without revoked state', () async {
      final machine = EntitlementStateMachine(verifier: _AllowVerifier());
      final lease = _lease(expiry: DateTime.utc(2026, 7, 8));
      final empty = Uint8List(0);

      expect(
        await machine.evaluate(
          lease: lease,
          signature: empty,
          publisherKey: empty,
          machineFingerprint: 'sha256:machine',
          now: DateTime.utc(2026, 7, 8),
        ),
        EntitlementState.active,
      );
      expect(
        await machine.evaluate(
          lease: lease,
          signature: empty,
          publisherKey: empty,
          machineFingerprint: 'sha256:machine',
          now: DateTime.utc(2026, 7, 20),
        ),
        EntitlementState.grace,
      );
      expect(
        await machine.evaluate(
          lease: lease,
          signature: empty,
          publisherKey: empty,
          machineFingerprint: 'sha256:machine',
          now: DateTime.utc(2026, 8, 20),
        ),
        EntitlementState.readOnly,
      );
      expect(
        EntitlementState.values.map((state) => state.name),
        isNot(contains('securityRevoked')),
      );
    });

    test('perpetual stays active; tamper is hard-denied', () async {
      final empty = Uint8List(0);
      final perpetual = _lease();
      final allowed = EntitlementStateMachine(verifier: _AllowVerifier());
      final denied = EntitlementStateMachine(verifier: _DenyVerifier());

      expect(
        await allowed.evaluate(
          lease: perpetual,
          signature: empty,
          publisherKey: empty,
          machineFingerprint: 'sha256:machine',
          now: DateTime.utc(2036),
        ),
        EntitlementState.active,
      );
      expect(
        await denied.evaluate(
          lease: perpetual,
          signature: empty,
          publisherKey: empty,
          machineFingerprint: 'sha256:machine',
          now: DateTime.utc(2026),
        ),
        EntitlementState.hardDenied,
      );
    });
  });
}

OfflineLease _lease({DateTime? expiry}) => OfflineLease(
  licenseId: '01LICENSE',
  customerId: '01CUSTOMER',
  product: 'aifina',
  edition: 'standalone',
  issuedAt: DateTime.utc(2026, 7, 8),
  expiry: expiry,
  maxOfflineDays: expiry == null ? null : 365,
  machineFingerprint: 'sha256:machine',
  entitlements: const {
    'seats': 1,
    'modules': <Object?>['finance'],
  },
  issuer: 'axioma-license-authority',
  buildFloor: DateTime.utc(2026, 6),
);

final class _AllowVerifier implements LicenseVerifier {
  @override
  Future<bool> verify({
    required Uint8List canonicalPayload,
    required Uint8List signature,
    required Uint8List publisherKey,
  }) async => true;
}

final class _DenyVerifier implements LicenseVerifier {
  @override
  Future<bool> verify({
    required Uint8List canonicalPayload,
    required Uint8List signature,
    required Uint8List publisherKey,
  }) async => false;
}
