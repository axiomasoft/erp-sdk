# axioma_erp_sdk

Приватное AI-native Dart/Flutter SDK-ядро экосистемы **Axioma** — финансовый движок, data layer, система плагинов, UI-kit, MCP-слой и AI-ассистент. Отраслевые продукты собираются как конфигурации ядра:

- **AiFina** — управленческий финансовый SaaS («финансовый мозг» МСБ), Serverpod cloud
- **AiResto** — offline-first ресторанная автоматизация на Linux (POS + 54-ФЗ), Shelf local

## Документация

- **План реализации:** [docs/03_Dev/Master_Implementation_Plan (AxiomaErpSdk).md](docs/03_Dev/Master_Implementation_Plan%20(AxiomaErpSdk).md)
- **Архитектура:** [docs/03_Dev/Architecture_AxiomaErpSdk.md](docs/03_Dev/Architecture_AxiomaErpSdk.md)
- **ADR:** [docs/03_Dev/ADR/](docs/03_Dev/ADR/)
- **Спецификации модулей:** [docs/03_Dev/modules/](docs/03_Dev/modules/)
- **Регламент агентов:** [CLAUDE.md](CLAUDE.md)

## Стек

Dart 3.12+ / Flutter 3.44 · melos 7 (pub workspaces) · drift + sqlite3 v3 · riverpod 3.2 · go_router 17 · mcp_dart 2.2 · very_good_analysis 10.2.

## Статус

Канон ТЗ полный, стек запиннен (2026-06). Кодовая волна ERP-IMPL исполняется (P1 — Фаза 0, scaffold монорепо в процессе). Критпуть: `utils → events → core → data → tax → finance`. Порядок чтения для AI-исполнителей — [CLAUDE.md](CLAUDE.md).

> Приватное ядро. Не для публичного распространения.
