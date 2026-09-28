---
type: blueprint
plan: ERP-IMPL
id: BP-P1.6-axioma-lints
verified: 2026-07-12
canon:
  - "05-Projects/03-Packages/AxiomaErpSdk/plans/erp/02_Codebase_Architecture.md §3.2 — таблица линтов (правила дословно)"
  - "05-Projects/03-Packages/AxiomaErpSdk/plans/erp/02_Codebase_Architecture.md §3.1 — нормативная матрица зависимостей (для dep_graph_check)"
rag: "05-Projects/03-Packages/AxiomaErpSdk/plans/ERP-IMPL/findings/RAG-P1-custom-lint.md — ПРОЧИТАН (custom_lint 0.8.1 / analyzer ^8; ⛔ гейт-конфликт с drift_dev 2.34 (analyzer ^13); native-fallback §2.6)"
consumers: [P1.6, P2.9]
depends_on: [P1.1 (репо), P1.2 (root pubspec, melos), P1.3 (scaffold tools/, стабы пакетов)]
---

# BP-P1.6 — tools/axioma_lints: базовые 5 линтов IT-0 + dep_graph_check

## 0. ГЕЙТ-0 — резолв-проба (выполнить ПЕРВЫМ шагом P1.6, до любого кода)

RAG-вердикт: custom_lint 0.8.1 пинит analyzer ^8.0.0, drift_dev 2.34.x требует analyzer ^13.0.0 —
**в одном pub-резолве не живут**; synthetic client custom_lint наследует граф проекта, изоляции нет.
Pub workspace усугубляет: dev_deps ВСЕХ членов резолвятся вместе.

```bash
# в любом workspace-пакете, где есть drift_dev (axioma_data):
dart pub add --dev custom_lint:^0.8.1
```

- **Solver прошёл** → путь custom_lint целиком (этот blueprint как написано, секции 1–6).
- **Solver упал** (ожидаемо) → секции 1–5 остаются валидными для **автономного контура**
  (tools/axioma_lints + fixtures ВНЕ workspace — конфликта нет, CI-джоб на фикстурах работает),
  но workspace-wide IDE-подключение (секция 6.2) недостижимо → **Escalation Needed** в item P1.6:
  решение уровня плана — native analyzer plugins (RAG §2.6, Dart ≥3.10; логика правил ниже
  переносится 1:1, меняется только обвязка Plugin/AnalysisRule/visitor). Пинить drift_dev ради
  custom_lint — ЗАПРЕЩЕНО (RAG §2.0). dependency_overrides «чтобы решилось» — ЗАПРЕЩЕНО (RAG §2.7.4).
- В любом исходе: `tools/axioma_lints` и `tools/axioma_lints_fixtures` **НЕ включать** в
  `workspace:`-список корневого pubspec (стоят на analyzer ^8; заразят резолв монорепо).

## 1. Дерево папок

```
tools/
├── axioma_lints/                        # НЕ член workspace
│   ├── pubspec.yaml
│   ├── analysis_options.yaml            # include very_good_analysis, без самонаведения custom_lint
│   ├── lib/
│   │   ├── axioma_lints.dart            # entrypoint: имя файла = имя пакета (обязательно)
│   │   └── src/
│   │       ├── no_double_money.dart
│   │       ├── no_raw_sql.dart
│   │       ├── no_autoincrement.dart
│   │       ├── no_temporal_update.dart
│   │       └── no_src_import.dart
│   └── test/
│       └── fixtures_smoke_test.dart     # гоняет `dart run custom_lint` на fixtures-пакете
├── axioma_fixture_dep/                  # мини-пакет-«чужак» для no_src_import/no_temporal_update
│   ├── pubspec.yaml
│   └── lib/
│       ├── axioma_fixture_dep.dart      # баррел: экспортирует Temporal + публичный хелпер
│       └── src/
│           ├── annotations.dart         # class Temporal { const Temporal(); }
│           └── private_impl.dart        # приватный файл для bad-фикстуры no_src_import
├── axioma_lints_fixtures/               # НЕ член workspace
│   ├── pubspec.yaml
│   ├── analysis_options.yaml            # плагин-секция (см. 6.1)
│   ├── lib/
│   │   └── src/
│   │       └── own_private.dart         # для good-фикстуры no_src_import (свой src разрешён)
│   └── test/
│       └── fixtures/
│           ├── no_double_money/{bad,good}.dart
│           ├── no_raw_sql/{bad,good}.dart
│           ├── no_autoincrement/{bad,good}.dart
│           ├── no_temporal_update/{bad,good}.dart
│           └── no_src_import/{bad,good}.dart
└── dep_graph_check/                     # чистый Dart, analyzer не тянет — можно в workspace
    ├── pubspec.yaml
    ├── bin/dep_graph_check.dart
    ├── lib/dep_graph_check.dart         # матрица §3.1 + closure + checkWorkspace()
    └── test/dep_graph_check_test.dart
```

## 2. pubspec'ы

`tools/axioma_lints/pubspec.yaml` (версии — verified RAG 2026-07-12):

```yaml
name: axioma_lints
description: Внутренние линты Axioma ERP — money/SQL/PK/темпоральность/приватность src.
publish_to: none
version: 0.1.0

environment:
  sdk: ">=3.9.0 <4.0.0"

dependencies:
  analyzer: ^8.0.0          # пин продиктован custom_lint_builder 0.8.1 — не поднимать
  analyzer_plugin: ^0.13.0
  custom_lint_builder: ^0.8.1

dev_dependencies:
  custom_lint: ^0.8.1
  test: ^1.25.0
```

`tools/axioma_lints_fixtures/pubspec.yaml` (⚠ НИКАКОГО drift_dev — только runtime drift, он analyzer не тянет):

```yaml
name: axioma_lints_fixtures      # префикс axioma_ ОБЯЗАТЕЛЕН: гейты правил по имени пакета
publish_to: none
environment: { sdk: ">=3.9.0 <4.0.0" }
dependencies:
  drift: ^2.34.1                 # пин из P1-stack-lockfile-rag; runtime-only
  axioma_fixture_dep: { path: ../axioma_fixture_dep }
dev_dependencies:
  custom_lint: ^0.8.1
  axioma_lints: { path: ../axioma_lints }
```

`tools/axioma_fixture_dep/pubspec.yaml`: `name: axioma_fixture_dep`, `publish_to: none`, sdk-констрейнт тот же, зависимостей нет.

`tools/dep_graph_check/pubspec.yaml`: `name: dep_graph_check`, `publish_to: none`, deps: `yaml: ^3.1.0`; dev: `test: ^1.25.0`.

## 3. Entrypoint + 5 правил

`lib/axioma_lints.dart`:

```dart
import 'package:custom_lint_builder/custom_lint_builder.dart';

import 'src/no_autoincrement.dart';
import 'src/no_double_money.dart';
import 'src/no_raw_sql.dart';
import 'src/no_src_import.dart';
import 'src/no_temporal_update.dart';

PluginBase createPlugin() => _AxiomaLinter();

class _AxiomaLinter extends PluginBase {
  @override
  List<LintRule> getLintRules(CustomLintConfigs configs) => const [
        AxiomaNoDoubleMoney(),
        AxiomaNoRawSql(),
        AxiomaNoAutoincrement(),
        AxiomaNoTemporalUpdate(),
        AxiomaNoSrcImport(),
      ];
}
```

⚠ analyzer 8 = новая element-модель под КОРОТКИМИ именами: `node.methodName.element`,
`type.element`, `el.library`, `node.declaredFragment?.element`. НЕ использовать
`staticElement`/`element2`/`element3`/`library2` (V1 удалена, `*2/*3` deprecated) — интернет-примеры
до 2025 массово используют старые имена, не копировать. Репорт — только `reporter.atNode(...)`.

### 3.1 axioma_no_double_money (`lib/src/no_double_money.dart`)

Канон §3.2: «`double` в любом money/rate-контексте = ошибка» (ADR-008/I7). Объём v1 (P1.6, по RAG §3):
тип-based полный бан `double`-деклараций во всех `axioma_*`-пакетах, точечные легитимные случаи —
`// ignore: axioma_no_double_money`; сужение до money-контекстов (по типам Money/Rate в сигнатуре) — P2.9.

```dart
import 'package:analyzer/error/error.dart';
import 'package:analyzer/error/listener.dart';
import 'package:custom_lint_builder/custom_lint_builder.dart';

class AxiomaNoDoubleMoney extends DartLintRule {
  const AxiomaNoDoubleMoney() : super(code: _code);

  static const _code = LintCode(
    name: 'axioma_no_double_money',
    problemMessage: 'double запрещён в money/rate-контексте (ADR-008/I7): '
        'бинарная плавающая точка теряет копейки.',
    correctionMessage: 'Используй Money (int minor units) / Decimal из axioma_contracts.',
    errorSeverity: ErrorSeverity.ERROR, // в 8.x alias DiagnosticSeverity; при deprecation warning — переименовать
  );

  static const _double = TypeChecker.fromUrl('dart:core#double');
  // Flutter-геометрия — легитимный double; деньги в UI приходят уже как Money.
  // Решение-скоуп v1: зафиксировать в Completion Notes; пересмотр — P2.9.
  static const _exemptPackages = {'axioma_ui'};

  @override
  void run(CustomLintResolver resolver, ErrorReporter reporter,
      CustomLintContext context) {
    final pkg = context.pubspec.name;
    if (!pkg.startsWith('axioma_') || _exemptPackages.contains(pkg)) return;

    // ЕДИНСТВЕННЫЙ подписчик на декларации переменных: VariableDeclaration
    // покрывает и локальные, и поля (внутри FieldDeclaration), и top-level —
    // отдельный addFieldDeclaration дал бы ДВОЙНОЙ репорт.
    context.registry.addVariableDeclaration((node) {
      final t = node.declaredFragment?.element.type;
      if (t != null && _double.isExactlyType(t)) reporter.atNode(node, code);
    });
    context.registry.addSimpleFormalParameter((node) {
      final t = node.declaredFragment?.element.type ?? node.type?.type;
      if (t != null && _double.isExactlyType(t)) reporter.atNode(node, code);
    });
    context.registry.addMethodDeclaration((node) {
      final t = node.returnType?.type;
      if (t != null && _double.isExactlyType(t)) {
        reporter.atNode(node.returnType!, code);
      }
    });
    context.registry.addFunctionDeclaration((node) {
      final t = node.returnType?.type;
      if (t != null && _double.isExactlyType(t)) {
        reporter.atNode(node.returnType!, code);
      }
    });
  }
}
```

Edge-cases: `for (double x in xs)` — `DeclaredIdentifier`, не ловится (v1, задокументировать);
`double`-литералы в выражениях без декларации — не ловятся (v1); `double?` — `isExactlyType`
сверяет по element, nullable ловится ✓; typedef/`num` — вне охвата v1.

### 3.2 axioma_no_raw_sql (`lib/src/no_raw_sql.dart`)

Канон §3.2: «`customStatement/customSelect/customUpdate` вне `packages/axioma_data/lib/src/` = ошибка» (ADR-006).
Расширение до полного drift-семейства `custom*` (`customInsert`, `customWriteReturning`) — тот же
запрет по духу ADR-006, superset канона (отметить в Completion Notes).

```dart
import 'package:analyzer/error/error.dart';
import 'package:analyzer/error/listener.dart';
import 'package:custom_lint_builder/custom_lint_builder.dart';

class AxiomaNoRawSql extends DartLintRule {
  const AxiomaNoRawSql() : super(code: _code);

  static const _code = LintCode(
    name: 'axioma_no_raw_sql',
    problemMessage: 'Raw SQL (custom*) разрешён только в packages/axioma_data/lib/src/ '
        '(ADR-006: единственный дом dialect-слоя).',
    correctionMessage: 'Перенеси запрос в dialect-слой axioma_data или используй типизированный API Drift.',
    errorSeverity: ErrorSeverity.ERROR,
  );

  static const _banned = {
    'customStatement', 'customSelect', 'customUpdate',
    'customInsert', 'customWriteReturning',
  };

  @override
  void run(CustomLintResolver resolver, ErrorReporter reporter,
      CustomLintContext context) {
    // Гейт по имени пакета (надёжнее голого пути: uri.path бывает absolute/pub-cache)
    // + путь /lib/src/ — вместе это ровно канон «packages/axioma_data/lib/src/».
    if (context.pubspec.name == 'axioma_data' &&
        resolver.source.uri.path.contains('/lib/src/')) {
      return;
    }
    context.registry.addMethodInvocation((node) {
      if (!_banned.contains(node.methodName.name)) return;
      // Подтверждаем drift: одноимённый метод чужого класса — не нарушение.
      final lib = node.methodName.element?.library?.uri.toString() ?? '';
      if (!lib.startsWith('package:drift/')) return;
      reporter.atNode(node.methodName, code);
    });
  }
}
```

Edge-cases: false-negative на tear-off (`final f = db.customSelect;`) — v1 принимаем;
`axioma_data/lib/` вне `src/` (баррел) — правило ДЕЙСТВУЕТ (канон дословно).

### 3.3 axioma_no_autoincrement (`lib/src/no_autoincrement.dart`)

Канон §3.2: «`autoIncrement()` в Drift-таблицах = ошибка; PK — ULID TEXT» (D29/ADR-023).

```dart
import 'package:analyzer/error/error.dart';
import 'package:analyzer/error/listener.dart';
import 'package:custom_lint_builder/custom_lint_builder.dart';

class AxiomaNoAutoincrement extends DartLintRule {
  const AxiomaNoAutoincrement() : super(code: _code);

  static const _code = LintCode(
    name: 'axioma_no_autoincrement',
    problemMessage: 'autoIncrement() запрещён: PK — только клиентский ULID TEXT '
        '(бит-в-бит паритет SQLite/PG, offline-first merge; D29/ADR-023).',
    correctionMessage: 'Используй text().clientDefault(() => newUlid())().',
    errorSeverity: ErrorSeverity.ERROR,
  );

  @override
  void run(CustomLintResolver resolver, ErrorReporter reporter,
      CustomLintContext context) {
    context.registry.addMethodInvocation((node) {
      if (node.methodName.name != 'autoIncrement') return;
      final invokedLib = node.methodName.element?.library?.uri.toString() ?? '';
      final targetLib = node.realTarget?.staticType?.element?.library?.uri
              .toString() ?? '';
      final isDrift = invokedLib.startsWith('package:drift/') ||
          targetLib.startsWith('package:drift/');
      if (!isDrift) return;
      reporter.atNode(node.methodName, code);
    });
  }
}
```

Edge-case: `integer().autoIncrement()()` — двойной вызов: `addMethodInvocation` ловит внутренний
`autoIncrement()`; внешний `()` — `FunctionExpressionInvocation`, его не трогать.

### 3.4 axioma_no_temporal_update (`lib/src/no_temporal_update.dart`)

Канон §3.2: «`update()/delete()` на таблицах, помеченных `@Temporal` = ошибка (только TemporalRepository)» (канон 01 §3.8).
Аннотации `@Temporal` в коде ещё нет → P1.6 вводит пустой маркер `class Temporal { const Temporal(); }`
в `axioma_data` (баррел-экспорт) и отмечает это в Completion Notes (предписано item'ом).
Детект маркера — общий: класс-аннотация с именем `Temporal` из ЛЮБОГО `axioma_*`-пакета
(дом маркера ещё не зафиксирован каноном кода; проверка общая, не тест-спец-кейс).

```dart
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/error/error.dart';
import 'package:analyzer/error/listener.dart';
import 'package:custom_lint_builder/custom_lint_builder.dart';

class AxiomaNoTemporalUpdate extends DartLintRule {
  const AxiomaNoTemporalUpdate() : super(code: _code);

  static const _code = LintCode(
    name: 'axioma_no_temporal_update',
    problemMessage: 'update()/delete() по @Temporal-таблице запрещён: только append-'
        'корректировки через TemporalRepository (канон 01 §3.8, инвариант I3).',
    correctionMessage: 'Используй TemporalRepository.supersede()/append-API из axioma_data.',
    errorSeverity: ErrorSeverity.ERROR,
  );

  static const _writeNames = {'update', 'delete'}; // канон дословно; replace/insertOnConflictUpdate/managers-API — P2.9

  @override
  void run(CustomLintResolver resolver, ErrorReporter reporter,
      CustomLintContext context) {
    if (context.pubspec.name == 'axioma_data') return; // дом TemporalRepository — легитимные записи

    context.registry.addMethodInvocation((node) {
      if (!_writeNames.contains(node.methodName.name)) return;
      // db.update(taxRates) → таблица — первый аргумент; table.update() → сам target.
      final Expression? subject = node.argumentList.arguments.isNotEmpty
          ? node.argumentList.arguments.first
          : node.realTarget;
      final el = subject?.staticType?.element;
      if (el is! InterfaceElement) return;
      // drift генерит `$XTable extends X` — маркер живёт на пользовательском
      // суперклассе: проверяем сам элемент И всю иерархию.
      final chain = [el, ...el.allSupertypes.map((t) => t.element)];
      if (!chain.any(_isTemporalMarked)) return;
      reporter.atNode(node, code);
    });
  }

  static bool _isTemporalMarked(InterfaceElement e) {
    // [UNVERIFIED-форма API]: доступ к аннотациям в analyzer 8 — сверить
    // автодополнением (e.metadata.annotations vs e.metadata как список).
    for (final a in e.metadata.annotations) {
      final cls = a.element?.enclosingElement;
      if (cls is ClassElement &&
          cls.name == 'Temporal' &&
          (cls.library.uri.toString().startsWith('package:axioma_'))) {
        return true;
      }
    }
    return false;
  }
}
```

Edge-cases: false-positive на СВОЙ `update()`-метод пользовательского класса, принимающий
temporal-таблицу — сознательно ловим (передача @Temporal-таблицы в чужой писатель = та же дыра);
false-negative: `deleteWhere`, managers-API (`db.managers.x.delete()`), batch — расширение P2.9.

### 3.5 axioma_no_src_import (`lib/src/no_src_import.dart`)

Канон §3.2: «Импорт `package:axioma_x/src/…` из другого пакета запрещён; только баррелы» (A1 §6.3).
Плюс — тот же запрет на `export` (re-export чужого src течёт так же; superset, отметить).

```dart
import 'package:analyzer/error/error.dart';
import 'package:analyzer/error/listener.dart';
import 'package:custom_lint_builder/custom_lint_builder.dart';

class AxiomaNoSrcImport extends DartLintRule {
  const AxiomaNoSrcImport() : super(code: _code);

  static const _code = LintCode(
    name: 'axioma_no_src_import',
    problemMessage: 'Импорт src/ чужого axioma-пакета запрещён: баррел = контракт (A1 §6.3, §3.3).',
    correctionMessage: 'Импортируй баррел package:<pkg>/<pkg>.dart; нет нужного экспорта — расширь баррел владельца.',
    errorSeverity: ErrorSeverity.ERROR,
  );

  static final _srcUri = RegExp(r'^package:(axioma_[a-z0-9_]+)/src/');

  @override
  void run(CustomLintResolver resolver, ErrorReporter reporter,
      CustomLintContext context) {
    void check(StringLiteral uriNode) {
      final uri = uriNode.stringValue;
      if (uri == null) return;
      final m = _srcUri.firstMatch(uri);
      if (m == null) return;
      if (context.pubspec.name == m.group(1)) return; // свой src — можно
      reporter.atNode(uriNode, code);
    }

    context.registry.addImportDirective((node) => check(node.uri));
    context.registry.addExportDirective((node) => check(node.uri));
  }
}
```

Edge-cases: относительные импорты внутри пакета — не матчатся (и не должны); conditional imports
(`if (dart.library.io)`) — `node.uri` покрывает только основной URI, конфигурации — v1 пропуск.

## 4. Фикстуры (`tools/axioma_lints_fixtures/test/fixtures/`)

⚠ Общие правила фикстур: НЕ использовать `double` нигде, кроме фикстур no_double_money (пакет
`axioma_lints_fixtures` начинается с `axioma_` → правило активно на ВСЕХ файлах пакета);
`dart run custom_lint` падает и на unexpected, и на missing `// expect_lint` — good-файлы = негативный тест.

`no_double_money/bad.dart`:
```dart
class Invoice {
  // expect_lint: axioma_no_double_money
  final double amount;
  Invoice(this.amount);
}

// expect_lint: axioma_no_double_money
double taxOf(
  // expect_lint: axioma_no_double_money
  double base,
) => base;
```

`no_double_money/good.dart`:
```dart
class Money {
  final int minor; // копейки как int — канонический паттерн ADR-008
  const Money(this.minor);
}

class Invoice {
  final Money amount;
  const Invoice(this.amount);
}

int taxOf(int baseMinor) => baseMinor ~/ 5;
```

`no_raw_sql/bad.dart`:
```dart
import 'package:drift/drift.dart';

Future<void> misuse(GeneratedDatabase db) async {
  // expect_lint: axioma_no_raw_sql
  await db.customStatement('PRAGMA journal_mode=WAL');
  // expect_lint: axioma_no_raw_sql
  db.customSelect('SELECT 1');
}
```

`no_raw_sql/good.dart` (негатив на library-гейт — одноимённый не-drift метод):
```dart
class NotDrift {
  void customStatement(String sql) {}
}

void ok() => NotDrift().customStatement('SELECT 1'); // не drift — линта нет
```

`no_autoincrement/bad.dart`:
```dart
import 'package:drift/drift.dart';

class BadItems extends Table {
  // expect_lint: axioma_no_autoincrement
  IntColumn get id => integer().autoIncrement()();
}
```

`no_autoincrement/good.dart`:
```dart
import 'package:drift/drift.dart';

class GoodItems extends Table {
  TextColumn get id => text()(); // ULID TEXT PK — линта нет
  IntColumn get qty => integer()();
}
```

`no_temporal_update/bad.dart` (стаб-БД вместо drift-кодгена — drift_dev в фикстурах запрещён; общий путь правила: имя метода + @Temporal на static type аргумента):
```dart
import 'package:axioma_fixture_dep/axioma_fixture_dep.dart';

@Temporal()
class TaxRates {
  const TaxRates();
}

class FakeDb {
  void update(Object table) {}
  void delete(Object table) {}
}

void misuse(FakeDb db) {
  const t = TaxRates();
  // expect_lint: axioma_no_temporal_update
  db.update(t);
  // expect_lint: axioma_no_temporal_update
  db.delete(t);
}
```

`no_temporal_update/good.dart`:
```dart
class PlainItems {
  const PlainItems(); // без @Temporal
}

class FakeDb {
  void update(Object table) {}
}

void ok(FakeDb db) => db.update(const PlainItems()); // не temporal — линта нет
```

`no_src_import/bad.dart`:
```dart
// expect_lint: axioma_no_src_import
import 'package:axioma_fixture_dep/src/private_impl.dart';

void use() => privateImpl();
```

`no_src_import/good.dart`:
```dart
import 'package:axioma_fixture_dep/axioma_fixture_dep.dart'; // баррел чужого — можно
import 'package:axioma_lints_fixtures/src/own_private.dart'; // СВОЙ src — можно

void use() {
  publicHelper();
  ownPrivate();
}
```

Содержимое `axioma_fixture_dep`: `lib/src/annotations.dart` → `class Temporal { const Temporal(); }`;
`lib/src/private_impl.dart` → `void privateImpl() {}`; баррел `lib/axioma_fixture_dep.dart` →
`export 'src/annotations.dart'; void publicHelper() {}` (private_impl НЕ экспортировать).
`axioma_lints_fixtures/lib/src/own_private.dart` → `void ownPrivate() {}`.

Тест-обвязка `tools/axioma_lints/test/fixtures_smoke_test.dart` (закрывает Validation «dart test tools/axioma_lints зелёный»):
```dart
import 'dart:io';
import 'package:test/test.dart';

void main() {
  test('фикстуры: все expect_lint сработали, ложных нет', () {
    final dir = '${Directory.current.path}/../axioma_lints_fixtures';
    expect(Process.runSync('dart', ['pub', 'get'], workingDirectory: dir).exitCode, 0);
    final r = Process.runSync('dart', ['run', 'custom_lint'], workingDirectory: dir);
    expect(r.exitCode, 0, reason: 'custom_lint:\n${r.stdout}\n${r.stderr}');
  }, timeout: const Timeout(Duration(minutes: 5)));
}
```

## 5. tools/dep_graph_check — валидатор матрицы §3.1

`lib/dep_graph_check.dart`:

```dart
import 'dart:io';
import 'package:yaml/yaml.dart';

/// Нормативная матрица §3.1 ДОСЛОВНО (прямые разрешённые зависимости).
/// Менять ТОЛЬКО синхронно с канон-таблицей 02 §3.1.
const Map<String, Set<String>> kAllowedDirect = {
  'axioma_contracts':   {},
  'axioma_module_api':  {'axioma_contracts'},
  'axioma_dev_runtime': {'axioma_contracts', 'axioma_module_api'},
  'axioma_cli':         {'axioma_contracts', 'axioma_module_api'},
  'axioma_dev_sdk':     {'axioma_contracts', 'axioma_module_api', 'axioma_dev_runtime', 'axioma_cli'},
  'axioma_utils':       {'axioma_contracts'},
  'axioma_events':      {'axioma_utils'},
  'axioma_core':        {'axioma_events', 'axioma_utils', 'axioma_module_api'},
  'axioma_plugins':     {'axioma_core', 'axioma_module_api'},
  'axioma_router':      {'axioma_core'},
  'axioma_data':        {'axioma_core'},
  'axioma_sync':        {'axioma_data'},
  'axioma_authz':       {'axioma_data'},
  'axioma_tax':         {'axioma_data'},
  'axioma_regcontent':  {'axioma_tax', 'axioma_data'},
  'axioma_finance':     {'axioma_tax', 'axioma_data'},
  'axioma_fiscal':      {'axioma_tax', 'axioma_core'},
  'axioma_receipt':     {'axioma_core'},
  'axioma_ui':          {'axioma_router', 'axioma_core'},
  'axioma_mcp':         {'axioma_core'},
  'axioma_assistant':   {'axioma_mcp', 'axioma_core'},
};

/// §3.1: contracts — только 3rd-party meta/freezed/decimal (дословно).
/// TODO(P1.6): freezed на практике требует freezed_annotation — при необходимости
/// расширить С Completion Note, не молча.
const Set<String> kContractsThirdParty = {'meta', 'freezed', 'decimal'};

/// §3.1: «транзитивные ниже по графу разрешены автоматически» → допустимое
/// множество = транзитивное замыкание прямых разрешений.
Map<String, Set<String>> transitiveClosure(Map<String, Set<String>> direct) {
  final memo = <String, Set<String>>{};
  Set<String> visit(String pkg, Set<String> path) {
    if (memo.containsKey(pkg)) return memo[pkg]!;
    if (path.contains(pkg)) {
      throw StateError('Цикл в матрице §3.1: ${[...path, pkg].join(' -> ')}');
    }
    final out = <String>{...?direct[pkg]};
    for (final d in {...out}) {
      out.addAll(visit(d, {...path, pkg}));
    }
    return memo[pkg] = out;
  }
  for (final pkg in direct.keys) visit(pkg, {});
  return memo;
}

class Violation {
  Violation(this.package, this.message);
  final String package;
  final String message;
  @override
  String toString() => '  ✗ $package: $message';
}

List<Violation> checkWorkspace(Directory root) {
  final allowed = transitiveClosure(kAllowedDirect);
  final violations = <Violation>[];
  final pubspecs = root
      .listSync(recursive: true, followLinks: false)
      .whereType<File>()
      .where((f) => f.uri.pathSegments.last == 'pubspec.yaml')
      // tools/, spikes/, скрытые каталоги — вне матрицы
      .where((f) => !f.path.contains('/tools/') &&
                    !f.path.contains('/spikes/') &&
                    !f.path.contains('/.'));

  for (final f in pubspecs) {
    final doc = loadYaml(f.readAsStringSync()) as YamlMap?;
    final name = doc?['name'] as String?;
    if (name == null || !name.startsWith('axioma_')) continue;
    if (!kAllowedDirect.containsKey(name)) {
      violations.add(Violation(name, 'пакет отсутствует в матрице §3.1 (${f.path})'));
      continue;
    }
    final deps = (doc?['dependencies'] as YamlMap?)?.keys.cast<String>() ?? const <String>[];
    for (final dep in deps) {
      final isInternal = dep.startsWith('axioma_');
      if (isInternal) {
        if (!allowed[name]!.contains(dep)) {
          violations.add(Violation(name,
              'запрещённая зависимость "$dep" — разрешено (с транзитивными): '
              '{${(allowed[name]!.toList()..sort()).join(', ')}}'));
        }
      } else if (name == 'axioma_contracts' && !kContractsThirdParty.contains(dep)) {
        violations.add(Violation(name,
            '3rd-party "$dep" вне allowlist contracts {meta, freezed, decimal} (§3.1)'));
      }
    }
  }
  return violations;
}
```

`bin/dep_graph_check.dart`:

```dart
import 'dart:io';
import 'package:dep_graph_check/dep_graph_check.dart';

void main(List<String> args) {
  final root = Directory(args.isNotEmpty ? args.first : '.');
  final violations = checkWorkspace(root);
  if (violations.isEmpty) {
    stdout.writeln('✓ dep_graph_check: все pubspec-зависимости ⊆ матрицы §3.1');
    return;
  }
  stderr.writeln('✗ dep_graph_check: ${violations.length} нарушение(й) матрицы §3.1 (ADR-022):');
  violations.forEach(stderr.writeln);
  stderr.writeln('Матрица — канон 05-Projects/03-Packages/AxiomaErpSdk/plans/erp/02_Codebase_Architecture.md §3.1; '
      'новая связь = сначала ревизия канона, потом kAllowedDirect.');
  exit(1);
}
```

`test/dep_graph_check_test.dart` (скелет; фейковый workspace в temp-дире, общий путь `checkWorkspace`):

```dart
import 'dart:io';
import 'package:dep_graph_check/dep_graph_check.dart';
import 'package:test/test.dart';

void main() {
  late Directory tmp;
  setUp(() => tmp = Directory.systemTemp.createTempSync('depgraph'));
  tearDown(() => tmp.deleteSync(recursive: true));

  void writePubspec(String pkg, List<String> deps) {
    final d = Directory('${tmp.path}/packages/$pkg')..createSync(recursive: true);
    File('${d.path}/pubspec.yaml').writeAsStringSync(
        'name: $pkg\ndependencies:\n${deps.map((x) => '  $x: any\n').join()}');
  }

  test('прямая разрешённая зависимость — зелёно', () {
    writePubspec('axioma_events', ['axioma_utils']);
    expect(checkWorkspace(tmp), isEmpty);
  });

  test('транзитивная вниз по графу — разрешена автоматически (§3.1)', () {
    writePubspec('axioma_data', ['axioma_core', 'axioma_utils']); // utils достижим через core
    expect(checkWorkspace(tmp), isEmpty);
  });

  test('запрещённое ребро — нарушение с внятным diff', () {
    writePubspec('axioma_utils', ['axioma_core']); // инверсия слоёв
    final v = checkWorkspace(tmp);
    expect(v, hasLength(1));
    expect(v.single.toString(), contains('axioma_core'));
  });

  test('contracts: 3rd-party вне allowlist — нарушение', () {
    writePubspec('axioma_contracts', ['http']);
    expect(checkWorkspace(tmp), hasLength(1));
  });

  test('пакет вне матрицы — нарушение', () {
    writePubspec('axioma_newthing', []);
    expect(checkWorkspace(tmp), hasLength(1));
  });
}
```

## 6. Wiring

### 6.1 analysis_options

Корневой `analysis_options.yaml` монорепо (very_good_analysis — версию сверить: lockfile 10.2, RAG-stable 10.0.0 → прямой `dart pub info very_good_analysis` при исполнении):

```yaml
include: package:very_good_analysis/analysis_options.yaml

analyzer:
  plugins:
    - custom_lint

custom_lint:
  enable_all_lint_rules: false
  rules:
    - axioma_no_double_money
    - axioma_no_raw_sql
    - axioma_no_autoincrement
    - axioma_no_temporal_update
    - axioma_no_src_import
```

`tools/axioma_lints_fixtures/analysis_options.yaml` — та же custom_lint-секция (include VGA опционален).

### 6.2 Подключение в пакетах-потребителях (ТОЛЬКО если ГЕЙТ-0 прошёл)

`packages/<любой>/pubspec.yaml`:
```yaml
dev_dependencies:
  custom_lint: ^0.8.1
  axioma_lints: { path: ../../tools/axioma_lints }
```
Если ГЕЙТ-0 упал — этот шаг пропустить, Escalation Needed (native-путь RAG §2.6); линты
enforce'ятся автономным контуром (6.3) до решения.

### 6.3 CI (стыкуется с P1.5 ci.yaml — lint-джоб)

```yaml
- name: custom lints (фикстуры = enforcement-тест правил)
  run: cd tools/axioma_lints_fixtures && dart pub get && dart run custom_lint
- name: dep graph check (матрица §3.1)
  run: cd tools/dep_graph_check && dart pub get && dart run bin/dep_graph_check.dart ../..
```
Плюс (если ГЕЙТ-0 прошёл): `melos run analyze` в workspace прогоняет custom_lint через
плагин-механизм на каждом пакете. Dev-режим: `dart run custom_lint --watch`; JSON: `--format json`.

## 7. Как использовать (привязка к items)

**P1.6 (исполнитель, порядок работ):**
1. ГЕЙТ-0 (секция 0) — результат зафиксировать в Completion Notes item'а.
2. Создать 4 пакета по дереву (секция 1) + pubspec'ы (секция 2); `tools/axioma_lints*` НЕ добавлять в `workspace:`.
3. Entrypoint + 5 правил (секция 3) — код переносить как есть; `const`-конструкторы обязательны
   (RAG §2.7.6); маркер `Temporal` завести и в `axioma_data` (боевой дом, баррел-экспорт) — отметить в Completion Notes.
4. Фикстуры (секция 4) — дословно; прогнать `dart run custom_lint` в fixtures до зелени
   (упадёт и на лишних, и на недостающих expect_lint) + smoke-тест.
5. dep_graph_check (секция 5) + тесты; прогнать на реальном workspace (стабы P1.3 обязаны пройти).
6. Wiring (секция 6): analysis_options + CI-строки в ci.yaml (P1.5 их ВЫЗЫВАЕТ); 6.2 — по исходу ГЕЙТ-0.
7. Сверка с Validation item'а: фикстуры ловят/не ложносрабатывают ✓ (шаг 4); `dart test tools/axioma_lints` ✓;
   `dart run dep_graph_check` зелёный ✓; «melos run analyze использует линты» — только при прошедшем
   ГЕЙТ-0, иначе Escalation Needed.
8. [UNVERIFIED]-точки для добивки автодополнением на месте: форма metadata-API в 3.4;
   `ErrorSeverity` vs `DiagnosticSeverity` (замена имени 1:1 при warning'е).

**P2.9 (полная батарея — НЕ переизобретать основу):**
- Достраивать ТОТ ЖЕ пакет `tools/axioma_lints` тем же механизмом (не смешивать плагин-стеки);
  новые правила: `axioma_no_tax_literals`, `axioma_no_dynamic_public`, `axioma_contracts_isolated`,
  `axioma_no_flutter_in_domain`, `axioma_dep_matrix` (IDE-дубль dep_graph_check: переиспользовать
  `kAllowedDirect` — вынести матрицу в shared-файл, импортируемый обоими).
- Снять v1-упрощения этого blueprint: сузить no_double_money до money-контекстов (пересмотреть
  `_exemptPackages`), добавить `deleteWhere`/`replace`/`insertOnConflictUpdate`/managers-API
  в no_temporal_update, закрыть tear-off в no_raw_sql.
- Паттерны для новых правил: `contracts_isolated` = no_src_import-паттерн (addImportDirective,
  гейт `context.pubspec.name` ∈ contracts-группа, матч `package:axioma_(?!contracts|module_api|dev_runtime)`);
  `no_flutter_in_domain` = импорт `package:flutter/` при `resolver.source.uri.path.contains('/src/domain/')`;
  `no_tax_literals` = addVariableDeclaration(const + числовой initializer + имя `*rate*/*vat*/*threshold*`)
  и addEnumDeclaration(имя `VatRate|TaxSystem`), скоуп `context.pubspec.name` ∈ {axioma_tax, axioma_finance, axioma_fiscal}.
