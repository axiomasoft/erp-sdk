# AGENTS.md — axioma_erp_sdk

Этот файл — зеркало-указатель. Полный регламент для AI-агентов: **[CLAUDE.md](CLAUDE.md)**.

Карта работ и стек: **[docs/03_Dev/Master_Implementation_Plan (AxiomaErpSdk).md](docs/03_Dev/Master_Implementation_Plan%20(AxiomaErpSdk).md)**.

Ключевое перед любым кодом:
- SDK-first, 13 модулей, продукты (AiFina/AiResto) = конфигурации ядра.
- Стек запиннен (Dart 3.12, melos 7 без `melos.yaml`, drift+sqlite3 v3, riverpod 3.2, mcp_dart 2.2) — менять только через ADR.
- Инварианты: финансы append-only/storno; Money int minor (нет double); модули через `AxiomaContext` (нет raw SQL); AI через MCP+tier; offline-first.
- Критпуть Этапа 1: `utils → events → core → data → finance`.
- AI runtime = российский LLM; Anthropic = только dev-tool.
