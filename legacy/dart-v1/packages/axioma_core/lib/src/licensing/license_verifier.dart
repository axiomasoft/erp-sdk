import 'dart:typed_data';

import 'package:cryptography_plus/cryptography_plus.dart';

/// Signature verification port for offline license documents.
// A port object allows legacy algorithms behind a stable verification API.
// ignore: one_member_abstracts
abstract interface class LicenseVerifier {
  /// Verifies the exact canonical bytes supplied by the license boundary.
  Future<bool> verify({
    required Uint8List canonicalPayload,
    required Uint8List signature,
    required Uint8List publisherKey,
  });
}

/// Pure-Dart Ed25519 verifier for standalone and on-premise deployments.
final class Ed25519LicenseVerifier implements LicenseVerifier {
  /// Creates the verifier.
  Ed25519LicenseVerifier({Ed25519? algorithm})
    : _algorithm = algorithm ?? Ed25519();

  final Ed25519 _algorithm;

  @override
  Future<bool> verify({
    required Uint8List canonicalPayload,
    required Uint8List signature,
    required Uint8List publisherKey,
  }) {
    if (signature.length != 64 || publisherKey.length != 32) {
      return Future.value(false);
    }
    return _algorithm.verify(
      canonicalPayload,
      signature: Signature(
        signature,
        publicKey: SimplePublicKey(
          publisherKey,
          type: KeyPairType.ed25519,
        ),
      ),
    );
  }
}
