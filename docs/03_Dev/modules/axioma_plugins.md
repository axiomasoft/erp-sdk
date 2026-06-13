---
type: module-spec
project: AxiomaErpSdk
module: axioma_plugins
layer: Core
deps: [axioma_core, axioma_events]
created: 2026-06-11
updated: 2026-06-11
---

# axioma_plugins

**Ответственность:** плагинная система — основной механизм расширения платформы (ТЗ §8.2, §9). Модуль = изолированный Dart-пакет, работающий только через официальный API ядра. Решение об изоляции: [[ADR-006 Plugin Isolation]].

## A. Интерфейс AxiomaPlugin

```dart
abstract class AxiomaPlugin {
  String get id;                       // "axioma_module_hookah"
  String get name;
  String get sdkConstraint;            // ">=1.2.0 <2.0.0"
  List<String> get subscribedEvents;

  Future<void> register(AxiomaContext context);  // страницы, actions, схемы, AI-tools
  Future<Map<String, dynamic>> handle(String eventType, Map<String, dynamic> ctx);
}
```

В `register()` модуль получает [[axioma_core]]-контекст и через него декларирует всё своё: маршруты ([[axioma_router]]), сущности ([[axioma_data]]), MCP-tools ([[axioma_mcp]]). Прямой импорт internals ядра невозможен — приватный SDK экспортирует только контрактный слой.

## B. Структура модуля (стандарт, ТЗ §9)

```text
my_custom_module/
├── module.json          # декларативный манифест
├── config.dart          # точка регистрации модуля в SDK
├── mcp_tools.dart       # описание AI-инструментов
├── pubspec.yaml
└── src/
    ├── models/          # ORM-сущности
    ├── controllers/     # доменная логика, хуки, обработчики
    └── views/           # экраны на базе SDK UI
```

```json
{
  "id": "axioma_module_hookah",
  "name": "Кальянный модуль",
  "version": "0.3.1",
  "sdk": ">=1.2.0 <2.0.0",
  "permissions": ["orders.write", "menu.read"],
  "entities": ["hookah_session"],
  "mcp_tools": ["hookah_open_session"]
}
```

Манифест — источник истины для реестра: права, сущности и tools заявляются декларативно, ядро отклоняет на рантайме всё незаявленное.

## C. PluginRegistry

```dart
final registry = PluginRegistry(context);
await registry.load(HookahPlugin());   // проверка sdkConstraint → register()
registry.unload('axioma_module_hookah'); // снимает подписки, маршруты, tools
```

- Несовместимая версия SDK → отказ загрузки с понятной диагностикой, не runtime-падение.
- Конфликт id сущности/маршрута между модулями → ошибка на этапе `registerModules` lifecycle.
- Каждый модуль тестируем изолированно: `FakeAxiomaContext` входит в SDK (ТЗ §9.2).

## D. Требования к модулю (ТЗ §9.2)

- Минимальная связанность с внутренностями ядра; полная типизация, null safety.
- Пригоден к автогенерации AI-агентом (стандартная структура — основа шаблонов).
- Явная совместимость с версией SDK (`sdkConstraint` + `module.json`).
- Запрещено: raw SQL, обход финансового API, подмена UI-контрактов (ТЗ §20.2).

## E. Roadmap: скриптовые расширения

Лёгкая кастомизация без компиляции — JS/Lua-скрипты из БД в песочнице:

```dart
final result = await jsSandbox.run(
  script: discountScript,     // текст скрипта из БД
  context: order.toJson(),    // контекст заказа
);
final modifiedOrder = Order.fromJson(result);
```

Песочница получает JSON-снимок, не объекты ядра; квоты CPU/времени обязательны. Статус — после MVP, детали в [[ADR-006 Plugin Isolation]].

## Используют

[[AiFina]] (модули отчётности, интеграции банков), [[AiResto]] (отраслевые модули: кальяны, доставка, лояльность), кастомные `axioma_module_*` пакеты.
