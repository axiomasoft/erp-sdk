import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:axioma_data/axioma_data.dart';
import 'package:axioma_receipt/axioma_receipt.dart';
import 'package:axioma_utils/axioma_utils.dart';
import 'package:test/test.dart';

import '../../../axioma_data/test/support/harness.dart' as h;

final class TestPrinter extends ReceiptPrinterDriver {
  @override
  String get deviceId => h.id(11).toString();
  @override
  String get revision => 'test-printer/1';
  int calls = 0;
  Completer<PrintOutcome>? stalled;
  final script = <PrintOutcome>[];
  @override
  Future<PrintOutcome> send(String jobId, Uint8List bytes) async {
    calls++;
    if (stalled != null) return stalled!.future;
    return script.isEmpty ? const PrintConfirmed() : script.removeAt(0);
  }
}

final class _TestAnchorPort implements ExternalAuthorityAnchorPort {
  const _TestAnchorPort(this.orgId);
  final String orgId;
  @override
  Future<ExternalAuthorityAnchor> fetchAnchor(String requestedOrgId) async =>
      ExternalAuthorityAnchor(
        orgId: orgId,
        expectedWriterEpoch: 1,
        highWaterEffectSeq: 0,
      );
}

void main() {
  test(
    'wide glyphs require an enrolled width profile and preserve '
    'right-aligned totals',
    () {
      ReceiptPrinterProfile profile({
        Iterable<(String, int)> Function(String)? glyphs,
      }) => ReceiptPrinterProfile(
        deviceId: h.id(11).toString(),
        revision: 'width-test/1',
        columns: 16,
        charset: ReceiptCharset.utf8,
        initialize: const [],
        glyphs: glyphs ?? singleCellReceiptGlyphs,
      );
      final document = PrintableReceipt([
        const ReceiptRow('茶茶茶茶茶茶茶茶', right: '1.00'),
      ]);
      expect(
        () => singleCellReceiptGlyphs('а\u0483').toList(),
        throwsArgumentError,
      );
      expect(
        () => singleCellReceiptGlyphs('\u00ad').toList(),
        throwsArgumentError,
      );
      expect(
        () => EscPosRenderer(profile()).render(document),
        throwsArgumentError,
      );
      final renderer = EscPosRenderer(
        profile(
          glyphs: (text) => text.runes.map(
            (r) => (String.fromCharCode(r), r == '茶'.runes.single ? 2 : 1),
          ),
        ),
      );
      final printed = utf8.decode(renderer.render(document).sublist(2));
      expect(printed.contains('茶茶茶茶茶\n茶茶茶      1.00'), true);
    },
  );

  for (final postgres in [false, true]) {
    group(postgres ? 'receipt PG' : 'receipt SQLite', () {
      late h.Fixture fixture;
      late DurableJobStorage storage;
      late RuntimeAuthority authority;
      late FixedClock clock;
      late UlidGenerator ids;
      late TestPrinter printer;
      late PrintDispatcher dispatcher;
      var allowed = true;
      final revokedActors = <String>{};
      final document = PrintableReceipt([
        const ReceiptRow('Чай', right: '101 RUB'),
      ]);
      setUp(() async {
        fixture = await (postgres ? h.Fixture.postgres() : h.Fixture.sqlite());
        final db = await fixture.open(
          schema: h.modules(
            extra: [RuntimeAuthoritySchemaModule(), ReceiptSchemaModule()],
          ),
        );
        clock = FixedClock(DateTime.utc(2026, 9, 27));
        ids = UuidV7UlidGenerator(clock);
        final access = db.forOrganization(h.orgA);
        authority = await access.claimAuthority(
          'venue',
          h.id(10).toString(),
          ids: ids,
          anchorPort: _TestAnchorPort(h.orgA.value.toString()),
          clock: clock,
        );
        await authority.recordLineage(
          id: ids.next().toString(),
          lineageId: ids.next().toString(),
          dbWriterEpoch: 1,
          lastExternalEffectSeq: 0,
          highWaterHlc: '2026-09-27T00:00:00Z#0',
          now: clock.nowUtc(),
        );
        storage = access.jobs(DurableQueueKind.receipt, ids: ids);
        printer = TestPrinter();
        allowed = true;
        revokedActors.clear();
        dispatcher = PrintDispatcher(
          storage: storage,
          authority: authority,
          driver: printer,
          renderer: EscPosRenderer(
            ReceiptPrinterProfile(
              deviceId: printer.deviceId,
              revision: printer.revision,
              columns: 32,
              charset: ReceiptCharset.utf8,
              initialize: const [],
            ),
          ),
          authorize: (actor, org) async {
            if (!allowed ||
                revokedActors.contains(actor) ||
                !{h.id(4).toString(), h.id(5).toString()}.contains(actor) ||
                org != h.orgA.value.toString()) {
              throw StateError('Denied print');
            }
          },
          clock: clock,
          ids: ids,
        );
      });
      tearDown(() => fixture.close());
      Future<String> enqueue(String key) => dispatcher.enqueue(
        document,
        key: key,
        actorId: h.id(4).toString(),
        correlationId: '0123456789abcdef0123456789abcdef',
      );
      test('worker never claims another printer binding', () async {
        final other = await storage.create(
          id: ids.next().toString(),
          deviceId: h.id(12).toString(),
          key: 'other-printer',
          actorId: h.id(4).toString(),
          correlationId: '0123456789abcdef0123456789abcdef',
          intent: {'notThisPrinter': true},
          state: 'queued',
          now: clock.nowUtc(),
        );
        await enqueue('this-printer');
        await dispatcher.drainOnce();
        expect(printer.calls, 1);
        expect((await storage.get(other.id))!.state, 'queued');
      });

      test(
        'safe retry, duplicate intent and no fiscal/payment dependency',
        () async {
          printer.script.add(const PrintNoEffect('offline', retriable: true));
          final id = await enqueue('print-1');
          expect(await enqueue('print-1'), id);
          await dispatcher.drainOnce();
          expect((await storage.get(id))!.state, 'retryable');
          clock.advance(const Duration(minutes: 1));
          await dispatcher.drainOnce();
          await dispatcher.drainOnce();
          expect((await storage.get(id))!.state, 'confirmed');
          expect(printer.calls, 2);
          expect((await storage.journal(id)).map((r) => r['sequence']), [
            0,
            1,
            2,
            3,
            4,
          ]);
        },
      );
      test(
        'POS enqueue completes while printer is stalled; revoked rights deny '
        'send',
        () async {
          final first = await enqueue('print-1');
          printer.stalled = Completer<PrintOutcome>();
          final drain = dispatcher.drainOnce();
          while (printer.calls == 0) {
            await Future<void>.delayed(Duration.zero);
          }
          final second = await enqueue(
            'print-2',
          ).timeout(const Duration(seconds: 1));
          expect(second, isNot(first));
          printer.stalled!.complete(const PrintAccepted());
          await drain;
          expect((await storage.get(first))!.state, 'accepted');
          allowed = false;
          await dispatcher.drainOnce();
          expect((await storage.get(second))!.state, 'manualRecovery');
          expect(printer.calls, 1);
        },
      );
      test('revoked first actor does not starve another actor', () async {
        final first = await enqueue('revoked');
        final second = await dispatcher.enqueue(
          document,
          key: 'allowed',
          actorId: h.id(5).toString(),
          correlationId: '0123456789abcdef0123456789abcdef',
        );
        revokedActors.add(h.id(4).toString());
        await dispatcher.drainOnce();
        await dispatcher.drainOnce();
        final rejected = (await storage.get(first))!;
        expect(rejected.state, 'manualRecovery');
        expect(jsonDecode(rejected.result), {'reason': 'authorization_failed'});
        expect((await storage.get(second))!.state, 'confirmed');
        expect(printer.calls, 1);
      });
      test('obsolete profile is parked before the next current job', () async {
        final obsolete = await storage.create(
          id: ids.next().toString(),
          deviceId: printer.deviceId,
          key: 'old-profile',
          actorId: h.id(4).toString(),
          correlationId: '0123456789abcdef0123456789abcdef',
          intent: {
            'profileRevision': 'obsolete',
            'bytes': [1],
          },
          state: 'queued',
          now: clock.nowUtc(),
        );
        final current = await enqueue('current-profile');
        await dispatcher.drainOnce();
        expect((await storage.get(obsolete.id))!.state, 'manualRecovery');
        expect((await storage.get(current))!.state, 'confirmed');
        expect(printer.calls, 1);
      });
      test('unknown outcome and restart never auto-resend', () async {
        printer.script.add(const PrintUncertain());
        final id = await enqueue('print-1');
        await dispatcher.drainOnce();
        await dispatcher.drainOnce();
        expect((await storage.get(id))!.state, 'manualRecovery');
        expect(printer.calls, 1);
        final next = await enqueue('print-2');
        final queued = (await storage.get(next))!;
        await storage.transition(
          queued,
          'sent',
          result: {},
          now: clock.nowUtc(),
        );
        await dispatcher.drainOnce();
        expect((await storage.get(next))!.state, 'manualRecovery');
        expect(printer.calls, 1);
      });
    }, tags: [if (postgres) 'pg' else 'sqlite']);
  }
  test(
    'renderer controls neutralized, right amount wraps safely, exact currency '
    'scale',
    () {
      final renderer = EscPosRenderer(
        ReceiptPrinterProfile(
          deviceId: h.id(11).toString(),
          revision: 'cp866',
          columns: 32,
          charset: ReceiptCharset.cp866,
          initialize: const [0x1b, 0x74, 17],
        ),
      );
      final bytes = renderer.render(
        PrintableReceipt([
          const ReceiptRow('Чай\x1b\x1d\n', right: '0.101 KWD'),
        ]),
      );
      expect(
        bytes.where((b) => b == 0x1b).length,
        2,
      ); // trusted initialization only
      expect(bytes.where((b) => b == 0x1d), isEmpty);
      expect(bytes.contains(0x97), true); // CP866 Ч
      expect(
        receiptMoney(const Money(101, 'KWD'), minorPerMajor: 1000),
        '0.101 KWD',
      );
      expect(() => bytes[0] = 0, throwsUnsupportedError);
      expect(
        () => renderer.render(
          PrintableReceipt([ReceiptRow('x', right: 'a' * 31)]),
        ),
        throwsArgumentError,
      );
      final utf = EscPosRenderer(
        ReceiptPrinterProfile(
          deviceId: h.id(11).toString(),
          revision: 'utf8',
          columns: 32,
          charset: ReceiptCharset.utf8,
          initialize: const [],
        ),
      );
      final output = utf8.decode(
        utf
            .render(PrintableReceipt([const ReceiptRow('Long title')]))
            .sublist(2),
      );
      expect(output, 'Long title\n\n\n');
    },
  );
}
