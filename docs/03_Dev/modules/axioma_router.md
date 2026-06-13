---
type: module-spec
project: AxiomaErpSdk
module: axioma_router
layer: Core
deps: [axioma_core]
created: 2026-06-11
updated: 2026-06-11
---

# axioma_router

**Ответственность:** роутер и публичные точки встраивания (ТЗ §8.4). Модуль не «рисует куда хочет» — он декларирует, *что* и *в какое именно место* добавить; ядро владеет навигацией и раскладкой.

## A. Роутер

```dart
context.router.registerPage(
  '/hookah/sessions',
  builder: (ctx) => HookahSessionsPage(),
  permission: 'hookah.read',          // маршрут невидим без права
);
context.router.go('/orders/42');      // типизированная навигация
```

Маршруты модулей живут в собственном пространстве; конфликт путей — ошибка на этапе регистрации.

## B. Extension points (ТЗ §8.4)

| Точка | Что встраивается |
|:---|:---|
| Pages | полноценные страницы модуля |
| Dashboard widgets | KPI-карточки, сводки на главной |
| Sidebar / topbar actions | пункты меню, кнопки действий |
| Entity cards | блоки на карточке сущности (заказ, контрагент) |
| Entity tabs | табы внутри объекта |
| Context actions | действия в контекстном меню сущности |
| Lifecycle hooks | `before*`-хуки доменных операций (отменяемые) |

AI tools и webhooks регистрируются через те же декларации, но исполняются в [[axioma_mcp]] и [[axioma_events]].

## C. Тонкая адресация точек встраивания

Требование основателя: модуль должен уметь вставить пункт меню **в определённое место**, добавить пункт **контекстного меню по правой кнопке** и навесить обработку событий — а не просто «дописаться в конец списка».

```dart
// Пункт меню — после конкретного якоря
context.ui.menu.insert(
  MenuItem(id: 'hookah.sessions', title: 'Кальяны', route: '/hookah/sessions'),
  anchor: MenuAnchor.after('orders'),       // или .before(...), .intoGroup('sales')
);

// Контекстное меню сущности (правая кнопка / long-press)
context.ui.contextMenu.register(
  forEntity: 'order',
  item: ContextAction(
    id: 'order.split',
    title: 'Разделить чек',
    visibleWhen: (order) => order.status == OrderStatus.open,
    onTap: (order) => splitFlow.start(order),
  ),
);

// Отменяемый lifecycle hook
context.hooks.before<OrderClosing>((e) =>
    e.order.hasUnpaidItems ? HookResult.cancel('Есть неоплаченные позиции') : HookResult.ok);
```

Якоря (`MenuAnchor`, позиции в группах) — часть публичного контракта SDK и версионируются вместе с ним; переименование якоря = breaking change.

## D. Правила

- Все точки встраивания права-зависимы: элемент без права пользователя не рендерится.
- Порядок при равных якорях детерминирован (по `id` модуля) — нет «гонки меню» между плагинами.
- Удаление/подмена чужих пунктов запрещены — только добавление в свои якоря.

## Используют

[[AiFina]] (dashboard собственника, табы отчётов), [[AiResto]] (POS-экраны, контекстные действия по столам/заказам), все `axioma_module_*`.
