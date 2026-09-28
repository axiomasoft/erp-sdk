import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'package:axioma_utils/axioma_utils.dart';
import 'package:test/test.dart';
import '../../../../tool/regcontent_acceptance.dart' as cli;

Future<void> main() async {
  final library = await Isolate.resolvePackageUri(
    Uri.parse('package:axioma_regcontent/axioma_regcontent.dart'),
  );
  final repository = File.fromUri(library!).parent.parent.parent.parent;
  test(
    'SDK receipt accepts hash-bound checks, rejects '
    'missing/tampered and production promotion',
    () async {
      final temp = await Directory.systemTemp.createTemp('p76-receipt-');
      addTearDown(() => temp.delete(recursive: true));
      final log = File('${temp.path}/fixture.log')
        ..writeAsStringSync('synthetic evidence PASS');
      final contract = File(
        '${repository.path}/docs/contracts/aifina-readiness.md',
      );
      final receipt = {
        'schema_version': 'p76-sdk-receipt/v1',
        'scope': 'D68-SDK-only',
        'sdk_build': 'a' * 40,
        'contract_sha256': sha256Hex(contract.absolute.readAsBytesSync()),
        'synthetic': true,
        'sdk_status': 'GREEN',
        'production_status': 'pending',
        'external': {for (final k in cli.externalGates) k: 'pending'},
        'checks': {
          for (final k in cli.sdkChecks)
            k: {
              'status': 'PASS',
              'artifact': 'fixture.log',
              'sha256': sha256Hex(log.readAsBytesSync()),
            },
        },
      };
      final file = File('${temp.path}/receipt.json')
        ..writeAsStringSync(jsonEncode(receipt));
      cli.validateSdkReceipt(file, contractFile: contract);
      expect(
        () => cli.validateSdkReceipt(
          file,
          requireProduction: true,
          contractFile: contract,
        ),
        throwsFormatException,
      );
      log.writeAsStringSync('tampered');
      expect(
        () => cli.validateSdkReceipt(file, contractFile: contract),
        throwsFormatException,
      );
      (receipt['checks']! as Map).remove('rc_postgres');
      file.writeAsStringSync(jsonEncode(receipt));
      expect(
        () => cli.validateSdkReceipt(file, contractFile: contract),
        throwsFormatException,
      );
    },
  );
}
