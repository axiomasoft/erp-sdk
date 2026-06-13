---
type: module-spec
project: AxiomaErpSdk
module: axioma_ui
layer: UI
deps: [axioma_core, axioma_router, axioma_utils]
created: 2026-06-11
updated: 2026-06-11
---

# axioma_ui

**Ответственность:** единый UX-контракт платформы (ТЗ §12) — дизайн-токены, сетка, каталог бизнес-виджетов. Модуль не верстает свободно: он собирает экраны из официальных компонентов, иначе визуальная консистентность экосистемы разрушается.

## A. Дизайн-токены

```text
tokens/
├── colors.dart        # палитра, semantic-роли (danger/success/warning)
├── typography.dart    # шрифтовые стили
└── spacing.dart       # отступы, радиусы, elevation
```

Темы продуктов ([[AiFina]] / [[AiResto]]) — переопределение токенов, не компонентов: один виджет выглядит «по-фински» и «по-ресторанному» без форка кода.

## B. CoreResponsiveGrid (grid-first, ТЗ §12.2)

```dart
CoreResponsiveGrid(
  children: [
    GridCell(span: Span(mobile: 12, tablet: 6, desktop: 3), child: KpiCard(...)),
    GridCell(span: Span(mobile: 12, desktop: 9), child: OrdersTable(...)),
  ],
)
```

Стандартный способ сборки любого экрана: предсказуемое поведение mobile/tablet/desktop из одной декларации. Унифицированная модель — также основа для генерации экранов AI-агентами (хаотичная ручная вёрстка не генерируема).

## C. Каталог бизнес-виджетов (ТЗ §12.3)

| Группа | Виджеты |
|:---|:---|
| Контекст | выбор организации, подразделения, склада; селектор кассы |
| Аналитика | KPI-карточки, `DataTableWidget`, bar/line/pie charts |
| Документы | формы документов, `CurrencyInput` (маска Money), `StatusBadge` |
| Операции | виджеты заказов, столов, чеков, позиций меню, сотрудников, проводок |

```dart
OrderCard(order, onTap: ...);                       // AiResto: зал
JournalEntryRow(entry, showReference: true);        // AiFina: журнал проводок
CurrencyInput(value: price, onChanged: ...);        // ввод суммы → Money, не double
```

Каталог — главный экономический рычаг UI-слоя: отраслевые экраны собираются из готовых блоков, а не рисуются заново (ТЗ §12.3).

## D. ExtensionSlotWidget

```dart
ExtensionSlot(id: 'order_card.footer')   // модули регистрируют контент через context.ui
```

UI-точки встраивания модулей: слот рендерит зарегистрированные расширения с учётом прав; адресация слотов — контракт [[axioma_router]] §C.

## E. Roadmap: UI Factory (ТЗ §12.4)

Динамическая фабрика интерфейсов — задел low-code конструктора:

```dart
final widget = UiFactory.build(jsonSchema);
// 1) валидация схемы  2) сборка нативного дерева из официальных компонентов
// 3) fallback-виджет для неизвестных типов (не падение)
```

Конструктор интерфейсов работает только поверх SDK-компонентов — самодельные виджеты в схему не внедряются. Статус — после MVP обоих продуктов.

## Используют

[[AiFina]] (кабинет собственника, отчётные экраны), [[AiResto]] (POS, зал, KDS), все `axioma_module_*` (views только на SDK UI — ТЗ §20.2).
