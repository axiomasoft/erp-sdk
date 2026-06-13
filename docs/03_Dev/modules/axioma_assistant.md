---
type: module-spec
project: AxiomaErpSdk
module: axioma_assistant
layer: AI
deps: [axioma_core, axioma_mcp, axioma_events]
created: 2026-06-13
updated: 2026-06-13
---

# axioma_assistant

**Ответственность:** клиентская сторона AI-помощника — приём команды пользователя (текст или голос), распознавание речи, обращение к LLM, разбор намерения и маршрутизация в MCP-tool. Дополняет [[axioma_mcp]] (серверная сторона: реестр tools, tier, аудит). Решение и провайдеры — [[ADR-012 AI Interaction and Provider Strategy]].

> **Инвариант:** любой ввод (текст ИЛИ голос) → единый pipeline → намерение → вызов MCP-tool под tier-политикой. Провайдеры ASR и LLM — подключаемые, не вшитые.

> **Статус реализации:** контракты (интерфейсы) — Этап 1; реализации провайдеров (YandexSpeechKit, GigaChat/YandexGPT) и pipeline — Этап 2 (M2.4, обкатка на [[AiResto]]).

## A. InputChannel

```dart
enum InputKind { text, voice }

class AssistantRequest {
  final InputKind kind;
  final String? text;          // для text — сразу; для voice — после ASR
  final Stream<List<int>>? audio;  // PCM-поток для voice
  const AssistantRequest.text(this.text) : kind = InputKind.text, audio = null;
  const AssistantRequest.voice(this.audio) : kind = InputKind.voice, text = null;
}
```

Любой канал нормализуется в текстовый запрос до передачи в `LLMProvider`.

## B. SpeechProvider (ASR)

```dart
abstract class SpeechProvider {
  Stream<String> recognize(Stream<List<int>> audio);  // потоковое распознавание
}
```

Реализация Этапа 2: `YandexSpeechKitProvider` (gRPC streaming `Recognizer/RecognizeStreaming`, STT v3). TTS (голос-ответ) — точка расширения, Этап 4.

## C. LLMProvider

```dart
abstract class LLMProvider {
  Future<LlmResponse> complete(
    List<LlmMessage> messages,
    List<ToolDefinition> tools,   // из axioma_mcp ToolRegistry, отфильтрованы по правам
  );
}

class LlmResponse {
  final String? text;
  final ToolCall? toolCall;     // нормализованный вызов: name + args
}
```

Нормализует протоколы провайдеров к единому контракту (OpenAI-подобный tools):
- `GigaChatProvider` — `functions` + `function_call:"auto"` → `function_call{name, arguments}`
- `YandexGptProvider` — `tools` → `toolCallList`

Смена провайдера = замена реализации; ядро и продукты не трогаются.

## D. IntentRouter

```dart
abstract class IntentRouter {
  Future<ToolResult> route(ToolCall call, AxiomaContext ctx);
}
```

Передаёт нормализованный `ToolCall` в [[axioma_mcp]] (`AxiomaMcpServer` → валидация схемы → права → tier → исполнение). Собственный intent-классификатор (без LLM) — точка расширения/fallback, не обязателен (function-calling подтверждён у GigaChat/YandexGPT).

## E. AssistantOrchestrator

```dart
class AssistantOrchestrator {
  AssistantOrchestrator({
    required this.llm,
    required this.intentRouter,
    this.speech,                 // null для text-only
  });
  Future<AssistantReply> handle(AssistantRequest req, AxiomaContext ctx);
}
```

Pipeline: `req → (SpeechProvider если voice) → текст → LLMProvider.complete(tools) → ToolCall → IntentRouter.route → ToolResult → ответ`.

## F. Правила

- Провайдеры (ASR, LLM) внедряются через конфигурацию продукта, не хардкодятся.
- Все вызовы tools проходят tier-политику и аудит [[axioma_mcp]] — assistant не обходит контроль прав.
- Runtime-LLM — российский ([[ADR-012 AI Interaction and Provider Strategy]]); Anthropic — только инструмент разработки.
- Контракты версионируются вместе с SDK; смена сигнатуры интерфейса = breaking change.

## Используют

[[AiResto]] (голосовой/текстовый помощник официанта и менеджера), [[AiFina]] (текстовый помощник собственника). Реализации провайдеров — Этап 2.
