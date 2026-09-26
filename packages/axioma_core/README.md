# axioma_core

Ядро SDK собирает грани `AxiomaContext`, держит единый Riverpod-контейнер
процесса и исполняет записи через цепочку
`correlation → authz → idempotency → audit → handler`.

- **Публичная поверхность:** `lib/axioma_core.dart`.
- **Слой:** core.

`KernelBootstrap` открывает dispatch только после стадий
config/db/migrations/plugins/projections. `AxiomaKernel.shutdown()` сначала
останавливает scheduler, затем освобождает пройденные стадии в обратном порядке.

Слой `licensing/` проверяет canonical offline lease через Ed25519 и переводит
истечение или drift машины в read-only; доказанный tamper/clone закрывается
жёстко. Реальные `AuthzDenySink`, `IdempotencyStore` и `AuditSink` подключаются
адаптерами P5; in-memory реализации используются только в тестах.

Канон — `plans/erp/`. Инварианты и запреты — `CLAUDE.md`/`AGENTS.md` в корне репо.
