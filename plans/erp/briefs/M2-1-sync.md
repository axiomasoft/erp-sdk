---
type: implementation-brief
plan: erp
slice: M2.1 axioma_sync
risk: high
target-executor: sonnet (impl) / opus xhigh (review)
created: 2026-07-11
sources: 00_MASTER_PLAN_V3 §3/§6/§8/§9 · 02_Codebase_Architecture §3/§4.2/§8.4 · 01_Data_Model §8/§9.1 · 12_Observability §3/§5 · v1 (tmp/axioma-master-plan) §7 M2.1 · v2 (tmp/axioma-plan-v2) §5/§8.2/§10 · ADR-007 (vault AxiomaErpSdk) · V3 E-5
---

# Implementation Brief — M2.1 `axioma_sync` (offline-first синхронизация)

> Brief **операционализирует** инварианты плана erp, не пересматривает их. Любое расхождение
> кода с разделом «Инварианты-источники» — блокер ревью. Документ-контракт **H9 Sync Protocol
> Contract** (IT-7, `docs/Axioma_Sync_Protocol_and_Versioning.md`) — SSOT формата envelope;
> если на момент реализации H9-док уже существует, поля/имена берутся оттуда, а этот brief
> задаёт нижнюю границу требований.

---

## 1. Скоуп

**Входит (веха M2.1, IT-8):**
1. Пакет `packages/axioma_sync/` — сублои `queue/`, `protocol/`, `registry/`, `conflict/`, `transport/` (02 §4.2, таблица модулей).
2. `SyncSchemaModule` — Drift-таблицы `sync_outbox` / `sync_inbox` / `sync_conflict_log` (01 §8).
3. Контракт E-5: «payload с неизвестным плагином на приёмнике» — parking, не потеря (V3 E-5, 00 §8 M2.1).
4. Гейт version lane `syncProtocolVersion` + N−1-политика (D34; 02 §6.4).
5. SLI-инструментовка: `sync.backlog_age` / `sync.backlog_depth` / `sync.drain` через `ObservabilitySink` (D79; 12 §5.1).
6. Propagation `correlation_id`/`causation_id` в sync-batch (D76; INV-OBS-1).

**НЕ входит:**
- `Payment_Queue_Contract` (отдельная веха Этапа 2, блокер Этапа 3) — но формат `SyncItem` обязан быть достаточным для него (поля §4.2).
- Продуктовая проводка: `airesto_server/sync/` (маршрутизация точка↔облако), серверные endpoint'ы `sync_*` в `aifina_server` — M2.5/M3.x; здесь только клиент-библиотека + контракт приёмника.
- CRDT, двунаправленная репликация БД — отклонены ADR-007, не возвращать.
- Распространение справочников cloud→точки как продуктовый workflow (ADR-007 «Последствия») — механика инбокса здесь, политика подписки — продукт.

## 2. Инварианты-источники (нарушение = блокер)

| # | Инвариант | Источник |
|---|---|---|
| S1 | `axioma_sync` зависит **только от `axioma_data`** (транзитивно вниз — core/events/utils/contracts разрешены). Никакого импорта finance/fiscal/plugins. Домены подключаются `SyncableEntity`-адаптерами, которые экспортирует пакет-владелец (`finance/sync_adapters/`), связывает продуктовая сборка | 02 §3.1 (матрица), §8.4 (решение «б») |
| S2 | Интерфейс `SyncableEntity` живёт в `axioma_contracts` (`lib/src/sync/`), `axioma_sync` его ре-экспортирует | 02 §2.2 / §8.4 |
| S3 | Идемпотентный ключ фиксируется при `enqueue`, не меняется между ретраями; элемент покидает очередь только после подтверждения (`markSynced`) | ADR-007; vault `axioma_sync.md` §B |
| S4 | Конфликты: LWW + **обязательное уведомление** (event) + **история** (`sync_conflict_log`, append-only). Молчаливое разрешение запрещено | ADR-007; D7 |
| S5 | Финансовые записи не конфликтуют by design (append-only, ADR-005/I2): конфликт на append-only типе = нарушение инварианта → dead-letter + алерт, не LWW | ADR-007; 01 I2 |
| S6 | Каждая запись несёт ownership-контракт: `id, originNodeId, originDeviceId, originSessionId, createdAt, logicalVersion, schemaVersion, syncState, tombstone` | v2 §8.2; 01 §8 (`sync_outbox`) |
| S7 | PK — ULID TEXT, `autoIncrement()` запрещён (lint `axioma_no_autoincrement`); схему владеет Drift (D31), SQLite↔PG паритет | D29/D31; 02 §3.2 |
| S8 | Envelope несёт `correlation_id` (32-hex, W3C-совместимый) + `causation_id`; батч без него не собирается; приёмник продолжает цепочку, не минтит новый root для item'ов, где id есть | D76; INV-OBS-1; 12 §3 |
| S9 | `syncProtocolVersion` — отдельный version lane; облако принимает N и N−1, старше — reject с явным кодом ошибки (не молчаливый drop) | D34; 02 §6.4 |
| S10 | Payload неизвестного плагина на приёмнике: **park + ack + сигнал**, никогда silent drop и никогда reject-с-потерей | V3 E-5; 02 §4.2 `registry/` |
| S11 | Применение на приёмнике — только через доменные команды/репозитории (`Ledger.post()` для финансовых), raw SQL запрещён | ADR-006; lint `axioma_no_raw_sql` |
| S12 | Активная локальная транзакция не прерывается сменой состояния сети | ADR-007 |
| S13 | SLI: age-of-oldest-unsynced + backlog-depth + success-rate; сигналы через `ObservabilitySink`, не прямой OTel; телеметрия не в горячем пути | D77/D79; INV-OBS-2/7; 12 §5.1 |
| S14 | Деньги в payload — int minor units; `double` = lint-ошибка | ADR-008; I7 |

## 3. Схема данных (`SyncSchemaModule`)

Все таблицы — префикс `sync_`, PK ULID TEXT, `org_id NOT NULL` (I8). Drift-декларация — единственный источник (D31); миграции — через `SchemaMigration` `axioma_data`.

```text
sync_outbox
  id TEXT PK (ULID)                 -- порядок вставки = сортировка по ULID (монотонный seq)
  org_id TEXT NOT NULL
  idempotency_key TEXT NOT NULL UNIQUE   -- минтится при enqueue, immutable (S3)
  item_type TEXT NOT NULL           -- 'finance.journal_entry' | 'plg_<plugin_key>.<entity>' …
  aggregate_id TEXT NOT NULL        -- id доменной сущности (для per-aggregate ordering)
  schema_version INTEGER NOT NULL   -- версия схемы payload'а данного item_type
  payload TEXT NOT NULL             -- канонический JSON (CanonicalJson из axioma_utils)
  origin_node_id TEXT NOT NULL
  origin_device_id TEXT NOT NULL
  origin_session_id TEXT NOT NULL
  logical_version INTEGER NOT NULL  -- версия сущности у отправителя (S6)
  entity_updated_at TEXT NOT NULL   -- updated_at СУЩНОСТИ у отправителя на момент enqueue (ISO-8601 UTC);
                                    -- источник remote_updated_at для LWW §5.4 — НЕ путать с created_at item'а
  tombstone INTEGER NOT NULL DEFAULT 0
  correlation_id TEXT NOT NULL      -- унаследован из command-envelope породившей записи (S8)
  causation_id TEXT
  created_at TEXT NOT NULL          -- device clock, ISO-8601 UTC
  status TEXT NOT NULL              -- pending | sending | synced | dead
  attempt_count INTEGER NOT NULL DEFAULT 0
  next_attempt_at TEXT              -- расписание backoff
  last_error TEXT
  INDEX (org_id, status, next_attempt_at)   -- выборка батча
  INDEX (aggregate_id, logical_version)

sync_inbox                          -- приёмная сторона (симметрична; живёт и в облаке, и на точке для потока «вниз»)
  id TEXT PK (ULID)
  org_id TEXT NOT NULL
  idempotency_key TEXT NOT NULL UNIQUE    -- дедуп: INSERT-конфликт = уже принято (S3)
  item_type / aggregate_id / schema_version / payload / origin_* / logical_version /
  entity_updated_at / tombstone / correlation_id / causation_id / created_at  -- зеркально outbox
  received_at TEXT NOT NULL         -- server-authoritative время приёма (не доверять device clock)
  status TEXT NOT NULL              -- pending | applied | parked_unknown_plugin | parked_schema | failed | dead
  applied_at TEXT
  fail_reason TEXT

sync_conflict_log                   -- история конфликтов (S4), append-only (repository insert-only)
  id TEXT PK (ULID)
  org_id, item_type, aggregate_id
  local_version INTEGER, remote_version INTEGER
  local_updated_at TEXT, remote_updated_at TEXT
  resolution TEXT                   -- kept_local | kept_remote
  resolver TEXT                     -- 'lww' | класс кастомного резолвера
  inbox_item_id TEXT NOT NULL
  correlation_id TEXT NOT NULL
  created_at TEXT NOT NULL
```

Retention инбокса: записи `applied` хранятся **не меньше** горизонта ретраев отправителя
(consт `idempotencyRetention`, дефолт 30 дней, конфиг) — раньше чистить нельзя (ловушка §7.5).
`parked_*` не чистятся автоматически вообще (E-5).

## 4. Контракты Dart

### 4.1 `axioma_contracts/lib/src/sync/` (S2)

```dart
/// Синхронизируемость домена. Реализует пакет-владелец домена, регистрирует продуктовая сборка.
abstract interface class SyncableEntity {
  String get itemType;                    // 'finance.journal_entry', 'plg_loyalty.card'
  int get schemaVersion;                  // версия payload-схемы этого типа
  ConflictPolicy get conflictPolicy;      // appendOnly | lastWriteWins | custom
  Map<String, Object?> toSyncPayload(Object entity);        // → канонический JSON-safe map
  Future<void> applyRemote(AxiomaContext ctx, SyncInboundItem item); // через команды/Ledger (S11)
}

enum ConflictPolicy { appendOnly, lastWriteWins, custom }
```

### 4.2 `axioma_sync` (публичный баррел: `SyncEngine`, `SyncableEntity` re-export, `SyncStrategy`, `ConflictResolver` — 02 §3.3; транспорт и конфликт-резолюция src-private)

```dart
class SyncItem {          // freezed; поля = колонки sync_outbox §3
class SyncEnvelope {      // freezed
  final int syncProtocolVersion;   // из versions.yaml lane (S9)
  final String batchId;            // ULID
  final String correlationId;      // S8
  final String orgId;
  final String originNodeId;
  final List<SyncItem> items;
}

abstract interface class SyncTransport {   // src-private impl: HTTP поверх BaseSdkClient; WS — push-триггер, не канал доставки
  Future<SyncAck> sendBatch(SyncEnvelope envelope);
}
class SyncAck {                             // ack ПО-ITEM'НО (ловушка §7.6)
  final Map<String /*idempotencyKey*/, SyncItemAck> items;
}
sealed class SyncItemAck {}                 // Accepted | AcceptedParked(reason) | Rejected(code, retriable: bool)

abstract class SyncStrategy {               // vault-спека §C — сохранить сигнатуру
  Duration get batchInterval;
  int get batchSize;                        // дефолт 100
  bool shouldSyncNow(ConnectivityState s);
}

abstract class ConflictResolver {
  Resolution resolve(SyncConflict c);
}

class SyncEngine {                          // фасад пакета
  Future<void> enqueue(...);                // вызывается адаптером в транзакции write-пути (§5.1)
  Future<SyncDrainReport> drainOnce();      // один проход отправки
  Stream<SyncHealth> get health;            // backlog_age, depth → ShellRuntimeState.syncBacklog (D81)
  void registerAdapter(SyncableEntity adapter);   // registry/ — продуктовая сборка
}
```

## 5. Алгоритмы

### 5.1 Enqueue — транзакционный outbox (не событийный!)

Каноническое имя вехи — «SyncQueue (**outbox**)» (v1 M2.1). Outbox = запись в `sync_outbox`
**в той же локальной Drift-транзакции**, что и доменная запись. Иллюстрация в vault-спеке
(`eventBus.on<PaymentProcessedEvent>` → enqueue) операционализируется так: подписка на event
допустима только как источник для сущностей вне command-bus write-пути; для финансовых/доменных
записей enqueue вызывается из write-пути (middleware command bus / хук репозитория), иначе
гарантия at-least-once ломается (ловушка §7.1).

```text
enqueue(entity, adapter, txn, commandEnvelope):
  assert txn.isActive                       # тот же db.transaction, что и доменный insert
  item = SyncItem(
    id             = Ulid.new(),
    idempotencyKey = Ulid.new().toString(), # минтится ЗДЕСЬ, один раз (S3)
    itemType       = adapter.itemType,
    aggregateId    = entity.id,
    schemaVersion  = adapter.schemaVersion,
    payload        = CanonicalJson.encode(adapter.toSyncPayload(entity)),
    logicalVersion = entity.logicalVersion,
    entityUpdatedAt= entity.updatedAt,        # updated_at сущности (LWW §5.4), не clock.nowUtc()
    tombstone      = entity is deletion-marker,
    correlationId  = commandEnvelope.correlationId,   # наследуем, не минтим (S8)
    causationId    = commandEnvelope.commandId,
    origin*        = из NodeIdentity (axioma_core session/config),
    createdAt      = clock.nowUtc(),                  # инжектированный Clock, не DateTime.now()
    status         = pending)
  txn.insert(sync_outbox, item)
```

### 5.2 Sender loop (drain)

```text
drainOnce():
  if !strategy.shouldSyncNow(connectivity.current): return skipped
  if !await transport.probe(): return unreachable    # reachability ≠ connectivity (§7.3)
  batch = select * from sync_outbox
          where status='pending' and (next_attempt_at is null or next_attempt_at <= now)
          order by id asc limit strategy.batchSize   # ULID ⇒ порядок вставки
  # per-aggregate ordering: если у aggregate_id есть более ранний item со status in
  # ('pending','sending','dead') НЕ вошедший в batch — все последующие item'ы этого
  # aggregate_id из батча исключаются (не переупорядочивать сущность)
  mark batch status='sending' (одной транзакцией)
  envelope = SyncEnvelope(protocolVersion=lane, batchId=Ulid.new(),
                          correlationId=batch.first.correlationId, items=batch)
  ack = await transport.sendBatch(envelope)          # timeout; исключение = вся партия retry
  for item in batch:
    switch ack.items[item.idempotencyKey]:
      Accepted | AcceptedParked -> markSynced(item)  # status='synced'; parked = доставлено (E-5)
      Rejected(retriable=true)  -> scheduleRetry(item)
      Rejected(retriable=false) -> markDead(item)    # + алерт, НЕ удалять (§7.4)
      absent (нет в ack)        -> scheduleRetry(item)

scheduleRetry(item):
  item.attempt_count += 1
  if item.attempt_count > maxAttempts (дефолт 10):   # финансовые item'ы: maxAttempts НЕ применяются,
      markDead(item)                                 #   ретраи бесконечны с capped backoff (S5/I2 — деньги не теряем)
  else: item.next_attempt_at = now + min(base * 2^attempt, cap) + jitter
        # base=5s, cap=15min, jitter=±20% (retry-пакет либо своя реализация — §6)
  item.status = 'pending'
```

Запуск: (а) по `strategy.batchInterval` через `Scheduler` (core); (б) реактивно по
`connectivity_plus` onConnectivityChanged → debounce 3–5 c → drainOnce; (в) немедленный
push после enqueue, если online. Смена сети НЕ прерывает активную доменную транзакцию (S12) —
drain работает только с уже закоммиченным outbox'ом.

Recovery при старте: все `status='sending'` → `'pending'` (процесс умер между mark и ack;
повтор безопасен — идемпотентность на приёмнике).

### 5.3 Receiver apply

```text
receiveBatch(envelope):
  if envelope.syncProtocolVersion < laneN - 1: return Rejected(code=protocol_too_old)  # S9
  if envelope.syncProtocolVersion > laneN:                                             # приёмник отстал: поток «вниз»
    return Rejected(code=protocol_too_new, retriable=true)                             # cloud→точка (§3: inbox живёт и на
        # точке; облако обновляется раньше точек). НЕ парсить items и НЕ парковать —
        # формат envelope новее lane не гарантирован; item'ы остаются pending у
        # отправителя, у приёмника — health-сигнал «узел требует обновления»
  acks = {}
  for item in envelope.items:
    db.transaction:                                      # атомарно: inbox + домен (§7.7)
      try insert sync_inbox(item, received_at=serverNow, status='pending')
      on UNIQUE(idempotency_key) violation:
        acks[item.key] = Accepted; continue              # дубль ретрая — уже принято, exactly-once effect
      adapter = registry.lookup(item.itemType)
      if adapter == null:                                # E-5: плагин не установлен/выключен
        inbox.status = 'parked_unknown_plugin'
        acks[item.key] = AcceptedParked(unknown_plugin); emit health-сигнал; continue
      if item.schemaVersion > adapter.schemaVersion:     # payload новее, чем умеет приёмник
        inbox.status = 'parked_schema'
        acks[item.key] = AcceptedParked(schema_ahead); continue
      resolved = resolveConflict(adapter, item)          # §5.4; может вернуть skip
      if resolved != skip: adapter.applyRemote(ctx, item)  # через команды/Ledger (S11);
                                                         # command envelope продолжает correlation_id item'а (S8)
      inbox.status = 'applied'
      acks[item.key] = Accepted
    on error: inbox.status='failed', fail_reason=...; acks[item.key]=Rejected(retriable=классификация)
  return SyncAck(acks)
```

Replay parked: при установке/включении плагина (`ext_plugin_org.enabled`) и при апгрейде
адаптера — `replayParked(itemType)`: пройти `parked_*` этого типа **в порядке id (ULID)**
тем же apply-путём. Это событие подписки — `PluginActivatedEvent` из `axioma_plugins`
слушает продуктовая сборка и зовёт `SyncEngine.replayParked` (сам sync на plugins не зависит — S1).

### 5.4 Конфликт-резолюция

```text
resolveConflict(adapter, item):
  switch adapter.conflictPolicy:
    appendOnly:                                # финансовые и все I2-таблицы (S5)
      if существует запись aggregate_id:       # append-only тип не может прийти повторно с др. контентом
        if payload идентичен: return skip      # безвредный повтор
        else: inbox.status='dead' + алерт (invariant violation); return skip
      return apply
    lastWriteWins:
      local = текущая локальная версия aggregate_id (если нет — apply)
      winner = сравнить (logical_version, updated_at, origin_node_id) лексикографически
               # НЕ только wall-clock (§7.2); origin_node_id — детерминированный tie-break
               # updated_at: у remote — item.entityUpdatedAt (колонка entity_updated_at §3),
               # у local — updated_at локальной сущности; created_at item'а в сравнении
               # НЕ участвует. Эти же значения пишутся в sync_conflict_log
               # (local_updated_at / remote_updated_at)
      append sync_conflict_log(...)            # S4, всегда, даже если победил remote
      emit SyncConflictResolvedEvent(...)      # S4: уведомление, не молчание
      return winner == remote ? apply : skip
    custom: делегировать ConflictResolver адаптера; лог+event обязательны те же
```

## 6. Пины библиотек

Канон — стек-локфайл 00 §6 (менять его brief не вправе; новые зависимости — только из списка
ниже, добавление в локфайл оформить при IT-8 как амендмент D12). RAG-проверка 2026-07-11,
Perplexity → pub.dev:

| Пакет | Версия | Статус | Источник |
|---|---|---|---|
| `drift` | 2.34.x (актуальная 2.34.1) | локфайл ✅, подтверждено | https://pub.dev/packages/drift |
| `drift_postgres` | 1.3.x (актуальная 1.3.1) | локфайл ✅ (риск R-11 «SQLite-first» — держать PG-паритет тестами) | https://pub.dev/packages/drift_postgres |
| `uuid` | 4.5.3 (v7 → ULID поверх, D29) | локфайл ✅, подтверждено | https://pub.dev/packages/uuid |
| `freezed` | 3.2.5 | локфайл ✅ | локфайл 00 §6 |
| `riverpod` | 3.2.1 (retry-механика ConflictResolver-провайдеров — v1 M2.1) | локфайл ✅ | локфайл 00 §6 |
| `connectivity_plus` | 7.2.0 | **новая зависимость** — добавить в локфайл; изолировать за `ConnectivityState`-абстракцией (Flutter-плагин ⇒ жить в продуктовой проводке или за интерфейсом в contracts, `axioma_no_flutter_in_domain`) | https://pub.dev/packages/connectivity_plus |
| `web_socket_channel` | 3.0.3 | **новая, опциональная** — только push-триггер drain'а, не канал доставки | https://pub.dev/packages/web_socket_channel |
| `retry` | 3.1.2 | **новая, опциональная** — либо своя backoff-функция (~20 строк, без зависимости; предпочтительно — меньше supply-chain) | https://pub.dev/packages/retry |
| `crypto` | 3.0.7 | **новая** — только если H9 потребует hash payload'а в ack; иначе не тащить | https://pub.dev/packages/crypto |
| `clock` | 1.1.2 | **новая** — инжектируемое время для тестов backoff/LWW (либо Clock из `axioma_utils`, если уже есть — предпочесть его) | https://pub.dev/packages/clock |

`isar` — ❌ (локфайл). `sqlite3_flutter_libs` — не тащить (локфайл: sqlite3 v3 без него).
Транспорт — поверх `BaseSdkClient` (`axioma_core`, транзитивно разрешён): auth/rate-limit/retry
сетевого уровня уже там, свой HTTP-клиент не заводить.

## 7. Известные ловушки (где ломаются предыдущие реализации)

1. **Событийный enqueue теряет данные.** Если outbox наполняется подписчиком EventBus после коммита доменной транзакции — краш в окне «commit → обработка события» молча теряет item. Обязателен транзакционный outbox (§5.1). Тест-оракул T7.
2. **LWW по wall-clock + clock skew.** Часы устройств расходятся на минуты; `updatedAt.isAfter()` в одиночку даёт недетерминированного победителя и «воскрешение» старых данных. Сравнение — кортеж `(logical_version, updated_at, origin_node_id)` (§5.4). Тест-оракул T4.
3. **connectivity ≠ reachability.** `connectivity_plus` сообщает состояние интерфейса (Wi-Fi есть), а не доступность сервера (captive portal, DNS, VPN-дыра). Перед drain — лёгкий probe (HEAD/ping endpoint с коротким timeout). Иначе батчи молотят retry впустую и жгут backoff.
4. **Head-of-line blocking от poison item.** Один вечно-Rejected item не должен останавливать всю очередь — но и переупорядочивать item'ы одной сущности нельзя. Решение §5.2: dead-letter снимает item из потока, per-aggregate ordering блокирует только его aggregate. Финансовые (appendOnly) item'ы в dead уходят только по non-retriable reject + алерт — не по счётчику попыток.
5. **Ранняя чистка инбокса ломает идемпотентность.** UNIQUE(idempotency_key) защищает от дублей, только пока строка жива. Retention `applied`-строк ≥ максимального горизонта ретраев отправителя (§3). Тест-оракул T3.
6. **Ack на весь батч вместо per-item.** При partial failure батч-ack заставляет ретраить успешные item'ы (нагрузка+риск) или терять неуспешные. Ack — map по idempotency_key (§4.2). Отсутствие ключа в ack = retry.
7. **Неатомарный apply на приёмнике.** Если inbox-insert и доменный apply в разных транзакциях: краш между ними = item «принят», но не применён (и повтор дедупнется — потеря!). Одна транзакция на item (§5.3). Тест-оракул T8.
8. **`sending`-лимб.** Краш между отметкой `sending` и получением ack: без recovery-правила item зависает навсегда. Startup-правило §5.2. Идемпотентность приёмника делает повтор безопасным.
9. **Тихий drop неизвестного плагина (E-5).** «Молчаливая потеря данных при синке — худший вид бага» (V3). Reject тоже плох: отправитель будет ретраить вечно. Правильно: park + AcceptedParked + health-сигнал + replay по активации плагина (§5.3).
10. **Тombstone против физического удаления.** Справочники «вниз» (AiFina→AiResto): удаление обязано ехать tombstone-item'ом; физический delete на источнике без tombstone = приёмник никогда не узнает. Адаптер обязан эмитить tombstone (поле в SyncItem, S6).
11. **SQLite-блокировки под drain.** Большая выборка/маркировка батча держит write-lock и подвешивает POS-кассу. Короткие транзакции: select батча → одна быстрая mark-транзакция → сеть ВНЕ транзакции → одна ack-транзакция. batchSize ограничен (дефолт 100).
12. **Payload-дрейф между диалектами.** JSON, сериализованный по-разному (порядок ключей, float-форматирование), ломает golden-паритет и хэши. Только `CanonicalJson` (`axioma_utils`) — сортированные ключи, без плавающих денег (I7). Тест-оракул T6.
13. **Минт нового correlation_id на приёмнике.** Приёмник продолжает `correlation_id` item'а (S8) — иначе рвётся сквозная линковка аудита (`authz_trace_ref`). Root минтится только если id отсутствует (легаси/внешний источник), и это логируется.

## 8. Тест-оракулы (обязаны существовать; CI-лейны 02 §6.1)

| # | Тест | Что именно проверяет | Лейн |
|---|---|---|---|
| T1 | unit: контракт очереди | `markSynced` — единственный путь из pending; idempotency_key immutable между ретраями (S3); backoff-расписание детерминировано на fake clock (attempt→next_attempt_at) | test:unit |
| T2 | **property: exactly-once effect** | генератор случайных сбоев (краш отправителя после mark/до ack; потеря ack; повтор батча ×N): для любой траектории каждый item применён на приёмнике **ровно один раз** (счётчик applyRemote == числу уникальных idempotency_key) | test:unit |
| T3 | property: retention-граница | ретрай item'а в пределах `idempotencyRetention` после apply → дедуп (Accepted, apply не вызван); чистка раньше retention — тест фиксирует запрет (чистильщик не трогает строки моложе горизонта) | test:unit |
| T4 | **property: LWW-детерминизм** | множество конфликтующих версий одной сущности, поданных во всех перестановках порядка прибытия → одно и то же финальное состояние; для каждого конфликта существует строка `sync_conflict_log` + эмитирован event (S4) | test:unit |
| T5 | unit: appendOnly-конфликт | повтор идентичного payload → skip без лога-ошибки; повтор с другим payload → dead + алерт, apply НЕ вызван (S5) | test:unit |
| T6 | **golden: протокол-векторы** | `test/golden/sync_protocol/v1/*.json` — эталонные envelope'ы: (a) `finance.journal_entry` (payment.closed-путь), (b) справочник вниз c tombstone, (c) `plg_*`-payload, (d) батч со смешанными ack. Сериализация бит-в-бит против golden-файлов (CanonicalJson); распарсенный envelope == исходной модели (roundtrip). Golden-файлы = приложение к H9-доку | golden |
| T7 | интеграционный: транзакционный outbox | инъекция краша между доменным коммитом и «обработкой события»: item обязан быть в outbox после рестарта (enqueue в той же транзакции, §5.1); негативный двойник: откат доменной транзакции ⇒ outbox пуст | test:matrix |
| T8 | интеграционный: атомарный apply | инъекция ошибки внутри applyRemote: строка inbox не в `applied`, доменных следов нет (rollback обеих частей); повторная доставка успешно применяет | test:matrix |
| T9 | contract: E-5 parking | item неизвестного `itemType` → `parked_unknown_plugin` + AcceptedParked + health-сигнал; регистрация адаптера + `replayParked` → applied в порядке ULID; item с `schemaVersion` выше адаптера → `parked_schema` | contract:plugin |
| T10 | contract: N−1 lane | envelope версии N и N−1 принимаются; N−2 → Rejected(protocol_too_old); N+1 → Rejected(protocol_too_new, retriable=true) без попытки парсинга items (§5.3); в обоих reject-кейсах item'ы НЕ потеряны у отправителя (остаются pending + алерт) | test:unit |
| T11 | matrix: диалект-паритет | `SyncSchemaModule` мигрирует на SQLite и PG; UNIQUE(idempotency_key) срабатывает на обоих; T2/T4 прогнаны на обоих диалектах | test:matrix |
| T12 | property: correlation | «нет sync-батча без correlation_id» и «applyRemote порождает команды с correlation_id item'а» (S8, INV-OBS-1) | test:unit |
| T13 | **replay-тест** (v2 §10) | полный повтор журнала передачи (все envelope'ы за сессию) на чистом приёмнике → состояние идентично эталонному (hash по каноническому дампу применённых сущностей) | test:matrix |
| T14 | unit: SLI-хуки | после enqueue `backlog_age`>0 и depth==N; после drain — depth падает, эмитирован drain-report через `ObservabilitySink`-fake; сигналы не бросают исключений при отсутствии синка (INV-OBS-2: телеметрия не роняет бизнес-логику) | test:unit |
| T15 | unit: ordering | per-aggregate: item'ы одной сущности уходят строго по logical_version, dead-letter одной сущности не блокирует другие (§7.4) | test:unit |

Покрытие: ядро пакета ≥85% unit (сквозной DoD Этапа 1/2). Все property-тесты — на
инжектированном `Clock` и seed-нумерованных генераторах (воспроизводимость падений).

## 9. DoD среза

1. Все инварианты S1–S14 покрыты кодом и тестами T1–T15; CI-лейны lint/test:unit/test:matrix/golden зелёные на SQLite+PG.
2. `dep_graph_check`: `axioma_sync → data` — единственное прямое ребро (S1); баррел = `SyncEngine`, `SyncableEntity` (re-export), `SyncStrategy`, `ConflictResolver` (02 §3.3).
3. Golden-векторы протокола v1 закоммичены и слинкованы из H9-дока (или H9-док создан с ними, если IT-7 ещё не выдал его).
4. `versions.yaml`: lane `syncProtocolVersion=1`; гейт `sync/protocol` реализован (S9).
5. SLI `sync.backlog_age`/`depth`/`drain` доступны через `ObservabilitySink`; сигнал `syncBacklog` пригоден для `ShellRuntimeState` (D81) — контракт, не UI.
6. Ни одного `double` в money-контексте payload'ов, ни одного raw SQL вне `axioma_data` (линты 02 §3.2 зелёные).
7. Handoff-заметка: что подтверждено/скорректировано против H9/ADR-007 + список отложенного (продуктовая проводка транспорта, Payment_Queue_Contract).
