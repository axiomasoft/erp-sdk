---
type: module-spec
project: AxiomaErpSdk
module: axioma_mcp
layer: AI
deps: [axioma_core, axioma_events]
created: 2026-06-11
updated: 2026-06-11
---

# axioma_mcp

**Ответственность:** AI-слой платформы — MCP-сервер, реестр типизированных tools/resources, контроль прав и аудит AI-вызовов (ТЗ §13). AI получает не доступ к БД, а ограниченный набор инструментов — это основной стандарт взаимодействия.

## A. AxiomaMcpServer

```dart
final mcpServer = AxiomaMcpServer(context);
mcpServer.registerTool(AccountBalanceTool());     // из mcp_tools.dart модуля
mcpServer.registerResource(MenuResource());
mcpServer.start();
```

Модули регистрируют инструменты декларативно через `mcp_tools.dart` ([[axioma_plugins]] §B); незаявленный в `module.json` tool отклоняется на регистрации.

## B. Типизированный tool

```dart
class OpenShiftTool extends AxiomaTool {
  @override
  String get name => 'resto_open_shift';
  @override
  ToolTier get tier => ToolTier.operational;      // см. §C
  @override
  String get requiredPermission => 'shift.open';
  @override
  JsonSchema get argsSchema => JsonSchema.object({
    'cashier_id': JsonSchema.string(),
    'register_id': JsonSchema.string(),
  });

  @override
  Future<ToolResult> execute(ToolArgs args, AxiomaContext ctx) async { ... }
}
```

Схема аргументов валидируется до исполнения; ошибка схемы возвращается модели как структурированный отказ, не как exception.

## C. Tier-политика записи (см. [[ADR-010 AI Write Tiers]])

| Tier | Класс | Политика |
|:---|:---|:---|
| 0 | read-only | свободно в рамках прав пользователя (балансы, отчёты, поиск) |
| 1 | draft-write | создание черновиков/неподтверждённых документов — авто |
| 2 | operational-write | операции с побочными эффектами (открыть смену, провести оплату) — **только с подтверждением пользователя** |

Tier — свойство инструмента, не вызова: модель не может «попросить» понижение. Финансовые проводки через AI идут тем же `Ledger.post()` ([[axioma_finance]]) — инварианты не обходятся.

## D. Контроль прав и аудит

- Перед исполнением: право пользователя (`requiredPermission` ∩ `ctx.permissions`) + право модуля из манифеста. Нет права — tool не виден модели вовсе (не «виден, но падает»).
- Каждый вызов пишет аудит: actor (пользователь + модель), tool, аргументы, tier, результат, latency. AI-инициированные финансовые операции дополнительно попадают в AuditTrail [[axioma_finance]] с основанием `mcp:<tool>`.

## E. Сценарий взаимодействия (ТЗ §13.2)

1. Пользователь формулирует задачу на естественном языке.
2. LLM получает доступный набор tool definitions (отфильтрован по правам).
3. Модель выбирает инструмент.
4. SDK валидирует вызов: схема → права → tier (Tier 2 → подтверждение).
5. Исполняется доменная логика через официальные API ядра.
6. [[axioma_events]] и UI отражают изменения; вызов записан в аудит.

## F. Примеры tools

- [[AiFina]]: `fina_revenue_summary` (T0), `fina_explain_deviation` (T0), `fina_draft_budget` (T1)
- [[AiResto]]: `resto_open_shift` (T2), `resto_find_problem_orders` (T0), `resto_open_table` (T2), `resto_avg_check_insight` (T0)

## Используют

[[AiFina]] (AI-аналитика, управленческие сводки), [[AiResto]] (операционный AI-помощник официанта/менеджера), все модули с `mcp_tools.dart`.
