import 'package:axioma_fiscal/src/domain/device.dart';
import 'package:axioma_fiscal/src/domain/fiscal.dart';
import 'package:axioma_utils/axioma_utils.dart';

/// Scripted CI outcomes, never presented as hardware acceptance.
enum EmulatedRegister {
  /// Device accepts and response arrives.
  accept,

  /// Device accepts but response is lost.
  loseResponseAfterAccept,

  /// No device effect and response is lost.
  loseResponseBeforeAccept,

  /// Device proves a transient no-effect rejection.
  busy,

  /// Unknown external document prevents exact reconciliation.
  foreignDocument,
}

/// Contract-level emulator whose device journal survives service
/// reconstruction.
final class EmulatedFiscalDriver extends FiscalDriver {
  /// Script and device memory are independent of the service/queue lifetime.
  EmulatedFiscalDriver({
    required this.deviceId,
    required this.clock,
    Iterable<EmulatedRegister> script = const [],
  }) : _script = script.toList(),
       shiftOpenedAt = clock.nowUtc();
  @override
  final String deviceId;
  @override
  String get revision => 'ci-emulator/1';

  /// Injected authoritative device clock.
  final Clock clock;
  final List<EmulatedRegister> _script;
  final _documents = <String, FiscalConfirmed>{};
  var _ambiguous = false;
  var _sends = 0;

  /// Independent emulated shift journal survives service reconstruction.
  final _shifts = <String, FiscalShiftConfirmed>{};

  /// Scripted lost shift response after the device registered its report.
  bool loseShiftResponse = false;

  /// Device connection state; no actual hardware is represented.
  bool connected = true;

  /// Current simulated device shift instant.
  DateTime? shiftOpenedAt;

  /// Device-reported unsent documents for monitoring tests.
  int unsentDocuments = 0;

  /// Device-reported OFD downtime for monitoring tests.
  int ofdOfflineDays = 0;

  /// Device-reported integer memory fill for monitoring tests.
  int memoryPercent = 0;

  /// Actual shift send count, independent of customer receipt count.
  int shiftSends = 0;

  @override
  Future<void> connect() async {
    connected = true;
  }

  @override
  Future<void> disconnect() async {
    connected = false;
  }

  @override
  Future<FiscalDeviceStatus> status() async => FiscalDeviceStatus(
    deviceId: deviceId,
    observedAt: clock.nowUtc(),
    connected: connected,
    shiftOpenedAt: shiftOpenedAt,
    unsentDocuments: unsentDocuments,
    ofdOfflineDays: ofdOfflineDays,
    memoryPercent: memoryPercent,
  );
  @override
  Future<FiscalShiftOutcome> shift(FiscalShiftCommand command) async {
    shiftSends++;
    if (!connected ||
        (command.kind == FiscalShiftKind.open && shiftOpenedAt != null) ||
        (command.kind == FiscalShiftKind.close && shiftOpenedAt == null)) {
      return const FiscalShiftNoEffect(
        'device_or_shift_not_ready',
        retriable: false,
      );
    }
    shiftOpenedAt = command.kind == FiscalShiftKind.open
        ? clock.nowUtc()
        : null;
    final outcome = FiscalShiftConfirmed(
      operationKey: command.operationKey,
      commandHash: command.hash,
      documentNumber: 'shift-$shiftSends',
      deviceTime: clock.nowUtc(),
    );
    _shifts['${command.operationKey}:${command.hash}'] = outcome;
    return loseShiftResponse ? const FiscalShiftUncertain() : outcome;
  }

  @override
  Future<FiscalShiftQuery> queryShift(FiscalShiftCommand command) async {
    if (!connected) return const FiscalShiftUnknown();
    final found = _shifts['${command.operationKey}:${command.hash}'];
    return found == null
        ? FiscalShiftAbsent(command.operationKey, command.hash)
        : FiscalShiftFound(found);
  }

  @override
  Future<Map<String, Object?>> xReport() async => Map.unmodifiable({
    'deviceId': deviceId,
    'documents': documentCount,
    'unsentDocuments': unsentDocuments,
    'shiftOpen': shiftOpenedAt != null,
  });
  @override
  Future<FiscalMarkingDecision> verifyMarking(String code) async =>
      connected && code.startsWith('dev-seed:')
      ? FiscalMarkingDecision.allowed
      : FiscalMarkingDecision.denied;

  /// Actual attempts at registering; emulator deliberately does not
  /// deduplicate.
  int get sends => _sends;

  /// Actual committed fiscal documents.
  int get documentCount => _documents.length;
  @override
  Future<FiscalOutcome> registerReceipt(DriverReceipt receipt) async {
    _sends++;
    final scenario = _script.isEmpty
        ? EmulatedRegister.accept
        : _script.removeAt(0);
    if (scenario == EmulatedRegister.loseResponseBeforeAccept) {
      return const FiscalUncertain('timeout_before_accept');
    }
    if (scenario == EmulatedRegister.busy) {
      return const FiscalRejected('busy', retriable: true);
    }
    if (scenario == EmulatedRegister.foreignDocument) {
      _ambiguous = true;
      return const FiscalUncertain('foreign_device_document');
    }
    final response = FiscalConfirmed(
      identity: receipt.identity,
      fiscalDocNumber: '${_documents.length + 1}',
      fiscalSign: sha256Hex(
        CanonicalJson.canonicalBytes(receipt.identity.toJson()),
      ),
      deviceTime: clock.nowUtc(),
    );
    _documents['${receipt.identity.operationKey}:$_sends'] = response;
    return scenario == EmulatedRegister.loseResponseAfterAccept
        ? const FiscalUncertain('timeout_after_accept')
        : response;
  }

  @override
  Future<FiscalQueryResult> queryReceipt(FiscalReceiptIdentity identity) async {
    if (_ambiguous) return const FiscalReceiptUnknown();
    final matches = _documents.values
        .where((d) => identity.matches(d.identity))
        .toList();
    if (matches.length == 1) return FiscalReceiptFound(matches.single);
    if (matches.length > 1) return const FiscalReceiptUnknown();
    return FiscalReceiptAbsent(identity);
  }
}
