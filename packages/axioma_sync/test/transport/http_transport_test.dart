import 'dart:io';

import 'package:axioma_sync/axioma_sync.dart';
import 'package:test/test.dart';
import '../support/host.dart' as h;

void main() {
  test(
    'real HTTP transport pins endpoint, rotates credentials and never '
    'redirects/retries',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final client = HttpClient();
      var calls = 0;
      var token = 'first';
      var status = 200;
      server.listen((request) async {
        calls++;
        expect(
          request.headers.value(HttpHeaders.authorizationHeader),
          'Bearer $token',
        );
        await request.drain<void>();
        request.response.statusCode = status;
        if (status == 302) {
          request.response.headers.set(
            HttpHeaders.locationHeader,
            'http://127.0.0.1:${server.port}/must-not-follow',
          );
        }
        if (request.method != 'HEAD') {
          request.response.write('{"accepted":true}');
        }
        await request.response.close();
      });
      try {
        final item = h.item(200);
        final transport = HttpSyncTransport(
          endpoint: Uri.parse('http://127.0.0.1:${server.port}/sync'),
          client: client,
          credentials: () async => token,
          loopbackTest: true,
          decodeAck: (json) => SyncAck({
            if (json['accepted'] == true) item.idempotencyKey: const Accepted(),
          }),
        );
        expect(await transport.probe(), true);
        token = 'rotated';
        final batch = SyncEnvelope.decode(h.wire([item]), currentVersion: 1);
        expect(
          (await transport.sendBatch(batch)).items[item.idempotencyKey],
          isA<Accepted>(),
        );
        expect(calls, 2);
        status = 302;
        await expectLater(
          transport.sendBatch(batch),
          throwsA(isA<SyncProtocolRejected>()),
        );
        expect(calls, 3);
        expect(
          () => HttpSyncTransport(
            endpoint: Uri.parse('http://example.invalid/sync'),
            client: client,
            credentials: () async => token,
            decodeAck: (_) => SyncAck({}),
          ),
          throwsArgumentError,
        );
      } finally {
        client.close(force: true);
        await server.close(force: true);
      }
    },
  );
}
