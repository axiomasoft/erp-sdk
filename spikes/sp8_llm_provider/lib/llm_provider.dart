import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:uuid/uuid.dart';

/// One text chat message.
final class LLMMessage {
  /// Creates a role/content pair.
  const LLMMessage(this.role, this.content);

  /// Chat role such as user or system.
  final String role;

  /// Text body.
  final String content;

  /// Converts the message to either provider's chat request shape.
  Map<String, String> toJson() => {'role': role, 'content': content};
}

/// Provider-neutral text result.
final class LLMResponse {
  /// Creates a normalized completion.
  const LLMResponse({
    required this.text,
    required this.model,
    this.finishReason,
  });

  /// Generated text.
  final String text;

  /// Model reported by the provider.
  final String model;

  /// Provider finish reason, if supplied.
  final String? finishReason;
}

/// Stable error categories at the provider boundary.
enum LLMErrorCode {
  /// Credentials rejected.
  unauthorized,

  /// Provider rate limit reached.
  rateLimited,

  /// Other non-success HTTP response.
  providerFailure,

  /// Successful HTTP response with an invalid shape.
  malformedResponse,
}

/// Provider-neutral exception without leaking response bodies or credentials.
final class LLMException implements Exception {
  /// Creates a normalized failure.
  const LLMException(this.code, this.statusCode);

  /// Failure category.
  final LLMErrorCode code;

  /// HTTP status, when known.
  final int? statusCode;
}

/// Injectable provider capability.
// The one-method interface is intentional: it is the provider swap seam.
// ignore: one_member_abstracts
abstract interface class LLMProvider {
  /// Completes a text conversation.
  Future<LLMResponse> complete(List<LLMMessage> messages);
}

Map<String, dynamic> _checkedJson(http.Response response) {
  if (response.statusCode != 200) {
    final code = switch (response.statusCode) {
      401 || 403 => LLMErrorCode.unauthorized,
      429 => LLMErrorCode.rateLimited,
      _ => LLMErrorCode.providerFailure,
    };
    throw LLMException(code, response.statusCode);
  }
  try {
    final value = jsonDecode(utf8.decode(response.bodyBytes));
    if (value is Map<String, dynamic>) return value;
  } on FormatException {
    // The provider returned non-JSON despite HTTP 200.
  }
  throw const LLMException(LLMErrorCode.malformedResponse, 200);
}

LLMResponse _completion(Map<String, dynamic> body) {
  try {
    final choices = body['choices'] as List<dynamic>;
    final first = choices.first as Map<String, dynamic>;
    final message = first['message'] as Map<String, dynamic>;
    final text = message['content'] as String;
    final model = body['model'] as String;
    if (text.isEmpty || model.isEmpty) throw const FormatException('empty');
    return LLMResponse(
      text: text,
      model: model,
      finishReason: first['finish_reason'] as String?,
    );
  } on Object {
    throw const LLMException(LLMErrorCode.malformedResponse, 200);
  }
}

/// GigaChat v1 chat adapter with OAuth token acquisition.
final class GigaChatProvider implements LLMProvider {
  /// Creates an adapter; [authorizationKey] is the Basic credential payload.
  GigaChatProvider({
    required this.client,
    required this.authorizationKey,
    required this.scope,
    required this.model,
    String Function()? requestId,
  }) : requestId = requestId ?? const Uuid().v4;

  /// Creates an adapter from runtime environment secrets.
  factory GigaChatProvider.fromEnvironment(http.Client client) =>
      GigaChatProvider(
        client: client,
        authorizationKey: Platform.environment['GIGACHAT_AUTH_KEY'] ?? '',
        scope: Platform.environment['GIGACHAT_SCOPE'] ?? '',
        model: Platform.environment['GIGACHAT_MODEL'] ?? '',
      );

  /// HTTP transport supplied by the caller.
  final http.Client client;

  /// GigaChat Basic authorization key.
  final String authorizationKey;

  /// OAuth scope for the account tier.
  final String scope;

  /// Requested model.
  final String model;

  /// Generates a request identifier.
  final String Function() requestId;

  @override
  Future<LLMResponse> complete(List<LLMMessage> messages) async {
    if (authorizationKey.isEmpty || scope.isEmpty || model.isEmpty) {
      throw ArgumentError('GigaChat credentials, scope and model required');
    }
    final auth = _checkedJson(
      await client.post(
        Uri.parse('https://ngw.devices.sberbank.ru:9443/api/v2/oauth'),
        headers: {
          'Authorization': 'Basic $authorizationKey',
          'Accept': 'application/json',
          'Content-Type': 'application/x-www-form-urlencoded',
          'RqUID': requestId(),
        },
        body: {'scope': scope},
      ),
    );
    final token = auth['access_token'];
    if (token is! String || token.isEmpty) {
      throw const LLMException(LLMErrorCode.malformedResponse, 200);
    }
    final response = await client.post(
      Uri.parse('https://api.giga.chat/v1/chat/completions'),
      headers: {
        'Authorization': 'Bearer $token',
        'Content-Type': 'application/json',
      },
      body: jsonEncode({
        'model': model,
        'messages': messages.map((message) => message.toJson()).toList(),
        'stream': false,
      }),
    );
    return _completion(_checkedJson(response));
  }
}

/// Yandex AI Studio OpenAI-compatible chat adapter.
final class YandexGptProvider implements LLMProvider {
  /// Creates an adapter with a folder-bound API key and model URI.
  const YandexGptProvider({
    required this.client,
    required this.apiKey,
    required this.folderId,
    required this.modelUri,
  });

  /// Creates an adapter from runtime environment secrets.
  factory YandexGptProvider.fromEnvironment(http.Client client) =>
      YandexGptProvider(
        client: client,
        apiKey: Platform.environment['YANDEX_API_KEY'] ?? '',
        folderId: Platform.environment['YANDEX_FOLDER_ID'] ?? '',
        modelUri: Platform.environment['YANDEX_MODEL_URI'] ?? '',
      );

  /// HTTP transport supplied by the caller.
  final http.Client client;

  /// AI Studio API key.
  final String apiKey;

  /// Project folder.
  final String folderId;

  /// Model URI, e.g. a folder-bound yandexgpt variant.
  final String modelUri;

  @override
  Future<LLMResponse> complete(List<LLMMessage> messages) async {
    if (apiKey.isEmpty || folderId.isEmpty || modelUri.isEmpty) {
      throw ArgumentError('Yandex API key, folder and model URI required');
    }
    final response = await client.post(
      Uri.parse('https://ai.api.cloud.yandex.net/v1/chat/completions'),
      headers: {
        'Authorization': 'Api-Key $apiKey',
        'OpenAI-Project': folderId,
        'Content-Type': 'application/json',
      },
      body: jsonEncode({
        'model': modelUri,
        'messages': messages.map((message) => message.toJson()).toList(),
        'stream': false,
      }),
    );
    return _completion(_checkedJson(response));
  }
}
