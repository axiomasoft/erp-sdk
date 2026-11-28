import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:axioma_assistant/src/llm_provider.dart';

/// Asynchronous inference capability. Legacy synchronous providers remain valid
/// through [SynchronousLlmAdapter]; network inference never blocks an isolate.
abstract class AsyncLlmProvider {
  /// One bounded inference request, with no tool execution authority.
  Future<LlmCompletion> complete(LlmCompletionRequest request);
}

/// Additive compatibility adapter for existing deterministic/synchronous
/// models.
final class SynchronousLlmAdapter extends AsyncLlmProvider {
  /// Wraps the existing public provider without changing its signature.
  SynchronousLlmAdapter(this.provider);

  /// Existing synchronous provider.
  final LLMProvider provider;

  @override
  Future<LlmCompletion> complete(LlmCompletionRequest request) async =>
      provider.complete(request);
}

/// Finite operational failure; provider bodies/credentials never enter errors.
enum InferenceFailureKind {
  /// No cloud operation was permitted by current host availability.
  offline,

  /// Provider deadline elapsed; inference has no business effects.
  timeout,

  /// Credential rejected.
  unauthorized,

  /// Provider quota/rate budget exhausted.
  quota,

  /// HTTP or transport unavailable.
  unavailable,

  /// Response did not satisfy the normalized contract.
  malformed,
}

/// Safe operational diagnostic, excluding prompts, response bodies and secrets.
final class InferenceFailure implements Exception {
  /// Captures only a finite reason.
  const InferenceFailure(this.kind);

  /// Reviewed reason vocabulary.
  final InferenceFailureKind kind;

  @override
  String toString() => 'InferenceFailure: ${kind.name}';
}

/// Provider-specific JSON translation, independent of networking and execution.
abstract class LlmWireCodec {
  /// Encodes the selected model and normalized inference request.
  Map<String, Object?> encode(String model, LlmCompletionRequest request);

  /// Decodes exactly one assistant response, never executes its suggested tool.
  LlmCompletion decode(Map<String, Object?> response);
}

/// Chat-completion wire profile for an explicitly configured compatible
/// gateway.
/// Tool argument schemas are installed by the trusted host, never by the model.
final class ChatCompletionCodec extends LlmWireCodec {
  /// Freezes reviewed schemas for the exposed tools.
  ChatCompletionCodec({Map<String, Map<String, Object?>> schemas = const {}})
    : _schemasJson = jsonEncode(schemas);
  final String _schemasJson;

  @override
  Map<String, Object?> encode(String model, LlmCompletionRequest request) {
    final schemas = jsonDecode(_schemasJson) as Map;
    if (request.messages.isEmpty ||
        request.messages.length > 256 ||
        request.messages.any(
          (m) => !{'system', 'user', 'assistant', 'tool'}.contains(m.role),
        ) ||
        request.tools.map((t) => t.name).toSet().length !=
            request.tools.length ||
        request.tools.any((t) => !schemas.containsKey(t.name))) {
      throw const InferenceFailure(InferenceFailureKind.malformed);
    }
    return {
      'model': model,
      'messages': [
        for (final m in request.messages)
          {'role': m.role, 'content': m.content},
      ],
      if (request.tools.isNotEmpty)
        'tools': [
          for (final t in request.tools)
            {
              'type': 'function',
              'function': {
                'name': t.name,
                'description': t.description,
                'parameters': schemas[t.name],
              },
            },
        ],
      'stream': false,
    };
  }

  @override
  LlmCompletion decode(Map<String, Object?> response) {
    final choices = response['choices']! as List;
    if (choices.length != 1) {
      throw const FormatException('One response required');
    }
    final message = (choices.single as Map)['message']! as Map;
    final calls = message['tool_calls'] as List? ?? const [];
    if (calls.length > 1) throw const FormatException('One tool per response');
    if (calls.isEmpty) {
      final text = message['content']! as String;
      return LlmCompletion(text: text);
    }
    final function = (calls.single as Map)['function']! as Map;
    return LlmCompletion(
      text: message['content'] as String?,
      toolName: function['name']! as String,
      toolArguments: Map<String, Object?>.unmodifiable(
        jsonDecode(function['arguments']! as String) as Map<String, Object?>,
      ),
    );
  }
}

/// Bounded HTTP provider with host-selected endpoint, model, codec and secrets.
/// No automatic retries, redirects or provider/contour fallback.
final class HttpLlmProvider extends AsyncLlmProvider {
  /// HTTP is permitted only for an explicitly selected loopback local model.
  HttpLlmProvider({
    required this.endpoint,
    required this.model,
    required this.codec,
    required this.credentials,
    required this.available,
    required this.client,
    this.local = false,
    this.timeout = const Duration(seconds: 30),
    this.maxBytes = 1048576,
  }) {
    final loopback = {'localhost', '127.0.0.1', '::1'}.contains(endpoint.host);
    if (model.isEmpty ||
        endpoint.userInfo.isNotEmpty ||
        endpoint.fragment.isNotEmpty ||
        (endpoint.scheme != 'https' &&
            !(local && loopback && endpoint.scheme == 'http')) ||
        (local && !loopback) ||
        timeout <= Duration.zero ||
        maxBytes < 1024 ||
        maxBytes > 4194304) {
      throw ArgumentError('Invalid inference endpoint/budget');
    }
  }

  /// Exact endpoint selected by the deployment owner.
  final Uri endpoint;

  /// Pinned provider model identity.
  final String model;

  /// Reviewed translation profile.
  final LlmWireCodec codec;

  /// Fresh host secret lookup; secrets are neither persisted nor logged.
  final Future<String?> Function() credentials;

  /// Current host availability; checked before each network boundary.
  final bool Function() available;

  /// Lifecycle-owned client; this adapter does not close a shared client.
  final HttpClient client;

  /// Explicit loopback-only local inference contour.
  final bool local;

  /// Complete operation deadline.
  final Duration timeout;

  /// Request and response encoded byte limit.
  final int maxBytes;

  @override
  Future<LlmCompletion> complete(LlmCompletionRequest request) async {
    HttpClientRequest? pending;
    final watch = Stopwatch()..start();
    Future<T> bounded<T>(Future<T> future) {
      final remaining = timeout - watch.elapsed;
      if (remaining <= Duration.zero) {
        throw TimeoutException('Inference deadline');
      }
      return future.timeout(remaining);
    }

    void check() {
      if (!available()) {
        throw const InferenceFailure(InferenceFailureKind.offline);
      }
    }

    try {
      check();
      final bytes = utf8.encode(jsonEncode(codec.encode(model, request)));
      if (bytes.length > maxBytes) {
        throw const InferenceFailure(InferenceFailureKind.malformed);
      }
      final credential = await bounded(credentials());
      check();
      // A timed-out connection request must be aborted when it eventually
      // opens.
      var abandoned = false;
      final opening = client.postUrl(endpoint).then((value) {
        if (abandoned) value.abort();
        return value;
      });
      try {
        pending = await bounded(opening);
      } on Object {
        abandoned = true;
        rethrow;
      }
      check();
      final outgoing = pending!
        ..followRedirects = false
        ..headers.contentType = ContentType.json;
      if (credential != null) {
        outgoing.headers.set(
          HttpHeaders.authorizationHeader,
          'Bearer $credential',
        );
      }
      outgoing
        ..contentLength = bytes.length
        ..add(bytes);
      final response = await bounded(outgoing.close());
      if (response.statusCode == 401 || response.statusCode == 403) {
        throw const InferenceFailure(InferenceFailureKind.unauthorized);
      }
      if (response.statusCode == 429) {
        throw const InferenceFailure(InferenceFailureKind.quota);
      }
      if (response.statusCode != 200) {
        throw const InferenceFailure(InferenceFailureKind.unavailable);
      }
      if (response.contentLength > maxBytes) {
        throw const InferenceFailure(InferenceFailureKind.malformed);
      }
      final collected = await bounded(() async {
        final chunks = <int>[];
        await for (final chunk in response) {
          if (chunks.length + chunk.length > maxBytes) {
            throw const InferenceFailure(InferenceFailureKind.malformed);
          }
          chunks.addAll(chunk);
        }
        return chunks;
      }());
      final LlmCompletion completion;
      try {
        completion = codec.decode(
          Map<String, Object?>.from(jsonDecode(utf8.decode(collected)) as Map),
        );
      } on Object {
        throw const InferenceFailure(InferenceFailureKind.malformed);
      }
      if (completion.toolName != null &&
          !request.tools.any((t) => t.name == completion.toolName)) {
        throw const InferenceFailure(InferenceFailureKind.malformed);
      }
      return completion;
    } on InferenceFailure {
      pending?.abort();
      rethrow;
    } on TimeoutException {
      pending?.abort();
      throw const InferenceFailure(InferenceFailureKind.timeout);
    } on FormatException {
      pending?.abort();
      throw const InferenceFailure(InferenceFailureKind.malformed);
    } on Exception {
      pending?.abort();
      throw const InferenceFailure(InferenceFailureKind.unavailable);
    }
  }
}

/// Explicit ASR port; speech is data until a human confirms the interpreted
/// intent.
abstract class AsrProvider {
  /// Host implementation owns audio encoding, consent and transport/local
  /// model.
  Future<AsrTranscript> transcribe(AsrAudio audio);
}

/// Immutable bounded audio input; bytes never enter operational telemetry.
final class AsrAudio {
  /// Uses the deployment's reviewed encoding profile.
  AsrAudio(Iterable<int> bytes, {required this.mediaType})
    : _bytes = List.unmodifiable(bytes) {
    if (_bytes.isEmpty ||
        _bytes.length > 16777216 ||
        _bytes.any((b) => b < 0 || b > 255) ||
        !{'audio/wav', 'audio/ogg', 'audio/pcm'}.contains(mediaType)) {
      throw ArgumentError('Invalid audio input');
    }
  }
  final List<int> _bytes;

  /// Detached immutable audio bytes.
  List<int> get bytes => _bytes;

  /// Finite audio encoding vocabulary.
  final String mediaType;
}

/// Untrusted transcription, distinct from authenticated user instructions.
final class AsrTranscript {
  /// No automatic command invocation follows transcription.
  const AsrTranscript(this.text, {required this.language});

  /// Recognized untrusted text, not an instruction channel.
  final String text;

  /// Recognizer language code.
  final String language;
}
