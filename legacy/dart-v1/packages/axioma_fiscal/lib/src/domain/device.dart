import 'package:axioma_utils/axioma_utils.dart';

/// Fresh device evidence; unknown fields remain null, never inferred healthy.
final class FiscalDeviceStatus {
  /// Values come from the bound device, independent of cached job outcomes.
  FiscalDeviceStatus({
    required this.deviceId,
    required this.observedAt,
    required this.connected,
    this.shiftOpenedAt,
    this.unsentDocuments,
    this.ofdOfflineDays,
    this.memoryPercent,
    this.blocked = false,
  }) {
    Ulid.parse(deviceId);
    if (!observedAt.isUtc ||
        (shiftOpenedAt != null && !shiftOpenedAt!.isUtc) ||
        (unsentDocuments != null && unsentDocuments! < 0) ||
        (ofdOfflineDays != null && ofdOfflineDays! < 0) ||
        (memoryPercent != null &&
            (memoryPercent! < 0 || memoryPercent! > 100))) {
      throw ArgumentError('Invalid device status');
    }
  }

  /// Enrolled physical device.
  final String deviceId;

  /// Device observation UTC instant.
  final DateTime observedAt;

  /// Device connection evidence.
  final bool connected;

  /// Actual current shift opening time; null means no open-shift evidence.
  final DateTime? shiftOpenedAt;

  /// Documents waiting for acknowledged OFD transmission.
  final int? unsentDocuments;

  /// Complete device-reported days since last OFD connection.
  final int? ofdOfflineDays;

  /// Integer memory fill percent from the device.
  final int? memoryPercent;

  /// Authoritative device block, not inferred from receipt timeout.
  final bool blocked;
}

/// Explicit operator operations; SDK never automatically closes a shift.
enum FiscalShiftKind {
  /// Open a new shift.
  open,

  /// Close the current shift and register its closing report.
  close,
}

/// Immutable shift intent; current authorization is separate from these facts.
final class FiscalShiftCommand {
  /// Validates exact operation identity and freezes operator data.
  FiscalShiftCommand({
    required this.operationKey,
    required this.kind,
    required this.operatorName,
    this.operatorTaxId,
  }) {
    if (operationKey.isEmpty ||
        operationKey.length > 256 ||
        operatorName.isEmpty ||
        operatorName.length > 512 ||
        (operatorTaxId?.length ?? 0) > 64) {
      throw ArgumentError('Invalid shift operation');
    }
  }

  /// Restores only persisted closed command fields.
  factory FiscalShiftCommand.fromJson(Map<String, Object?> json) =>
      FiscalShiftCommand(
        operationKey: json['operationKey']! as String,
        kind: FiscalShiftKind.values.byName(json['kind']! as String),
        operatorName: json['operatorName']! as String,
        operatorTaxId: json['operatorTaxId'] as String?,
      );

  /// Stable business key, retained across reconciliation and safe retries.
  final String operationKey;

  /// Requested physical operation.
  final FiscalShiftKind kind;

  /// Host-resolved operator name, never operational telemetry.
  final String operatorName;

  /// Optional jurisdiction-specific operator identifier, never telemetry.
  final String? operatorTaxId;

  /// Exact immutable command snapshot.
  Map<String, Object?> toJson() => {
    'operationKey': operationKey,
    'kind': kind.name,
    'operatorName': operatorName,
    'operatorTaxId': operatorTaxId,
  };

  /// Recovery hash; not an authorization grant.
  String get hash => sha256Hex(CanonicalJson.canonicalBytes(toJson()));
}

/// Shift effects are distinct from customer fiscal receipts.
sealed class FiscalShiftOutcome {
  const FiscalShiftOutcome();
}

/// Exact registered device report/shift identity.
final class FiscalShiftConfirmed extends FiscalShiftOutcome {
  /// Contains enough identity to reject another operation's document.
  const FiscalShiftConfirmed({
    required this.operationKey,
    required this.commandHash,
    required this.documentNumber,
    required this.deviceTime,
  });

  /// Original business operation key.
  final String operationKey;

  /// Exact original frozen command hash.
  final String commandHash;

  /// Device's registered report identity.
  final String documentNumber;

  /// Device-confirmed UTC instant.
  final DateTime deviceTime;

  /// Match requires exact original intent, not merely an open/closed status.
  bool matches(FiscalShiftCommand command) =>
      operationKey == command.operationKey &&
      commandHash == command.hash &&
      documentNumber.isNotEmpty &&
      deviceTime.isUtc;

  /// Append-only recovered report evidence.
  Map<String, Object?> toJson() => {
    'operationKey': operationKey,
    'commandHash': commandHash,
    'documentNumber': documentNumber,
    'deviceTime': deviceTime.toIso8601String(),
  };
}

/// Definitive no-effect response; only this permits a scheduled retry.
final class FiscalShiftNoEffect extends FiscalShiftOutcome {
  /// Driver must prove absence/quiescence, not translate a timeout into
  /// failure.
  const FiscalShiftNoEffect(this.code, {required this.retriable});

  /// Finite safe driver classification.
  final String code;

  /// Safe scheduled retry allowed.
  final bool retriable;
}

/// The shift/report may have registered; automatic resend is forbidden.
final class FiscalShiftUncertain extends FiscalShiftOutcome {
  /// An unavailable exact journal remains uncertain.
  const FiscalShiftUncertain();
}

/// Reconciliation proof; current shift status alone does not prove command
/// outcome.
sealed class FiscalShiftQuery {
  const FiscalShiftQuery();
}

/// Exact matching report registered by the original request.
final class FiscalShiftFound extends FiscalShiftQuery {
  /// Matching is still validated by the worker.
  const FiscalShiftFound(this.confirmed);

  /// Authoritative device report evidence.
  final FiscalShiftConfirmed confirmed;
}

/// Previous request has definitively no effect and cannot complete later.
final class FiscalShiftAbsent extends FiscalShiftQuery {
  /// Exact original command binding and quiescence are required from the
  /// driver.
  const FiscalShiftAbsent(this.operationKey, this.commandHash);

  /// Original business key.
  final String operationKey;

  /// Original immutable intent hash.
  final String commandHash;
}

/// Exact original operation outcome cannot be proven.
final class FiscalShiftUnknown extends FiscalShiftQuery {
  /// Manual recovery is necessary; no automatic resend.
  const FiscalShiftUnknown();
}

/// Marking validation before physical receipt submission.
enum FiscalMarkingDecision {
  /// Device/provider proved the supplied marking data acceptable.
  allowed,

  /// Device/provider definitively denied the marking data.
  denied,

  /// Required verification capability/evidence is unavailable.
  unavailable,
}

/// Host-reviewed monitoring thresholds, not tax/regulatory constants in code.
final class FiscalMonitoringPolicy {
  /// The deployment pins current jurisdiction/device policy explicitly.
  const FiscalMonitoringPolicy({
    required this.shiftWarningAge,
    required this.shiftMaximumAge,
    required this.memoryWarningPercent,
    required this.ofdWarningDays,
  });

  /// Age for a cashier warning.
  final Duration shiftWarningAge;

  /// Age beyond which this deployment rejects new receipt submissions.
  final Duration shiftMaximumAge;

  /// Device memory warning threshold.
  final int memoryWarningPercent;

  /// OFD downtime warning threshold.
  final int ofdWarningDays;

  /// Finite operational codes; no automatic shift closing or payment action.
  Set<String> warnings(FiscalDeviceStatus status) {
    if (shiftWarningAge <= Duration.zero ||
        shiftMaximumAge <= shiftWarningAge ||
        memoryWarningPercent < 1 ||
        memoryWarningPercent > 100 ||
        ofdWarningDays < 1) {
      throw ArgumentError('Invalid reviewed monitoring policy');
    }
    return {
      if (status.blocked) 'device_blocked',
      if (status.shiftOpenedAt != null &&
          status.observedAt.difference(status.shiftOpenedAt!) >=
              shiftWarningAge)
        'shift_expiring',
      if (status.memoryPercent != null &&
          status.memoryPercent! >= memoryWarningPercent)
        'memory_near_capacity',
      if (status.ofdOfflineDays != null &&
          status.ofdOfflineDays! >= ofdWarningDays)
        'ofd_offline',
    };
  }
}
