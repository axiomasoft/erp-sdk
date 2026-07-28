# AGENTS.md — axioma_erp_sdk

Этот файл — зеркало-указатель. Полный регламент для AI-агентов: **[CLAUDE.md](CLAUDE.md)**.

Канон дизайна: **`plans/erp/`**. Кодовая волна и её протокол: **`plans/ERP-IMPL/`** (начинать с `plan.md`).

Ключевое перед любым кодом:
- SDK-first, 16 core-модулей + 5 contracts-пакетов (21 итого), продукты (AiFina/AiResto) = конфигурации ядра.
- Стек запиннен (Dart 3.12, melos 7.8 без `melos.yaml`, drift+sqlite3 v3, riverpod 3.4, mcp_dart ^2.2.2) — менять только через ADR.
- Инварианты I1–I12 (`CLAUDE.md §3`): финансы append-only/storno; Money int minor (нет double); модули через `AxiomaContext` (нет raw SQL); AI через MCP+tier; offline-first; PDP deny-by-default.
- Критпуть Этапа 1: `utils → events → core → data → tax → finance`.
- AI runtime = российский LLM; Anthropic = только dev-tool.
