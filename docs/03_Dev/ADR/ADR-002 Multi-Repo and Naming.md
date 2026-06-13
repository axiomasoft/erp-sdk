---
type: adr
project: AxiomaErpSdk
status: accepted
created: 2026-06-11
updated: 2026-06-11
---

# ADR-002: Multi-repo и нейминг экосистемы

## Контекст

Ядро — приватный стратегический актив; продукты и кастомные модули должны развиваться независимыми релизными циклами и безопасно открываться интеграторам. В черновиках сосуществовали варианты написания бренда (Axioma / AIxioma) и имён репозиториев (axioma_core / aixioma_core / axioma_erp_sdk).

## Решение

**Multi-repo**, не monorepo:

| Репозиторий | Содержание | Видимость |
|:---|:---|:---|
| `axioma_erp_sdk` | SDK-ядро, пакеты `axioma_*` | private |
| `aifina_app` | Продукт [[AiFina]] | private |
| `airesto_app` | Продукт [[AiResto]] | private |
| `axioma_module_*` | Отраслевые/клиентские модули | по модулю |
| `axioma_docs` (опц.) | Публичная документация, шаблоны | public |

**Нейминг:**
- Бренд платформы — **Axioma** (единое написание; «AIxioma» отклонено: нечитаемо, проигрывает в поиске и домене).
- Пакеты ядра — префикс `axioma_` (`axioma_finance`, `axioma_mcp`, …).
- Канонические имена проектов: **AxiomaErpSdk**, **AiFina**, **AiResto**.

**Отвергнутые / исторические имена** (для трассировки): FinBrain → AiFina; RestBrain, RestoPlatform, SmartRest → AiResto; BrainKit, dart_core_platform → AxiomaErpSdk; aixioma_core, axioma_core (как имя репо) → axioma_erp_sdk.

## Альтернативы

1. **Monorepo** (как CoreX). Отклонено: у CoreX ядро открытое и продукты на одном фреймворке-хосте; здесь ядро приватное, продукты имеют разные deployment-контуры (cloud vs on-prem POS), и доступ интеграторов к monorepo раскрыл бы core.
2. **Polyrepo без префикса.** Отклонено: пакеты без namespace конфликтуют на pub.dev при частичном открытии.

## Последствия

- (+) IP-изоляция ядра; AI-агенты работают в ограниченном контексте одного репо
- (−) Версионная синхронизация между репо — отдельная дисциплина, см. [[ADR-009 Versioning Policy]]
- (→) Каждый репо несёт `CLAUDE.md`/`AGENTS.md` — см. [[Development_Process (AxiomaErpSdk)]]
