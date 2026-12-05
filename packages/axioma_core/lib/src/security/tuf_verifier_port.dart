import 'package:axioma_contracts/axioma_contracts.dart';

/// Cryptographic roles in the 4-role TUF trust hierarchy.
enum TufRoleKind {
  /// Root role pinning verification keys for subordinate roles.
  root,

  /// Targets role signing package hashes and version metadata.
  targets,

  /// Snapshot role preventing mix-and-match attacks across targets.
  snapshot,

  /// Timestamp role bounding metadata freshness.
  timestamp,
}

/// Immutable result of verifying a target entry against TUF metadata.
final class TufVerificationOutcome {
  /// Creates an immutable TUF verification outcome.
  const TufVerificationOutcome({
    required this.isValid,
    required this.targetSha256Hex,
    required this.targetVersion,
    required this.isSecurityRevoked,
    required this.verifiedAtEpochMs,
    this.revocationReason,
  });

  /// Whether the target signature, freshness, and SHA-256 matched.
  final bool isValid;

  /// Expected/verified lowercase SHA-256 hex digest of the target artifact.
  final String targetSha256Hex;

  /// Monotonic integer target version from TUF targets metadata.
  final int targetVersion;

  /// Whether the target has been marked security-revoked in TUF metadata.
  final bool isSecurityRevoked;

  /// Optional human/machine reason when [isSecurityRevoked] is `true`.
  final String? revocationReason;

  /// Epoch milliseconds at which verification was evaluated.
  final int verifiedAtEpochMs;
}

/// Pure port in `axioma_core` decoupling consumers (such as `axioma_plugins`)
/// from concrete `axioma_regcontent` TUF verifier implementations.
abstract interface class TufVerifierPort {
  /// Verifies target metadata and digest on [channel] at [nowEpochMs].
  Future<Result<TufVerificationOutcome>> verifyTargetMetadata({
    required String channel,
    required String targetKey,
    required String expectedSha256Hex,
    required int nowEpochMs,
  });

  /// Lists security-revoked target keys published on [channel].
  Future<Result<Set<String>>> listSecurityRevokedTargets({
    required String channel,
  });
}
