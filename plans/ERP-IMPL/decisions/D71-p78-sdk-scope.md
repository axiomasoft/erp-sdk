---
id: D71
status: accepted
date: 2026-09-28
item: P7.8
items: [P7.8]
supersedes: []
superseded_by: null
---

# D71 — P7.8 SDK scope, внешняя приёмка отложена

**Actor:** owner-directed: «Выполни P7.8 только в SDK scope, внешнюю приёмку отложи».

## Решение

Разрешена SDK реализация developer kit, CLI, headless fake host/contract suite,
example plugin, pinned public meta-package и activation/compatibility checks.
SDK GREEN определяется локальными tests/analyze/dependency checks. Внешние
productionization и platform outcomes остаются deferred/unaccepted, включая
RegHub, white-label, TTS/orchestration, vertical modules, FNS/ENS и billing.
Offline verifier обязан отвергать pending evidence. Никакой публикации или
разработки в donor repos эта задача не разрешает.

Минимальный отсутствующий lifecycle/registration контракт AxiomaPlugin добавляется
в owning axioma_module_api (03 §2.2/2.4), без новых обязательных методов на
существующих abstract contracts. Compile-time registration adapter — отдельный
опциональный интерфейс. Все five contracts сохраняют изоляцию от private core.
AXF renderer и real DB integration не копируются в contracts: contract kit требует
явные validators при наличии соответствующих файлов. Flutter UI dev-host,
RegHub moderation/signing/CVE scan и product SDK train verification остаются
внешними интеграциями. SDK 0.1.0 не выдаётся за product host 2.3.

## Почему

Владелец явно поручил закончить SDK без внешней приёмки. Необходимые публичные
prerequisites отсутствуют; их исправление в owning source входит в эту разработку.
Отдельный Task plan-run P7.8 не вызывался: выполняется прямое owner instruction,
без выдуманного provider-attested route/admission receipt. Исторический whole-plan
admission после D70 не объявляется актуальным.

## Consequences

Executable scope уточнён, original spec сохранён в artifacts/P7.8/spec-before-D71.md.
Канон/ADR и внешние gates не отменяются. Приёмка потребует actual pinned donor
builds, environment, raw logs и review; local fixtures этого не заменяют.
