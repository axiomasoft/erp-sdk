import 'dart:io';

import 'package:axioma_fiscal/axioma_fiscal.dart';
import 'package:test/test.dart';

import 'atol_codec_test.dart' as cases;

void main() {
  for (final mode in ['allow', 'deny', 'missing']) {
    test(
      'marking $mode: exact single-use proof before fiscal submission',
      () async {
        final directory = await Directory.systemTemp.createTemp(
          'atol-marking-',
        );
        addTearDown(() => directory.delete(recursive: true));
        final script = File('${directory.path}/worker');
        final journal = File('${directory.path}/commands');
        await script.writeAsString(
          '#!/usr/bin/env python3\n'
          r'''
import json, sys
for line in sys.stdin:
    seq, op, data = json.loads(line)
    if op == 'initialize':
        mode, journal = data['mode'], data['journal']
        result = '10.10.9.0'
    elif op == 'json':
        kind = data['type']
        with open(journal, 'a') as f: f.write(kind + '\n')
        if kind == 'getDeviceInfo':
            result = {'deviceInfo': {'serial': 'fixture-kkt', 'ffdVersion': '1.2', 'fnFfdVersion': '1.2'}}
        elif kind == 'getDeviceStatus':
            result = {'deviceStatus': {'currentDateTime': '2026-09-27T12:00:00Z', 'shift': 'opened', 'blocked': False, 'fiscal': True, 'fnFiscal': True, 'fnPresent': True}}
        elif kind == 'validateMarks':
            proof = {'imcCheckFlag': True, 'imcCheckResult': mode != 'deny', 'imcStatusInfo': True, 'imcEstimatedStatusCorrect': True}
            result = {'items': [{'driverError': {'code': 0}, 'itemInfoCheckResult': proof}] if mode != 'missing' else []}
        elif kind == 'reportX':
            result = {'fixture': True}
        else:
            result = {'fiscalParams': {'total': data.get('total', 0), 'fiscalDocumentNumber': 1, 'fiscalDocumentSign': 'fixture-sign', 'fiscalDocumentDateTime': '2026-09-27T12:00:00Z'}}
    else:
        result = None
    print(json.dumps([seq, True, result]), flush=True)
    if op == 'dispose': break
''',
        );
        expect((await Process.run('chmod', ['700', script.path])).exitCode, 0);
        final driver = await AtolFiscalDriver.create(
          AtolDriverConfig(
            deviceId: '00000000000000000000000011',
            revision: 'fixture/1',
            libraryPath: '/unused-fixture.so',
            workerExecutable: script.path,
            expectedSerial: 'fixture-kkt',
            settings: {'mode': mode, 'journal': journal.path},
            operatorName: 'Fixture',
            electronically: false,
          ),
        );
        addTearDown(driver.dispose);
        final receipt = cases.receipt(marked: true);
        expect(await driver.registerReceipt(receipt), isA<FiscalRejected>());
        expect(journal.existsSync(), false);
        final proof = await driver.verifyReceiptMarking(receipt, [
          'unverified-mark',
        ]);
        expect(proof, switch (mode) {
          'allow' => FiscalMarkingDecision.allowed,
          'deny' => FiscalMarkingDecision.denied,
          _ => FiscalMarkingDecision.unavailable,
        });
        if (mode == 'allow') {
          final other = DriverReceipt(
            FiscalReceiptIdentity(
              operationKey: 'another-operation',
              hash: receipt.identity.hash,
              kind: receipt.identity.kind,
              totalMinor: receipt.identity.totalMinor,
              currency: receipt.identity.currency,
            ),
            receipt.part,
          );
          expect(await driver.registerReceipt(other), isA<FiscalRejected>());
          // A different operation cannot use the proof; obtain a fresh proof.
          expect(
            await driver.verifyReceiptMarking(receipt, ['unverified-mark']),
            FiscalMarkingDecision.allowed,
          );
        }
        final outcome = await driver.registerReceipt(receipt);
        expect(
          outcome,
          mode == 'allow' ? isA<FiscalConfirmed>() : isA<FiscalRejected>(),
        );
        expect(await driver.registerReceipt(receipt), isA<FiscalRejected>());
        final commands = await journal.readAsLines();
        expect(
          commands.where((c) => c == 'sell').length,
          mode == 'allow' ? 1 : 0,
        );
        expect(commands.indexOf('validateMarks'), greaterThanOrEqualTo(0));
        await driver.connect();
        final status = await driver.status();
        expect(status.connected, true);
        expect(status.blocked, false);
        expect(status.observedAt, DateTime.utc(2026, 9, 27, 12));
        expect(await driver.xReport(), {'fixture': true});
        for (final kind in FiscalShiftKind.values) {
          final command = FiscalShiftCommand(
            operationKey: 'fixture-shift-${kind.name}',
            kind: kind,
            operatorName: 'Fixture',
            operatorTaxId: '7700000000',
          );
          final shift = await driver.shift(command);
          expect(shift, isA<FiscalShiftConfirmed>());
          final confirmed = shift as FiscalShiftConfirmed;
          expect(confirmed.operationKey, command.operationKey);
          expect(confirmed.commandHash, command.hash);
          expect(confirmed.documentNumber, '1');
        }
        await driver.disconnect();
        if (mode == 'allow') {
          expect(
            commands.indexOf('validateMarks'),
            lessThan(commands.indexOf('sell')),
          );
        }
      },
      skip: !Platform.isLinux,
    );
  }
}
