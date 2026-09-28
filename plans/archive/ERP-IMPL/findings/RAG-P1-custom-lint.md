---
type: rag-finding
plan: ERP-IMPL
cluster: custom-lint
items: [P1.6, P2.9]
verified: 2026-07-12
sources:
  - https://pub.dev/packages/custom_lint
  - https://pub.dev/packages/custom_lint/versions
  - https://pub.dev/packages/custom_lint_builder
  - https://pub.dev/packages/custom_lint_visitor/versions
  - https://pub.dev/packages/analyzer
  - https://pub.dev/packages/analyzer/versions/8.0.0/changelog
  - https://pub.dev/packages/drift_dev
  - https://pub.dev/packages/analysis_server_plugin
  - https://raw.githubusercontent.com/invertase/dart_custom_lint/main/packages/custom_lint_builder/pubspec.yaml
  - https://github.com/invertase/dart_custom_lint (README via context7 /invertase/dart_custom_lint)
  - https://dart.dev/tools/analyzer-plugins
  - https://github.com/dart-lang/sdk/blob/main/pkg/analysis_server_plugin/doc/writing_a_plugin.md
  - https://leancode.co/blog/migrating-to-dart-analyzer-plugin-system
  - https://github.com/invertase/dart_custom_lint/issues/104
  - https://zenn.dev/uzu_tech/articles/f22a6b42562151
---

# RAG: custom_lint API для axioma_lints (P1.6 базовые 5 линтов, P2.9 полная батарея)

## 1. Вердикты

| Факт | Вердикт | Источник | Дата |
|:---|:---|:---|:---|
| custom_lint / custom_lint_builder: последний релиз **0.8.1** (~Sep 2025), новее НЕТ | ✅ verified | pub.dev/packages/custom_lint/versions | 2026-07-12 |
| custom_lint_builder 0.8.1 пинит **analyzer ^8.0.0**, analyzer_plugin ^0.13.0, custom_lint_core 0.8.1; SDK >=3.0.0 <4.0.0 | ✅ verified | pub.dev/packages/custom_lint_builder | 2026-07-12 |
| В git main invertase лежит **невыпущенный 0.8.2** с analyzer ^9.0.0 — потолок роадмапа пока analyzer 9 | ✅ verified | raw pubspec, github main | 2026-07-12 |
| custom_lint_visitor: максимальный релиз 1.0.0+**9.0.0** (~Jan 2026) → механика мульти-версий analyzer покрывает максимум 9.x | ✅ verified | pub.dev/packages/custom_lint_visitor/versions | 2026-07-12 |
| Текущий analyzer = **14.0.0** (~Jun 2026); мажоры теперь выходят часто | ✅ verified | pub.dev/packages/analyzer | 2026-07-12 |
| **drift_dev 2.34.3** (Jul 2026) требует **analyzer ^13.0.0** | ✅ verified | pub.dev/packages/drift_dev | 2026-07-12 |
| ⛔ **ГЕЙТ: custom_lint 0.8.1 (analyzer ^8) и drift_dev 2.34 (analyzer ^13) НЕ резолвятся в одном пакете/workspace.** custom_lint генерит synthetic client-пакет, но он наследует граф зависимостей проекта — изоляции нет | ✅ verified (механика; конкретную пару решает solver) | PPLX-синтез + github issues invertase (#104 и др.) | 2026-07-12 |
| Native analyzer plugins: **Dart ≥3.10**, объявляются в analysis_options.yaml секцией `plugins:` (верхний уровень, НЕ в pubspec проекта) → не участвуют в pub-резолве проекта | ✅ verified (объявление); изоляция резолва — структурный вывод | dart.dev/tools/analyzer-plugins | 2026-07-12 |
| analysis_server_plugin **0.3.19** опубликован (Jun 2026), publisher tools.dart.dev, analyzer 14.0.0 — native-путь живой и актуальный | ✅ verified | pub.dev/packages/analysis_server_plugin | 2026-07-12 |
| custom_lint API 0.8.x: `PluginBase.getLintRules(CustomLintConfigs) -> List<LintRule>`; `DartLintRule.run(CustomLintResolver, ErrorReporter, CustomLintContext)`; визиторы `context.registry.addXxx(...)`; репорт `reporter.atNode(node, code)` | ✅ verified | context7 README invertase | 2026-07-12 |
| analyzer 8.0.0: element model V1 **удалена**; имена `*2/*3` deprecated → короткие (`Element2`→`Element`, `element3`→`element`, `library2`→`library`, `enclosingElement3`→`enclosingElement`); `AnalysisError`→`Diagnostic`, `ErrorCode`→`DiagnosticCode`, `ErrorSeverity`→`DiagnosticSeverity` (deprecated-алиасы живы в 8.x) | ✅ verified | pub.dev/packages/analyzer/versions/8.0.0/changelog | 2026-07-12 |
| В AST-декларациях новый доступ к элементу: `node.declaredFragment?.element`; репорт по элементу: `reporter.atElement2(element, code)` | ✅ verified (сниппет доков custom_lint) | context7 llms.txt | 2026-07-12 |
| TypeChecker доступен из custom_lint_builder: `TypeChecker.fromName('X', packageName: 'y')`, `TypeChecker.fromUrl('dart:core#double')`, `isExactlyType`, `isAssignableFromType`, `hasAnnotationOfExact` | ✅ verified (fromName/isAssignableFromType — сниппет доков; остальное общий API custom_lint_core) | context7 + PPLX | 2026-07-12 |
| Тесты: `// expect_lint: <rule>` в фикстурах; `dart run custom_lint` в CI падает и на unexpected, и на missing expected lints | ✅ verified | context7 README | 2026-07-12 |
| Путь текущего файла в правиле: `resolver.source.uri.path`; гейт по пакету — `context.pubspec.name` | ✅ verified (пример zenn 2024 + доки context.pubspec) | zenn.dev + context7 | 2026-07-12 |
| Native rule API: `Plugin.register(PluginRegistry)`, `registry.registerWarningRule(...)`, правило = `AnalysisRule` + `registerNodeProcessors(NodeLintRegistry, LinterContext)` + `SimpleAstVisitor`, репорт `rule.reportAtNode(node)`; entrypoint `lib/main.dart` c top-level `final plugin = ...` | ✅ verified | sdk writing_a_plugin.md + leancode blog | 2026-07-12 |
| Native-минусы vs custom_lint: нет TypeChecker, нет expect_lint, нет assists, конфигурируемость правил ограничена | ✅ verified (leancode, Dec 2025 — может устаревать) | leancode blog | 2026-07-12 |

## 2. Cookbook для исполнителя

### 2.0 РЕШЕНИЕ-ГЕЙТ — выполнить ПЕРВЫМ шагом P1.6

В пакете, где уже есть `drift_dev` в dev_dependencies:

```bash
dart pub add --dev custom_lint:^0.8.1
```

- **Solver упал** (ожидаемо: analyzer ^8 vs ^13) → идти путём **native analyzer plugins** (секция 2.6). Код правил ниже переносится почти 1:1 (та же AST/element-модель analyzer).
- **Solver прошёл** (например drift_dev запинен ниже, или вышел custom_lint ≥0.9 c analyzer 13+ — проверить `dart pub outdated` / pub.dev) → путь custom_lint (секции 2.1–2.5).
- Пин drift_dev ради custom_lint — НЕ рекомендуется (теряем год фиксов data-слоя, который для ERP критичнее линтера).
- Внимание pub workspace: dev_deps всех членов резолвятся вместе → конфликт «заражает» весь монорепо, даже если custom_lint нужен одному пакету.

### 2.1 Скелет tools/axioma_lints (custom_lint-путь)

`tools/axioma_lints/pubspec.yaml`:
```yaml
name: axioma_lints
description: Внутренние линты Axioma ERP (деньги, SQL, темпоральность, приватность src).
publish_to: none
version: 0.1.0

environment:
  sdk: ">=3.9.0 <4.0.0"

dependencies:
  analyzer: ^8.0.0        # пин продиктован custom_lint_builder 0.8.1
  analyzer_plugin: ^0.13.0
  custom_lint_builder: ^0.8.1

dev_dependencies:
  custom_lint: ^0.8.1
  test: ^1.25.0
```

`tools/axioma_lints/lib/axioma_lints.dart` (entrypoint — имя файла = имя пакета, обязательно):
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
        NoDoubleMoney(),
        NoRawSql(),
        NoAutoincrement(),
        NoTemporalUpdate(),
        NoSrcImport(),
      ];
}
```

### 2.2 Полное правило: no_autoincrement

`tools/axioma_lints/lib/src/no_autoincrement.dart`:
```dart
import 'package:analyzer/error/error.dart';
import 'package:analyzer/error/listener.dart';
import 'package:custom_lint_builder/custom_lint_builder.dart';

/// Запрещает autoIncrement() в Drift-таблицах: PK только ULID/UUID —
/// autoincrement ломает бит-в-бит паритет SQLite/PostgreSQL и офлайн-мёрж.
class NoAutoincrement extends DartLintRule {
  const NoAutoincrement() : super(code: _code);

  static const _code = LintCode(
    name: 'no_autoincrement',
    problemMessage:
        'autoIncrement() запрещён: PK — только клиентский ULID/UUID '
        '(бит-в-бит паритет SQLite/PG, offline-first merge).',
    correctionMessage: 'Используй text().clientDefault(() => newUlid())().',
    errorSeverity: ErrorSeverity.ERROR, // в analyzer 8 alias DiagnosticSeverity — при deprecation warning заменить имя
  );

  @override
  void run(
    CustomLintResolver resolver,
    ErrorReporter reporter,
    CustomLintContext context,
  ) {
    context.registry.addMethodInvocation((node) {
      if (node.methodName.name != 'autoIncrement') return;

      // Подтверждаем, что это Drift, а не одноимённый чужой метод.
      // analyzer 8: короткие имена новой element-модели (не element2/element3!).
      final invoked = node.methodName.element;
      final invokedLib = invoked?.library?.uri.toString() ?? '';
      final targetLib = node.realTarget?.staticType?.element?.library?.uri
              .toString() ??
          '';
      final isDrift = invokedLib.startsWith('package:drift/') ||
          targetLib.startsWith('package:drift/');
      if (!isDrift) return;

      reporter.atNode(node.methodName, code);
    });
  }
}
```

Подводный камень: `integer().autoIncrement()()` — двойной вызов (builder → column). `addMethodInvocation` ловит внутренний `autoIncrement()`; внешний `()` — это `FunctionExpressionInvocation`, его трогать не нужно.

### 2.3 Заготовки стратегий — остальные 4 правила

**no_double_money** (тип-aware; P1.6 v1 — банить `double` в декларациях core-пакетов, точечные исключения через `// ignore: no_double_money`):
```dart
static const _doubleChecker = TypeChecker.fromUrl('dart:core#double');

@override
void run(resolver, reporter, context) {
  context.registry.addVariableDeclaration((node) {
    final t = node.declaredFragment?.element.type; // analyzer 8: fragment → element
    if (t != null && _doubleChecker.isExactlyType(t)) reporter.atNode(node, code);
  });
  context.registry.addFieldDeclaration((node) {
    final t = node.fields.type?.type; // null при inferred — тогда брать с variables[i].declaredFragment
    if (t != null && _doubleChecker.isExactlyType(t)) {
      for (final v in node.fields.variables) reporter.atNode(v, code);
    }
  });
  context.registry.addSimpleFormalParameter((node) {
    final t = node.declaredFragment?.element.type ?? node.type?.type;
    if (t != null && _doubleChecker.isExactlyType(t)) reporter.atNode(node, code);
  });
}
```
Скоуп по пакетам: в начале `run` — `if (!context.pubspec.name.startsWith('axioma_')) return;` либо `filesToAnalyze` (глоб-паттерны, свойство LintRule). Сужение «только money-контексты» (по типам Money/Rate в сигнатуре) — отложить на P2.9.

**no_raw_sql** (бан вне axioma_data — гейт по имени пакета надёжнее путей, т.к. `resolver.source.uri.path` бывает absolute/package-cache):
```dart
static const _banned = {
  'customStatement', 'customSelect', 'customUpdate',
  'customInsert', 'customWriteReturning',
};

@override
void run(resolver, reporter, context) {
  if (context.pubspec.name == 'axioma_data') return; // единственный разрешённый дом raw SQL
  context.registry.addMethodInvocation((node) {
    if (!_banned.contains(node.methodName.name)) return;
    final lib = node.methodName.element?.library?.uri.toString() ?? '';
    if (!lib.startsWith('package:drift/')) return;
    reporter.atNode(node.methodName, code);
  });
}
```

**no_temporal_update** (бан UPDATE по @Temporal-таблицам — только append-корректировки):
```dart
static const _temporal = TypeChecker.fromName('Temporal',
    packageName: 'axioma_core'); // TODO: сверить пакет/имя аннотации с каноном plans/erp

@override
void run(resolver, reporter, context) {
  context.registry.addMethodInvocation((node) {
    const writeNames = {'update', 'replace', 'insertOnConflictUpdate'};
    if (!writeNames.contains(node.methodName.name)) return;
    // db.update(db.taxRates) → первый аргумент — TableInfo-инстанс
    final arg = node.argumentList.arguments.isEmpty
        ? node.realTarget // table.update() / into(table).insertOnConflictUpdate(...)
        : node.argumentList.arguments.first;
    final el = arg?.staticType?.element;
    if (el is! InterfaceElement) return;
    // ВАЖНО: drift генерит `$XTable extends X` — аннотация живёт на пользовательском
    // суперклассе, поэтому проверяем всю иерархию, не только сам элемент:
    final annotated = _temporal.hasAnnotationOfExact(el) ||
        el.allSupertypes.any((t) {
          final e = t.element;
          return _temporal.hasAnnotationOfExact(e);
        });
    if (!annotated) return;
    reporter.atNode(node, code);
  });
}
```

**no_src_import** (приватность `src/` чужих пакетов монорепо):
```dart
@override
void run(resolver, reporter, context) {
  context.registry.addImportDirective((node) {
    final uri = node.uri.stringValue;
    if (uri == null) return;
    final m = RegExp(r'^package:(axioma_[a-z0-9_]+)/src/').firstMatch(uri);
    if (m == null) return;
    if (context.pubspec.name == m.group(1)) return; // свой src — можно
    reporter.atNode(node.uri, code);
  });
}
```

### 2.4 Тесты: фикстуры + expect_lint

Отдельный мини-пакет `tools/axioma_lints_fixtures/` (НЕ включать в него drift_dev — только runtime `drift`, который analyzer не тянет; иначе словишь тот же конфликт):
```yaml
name: axioma_lints_fixtures
publish_to: none
environment: { sdk: ">=3.9.0 <4.0.0" }
dependencies:
  drift: ^2.28.0   # версию сверить с канон-пином монорепо
dev_dependencies:
  custom_lint: ^0.8.1
  axioma_lints: { path: ../axioma_lints }
```

`analysis_options.yaml` фикстур-пакета — как в 2.5. Фикстура `lib/no_autoincrement_fixture.dart`:
```dart
import 'package:drift/drift.dart';

class BadItems extends Table {
  // expect_lint: no_autoincrement
  IntColumn get id => integer().autoIncrement()();
}

class GoodItems extends Table {
  TextColumn get id => text()(); // ULID — линта нет
}
```

CI-прогон (падает и на лишние, и на недостающие expect_lint):
```bash
cd tools/axioma_lints_fixtures && dart pub get && dart run custom_lint
# dev-режим: dart run custom_lint --watch ; json: --format json
```

Программные тесты (`lint.testRun(resolvedUnitResult)`, `testAnalyzeAndRun`) существуют в custom_lint_builder — сигнатуры сверить по API reference 0.8.1 [частично UNVERIFIED, сниппет из llms.txt]. Для IT-0 достаточно expect_lint-фикстур.

### 2.5 Wiring в потребителях (custom_lint-путь)

`packages/<любой>/pubspec.yaml`:
```yaml
dev_dependencies:
  custom_lint: ^0.8.1
  axioma_lints: { path: ../../tools/axioma_lints }
```

`analysis_options.yaml`:
```yaml
analyzer:
  plugins:
    - custom_lint

custom_lint:
  enable_all_lint_rules: false
  rules:
    - no_double_money
    - no_raw_sql
    - no_autoincrement
    - no_temporal_update
    - no_src_import
```

### 2.6 Fallback-скелет: native analyzer plugin (Dart ≥3.10, вероятный основной путь)

Плагин объявляется в analysis_options.yaml (верхний уровень!), НЕ в pubspec проекта → не конфликтует с drift_dev по analyzer. Интегрирован в обычный `dart analyze` (один прогон в CI, без второй команды).

`tools/axioma_lints/pubspec.yaml` (native-вариант):
```yaml
name: axioma_lints
publish_to: none
environment: { sdk: ">=3.10.0 <4.0.0" }
dependencies:
  analysis_server_plugin: ^0.3.19   # актуален на 2026-07-12, publisher tools.dart.dev
  analyzer: ^14.0.0
```

`tools/axioma_lints/lib/main.dart` (обязательный entrypoint с top-level `plugin`):
```dart
import 'package:analysis_server_plugin/plugin.dart';
import 'package:analysis_server_plugin/registry.dart';

import 'src/no_autoincrement.dart';

final plugin = AxiomaPlugin();

class AxiomaPlugin extends Plugin {
  @override
  String get name => 'axioma_lints';

  @override
  void register(PluginRegistry registry) {
    registry.registerWarningRule(NoAutoincrement());
    // + остальные 4
  }
}
```

Правило (стиль AnalysisRule + visitor; точные сигнатуры конструктора сверить по sdk-доке writing_rules.md — см. §4):
```dart
class NoAutoincrement extends AnalysisRule {
  NoAutoincrement()
      : super(name: 'no_autoincrement',
              description: 'PK только ULID/UUID (паритет SQLite/PG).');

  @override
  void registerNodeProcessors(NodeLintRegistry registry, LinterContext context) {
    registry.addMethodInvocation(this, _Visitor(this));
  }
}

class _Visitor extends SimpleAstVisitor<void> {
  _Visitor(this.rule);
  final AnalysisRule rule;

  @override
  void visitMethodInvocation(MethodInvocation node) {
    if (node.methodName.name != 'autoIncrement') return;
    final lib = node.methodName.element?.library?.uri.toString() ?? '';
    if (!lib.startsWith('package:drift/')) return;
    rule.reportAtNode(node.methodName);
  }
}
```

Подключение в анализируемом пакете, `analysis_options.yaml`:
```yaml
plugins:
  axioma_lints:
    path: ../../tools/axioma_lints
    # включение диагностик — под diagnostics-секцией плагина; точный синтаксис см. §4
```
Ignore-комментарии в native префиксуются именем плагина: `// ignore: axioma_lints/no_autoincrement`.

Минусы native (компенсации): нет TypeChecker → написать хелпер `bool isFromPackage(Element? e, String pkg)` + `bool isExactType(DartType? t, String name, String lib)` по `element.library.uri`; нет expect_lint → тестировать golden-прогоном `dart analyze --format=json` на фикстур-пакете либо analyzer_testing; нет конфигурации из yaml → allowlist'ы (axioma_data и т.п.) — константами в коде правил; lint-правила по умолчанию выключены, warning-правила включены (`registerWarningRule` даёт on-by-default).

### 2.7 Общие подводные камни

1. **analyzer 8 = новая element-модель под короткими именами.** Писать `node.methodName.element`, `type.element`, `el.library`, `el.enclosingElement`, `node.declaredFragment?.element`. НЕ использовать `staticElement`/`element2`/`element3`/`library2`/`enclosingElement3` — это V1/переходные имена (V1 удалена в 8.0.0, `*2/*3` deprecated). Интернет-примеры до 2025 массово используют старые имена — не копировать.
2. `LintCode(errorSeverity: ...)`: в analyzer 8 `ErrorSeverity` — deprecated-алиас `DiagnosticSeverity`; если CI ругается — заменить имя, значение то же (`.ERROR`).
3. `reporter.atNode(...)` — стабильный репорт; `reportErrorForNode` — старый API, не использовать.
4. custom_lint synthetic client наследует dependency_overrides/pubspec_overrides.yaml проекта — override `analyzer: ^13` «чтобы решилось» сломает custom_lint_builder на рантайме (5 мажоров API-дрейфа). Не делать.
5. Правила регистрируются на общем AST-обходе (registry) — один проход на файл на все 5 правил; тяжёлые вычисления шарить через `context.sharedState[key] ??= ...`.
6. `const`-конструкторы правил обязательны для списка `getLintRules` в const-контексте — везде `const NoXxx()`.

## 3. Что это меняет для плана

**P1.6 (IT-0, базовые 5 линтов):**
- Добавить **шаг 0 «резолв-проба»** (2.0): исход почти наверняка — конфликт custom_lint(analyzer ^8) × drift_dev 2.34(analyzer ^13). Дефолтное решение: **native analyzer plugins** (Dart ≥3.10, analysis_server_plugin ^0.3.x) — код правил из Cookbook переносится, меняется только обвязка (Plugin/AnalysisRule/visitor вместо PluginBase/DartLintRule/registry-callbacks).
- Зафиксировать в item требование: монорепо на Dart SDK ≥3.10 (для native-пути); CI-гейт — `dart analyze --fatal-warnings` (native) вместо отдельного `dart run custom_lint`.
- Если канон жёстко требует custom_lint — единственный честный вариант это пин drift_dev на analyzer-8-совместимую версию (даунгрейд data-тулчейна; НЕ рекомендуется) — эскалировать как решение уровня плана, не исполнителя.
- Для no_temporal_update исполнителю нужен точный package:путь аннотации `@Temporal` из канона (заглушка в коде помечена TODO).
- Для no_double_money v1 — согласовать охват (все axioma_* пакеты + точечные ignore) — так дешевле для IT-0, сужение до money-контекстов перенести в P2.9.

**P2.9 (полная батарея):**
- Строить на механизме, выбранном в P1.6 — не смешивать два плагин-стека.
- Если native: заложить в P2.9 задачу «мини-библиотека хелперов» (аналог TypeChecker + annotation-walker по allSupertypes) — она нужна большинству тип-aware правил.
- Конфигурация правил из analysis_options в native ограничена — правила с параметрами (пути-allowlist'ы, списки методов) проектировать с константами/генерацией, не с yaml-конфигом.
- Тест-харнесс: expect_lint недоступен в native — заложить golden-тест на `dart analyze --format=json` фикстур-пакета (диффабельный, дёшев для sonnet).
- Мониторить релизы invertase: в main лежит 0.8.2 (analyzer ^9) — даже он НЕ закрывает разрыв до analyzer 13/14; возврат на custom_lint реалистичен только при релизе с analyzer ≥13.

## 4. [UNVERIFIED]-остатки

| Что не проверено | Как проверить позже (без веб-окна) |
|:---|:---|
| Точный синтаксис включения/выключения диагностик native-плагина в analysis_options (`diagnostics:`-секция) | Прочитать целиком https://dart.dev/tools/analyzer-plugins (страница публичная; либо `dart analyze` с намеренно неверным yaml — сообщение подскажет схему) |
| Полная изоляция pub-резолва native-плагинов от графа проекта (структурно следует из объявления вне pubspec, но явной цитаты нет) | sdk-дока `pkg/analysis_server_plugin/doc/` (lifecycle); эмпирически: подключить плагин с analyzer ^14 к пакету с drift_dev — `dart analyze` должен работать |
| Точные сигнатуры native `AnalysisRule` (конструктор: name/description vs LintCode-геттер), `registerWarningRule` vs `registerLintRule`, `reportAtNode` | Исходники pkg/analysis_server_plugin в SDK-чекауте или `dart pub add analysis_server_plugin` + автодополнение/`dart doc`; сниппеты выше — из sdk-доки+leancode (Dec 2025), API 0.x может дрейфовать |
| `CustomLintResolver.path` (использован проверенный `resolver.source.uri.path`) | Автодополнение по custom_lint_builder 0.8.1 в IDE |
| Сигнатуры `testRun`/`testAnalyzeAndRun` в custom_lint_builder 0.8.1 | pub.dev API reference custom_lint_builder 0.8.1 (страница статична) |
| Последняя drift_dev, совместимая с analyzer ^8/^9 (нужна только если решат пинить ради custom_lint) | https://pub.dev/packages/drift_dev/versions + changelog; `dart pub add dev:drift_dev:'<X>'` перебором |
| `TypeChecker.hasAnnotationOfExact` ищет только на самом элементе (не по иерархии) — предположение, из-за него в no_temporal_update обход allSupertypes | Юнит-тест на фикстуре `$XTable extends X` при реализации P1.6 |
| Утверждение «drift generated `$XTable extends X` (пользовательский класс — суперкласс)» — по памяти о кодгене drift | Посмотреть любой `*.g.dart` после первого `build_runner` в IT-0 |

## Adversarial verify (2026-07-12)

Независимая перепроверка несущих утверждений (WebFetch прямых страниц pub.dev/dart.dev/raw github + Perplexity с иначе сформулированным запросом). Все 4 — ПОДТВЕРЖДЕНО, опровержений нет.

| № | Утверждение (кратко) | Вердикт | Источник (независимый путь, 2026-07-12) |
|:--|:---|:---|:---|
| 1 | custom_lint/custom_lint_builder: последний релиз 0.8.1 (~Sep 2025, «10 months ago»), новее нет; builder 0.8.1 → analyzer ^8.0.0, analyzer_plugin ^0.13.0, custom_lint_core 0.8.1 | ✅ ПОДТВЕРЖДЕНО | WebFetch pub.dev/packages/custom_lint/versions (61 версий, 0.8.1 latest; 0.7.7 retracted) + pub.dev/packages/custom_lint_builder |
| 2 | drift_dev 2.34.3 (опубл. ~32 ч назад, Jul 2026) → analyzer ^13.0.0; конфликт с custom_lint 0.8.1 (analyzer ^8) в одном pub-резолве; synthetic client (`custom_lint_client`, path-deps + `dart pub get` в контексте проекта) наследует резолв проекта by design, изоляции/отдельного lock нет | ✅ ПОДТВЕРЖДЕНО | WebFetch pub.dev/packages/drift_dev (analyzer ^13.0.0) + PPLX (иная формулировка): invertase issues #379 (запрос bump analyzer), #228/#331 (стектрейсы client, «Two ContextRoots … _fe_analyzer_shared» = симптом отсутствия изоляции), #329 (workspace-поддержка неполная) |
| 3 | Native analyzer plugins: Dart ≥3.10; top-level `plugins:` в analysis_options.yaml, в pubspec проекта НЕ добавляются; analysis_server_plugin 0.3.19 (~24 дня назад, Jun 2026), publisher tools.dart.dev, analyzer 14.0.0 | ✅ ПОДТВЕРЖДЕНО | WebFetch dart.dev/tools/analyzer-plugins («Support … added in Dart 3.10»; пример top-level `plugins:`; pubspec не требуется) + pub.dev/packages/analysis_server_plugin |
| 4 | custom_lint_visitor: максимум 1.0.0+9.0.0 (~Jan 2026, «6 months ago») → покрытие analyzer ≤9.x; в git main invertase невыпущенный 0.8.2 с analyzer ^9.0.0 (и custom_lint, и custom_lint_builder) — разрыв до analyzer 13/14 не закрыт даже в main | ✅ ПОДТВЕРЖДЕНО | WebFetch pub.dev/packages/custom_lint_visitor/versions (11 версий, верх 1.0.0+9.0.0) + raw.githubusercontent.com invertase/dart_custom_lint main pubspecs custom_lint и custom_lint_builder (version 0.8.2, analyzer ^9.0.0) |

Примечания верификатора:
- PPLX-синтез упомянул constraint «^8.4.0» у custom_lint_builder — расходится с детерминированной страницей pub.dev (0.8.1 = ^8.0.0); первичный источник — pub.dev, на вывод (analyzer 8.x vs ^13) не влияет.
- Дополнительный факт в пользу гейта 2.0: issue #329 — pub workspaces у custom_lint поддержаны не полностью (надёжны только path-deps), т.е. workspace-обход конфликта ещё менее реалистичен, чем в тексте выше.
