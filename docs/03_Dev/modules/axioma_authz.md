---
type: module-spec
project: AxiomaErpSdk
module: axioma_authz
layer: Data
deps: [axioma_core, axioma_data]
status: stub
created: 2026-07-07
updated: 2026-07-07
---

# axioma_authz

> [!warning] Stub — канон спеки в plans/erp
> Полная спецификация модуля живёт в дизайн-программе:
> [[06_Roles_and_Access]] (`05-Projects/03-Packages/AxiomaErpSdk/plans/erp/06_Roles_and_Access.md`) — D42-финал,
> ADR-048..052, инварианты INV-AZ-1..10 (§9); сводка — [[00_MASTER_PLAN_V3|00 MASTER]] §3.2/§4.1.
> Этот файл — навигационная заглушка vault-канона; не детализировать здесь.

**Ответственность:** модуль №16 (слой Data) — **единый PDP** платформы: `can(subject, action, resource, context) → Decision` (+`canBatch()`/`explain()`, obligations).

- Модель: гибрид RBAC (должностные роли + SoD) + ABAC-оверлей (статус/сумма/канал/`ai_tier`; условия на AXF-DSL) + узкий ReBAC (ownership/delegation с `expires_at`).
- Каталог abilities ≡ manifest-permissions модулей (03 §7); схема `authz_*`; builtin/custom-роли.
- Потребители PDP (единственный источник прав, дублирование логики запрещено): UI composition-gate (04 §5.1), command-bus (03 §7.1), MCP tier-gate (ADR-010, «права AI ⊆ прав инициатора»), генерация PG RLS из политик + CI-diff гейт, read-audit.
- Offline-by-design: pure-Dart, работает в standalone-контуре (внешние OpenFGA/SpiceDB дисквалифицированы — сетевые).

**Инварианты:** deny-by-default; проверка прав вне PDP запрещена; RLS только генерируется из политик (INV-AZ-1..10 — [[06_Roles_and_Access]] §9).

Эпик реализации: AZ (AZ1–AZ7) — [[00_MASTER_PLAN_V3|00 MASTER]] §8, Этап 1; параллельная ветка после `data`, вне критпути. Спайки: SP-12, SP-13.
