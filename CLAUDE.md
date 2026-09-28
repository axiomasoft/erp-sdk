# Axioma ERP SDK

Приватное Dart/Flutter SDK; AiFina и AiResto — его конфигурации.

- Канон: `plans/erp/`; старые `docs/03_Dev/modules/` не нормативны.
  Инварианты — `01_Data_Model_and_Tax_Engine.md §9`, зависимости и lint —
  `02_Codebase_Architecture.md §3`. Архрешения фиксируй в `docs/adr/`.
- Пины и команды — `pubspec.yaml`, version lanes — `versions.yaml`.
- Деньги — int minor, ставки — nano; SQL только в `axioma_data`;
  temporal-запись только через `supersede()`. Tenant isolation обязательна.
- mAInd: `maind health --cwd`; при необходимости `--fix` до connected.
  Scope: `project:axiomaerpsdk`.

<!-- maind:healthcheck hash=b2789bb5e8dc (managed by maind — не редактировать вручную) -->
## ⚠ ПРИОРИТЕТ №1 — связь с mAInd (общая память + граф)

Перед началом работы убедись, что проект подключён к хабу **mAInd**. Это критично:
без связи изменения этой сессии **не попадут** в общую память и граф — в истории
разработки появятся невосстановимые пробелы, и дальнейшие связи будет не вывести.

1. Проверь связь: `maind health --cwd`
2. Если статус `partial` / `standalone` — почини: `maind health --cwd --fix`
   (поднимет демон памяти и допишет MCP-серверы хаба в этот проект).
3. Приступай к задаче только при статусе `connected`.

Память **общая** (демон mAInd), scope этого проекта — `project:axiomaerpsdk`; факты всей экосистемы — в
scope `global`. Связи проекта с остальными: `maind graph --project axiomaerpsdk`.
<!-- /maind:healthcheck -->
