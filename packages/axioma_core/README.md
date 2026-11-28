# axioma_core

Ядро SDK собирает грани `AxiomaContext`, держит единый Riverpod-контейнер
процесса и исполняет записи через цепочку
`correlation → authz → idempotency → audit → handler`.

- **Публичная поверхность:** `lib/axioma_core.dart`.
- **Слой:** core.

`KernelBootstrap` открывает dispatch только после стадий
config/db/migrations/plugins/projections. `AxiomaKernel.shutdown()` сначала
закрывает admission, ждёт scheduler и допущенные commands, затем освобождает
пройденные стадии в обратном порядке. При timeout ресурсы сохраняются открытыми;
host повторяет shutdown после завершения работы. Bootstrap возвращает исходную
ошибку и отдельно сохраняет ошибки cleanup; незавершённый drain можно повторить
через `retryCleanup()`.

Слой `licensing/` проверяет canonical offline lease через Ed25519 и переводит
истечение или drift машины в read-only; доказанный tamper/clone закрывается
жёстко. Host подключает `AuthzDenySink` к durable deny audit. Для completion
подключается `database.commandStore(clock: clock, ids: ids)` из `axioma_data`:
**один экземпляр** передаётся в `IdempotencyMiddleware` и `AuditMiddleware`.
В migration plan явно добавляется `CommandSchemaModule`; для существующей БД
задаётся forward `installAtSchemaVersion`.

`CommandSpec.completion` выбирается по владельцу эффекта:

- `atomic`: изменения той же БД, audit и receipt коммитятся вместе; внешнего I/O нет.
- `idempotentHandler`: Ledger или другой handler со своей транзакцией и durable
  idempotency; повтор получает тот же business key.
- `external`: pending receipt допускает только `recover`, который читает уже
  созданный intent/outcome. Автоматическая повторная отправка эффекта запрещена.

Последние два режима требуют непустой idempotency key. Typed payload/result
получают явные `encodePayload`/`CommandResultCodec`, изменение формата — новый
`receiptVersion`. Fingerprint связывает principal, org, payload и версию;
replay выполняется после новой авторизации. Memory store предназначен для тестов.
Семантика отказов и пример Ledger integration — [ADR-109](../../docs/adr/ADR-109.md)
и `axioma_finance/test/command_completion_test.dart`.

`FinanceContext.correlationId` берётся из `CommandEnvelope.correlationId` либо
создаётся trusted system entry; business object ID не заменяет request trace.

Канон — `plans/erp/`. Инварианты и запреты — `CLAUDE.md`/`AGENTS.md` в корне репо.
