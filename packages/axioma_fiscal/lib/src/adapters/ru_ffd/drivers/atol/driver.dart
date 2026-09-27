import 'package:axioma_fiscal/src/adapters/ru_ffd/drivers/atol/money_ffi.dart';
import 'package:axioma_fiscal/src/adapters/ru_ffd/drivers/atol/native_session.dart';
import 'package:axioma_fiscal/src/adapters/ru_ffd/drivers/atol/process_session.dart';
import 'package:axioma_fiscal/src/domain/device.dart';
import 'package:axioma_fiscal/src/domain/fiscal.dart';
import 'package:axioma_utils/axioma_utils.dart';

/// Explicit host configuration; SDK never discovers or opens an arbitrary KKT.
final class AtolDriverConfig {
  /// Enrolled endpoint settings come from the reviewed DTO deployment profile.
  AtolDriverConfig({
    required this.deviceId,
    required this.revision,
    required this.libraryPath,
    required this.workerExecutable,
    required this.expectedSerial,
    required Map<String, Object?> settings,
    required this.operatorName,
    required this.electronically,
    this.operatorTaxId,
    this.deadline = const Duration(seconds: 30),
  }) : settings = Map.unmodifiable(settings) {
    Ulid.parse(deviceId);
    if (expectedSerial.isEmpty ||
        expectedSerial.length > 128 ||
        settings.isEmpty ||
        revision.isEmpty ||
        operatorName.isEmpty ||
        operatorName.length > 512 ||
        (operatorTaxId?.length ?? 0) > 64) {
      throw ArgumentError('Invalid enrolled ATOL configuration');
    }
  }

  /// Enrolled physical registrar identity.
  final String deviceId;

  /// Host-pinned build/config revision.
  final String revision;

  /// Absolute native library path, never system discovery.
  final String libraryPath;

  /// Host-enrolled standalone worker binary, containing native crashes.
  final String workerExecutable;

  /// Physical KKT serial enrolled by the host, verified after connection.
  final String expectedSerial;

  /// Vendor connection settings; never telemetry.
  final Map<String, Object?> settings;

  /// Host-resolved cashier identity.
  final String operatorName;

  /// Optional cashier tax identifier; never telemetry.
  final String? operatorTaxId;

  /// Reviewed fiscal printing mode.
  final bool electronically;

  /// Native-operation deadline; expiration permanently fences this session.
  final Duration deadline;
}

/// Linux DTO 10.10.9.0 adapter. Ambiguous device results never permit a resend.
final class AtolFiscalDriver extends FiscalDriver {
  AtolFiscalDriver._(this.config, this._native);

  /// Initializes one isolated handle; does not connect to the device.
  static Future<AtolFiscalDriver> create(AtolDriverConfig config) async =>
      AtolFiscalDriver._(
        config,
        await AtolProcessSession.create(
          executable: config.workerExecutable,
          libraryPath: config.libraryPath,
          settings: config.settings,
          deadline: config.deadline,
        ),
      );

  /// Host-enrolled immutable configuration.
  final AtolDriverConfig config;
  final AtolProcessSession _native;
  @override
  String get deviceId => config.deviceId;
  @override
  String get revision => config.revision;
  @override
  Future<void> connect() async {
    await _native.connect();
    try {
      await _verifyDevice();
    } on Object {
      await _native.dispose();
      rethrow;
    }
  }

  @override
  Future<void> disconnect() => _native.disconnect();

  /// Releases the native handle; no implicit receipt/shift action.
  Future<void> dispose() => _native.dispose();

  Future<void> _verifyDevice() async {
    final result = await _native.execute({'type': 'getDeviceInfo'});
    final info = result['deviceInfo'];
    if (info is! Map ||
        info['serial'] != config.expectedSerial ||
        info['ffdVersion'] != '1.2' ||
        info['fnFfdVersion'] != '1.2') {
      throw const AtolNativeFailure('native_device_identity_mismatch');
    }
  }

  Future<void> _requireOpenShift() async {
    await _verifyDevice();
    final result = await _native.execute({'type': 'getDeviceStatus'});
    final status = result['deviceStatus'];
    if (status is! Map ||
        status['shift'] != 'opened' ||
        status['blocked'] != false ||
        status['fiscal'] != true ||
        status['fnFiscal'] != true ||
        status['fnPresent'] != true) {
      throw const AtolNativeFailure('native_shift_not_ready');
    }
  }

  @override
  Future<FiscalOutcome> registerReceipt(DriverReceipt receipt) async {
    late final Map<String, Object?> command;
    try {
      command = atolReceiptJson(
        receipt,
        operatorName: config.operatorName,
        operatorTaxId: config.operatorTaxId,
        electronically: config.electronically,
      );
    } on Object {
      return const FiscalRejected('atol_case_unsupported', retriable: false);
    }
    try {
      await _requireOpenShift();
    } on Object {
      return const FiscalRejected(
        'atol_preflight_unavailable',
        retriable: true,
      );
    }
    try {
      final result = await _native.execute(command);
      final fiscal = result['fiscalParams'];
      final warnings = result['warnings'];
      if (fiscal is! Map ||
          result['error'] != null ||
          warnings is Map && warnings['nonFiscal'] == true ||
          atolResponseMinor(fiscal['total']) != receipt.identity.totalMinor) {
        return const FiscalUncertain('atol_response_unproven');
      }
      final document = fiscal['fiscalDocumentNumber'];
      final sign = fiscal['fiscalDocumentSign'];
      final time = fiscal['fiscalDocumentDateTime'];
      if (document is! int ||
          document <= 0 ||
          sign is! String ||
          sign.isEmpty ||
          time is! String ||
          !_hasZone(time)) {
        return const FiscalUncertain('atol_response_unproven');
      }
      return FiscalConfirmed(
        identity: receipt.identity,
        fiscalDocNumber: document.toString(),
        fiscalSign: sign,
        deviceTime: DateTime.parse(time).toUtc(),
      );
    } on Object {
      return const FiscalUncertain('atol_native_uncertain');
    }
  }

  // The stock JSON response cannot establish the original business key/hash
  // after a lost response. Device amount/last document alone is not proof.
  @override
  Future<FiscalQueryResult> queryReceipt(
    FiscalReceiptIdentity identity,
  ) async => const FiscalReceiptUnknown();

  @override
  Future<FiscalDeviceStatus> status() async {
    final result = await _native.execute({'type': 'getDeviceStatus'});
    final value = result['deviceStatus'];
    if (value is! Map ||
        value['blocked'] is! bool ||
        value['currentDateTime'] is! String ||
        !_hasZone(value['currentDateTime']! as String)) {
      throw const AtolNativeFailure('native_status_unproven');
    }
    return FiscalDeviceStatus(
      deviceId: deviceId,
      observedAt: DateTime.parse(value['currentDateTime']! as String).toUtc(),
      connected: true,
      blocked: value['blocked']! as bool,
    );
  }

  @override
  Future<FiscalShiftOutcome> shift(FiscalShiftCommand command) async {
    try {
      await _verifyDevice();
    } on Object {
      return const FiscalShiftNoEffect(
        'atol_device_unverified',
        retriable: false,
      );
    }
    try {
      final response = await _native.execute({
        'type': command.kind == FiscalShiftKind.open
            ? 'openShift'
            : 'closeShift',
        'operator': {
          'name': command.operatorName,
          if (command.operatorTaxId != null) 'vatin': command.operatorTaxId,
        },
      });
      final fiscal = response['fiscalParams'];
      if (fiscal is! Map ||
          response['error'] != null ||
          fiscal['fiscalDocumentNumber'] is! int ||
          (fiscal['fiscalDocumentNumber']! as int) <= 0 ||
          fiscal['fiscalDocumentDateTime'] is! String ||
          !_hasZone(fiscal['fiscalDocumentDateTime']! as String)) {
        return const FiscalShiftUncertain();
      }
      return FiscalShiftConfirmed(
        operationKey: command.operationKey,
        commandHash: command.hash,
        documentNumber: fiscal['fiscalDocumentNumber'].toString(),
        deviceTime: DateTime.parse(
          fiscal['fiscalDocumentDateTime']! as String,
        ).toUtc(),
      );
    } on Object {
      return const FiscalShiftUncertain();
    }
  }

  @override
  Future<Map<String, Object?>> xReport() async {
    await _verifyDevice();
    return _native.execute({'type': 'reportX'});
  }
}

bool _hasZone(String time) => RegExp(r'(Z|[+-]\d{2}:\d{2})$').hasMatch(time);
