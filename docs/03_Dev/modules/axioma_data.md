---
type: module-spec
project: AxiomaErpSdk
module: axioma_data
layer: Data
deps: [axioma_core, axioma_utils]
created: 2026-06-11
updated: 2026-06-11
---

# axioma_data

**Ответственность:** строго контролируемый слой данных — schema API, регистрация сущностей, CRUD-репозитории, миграции. **Raw SQL в модулях запрещён** — архитектурный инвариант (ТЗ §10), обеспечивается отсутствием низкоуровневого API в публичном контракте.

## A. Schema API и регистрация сущностей

```dart
context.data.registerSchema(EntitySchema(
  name: 'hookah_session',
  module: 'axioma_module_hookah',     // изолированное пространство имён
  fields: {
    'table_id':  Field.ref('table'),
    'started_at': Field.dateTime(indexed: true),
    'total':     Field.money(),       // Money из axioma_utils, не double
  },
  relations: [Relation.belongsTo('order')],
));
```

- Сущности модулей живут в собственном namespace: модуль А не видит таблицы модуля Б без явного контракта.
- Спец-сущности (финансовые) получают ограничения ядра: insert-only, без `update/delete` — см. [[axioma_finance]].

## B. Shared domain models

Единые DTO экосистемы — изменение структуры здесь автоматически обновляет контракт между продуктами:

```text
models/
├── organization.dart   # организация / юр. лицо
├── user.dart           # пользователь + роль
├── counterparty.dart   # контрагент (поставщик / покупатель)
├── transaction.dart    # финансовая транзакция
├── account.dart        # счёт плана счетов (AiFina)
├── order.dart          # заказ (AiResto)
├── order_item.dart     # позиция заказа
├── product.dart        # номенклатура / блюдо
├── modifier.dart       # модификатор блюда
└── currency.dart       # валюта + курс
```

Один формат JSON-сериализации → [[AiResto]] и [[AiFina]] не расходятся в данных при синхронизации.

## C. Репозитории

```dart
final repo = context.data.repository<Order>();

final page = await repo.query()
    .where('status', isEqualTo: OrderStatus.open)
    .orderBy('created_at', descending: true)
    .paginate(Pagination(page: 1, perPage: 50));

await repo.save(order);          // CRUD только через репозиторий
await repo.delete(order.id);     // для финансовых сущностей — запрещено ядром
```

Индексы, связи, фильтрация, сортировка, пагинация — декларативно через query builder; никакой конкатенации SQL-строк в модулях физически не существует.

## D. Миграции

```dart
class AddHookahDuration extends SchemaMigration {
  @override
  String get version => '0.3.0';
  @override
  Future<void> up(SchemaBuilder schema) =>
      schema.alter('hookah_session', (t) => t.addField('duration_min', Field.int()));
}
```

Миграции контролируются ядром: исполняются на этапе `migrate` lifecycle ([[axioma_core]]), версионируются вместе с модулем, downgrade не поддерживается (только forward + сторно-данные).

## E. Offline + online

Один и тот же репозиторный API поверх двух бэкендов: локальная БД (POS-контур [[AiResto]]) и облачное хранилище ([[AiFina]]). Режим определяется `workspace.mode`; накопленные офлайн-изменения передаёт [[axioma_sync]]. Модуль не пишет разный код для офлайна и облака.

## Используют

[[AiFina]], [[AiResto]], все модули с собственными сущностями; внутри SDK — [[axioma_finance]] (журнал), [[axioma_sync]] (очередь).
