---
type: rag-finding
plan: ERP-IMPL
cluster: SP-1 MCP-сервер на Dart (P2.1)
verified: 2026-07-12
sources:
  - https://pub.dev/api/packages/mcp_dart
  - https://pub.dev/api/packages/dart_mcp
  - https://pub.dev/packages/mcp_dart
  - https://pub.dev/packages/dart_mcp
  - https://github.com/leehack/mcp_dart/blob/main/doc/getting-started.md (context7 /leehack/mcp_dart)
  - https://github.com/leehack/mcp_dart/blob/main/doc/quick-reference.md (context7)
  - https://github.com/leehack/mcp_dart/blob/main/doc/migration-cookbooks.md (context7)
  - https://pub.dev/documentation/dart_mcp/latest/server/ToolsSupport-mixin.html (context7 /websites/pub_dev_dart_mcp)
  - https://pub.dev/documentation/dart_mcp/latest/server/ObjectSchema-extension-type.html (context7)
  - https://github.com/dart-lang/ai/blob/main/pkgs/dart_mcp/example/tools_server.dart (verbatim)
  - perplexity-web LIVE 2026-07-12 (2 запроса: dart MCP server example; MCP protocol minimal requirements)
---

# RAG-P2 — SP-1: MCP-сервер на Dart (mcp_dart vs dart_mcp, API-форма)

## 1. Вердикты

| Факт | Вердикт | Источник | Дата |
|:---|:---|:---|:---|
| `mcp_dart` (leehack.com, MIT) latest stable = **2.2.2**; версия **2.2.0 СУЩЕСТВУЕТ** | ✅ детерминированно (pub.dev API) | pub.dev/api/packages/mcp_dart | 2026-07-12 |
| **0.6.1 — СТАРАЯ версия mcp_dart** (в истории версий: …0.6.1→…→2.0.0→2.2.2), а не latest. Прошлый RAG (P1-stack-lockfile-rag.md 🔴) принял старую версию за актуальную — **OQ-1 снят: Lockfile-пин 2.2.0 валиден** | ✅ детерминированно | pub.dev/api (список versions) | 2026-07-12 |
| `mcp_dart` 2.2.2 опубликован 2026-06-26; ветка 2.3.0-dev.1 в pre-release | ✅ | pub.dev/api | 2026-07-12 |
| `dart_mcp` — **другой пакет**, официальный от Dart team (publisher labs.dart.dev), latest **0.5.2** (2026-06-29), BSD-3-Clause, **experimental** | ✅ | pub.dev/packages/dart_mcp + api | 2026-07-12 |
| «Официальный пакет = dart_mcp» — верно (labs.dart.dev, репо dart-lang/ai), но он experimental 0.x; канон стоит на community `mcp_dart` 2.2 — оба реальны, конфликта имён/версий нет | ✅ | pub.dev, github.com/dart-lang/ai | 2026-07-12 |
| API mcp_dart 2.2: `McpServer(Implementation(...), options: McpServerOptions(capabilities: ...))` + `server.registerTool(name, description:, inputSchema: JsonSchema.object(...), callback:)` + `server.connect(StdioServerTransport())` | ✅ (context7, офиц. доки repo) | leehack/mcp_dart doc/getting-started.md | 2026-07-12 |
| API dart_mcp 0.5: `class X extends MCPServer with ToolsSupport` + `super.fromStreamChannel(implementation: ...)` + `registerTool(Tool(...), impl, {validateArguments: true})` + `stdioChannel(input: io.stdin, output: io.stdout)` из `package:dart_mcp/stdio.dart` | ✅ (вербатим офиц. пример) | dart-lang/ai example/tools_server.dart | 2026-07-12 |
| dart_mcp `registerTool` **сам валидирует** arguments по inputSchema (validateArguments=true по умолч.) и возвращает `CallToolResult(isError: true)` при нарушении; кидает `StateError` на дубликат имени | ✅ (исходник) | pub.dev/documentation/dart_mcp .../registerTool.html | 2026-07-12 |
| Минимум MCP-сервера: JSON-RPC 2.0, handshake `initialize` (клиент шлёт `protocolVersion`, сервер отвечает совместимой) → `notifications/initialized` → только потом `tools/list` / `tools/call`; capabilities обязаны отражать реализованное (`tools: {listChanged: bool}`) | ✅ (кросс-подтверждено PPLX + поведение обоих SDK) | perplexity 2026-07-12; spec.modelcontextprotocol.io | 2026-07-12 |
| `inputSchema` = стандартный JSON Schema: `type: object` + `properties` + `required` (+ `additionalProperties: false` рекомендовано) | ✅ | perplexity + оба SDK API | 2026-07-12 |
| dart_mcp поддерживает несколько версий протокола (2024-11-05 … 2025-11-x), негоциация внутри `initialize` автоматическая | ✅ (пакет декларирует), точная верхняя граница — [UNVERIFIED] | pub.dev/packages/dart_mcp | 2026-07-12 |
| Актуальная стабильная ревизия MCP-спеки = 2025-11-25; «stateless RC 2026-07-28» на подходе | ⚠ [UNVERIFIED] — источники PPLX низкоавторитетные (mcp.academy, stacktr.ee); для SP-1 не несущее: SDK прячет негоциацию | perplexity | 2026-07-12 |
| mcp_dart имеет CLI-инспектор: `mcp_dart_cli` → `mcp_dart inspect --tool <name> --json-args '{...}'` — тест без клиента | ✅ | pub.dev/packages/mcp_dart | 2026-07-12 |

## 2. Cookbook для исполнителя (P2.1, sonnet — копировать, не изобретать)

### 2.1 pubspec спайка `spikes/sp1_mcp_dart/`

```yaml
name: sp1_mcp_dart
environment:
  sdk: ^3.0.0        # реальный constraint пакета; в монорепо — Dart из Stack Lockfile
dependencies:
  mcp_dart: ^2.2.0   # latest 2.2.2; пин-политика — по P1.2 (Stack Lockfile 00 §6)
```

### 2.2 Минимальный сервер mcp_dart 2.2 (канон-API для axioma_mcp)

Источник: `leehack/mcp_dart doc/getting-started.md` (адаптация: 1 tool, stdio):

```dart
import 'package:mcp_dart/mcp_dart.dart';

void main() async {
  final server = McpServer(
    Implementation(name: 'axioma-sp1', version: '0.1.0'),
    options: McpServerOptions(
      capabilities: ServerCapabilities(
        tools: ServerCapabilitiesTools(),
      ),
    ),
  );

  server.registerTool(
    'axioma_ping',                          // MCP-safe имя: [a-z0-9_-], без пробелов
    description: 'Tier-0 ping: echoes payload back',
    inputSchema: JsonSchema.object(
      properties: {
        'echo': JsonSchema.string(description: 'String to echo back'),
      },
      required: ['echo'],
    ),
    callback: (args, extra) async {
      final echo = args['echo'] as String;
      return CallToolResult(
        content: [TextContent(text: 'pong: $echo')],
      );
    },
  );

  await server.connect(StdioServerTransport()); // держит event loop, ждёт stdin
}
```

Сигнатура регистрации (quick-reference.md): `registerTool(name, {description, inputSchema, callback(args, extra) async => CallToolResult})`. Ресурсы/промпты аналогично: `registerResource(...)`, `registerPrompt(...)` — SP-1 не нужны.

### 2.3 Подводные камни (проверено по докам/примерам)

1. **stdout = канал протокола.** Никаких `print()` в stdio-сервере — ломает JSON-RPC framing. Логи ТОЛЬКО в `io.stderr.writeln(...)` (так делает офиц. пример dart-lang). Пример в getting-started с `print('Starting...')` до connect — не копировать.
2. **Framing stdio в MCP = newline-delimited JSON** (по строке на сообщение), НЕ LSP-style `Content-Length` заголовки.
3. **Схема аргументов — только typed-конструктор** `JsonSchema.object(...)`; migration-cookbooks явно предупреждает: не подсовывать сырой `Map<String, dynamic>`.
4. В доках mcp_dart встречаются **две формы** обёртки схемы: `inputSchema: JsonSchema.object(...)` (getting-started, quick-reference) и `inputSchema: ToolInputSchema(properties: ...)` (llms.txt). Брать первую; если компилятор 2.2.2 не примет — вторая. Обе из офиц. доков репо.
5. Две формы результата: `CallToolResult(content: [...])` и `CallToolResult.fromContent([...])` — обе в доках, эквивалентны.
6. Ошибка инструмента — не exception наружу, а `CallToolResult(content:[TextContent(text: msg)], isError: true)` (протокольный способ; exception SDK тоже завернёт, но isError — контролируемо).
7. Имена tool: MCP-safe (`[a-z0-9_-]`), иначе часть хостов молча отфильтрует.
8. Handshake `initialize`/`initialized` и негоциация `protocolVersion` — **внутри McpServer**, руками JSON-RPC не писать.

### 2.4 Тест без клиента — три уровня

**(а) Сырой stdio-harness (bash, нулевые зависимости)** — годится в CI спайка:

```bash
(
  printf '%s\n' '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"harness","version":"0.0.1"}}}'
  printf '%s\n' '{"jsonrpc":"2.0","method":"notifications/initialized"}'
  printf '%s\n' '{"jsonrpc":"2.0","id":2,"method":"tools/list"}'
  printf '%s\n' '{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"axioma_ping","arguments":{"echo":"hi"}}}'
  sleep 2
) | dart run bin/server.dart
```

Ожидаемо: ответ на id=1 содержит `result.protocolVersion` + `capabilities.tools`; id=2 — список с `axioma_ping` и его `inputSchema`; id=3 — `content:[{type:"text",text:"pong: hi"}]`. Негативный кейс: `arguments:{}` (без `echo`) → JSON-RPC error или `isError:true` — это и есть проверка argsSchema-валидации для критерия SP-1.

**(б) CLI-инспектор mcp_dart** (то же семейство пакетов):

```bash
dart pub global activate mcp_dart_cli
mcp_dart inspect                                          # capabilities + tools list
mcp_dart inspect --tool axioma_ping --json-args '{"echo":"hi"}'
```

**(в) MCP Inspector (референс-клиент Anthropic)** — [known-practice, сверить флаги на месте]:
`npx @modelcontextprotocol/inspector dart run bin/server.dart`.

Для «вызов из клиента» (критерий P2.1) хватает (а) или (б); (в) — бонус-скриншот в mini-report.

### 2.5 Маппинг на дизайн axioma_mcp (ToolRegistry: name+tier+permission+argsSchema — иначе ошибка загрузки)

mcp_dart сам НЕ требует inputSchema и не знает tier/permission → обязательность обеспечивает наш слой. Паттерн: required-поля в конструкторе (отсутствие = compile error) + рантайм-гейт при load:

```dart
enum ToolTier { tier0, tier1, tier2 }
enum ToolPermission { read, write, privileged }

typedef AxiomaToolHandler = Future<CallToolResult> Function(
    Map<String, dynamic> args, dynamic extra);

class AxiomaToolDef {
  final String name;
  final ToolTier tier;                 // все 4 — required: нет поля = не компилируется
  final ToolPermission permission;
  final JsonSchema argsSchema;
  final String description;
  final AxiomaToolHandler handler;
  const AxiomaToolDef({
    required this.name,
    required this.tier,
    required this.permission,
    required this.argsSchema,
    required this.description,
    required this.handler,
  });
}

class ToolLoadError extends Error {
  final String message;
  ToolLoadError(this.message);
  @override
  String toString() => 'ToolLoadError: $message';
}

class ToolRegistry {
  final _names = <String>{};

  /// Fail-fast загрузка: невалидный def валит сервер ДО connect (§2.4 канона).
  void load(McpServer server, Iterable<AxiomaToolDef> defs) {
    for (final d in defs) {
      if (d.name.isEmpty || !RegExp(r'^[a-z0-9_-]+$').hasMatch(d.name)) {
        throw ToolLoadError('tool name "${d.name}" is not MCP-safe');
      }
      if (!_names.add(d.name)) {
        throw ToolLoadError('duplicate tool "${d.name}"');
      }
      server.registerTool(
        d.name,
        description: d.description,   // tier/permission можно дублировать в текст description
        inputSchema: d.argsSchema,
        callback: (args, extra) async {
          // permission-гейт ЗДЕСЬ (PDP-вызов появится в эпике MCP, IT-6;
          // в SP-1 — заглушка-проверка что permission прокинут)
          return d.handler(args, extra);
        },
      );
    }
  }
}
```

Для SP-1 достаточно: 1 `AxiomaToolDef` (tier0/read) + негативный юнит: def-дубликат имени → `ToolLoadError`. Валидацию args по argsSchema на вызове даёт сам протокольный слой/схема (проверить harness-ом из 2.4а — негативный кейс). Тир/permission протоколу MCP неизвестны — это метаданные нашего реестра; в MCP-выдачу они попадают только описанием (или позже annotations, см. §4).

### 2.6 Альтернатива: официальный dart_mcp 0.5.2 (для сведения, НЕ для SP-1)

Форма API принципиально другая (mixin-style), вербатим из офиц. примера dart-lang/ai:

```dart
import 'dart:io' as io;
import 'package:dart_mcp/server.dart';
import 'package:dart_mcp/stdio.dart';

void main() {
  MyServer(stdioChannel(input: io.stdin, output: io.stdout));
}

base class MyServer extends MCPServer with ToolsSupport {
  MyServer(super.channel)
      : super.fromStreamChannel(
          implementation: Implementation(name: 'axioma-sp1', version: '0.1.0'),
          instructions: 'Just list and call the tools',
        ) {
    registerTool(pingTool, _ping);   // validateArguments: true по умолчанию
  }

  final pingTool = Tool(
    name: 'axioma_ping',
    description: 'echo',
    inputSchema: Schema.object(
      properties: {'echo': Schema.string()},
      required: ['echo'],
    ),
  );

  Future<CallToolResult> _ping(CallToolRequest request) async =>
      CallToolResult(content: [
        TextContent(text: 'pong: ${request.arguments!['echo']}'),
      ]);
}
```

Плюсы: официальный (Dart team), встроенная валидация args по схеме + `StateError` на дубликат — почти готовый ToolRegistry-контракт; `ObjectSchema(additionalProperties: false, ...)` богаче. Минусы: experimental 0.x («likely to evolve quickly»), API ломается между minor. Решение о смене пакета — НЕ в SP-1 (см. §3).

## 3. Что это меняет для плана

1. **OQ-1 / D9 (🔴 mcp_dart 2.2.0↔0.6.1) — РАЗРЕШЕНО в пользу Lockfile.** Детерминированный источник (pub.dev API, 2026-07-12): 2.2.0 существует, latest = 2.2.2, а 0.6.1 — старая версия в истории того же пакета. Прошлый RAG-вердикт «0.6.1 latest stable» — ошибка Perplexity (паттерн, предсказанный в самом P1-stack-lockfile-rag.md, причина №2). Оркестратору: закрыть OQ-1 записью в `open-questions.md`; правка канона не нужна.
2. **P1.2 (пиннинг):** `mcp_dart: ^2.2.0` валиден; фактический resolve даст 2.2.2 (патчи). `dart pub info` в локальном Dart SDK отсутствует как сабкоманда — детерминированная замена: `curl -s https://pub.dev/api/packages/<pkg>` (поле `latest.version`). Учесть в Implementation Rules P1.2 при исполнении (текст item менять не мне).
3. **P2.1 (SP-1):** брать сниппеты §2.2 + §2.5 + harness §2.4а как есть; критерий «tool обязан нести name+tier+argsSchema (иначе ошибка загрузки)» покрывается паттерном required-конструктор + fail-fast `ToolRegistry.load` до `connect`. Negative-тест валидации args — через harness (§2.4а, вызов без required-поля). Mini-report SP-1: зафиксировать фактическую версию из lock (`dart pub deps | grep mcp_dart`) и какая из двух форм схемы (`JsonSchema.object` vs `ToolInputSchema`) скомпилилась (§2.3 п.4).
4. **Связка с RAG-P1-stack-melos (кластер решает ВЕРСИЮ):** этот файл даёт вход — оба пакета реальны и различны: community `mcp_dart` 2.2.2 (MIT, стабильный API, CLI-инспектор) vs официальный `dart_mcp` 0.5.2 (BSD-3, experimental, встроенная schema-валидация). Канон уже стоит на mcp_dart → для SP-1 остаёмся на нём; вопрос «мигрировать ли на официальный, когда он выйдет из 0.x» — отдельная строка в open-questions (горизонт IT-6, эпик MCP), не блокер.
5. **Эпик MCP (IT-6) и оркестрация (09):** handshake/version-negotiation SDK берёт на себя — в дизайне axioma_mcp не закладывать ручной JSON-RPC слой; permission-гейт живёт в callback-обёртке ToolRegistry (место для PDP-вызова уже размечено в §2.5).

## 4. [UNVERIFIED]-остатки

| Что | Почему не проверено | Как проверить позже |
|:---|:---|:---|
| Актуальная ревизия MCP-спеки «2025-11-25» и «stateless RC 2026-07-28» | Источники PPLX низкоавторитетные (mcp.academy, stacktr.ee); официальный spec.modelcontextprotocol.io не фетчился | WebFetch https://modelcontextprotocol.io/specification — раздел versioning. Для SP-1 не несущее: негоциацию делает SDK |
| Точная верхняя граница protocol versions у dart_mcp (страница pub.dev пересказана как «2024-11-05…2025-11-05») | Пересказ summarizer-модели, возможна опечатка даты | README в github.com/dart-lang/ai/tree/main/pkgs/dart_mcp |
| Кидает ли mcp_dart 2.2 ошибку на **дубликат** имени tool (у dart_mcp — StateError, проверено по исходнику) | Исходник mcp_dart не читал | В SP-1 негативный тест; наш ToolRegistry дублирует гейт сам (§2.5) — риск нулевой |
| Валидирует ли mcp_dart 2.2 arguments по inputSchema АВТОМАТИЧЕСКИ на tools/call (у dart_mcp — да) | В доках getting-started/quick-reference не заявлено явно | Негативный кейс harness §2.4а в SP-1; если не валидирует — добавить `argsSchema.validate(args)` первой строкой callback-обёртки ToolRegistry |
| Поддержка tool annotations (readOnlyHint/destructiveHint) в mcp_dart 2.2 — кандидат для маппинга permission → клиентские hints | Не искал (не критерий SP-1) | context7 `/leehack/mcp_dart` запрос "ToolAnnotations"; горизонт IT-6 |
| Точные флаги `npx @modelcontextprotocol/inspector --cli` | Не проверял в этой сессии | `npx @modelcontextprotocol/inspector --help` на месте |
| API `extra` (второй аргумент callback) в mcp_dart — форма/содержимое (progress token, meta) | Не понадобилось для минимума | context7 запрос "RequestHandlerExtra callback extra parameter" при реализации progress в IT-6 |

## Adversarial verify (2026-07-12)

Независимая проверка несущих утверждений: WebFetch pub.dev API (JSON, детерминированно) + WebFetch pub.dev HTML-страниц + контрольный perplexity-web с иначе сформулированным запросом.

| № | Утверждение (кратко) | Вердикт | Источник |
|:---|:---|:---|:---|
| 1 | mcp_dart (leehack.com, MIT): latest stable 2.2.2 (2026-06-26); 2.2.0 существует (опубл. 2026-05-28); 0.6.1 — старая версия того же пакета (опубл. 2025-08-20); OQ-1 → Lockfile прав | ✅ ПОДТВЕРЖДЕНО | WebFetch pub.dev/api/packages/mcp_dart + pub.dev/packages/mcp_dart (publisher leehack.com, MIT, prerelease 2.3.0-dev.1), 2026-07-12 |
| 2 | dart_mcp — другой пакет, официальный (labs.dart.dev, репо dart-lang/ai): latest 0.5.2 (2026-06-29), BSD-3-Clause, experimental; конфликта имён нет | ✅ ПОДТВЕРЖДЕНО | WebFetch pub.dev/api/packages/dart_mcp + pub.dev/packages/dart_mcp («still experimental and is likely to evolve quickly», repo github.com/dart-lang/ai/tree/main/pkgs/dart_mcp), 2026-07-12 |

**Существенное наблюдение:** контрольный perplexity-web запрос (иная формулировка, 2026-07-12) СНОВА выдал «mcp_dart latest = 0.6.1, опубликован 25 дней назад» — с внутренним противоречием (по pub.dev API 0.6.1 опубликован 2025-08-20). Это воспроизводимый stale-index Perplexity по pub.dev, тот самый паттерн, из-за которого прошлый RAG ошибся в OQ-1. Правило подтверждено практикой: версии pub.dev проверять ТОЛЬКО прямым фетчем `pub.dev/api/packages/<pkg>`, Perplexity для этого класса фактов не использовать.
