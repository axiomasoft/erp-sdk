import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:axioma_assistant/axioma_assistant.dart';
import 'package:test/test.dart';

void main() {
  late HttpServer server;
  late HttpClient client;
  var calls = 0;
  late Future<void> Function(HttpRequest) handler;
  setUp(() async {
    calls = 0;
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    client = HttpClient();
    handler = (request) async {
      await request.drain<void>();
      request.response.write(
        jsonEncode({
          'choices': [
            {
              'message': {'content': 'ok'},
            },
          ],
        }),
      );
      await request.response.close();
    };
    server.listen((request) async {
      calls++;
      await handler(request);
    });
  });
  tearDown(() async {
    client.close(force: true);
    await server.close(force: true);
  });
  HttpLlmProvider provider({
    bool Function()? available,
    Duration timeout = const Duration(seconds: 2),
  }) => HttpLlmProvider(
    endpoint: Uri.parse('http://127.0.0.1:${server.port}/completion'),
    model: 'test-model',
    codec: ChatCompletionCodec(
      schemas: {
        'read': {'type': 'object', 'properties': <String, Object?>{}},
      },
    ),
    credentials: () async => 'test-secret',
    available: available ?? () => true,
    client: client,
    local: true,
    timeout: timeout,
    maxBytes: 1024,
  );
  const request = LlmCompletionRequest(
    messages: [LlmMessage(role: 'user', content: 'Hello')],
  );

  test(
    'actual HTTP profile carries model and only declared tool schemas',
    () async {
      handler = (incoming) async {
        expect(
          incoming.headers.value(HttpHeaders.authorizationHeader),
          'Bearer test-secret',
        );
        final json =
            jsonDecode(await utf8.decoder.bind(incoming).join()) as Map;
        expect(json['model'], 'test-model');
        expect(json['stream'], false);
        incoming.response.write(
          jsonEncode({
            'choices': [
              {
                'message': {
                  'tool_calls': [
                    {
                      'function': {'name': 'read', 'arguments': '{}'},
                    },
                  ],
                },
              },
            ],
          }),
        );
        await incoming.response.close();
      };
      final result = await provider().complete(
        const LlmCompletionRequest(
          messages: [LlmMessage(role: 'user', content: 'Hello')],
          tools: [
            LlmToolDefinition(name: 'read', description: 'Read local data'),
          ],
        ),
      );
      expect(result.toolName, 'read');
      expect(result.toolArguments, isEmpty);
      expect(calls, 1);
    },
  );

  test(
    'offline makes zero network calls, even if credentials revoke availability',
    () async {
      await expectLater(
        provider(available: () => false).complete(request),
        throwsA(
          isA<InferenceFailure>().having(
            (e) => e.kind,
            'kind',
            InferenceFailureKind.offline,
          ),
        ),
      );
      expect(calls, 0);
      var online = true;
      final adapter = HttpLlmProvider(
        endpoint: Uri.parse('http://127.0.0.1:${server.port}'),
        model: 'test',
        codec: ChatCompletionCodec(),
        credentials: () async {
          online = false;
          return null;
        },
        available: () => online,
        client: client,
        local: true,
      );
      await expectLater(
        adapter.complete(request),
        throwsA(isA<InferenceFailure>()),
      );
      expect(calls, 0);
    },
  );

  test(
    'redirects, quota, bad JSON and undeclared tools are finite failures, never retried',
    () async {
      for (final status in [302, 429, 401, 503, 200]) {
        handler = (incoming) async {
          await incoming.drain<void>();
          incoming.response.statusCode = status;
          incoming.response.headers.set(
            HttpHeaders.locationHeader,
            'http://127.0.0.1:${server.port}/redirect',
          );
          incoming.response.write('Bearer test-secret alice@example.com');
          await incoming.response.close();
        };
        final before = calls;
        try {
          await provider().complete(request);
          fail('Expected failure');
        } on InferenceFailure catch (e) {
          expect(e.toString().contains('secret'), false);
          expect(e.toString().contains('alice'), false);
        }
        expect(calls, before + 1);
      }
      handler = (incoming) async {
        await incoming.drain<void>();
        incoming.response.write(
          jsonEncode({
            'choices': [
              {
                'message': {
                  'tool_calls': [
                    {
                      'function': {
                        'name': 'payment.execute',
                        'arguments': '{}',
                      },
                    },
                  ],
                },
              },
            ],
          }),
        );
        await incoming.response.close();
      };
      await expectLater(
        provider().complete(request),
        throwsA(isA<InferenceFailure>()),
      );
    },
  );

  test(
    'response byte budget and whole-operation deadline bound streaming peers',
    () async {
      handler = (incoming) async {
        await incoming.drain<void>();
        incoming.response.write('x' * 2048);
        await incoming.response.close();
      };
      await expectLater(
        provider().complete(request),
        throwsA(isA<InferenceFailure>()),
      );
      final release = Completer<void>();
      handler = (incoming) async {
        await incoming.drain<void>();
        await release.future;
        try {
          await incoming.response.close();
        } on Exception {
          /* client cancelled */
        }
      };
      await expectLater(
        provider(timeout: const Duration(milliseconds: 50)).complete(request),
        throwsA(
          isA<InferenceFailure>().having(
            (e) => e.kind,
            'kind',
            InferenceFailureKind.timeout,
          ),
        ),
      );
      release.complete();
    },
  );
}
