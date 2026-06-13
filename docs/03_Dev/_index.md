---
type: index
project: AxiomaErpSdk
created: 2026-06-11
updated: 2026-06-13
---

# 03_Dev: AxiomaErpSdk

| Файл | Содержание |
|:---|:---|
| [[Glossary (AxiomaErpSdk)]] | Технические термины ядра и экосистемы |
| [[Architecture_AxiomaErpSdk]] | SDK-first, 5 слоёв, AxiomaContext, граф зависимостей, контуры cloud/local |
| [[Master_Implementation_Plan (AxiomaErpSdk)]] | Исполнимая карта работ: Stack Lockfile, эпики Этапа 1, спайки, DoD, вехи 2-4 |
| [[Tech_Reference (AxiomaErpSdk)]] | Внешние референсы и решения по стеку (что брать / что не брать) |
| [[05 - Projects/03 - OpenSource/AxiomaErpSdk/docs/03_Dev/modules/_index\|modules/]] | Спецификации 13 модулей ядра |
| [[API_Standards (AxiomaErpSdk)]] | Стандарт модуля, data layer, события, MCP-tools, REST-конверт, UI-контракты |
| [[Security_Design (AxiomaErpSdk)]] | Инварианты, модель угроз, права, данные, AI-специфика |
| [[Test_Strategy (AxiomaErpSdk)]] | Пирамида, инвариант-тесты, контракт-тесты, hardware-стенд |
| [[Development_Process (AxiomaErpSdk)]] | AI-dev режим, правила агентов, AI code-review модулей, CI/CD |
| [[Technical_Roadmap (AxiomaErpSdk)]] | 4 этапа: core → AiResto MVP → AiFina MVP → expansion |
| [[Release_and_Distribution]] | Каналы дистрибуции, release cadence, staged OTA офлайн-POS, поддержка L1–L3 |
| `ADR/` | ADR-001…012 — см. таблицу ниже |

## ADR

| ADR | Решение | Статус |
|:---|:---|:---|
| [[ADR-001 Dart Everywhere]] | Dart + Flutter — единый стек всех контуров | accepted |
| [[ADR-002 Multi-Repo and Naming]] | Multi-repo; бренд Axioma; репо `axioma_erp_sdk`, `aifina_app`, `airesto_app` | accepted |
| [[ADR-003 Dual Backend Serverpod-Shelf]] | Serverpod 3.x (cloud) + Shelf+SQLite (local POS) | accepted |
| [[ADR-004 AI via MCP Only]] | AI — только через MCP-tools | accepted |
| [[ADR-005 Finance Immutability]] | Двойная запись, сторно, audit trail | accepted |
| [[ADR-006 Plugin Isolation]] | Модули только через официальный API; JS/Lua sandbox → roadmap | accepted |
| [[ADR-007 Offline-First Sync]] | Идемпотентная очередь, last-write-wins + уведомление | accepted |
| [[ADR-008 Money Type]] | Money: целые minor units, запрет double | accepted |
| [[ADR-009 Versioning Policy]] | SemVer ядра, пин версий, синхронный мажорный релиз | accepted |
| [[ADR-010 AI Write Tiers]] | Tier 0 read-only / 1 draft-write / 2 operational-write | accepted |
| [[ADR-011 Hardware via FFI]] | ККТ и принтеры через dart:ffi, изоляция в isolate; АТОЛ tier-1 | accepted |
| [[ADR-012 AI Interaction and Provider Strategy]] | Каналы text/voice, провайдер-агностичность (рос. LLM + SpeechKit), Anthropic = dev-only | accepted |
