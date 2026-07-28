---
type: rag-finding
plan: ERP-IMPL
item: P1.2 (bootstrap workspace — пиннинг версий)
source: perplexity-web (LIVE)
verified: 2026-07-12
verdict: Stack Lockfile 00 §6 в основном актуален; 1 несущее расхождение (mcp_dart) + 2 minor-дрейфа
---

# P1 — Stack Lockfile freshness (RAG 2026-07-12)

> ⚠ **УСТАРЕЛ (2026-07-12, поздняя жатва wf_807a2df5).** Вердикт по mcp_dart здесь ОШИБОЧЕН
> (путаница с пакетом `dart_mcp`): канон был прав, пиннить `mcp_dart ^2.2.2` — см.
> `RAG-P1-stack-melos.md` (детерминированный pub.dev + adversarial ✅) и D10 плана.
> Версии для пиннинга брать из `RAG-P1-stack-melos.md`, НЕ отсюда. Файл сохранён как история D9.

Сверка `05-Projects/03-Packages/AxiomaErpSdk/plans/erp/00_MASTER_PLAN_V3.md §6` (Stack Lockfile, датирован ~2026-06/07-07)
с живым pub.dev на дату bootstrap. Источник: perplexity-web LIVE 2026-07-12
(pub.dev/riverpod, /melos/versions, /very_good_analysis/versions, docs.flutter release-notes/archive).

| Пакет | Lockfile 00 §6 | RAG 2026-07-12 | Вердикт |
|:--|:--|:--|:--|
| Flutter / Dart | Flutter 3.44 / Dart 3.12+ | 3.44.0 = активный stable (май 2026, до 3.47 в авг) | ✅ актуально |
| melos | 7.8.0 | 7.x stable (Pub workspaces; диапазон до 2026-07-05) | ✅ в диапазоне |
| drift | 2.34 | 2.34.1 | ✅ patch — обновить до .1 |
| drift_postgres | 1.3.x | 1.3.0 | ✅ (R-3: линия подтверждена) |
| riverpod | 3.2.1 | **3.3.2** | ⚠ minor-дрейф → пиннить 3.3.2 |
| go_router | 17.3 | 17.3.0 | ✅ |
| freezed | 3.2.5 | 3.x stable (4.0 = -dev) | ✅ остаёмся на 3.x |
| **mcp_dart** | **2.2.0** | **0.6.1 (latest stable)** | 🔴 **РАСХОЖДЕНИЕ** |
| very_good_analysis | 10.2 | 10.0.0 (10.1.0-rc.2 pre) | ⚠ Lockfile опережает RAG-stable → сверить прямым pub.dev |
| uuid | 4.5.3 (v7) | latest (perplexity не уточнил) | сверить прямым pub.dev при пиннинге |
| decimal | 3.2.4 | latest (perplexity не уточнил) | сверить прямым pub.dev при пиннинге |

## 🔴 Несущая находка: mcp_dart 2.2.0 vs 0.6.1

Lockfile `00 §6` пиннит `mcp_dart 2.2.0`; RAG-вердикт latest stable = **0.6.1**.
Возможные причины (НЕ разрешать из памяти — P1.2/P2.1 сверяют прямым pub.dev + context7):
1. Канон нёс ошибочную/аспирационную версию (2.2.0 не существует / другой пакет);
2. Perplexity неточен (частый паттерн для нишевых Dart-пакетов);
3. Пакет ре-версионирован/переименован.

**Влияние:** P2.1 (SP-1 mcp_dart PoC), эпик MCP (IT-6), MCP-tool-surface оркестрации (09).
**Действие:** P1.2 при пиннинге mcp_dart — обязательная сверка `dart pub info mcp_dart` +
context7 `resolve-library-id mcp_dart`; вердикт → Completion Notes P1.2. Если 2.2.0 не
существует — правка версии = находка канона (open-questions.md, эскалация D2), НЕ молчаливая замена.

## Правило пиннинга (P1.2)

Дельты выше (riverpod→3.3.2, drift→2.34.1) — приземлять при пиннинге; версии, где RAG
неточен (uuid/decimal/very_good_analysis/mcp_dart) — сверять прямым `dart pub info <pkg>`
(детерминированный источник, не Perplexity) в момент bootstrap. Perplexity-гейт RUNBOOK:
живой источник обязателен, из памяти версии не подставлять.
