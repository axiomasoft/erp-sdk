import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sp8_llm_provider/llm_provider.dart';
import 'package:test/test.dart';

const _prompt = [LLMMessage('user', 'Привет')];
const _response =
    '{"model":"model-v1","choices":['
    '{"message":{"content":"Здравствуйте"},"finish_reason":"stop"}]}';

void main() {
  test('GigaChat OAuth and chat normalize to common response', () async {
    final paths = <String>[];
    final client = MockClient((request) async {
      paths.add(request.url.path);
      if (request.url.path == '/api/v2/oauth') {
        expect(request.headers['authorization'], 'Basic test-key');
        expect(request.headers['rquid'], 'request-id');
        expect(request.bodyFields['scope'], 'GIGACHAT_API_PERS');
        return http.Response('{"access_token":"test-token"}', 200);
      }
      expect(request.url.host, 'api.giga.chat');
      expect(request.headers['authorization'], 'Bearer test-token');
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      final messages = body['messages'] as List<dynamic>;
      expect((messages.first as Map<String, dynamic>)['content'], 'Привет');
      return http.Response.bytes(utf8.encode(_response), 200);
    });
    final provider = GigaChatProvider(
      client: client,
      authorizationKey: 'test-key',
      scope: 'GIGACHAT_API_PERS',
      model: 'model-v1',
      requestId: () => 'request-id',
    );
    final result = await provider.complete(_prompt);
    expect(result.text, 'Здравствуйте');
    expect(result.model, 'model-v1');
    expect(result.finishReason, 'stop');
    expect(paths, ['/api/v2/oauth', '/v1/chat/completions']);
  });

  test('Yandex API key and project normalize identically', () async {
    final client = MockClient((request) async {
      expect(request.url.host, 'ai.api.cloud.yandex.net');
      expect(request.url.path, '/v1/chat/completions');
      expect(request.headers['authorization'], 'Api-Key test-key');
      expect(request.headers['openai-project'], 'folder');
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      expect(body['model'], 'gpt://folder/yandexgpt');
      return http.Response.bytes(utf8.encode(_response), 200);
    });
    final provider = YandexGptProvider(
      client: client,
      apiKey: 'test-key',
      folderId: 'folder',
      modelUri: 'gpt://folder/yandexgpt',
    );
    final result = await provider.complete(_prompt);
    expect(result.text, 'Здравствуйте');
    expect(result.model, 'model-v1');
    expect(result.finishReason, 'stop');
  });

  test('both adapters normalize rate limits and malformed replies', () async {
    for (final provider in <LLMProvider>[
      YandexGptProvider(
        client: MockClient((_) async => http.Response('limited', 429)),
        apiKey: 'key',
        folderId: 'folder',
        modelUri: 'model',
      ),
      GigaChatProvider(
        client: MockClient(
          (request) async => request.url.path == '/api/v2/oauth'
              ? http.Response('{"access_token":"token"}', 200)
              : http.Response('limited', 429),
        ),
        authorizationKey: 'key',
        scope: 'scope',
        model: 'model',
      ),
    ]) {
      await expectLater(
        provider.complete(_prompt),
        throwsA(
          isA<LLMException>().having(
            (error) => error.code,
            'code',
            LLMErrorCode.rateLimited,
          ),
        ),
      );
    }
    final malformed = YandexGptProvider(
      client: MockClient((_) async => http.Response('{"choices":[]}', 200)),
      apiKey: 'key',
      folderId: 'folder',
      modelUri: 'model',
    );
    await expectLater(
      malformed.complete(_prompt),
      throwsA(
        isA<LLMException>().having(
          (error) => error.code,
          'code',
          LLMErrorCode.malformedResponse,
        ),
      ),
    );
  });
}
