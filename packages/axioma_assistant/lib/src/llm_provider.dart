/// Normalized LLM surface (axioma_assistant §C). Provider-specific clients stay
/// outside.
abstract class LLMProvider {
  LlmCompletion complete(LlmCompletionRequest request);
}

final class LlmMessage {
  const LlmMessage({required this.role, required this.content});

  final String role;
  final String content;
}

final class LlmToolDefinition {
  const LlmToolDefinition({required this.name, required this.description});

  final String name;
  final String description;
}

final class LlmCompletionRequest {
  const LlmCompletionRequest({
    required this.messages,
    this.tools = const [],
  });

  final List<LlmMessage> messages;
  final List<LlmToolDefinition> tools;
}

final class LlmCompletion {
  const LlmCompletion({this.text, this.toolName, this.toolArguments});

  final String? text;
  final String? toolName;
  final Map<String, Object?>? toolArguments;
}

/// Budget / quota failures from the contour facade (ADR-012).
final class LlmQuotaExceeded implements Exception {
  LlmQuotaExceeded(this.message);

  final String message;

  @override
  String toString() => 'LlmQuotaExceeded: $message';
}
