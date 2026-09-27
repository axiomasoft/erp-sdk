# H9 — Sync Protocol Contract

**Статус:** ready · **lane:** `syncProtocolVersion=1` · **потребитель:** IT-8 / M2.1 `axioma_sync`.

Контракт определяет наблюдаемое поведение offline-first синхронизации. Реализация очереди, транспорта и таблиц принадлежит M2.1; продуктовая маршрутизация между точкой, локальным authority-узлом и облаком находится за этим контрактом. Локальная доменная транзакция продолжается при потере сети; синхронизируются уже закоммиченные изменения.

Источники: [мастер-план §12.2 H9](../../plans/erp/00_MASTER_PLAN_V3.md), [v2 §8.1–8.2, §15 №6](../../plans/erp/legacy/axioma-plan-v2.md), [архитектура §2.2, §2.4, §8.4](../../plans/erp/02_Codebase_Architecture.md), [brief M2.1 §§2–5](../../plans/erp/briefs/M2-1-sync.md), ADR-007. При реализации M2.1 этот документ задаёт формат и гарантии, brief — алгоритмы и размещение кода.

## 1. Envelope и ownership

Передача состоит из `SyncEnvelope` с пакетным заголовком и списком `SyncItem`. Имена ниже — имена полей контракта; сериализация должна быть канонической (`CanonicalJson`). `orgId` обязателен в заголовке **и** в каждом item; приёмник отвергает item с чужим `orgId` до доменного применения. Один пакет не смешивает организации. Идентификаторы записей — ULID в текстовом виде.

| Уровень | Обязательные поля | Смысл |
|:--|:--|:--|
| Пакет | `syncProtocolVersion`, `batchId`, `correlationId`, `orgId`, `originNodeId`, `items` | Отдельный version lane, идентификатор отправки, сквозная трасса, организация и источник. `batchId` не служит ключом дедупликации отдельных item'ов. |
| Item | `id`, `orgId`, `idempotencyKey`, `itemType`, `aggregateId`, `schemaVersion`, `payload`, `originNodeId`, `originDeviceId`, `originSessionId`, `logicalVersion`, `entityUpdatedAt`, `tombstone`, `correlationId`, `createdAt` | Уникальная отправка, тип и ID сущности, версия payload, происхождение, логическая версия, время изменения сущности, маркер удаления, трасса и UTC-время постановки в очередь. `causationId` передаётся, когда есть породившая команда. |

Семантические поля из постановки P3.1 не создают вторую схему: `org_id` = `orgId`; `entity` = (`itemType`, `aggregateId`); `version` = (`logicalVersion`, `schemaVersion`); `op` = обновление или tombstone по `tombstone`; `occurred_at` = `createdAt` item'а. Для выбора победителя LWW используется отдельное `entityUpdatedAt`, а не время постановки item'а. `schemaVersion` относится к `itemType` и не заменяет `syncProtocolVersion`. Локальная запись сохраняет ownership-поля v2 §8.2, включая `syncState`; состояние очереди не является частью доменного payload.

`payload` — JSON-safe данные доменного адаптера. Денежные величины передаются целыми minor units, без `double`. Удаление синхронизируемой сущности передаётся tombstone-item'ом; физическое удаление на источнике без такого item'а не выражает удаление для приёмника. Порядок по одной сущности следует `logicalVersion`; неуспех одного aggregate не переставляет его последующие item'ы.

`correlationId` item'а наследуется от породившей команды и продолжается при применении на приёмнике вместе с `causationId`. Приёмник не создаёт новый root для уже трассированного item'а.

## 2. Идемпотентность и подтверждение

Отправитель создаёт `idempotencyKey` один раз при enqueue в той же локальной транзакции, что и доменную запись. Ключ не меняется при retry, смене `batchId` или восстановлении процесса. Item покидает отправляющую очередь как доставленный только после подтверждения по **его** ключу; отсутствие item в ответе означает retry. Ответ пакета — отображение `idempotencyKey → Accepted | AcceptedParked(reason) | Rejected(code, retriable)`.

Приёмник дедуплицирует по `idempotencyKey`. Запись в inbox и доменное применение атомарны для каждого item: повтор уже принятого ключа подтверждается без повторного эффекта. Принятые inbox-записи хранятся не меньше максимального горизонта retry отправителя; parked-записи автоматически не удаляются. Потерянный ack и повтор всей партии не удваивают эффект. `Rejected` не означает доставку: item остаётся у отправителя до исправления причины или явного non-retriable dead-letter с сигналом; для финансовых append-only item'ов исчерпание счётчика retry само по себе не удаляет запись.

## 3. Конфликты: LWW с историей

Для изменяемой сущности с политикой `lastWriteWins` сравнивается кортеж `(logicalVersion, entityUpdatedAt, originNodeId)` лексикографически. `entityUpdatedAt` — время изменения сущности у соответствующей стороны; `createdAt` item'а в выборе победителя не участвует. Tie-break по `originNodeId` делает исход детерминированным при разных порядках доставки. Каждое обнаруженное расхождение версий заносится в append-only `sync_conflict_log` с локальной/удалённой версиями и временами, решением и `correlationId`; событие `SyncConflictResolvedEvent` уведомляет о результате, даже когда победила удалённая версия. Молчаливое разрешение запрещено.

Адаптер может задать `custom` resolver, но история и событие остаются обязательными. Для `appendOnly` типов, включая финансовые записи, LWW не применяется: идентичный повтор пропускается, а тот же `aggregateId` с отличающимся payload означает нарушение инварианта, dead-letter и алерт без доменного применения. Исправление финансовой записи происходит сторно, не конфликтным перезаписыванием.

## 4. Плагинные payload'ы и E-5

`axioma_sync` не импортирует finance, fiscal или plugins. Интерфейс `SyncableEntity` находится в `axioma_contracts`, реэкспортируется `axioma_sync`; пакет-владелец реализует адаптер с `itemType`, `schemaVersion`, `conflictPolicy`, `toSyncPayload` и `applyRemote`, а продуктовая сборка регистрирует его. Применение идёт через доменные команды/репозитории. Тип плагинного item'а имеет префикс `plg_<plugin_key>.<entity>`.

Если адаптер для `itemType` отсутствует или плагин выключен, приёмник сохраняет исходный item в `parked_unknown_plugin`, возвращает `AcceptedParked(unknown_plugin)` и выдаёт health-сигнал. Если `schemaVersion` payload новее поддерживаемой адаптером, состояние — `parked_schema` и ответ `AcceptedParked(schema_ahead)`. `AcceptedParked` подтверждает безопасное хранение, **не** доменное применение. Ни drop, ни бесконечный reject/retry неизвестного payload недопустимы. После регистрации/обновления адаптера `replayParked(itemType)` применяет сохранённые item'ы в порядке ULID через обычный idempotent apply-путь; sync-ядро не зависит от lifecycle плагина напрямую.

## 5. Версия протокола и совместимость N−1

`syncProtocolVersion` — независимый lane в `versions.yaml` (текущее значение 1). Приёмник версии N принимает пакеты N и N−1. Версия N−2 и старше отвергается явным `protocol_too_old`; версия выше N — `protocol_too_new` с `retriable=true`. При неизвестной версии пакет отвергается **до разбора items**: новая форма envelope не считается безопасной для parking. Отправитель сохраняет все item'ы pending и показывает сигнал о несовместимости/необходимости обновления узла; тихая потеря запрещена. N−1-политика относится к envelope; `schemaVersion` каждого `itemType` проверяется отдельно по правилу §4.

При N=1 допустима только версия 1: нулевой версии нет. Смена lane не выводится из `sdkVersion`, `schemaVersion` БД или `pluginManifestVersion`.

## Граница проверки M2.1

M2.1 должен закрепить этот формат golden-векторами и roundtrip, проверить idempotent effect при потерянном ack, SQLite/PG паритет, детерминированность LWW, append-only конфликт, E-5 parking/replay и N−1 gate. Транспорт (HTTP/WS), интервалы drain, миграции таблиц и продуктовые маршруты выбираются в реализации согласно brief M2.1; этот контракт не задаёт их публичный API.

## 6. IT7 lifecycle

Contract revision: `it7-sync/1`; wire lane unchanged `syncProtocolVersion=1`.
Sole owner H9: axioma_sync protocol maintainer. Producer: transactional local
outbox/domain adapter; consumer: receiver inbox/domain adapter. States:
pending → in-flight → acknowledged or pending(retriable), parked on receiver
per §4, non-retriable → explicit dead-letter with health. Lost ack returns
pending with original key. Incompatible envelope rejected before parking/apply;
financial duplicates/conflicting payloads follow §2–3. Recovery: reconnect,
compatibility repair, replayParked through original idempotent path, no drop.
Acceptance remains §Граница проверки M2.1. For revoked devices/auth expiry the
product transport verifies H3 before accepting a command/apply; this amendment
adds no field or competing envelope format. Documentation does not prove runtime.
