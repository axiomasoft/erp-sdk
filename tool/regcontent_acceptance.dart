// Offline SDK receipt check. External production acceptance remains separate.
import 'dart:convert';
import 'dart:io';

// Workspace tool uses the shared SHA implementation.
import 'package:axioma_utils/axioma_utils.dart';

/// Mandatory SDK check identities; external evidence is separate.
const sdkChecks = {
  'rc_sqlite',
  'rc_postgres',
  'etl_sqlite_sqlite',
  'etl_sqlite_postgres',
  'etl_postgres_sqlite',
  'analysis',
  'format',
  'dependencies',
  'diff',
};

/// Unaccepted external/product gates retained by D68.
const externalGates = {
  'SP-21',
  'X5',
  'expert',
  'publisher_sqlite',
  'publisher_postgres',
  'AiFina_M3.1-M3.12',
  'SP-24',
  'SP-25',
  'SP-26',
  'SP-30',
  'OQ-3',
};

/// Validates hash-bound synthetic SDK evidence without promoting external
/// gates.
void validateSdkReceipt(
  File receiptFile, {
  bool requireProduction = false,
  File? contractFile,
}) {
  final raw = jsonDecode(receiptFile.readAsStringSync());
  if (raw is! Map<String, Object?>) {
    throw const FormatException('Receipt object required');
  }
  final allowed = {
    'schema_version',
    'scope',
    'sdk_build',
    'contract_sha256',
    'synthetic',
    'sdk_status',
    'production_status',
    'external',
    'checks',
  };
  if (raw.length != allowed.length ||
      !raw.keys.toSet().containsAll(allowed) ||
      raw['schema_version'] != 'p76-sdk-receipt/v1' ||
      raw['scope'] != 'D68-SDK-only' ||
      raw['synthetic'] != true ||
      raw['sdk_status'] != 'GREEN' ||
      raw['production_status'] != 'pending' ||
      !RegExp(r'^[0-9a-f]{40}$').hasMatch(raw['sdk_build'] as String? ?? '')) {
    throw const FormatException('Invalid SDK receipt scope/status');
  }
  final contract =
      contractFile ??
      File('${Directory.current.path}/docs/contracts/aifina-readiness.md');
  if (!contract.existsSync() ||
      raw['contract_sha256'] != sha256Hex(contract.readAsBytesSync())) {
    throw const FormatException('Readiness contract pin mismatch');
  }
  final external = raw['external'];
  if (external is! Map<String, Object?> ||
      external.length != externalGates.length ||
      !external.keys.toSet().containsAll(externalGates) ||
      external.values.any((v) => v != 'pending')) {
    throw const FormatException('External evidence remains unaccepted');
  }
  final checks = raw['checks'];
  if (checks is! Map<String, Object?> ||
      checks.length != sdkChecks.length ||
      !checks.keys.toSet().containsAll(sdkChecks)) {
    throw const FormatException('Missing SDK evidence');
  }
  final base = receiptFile.absolute.parent.resolveSymbolicLinksSync();
  for (final row in checks.values) {
    if (row is! Map<String, Object?> ||
        row.length != 3 ||
        row['status'] != 'PASS' ||
        row['artifact'] is! String ||
        row['sha256'] is! String) {
      throw const FormatException('Invalid SDK check');
    }
    final path = row['artifact']! as String;
    if (path.startsWith('/') || path.contains('..') || path.contains(r'\')) {
      throw const FormatException('Unsafe evidence path');
    }
    final file = File('$base/$path');
    if (!file.existsSync() ||
        !file.resolveSymbolicLinksSync().startsWith('$base/')) {
      throw const FormatException('Missing/outside evidence');
    }
    if (sha256Hex(file.readAsBytesSync()) != row['sha256']) {
      throw const FormatException('Evidence hash mismatch');
    }
  }
  if (requireProduction) {
    throw const FormatException(
      'Production acceptance pending: synthetic SDK evidence is insufficient',
    );
  }
}

/// CLI boundary; production promotion of SDK evidence returns exit 1.
void main(List<String> args) {
  if (args.isEmpty ||
      args.length > 2 ||
      (args.length == 2 && args[1] != '--require-production')) {
    stderr.writeln(
      'Usage: dart run tool/regcontent_acceptance.dart '
      'receipt.json [--require-production]',
    );
    exitCode = 64;
    return;
  }
  try {
    validateSdkReceipt(File(args.first), requireProduction: args.length == 2);
    stdout.writeln(
      'GREEN: D68 SDK synthetic fixture evidence; production pending',
    );
  } on Object catch (error) {
    stderr.writeln('REJECTED: $error');
    exitCode = 1;
  }
}
