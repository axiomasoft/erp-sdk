# SP-1: mcp_dart PoC

**Вердикт: подтверждён.** Диапазон `mcp_dart: ^2.2.2` в собственном
`pubspec.lock` разрешился в **2.4.2**. Изолированный сервер регистрирует один
`axioma_ping` с обязательными `name`, `tier`, `permission` и `argsSchema`.
Клиент поднимает сервер по stdio, проходит handshake, получает схему через
`tools/list`, вызывает `tools/call` и получает `pong: hi`. Вызов без обязательного
`echo` отвергается схемой. Дубликат имени отвергается при регистрации.

## Воспроизведение

Из корня репозитория:

```sh
dart pub get --directory=spikes/sp1_mcp_dart --enforce-lockfile
(cd spikes/sp1_mcp_dart && dart analyze --fatal-infos .)
(cd spikes/sp1_mcp_dart && dart test)
```

`spikes/sp1_mcp_dart` не входит в корневой workspace и не зависит от пакетов
ядра. `bin/server.dart` можно запустить вручную командой
`(cd spikes/sp1_mcp_dart && dart run bin/server.dart)`; stdout выделен под MCP.

## API и отличия от cookbook 2.2

Источник API: исходники и документация разрешённого пакета
`~/.pub-cache/hosted/pub.dev/mcp_dart-2.4.2/`:
`doc/getting-started.md`, `lib/src/server/mcp_server.dart` (`registerTool`,
валидация аргументов), `lib/src/types/tools.dart` (`ToolInputSchema`),
`test/integration/stdio_integration_test.dart` (клиентский stdio transport).
Публичный API `McpServer`, `JsonSchema.object`, `registerTool` и
`StdioServerTransport` из cookbook остаётся пригодным. В 2.4.2
`ToolInputSchema` является alias для `JsonObject`, поэтому типизированная
`JsonSchema.object` подходит непосредственно. Клиентский класс `Client` уже
deprecated; PoC использует `McpClient`.

Сервер 2.4.2 валидирует `inputSchema` перед callback. Для согласованного в
тесте протокола `2026-07-28` ошибка аргументов приходит как
`CallToolResult(isError: true)`; для старых протоколов реализация сохраняет
JSON-RPC `invalidParams`. Тест допускает обе формы и проверяет отказ. Реестр
PoC требует метаданные типами и проверяет имя до `connect`; tier/permission
не передаются протоколом и здесь не используются как gate.

Для эпика MCP: cookbook 2.2 не следует копировать буквально для клиентского
теста и обработки ошибок. Пин диапазона не сужался, дизайн-канон не менялся.
