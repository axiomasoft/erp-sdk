import 'dart:typed_data';

import 'package:axioma_core/src/licensing/license_verifier.dart';
import 'package:axioma_core/src/licensing/offline_lease.dart';

/// Runtime access state for the offline licensing plane.
enum EntitlementState {
  /// Lease is valid, including a perpetual lease.
  active,

  /// Time-based lease is inside its signed grace interval.
  grace,

  /// Reads and exports remain available, but writes are disabled.
  readOnly,

  /// Proven tamper or clone evidence must fail closed.
  hardDenied,
}

/// Deterministic offline-lease verification and expiry state machine.
final class EntitlementStateMachine {
  /// Creates the evaluator with an explicit grace interval.
  const EntitlementStateMachine({
    required this.verifier,
    this.gracePeriod = const Duration(days: 30),
  });

  /// Signature verification strategy.
  final LicenseVerifier verifier;

  /// Signed grace interval applied only to time-based lapse.
  final Duration gracePeriod;

  /// Verifies the signature, machine binding and time window.
  Future<EntitlementState> evaluate({
    required OfflineLease lease,
    required Uint8List signature,
    required Uint8List publisherKey,
    required String machineFingerprint,
    required DateTime now,
    bool provenClone = false,
    bool integrityValid = true,
  }) async {
    if (!integrityValid) return EntitlementState.readOnly;
    if (provenClone) return EntitlementState.hardDenied;
    final signatureValid = await verifier.verify(
      canonicalPayload: lease.signedPayload(),
      signature: signature,
      publisherKey: publisherKey,
    );
    if (!signatureValid) return EntitlementState.hardDenied;
    if (lease.expiry case final expiry?
        when expiry.isBefore(lease.buildFloor)) {
      return EntitlementState.hardDenied;
    }
    if (machineFingerprint != lease.machineFingerprint) {
      return EntitlementState.readOnly;
    }
    final deadlines = <DateTime>[
      ?lease.expiry,
      if (lease.maxOfflineDays case final days?)
        lease.issuedAt.add(Duration(days: days)),
    ];
    if (deadlines.isEmpty) return EntitlementState.active;
    deadlines.sort();
    final deadline = deadlines.first;
    final utcNow = now.toUtc();
    if (!utcNow.isAfter(deadline)) return EntitlementState.active;
    if (!utcNow.isAfter(deadline.add(gracePeriod))) {
      return EntitlementState.grace;
    }
    return EntitlementState.readOnly;
  }
}
