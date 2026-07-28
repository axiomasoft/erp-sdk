---
type: blueprint
plan: ERP-IMPL
verified: 2026-07-12
canon:
  - "02_Codebase_Architecture.md §2.1 (дерево корня), §2.2 (5 contracts-пакетов), §2.3 (скелет пакета), §2.6 (чек-лист scaffold), §3.1 (матрица зависимостей), §3.2 (имена линтов), §6.4 (version lanes D34)"
  - "findings/RAG-P1-stack-melos.md (пины версий 2026-07-12, melos-cookbook, workspace-глобы Dart 3.12)"
consumers: [P1.1, P1.2, P1.3]
---

# Blueprint P1: полный скелет монорепо `axioma_erp_sdk`

Транскрипция замороженного канона в код-уровень. Ничего не пересматривать: расхождение скелета с этим файлом = расхождение с каноном. Репо НЕ существует — создаётся с нуля в `~/projects/packages/axioma_erp_sdk`. Все версии — из RAG (verified 2026-07-12), НЕ «обновлять по памяти»; `any`-пины закрывает исполнитель P1.2 через `dart pub info <pkg>`.

**Арифметика workspace (PF-1, канон §2.6 шаг 1):** 16 `packages/` + 5 `contracts/` = 21 публикуемый пакет; членов workspace = 21 + `tools/axioma_lints` + `tools/dep_graph_check` + `examples/example_plugin` + `examples/playground_app` = **25**.

---

## 0. Дерево корня (до файла)

```text
axioma_erp_sdk/
├── .gitignore
├── pubspec.yaml                    # §1 — workspace + melos-секция (melos.yaml НЕ существует)
├── pubspec.lock                    # появляется после dart pub get; КОММИТИТСЯ (канон §2.1)
├── analysis_options.yaml           # §2
├── versions.yaml                   # §3 — 8 lanes D34
├── CLAUDE.md                       # заглушка в P1.1 («наполняет P1.4»), наполняет P1.4
├── AGENTS.md                       # заглушка в P1.1, наполняет P1.4
├── README.md                       # 1 экран: что это, карта групп, как собрать (§7)
├── LICENSE-notices/
│   └── .gitkeep
├── .github/
│   ├── PULL_REQUEST_TEMPLATE.md    # заглушка в P1.1, наполняет P1.8
│   └── workflows/                  # имена фиксированы каноном §2.1; наполняет P1.5
│       ├── ci.yaml
│       ├── golden_tax.yaml         # no-op заглушка с TODO(P1.5)
│       ├── compat.yaml             # no-op заглушка с TODO(P1.5)
│       ├── api_diff.yaml           # no-op заглушка с TODO(P1.5)
│       ├── export_contracts.yaml   # no-op заглушка с TODO(P1.5)
│       └── release.yaml            # no-op заглушка с TODO(P1.5)
├── tool/                           # корневые скрипты melos-алиасов compat / api:diff
│   ├── compat_check.dart           # заглушка: печатает 'TODO(P1.5)', exit 0
│   └── api_diff.dart               # заглушка: печатает 'TODO(P1.5)', exit 0
├── contracts/                      # ПУБЛИЧНАЯ группа (Apache-2.0, Copybara-экспорт) — 5 пакетов
│   ├── axioma_contracts/           # скелет §4; lib/src/{values,result,context,dto,events,sync,api}/.gitkeep
│   ├── axioma_module_api/          # скелет §4; lib/src/{plugin,manifest,contributions}/.gitkeep
│   ├── axioma_dev_runtime/         # скелет §4; lib/src/.gitkeep
│   ├── axioma_cli/                 # скелет §4 + bin/axioma.dart (заглушка: печать usage, exit 64)
│   └── axioma_dev_sdk/             # meta-пакет: только pubspec + баррел-реэкспорт (ADR-032)
├── packages/                       # ПРИВАТНОЕ ядро: ровно 16 пакетов, каждый по скелету §4
│   ├── axioma_utils/               #   utils/events: плоский src/ (без трёхслойки, канон §2.3)
│   ├── axioma_events/
│   ├── axioma_core/
│   ├── axioma_plugins/
│   ├── axioma_data/
│   ├── axioma_sync/
│   ├── axioma_authz/
│   ├── axioma_tax/
│   ├── axioma_regcontent/
│   ├── axioma_finance/
│   ├── axioma_router/
│   ├── axioma_ui/                  #   ui: lib/src/widgets/ вместо infrastructure/
│   ├── axioma_mcp/
│   ├── axioma_assistant/
│   ├── axioma_fiscal/
│   └── axioma_receipt/
├── tools/
│   ├── axioma_lints/               # workspace-член, НЕ публикуется
│   │   ├── pubspec.yaml
│   │   ├── lib/axioma_lints.dart   # createPlugin() — §6.1; правила наполняет P1.6
│   │   └── test/fixtures/.gitkeep  # фикстуры нарушений — наполняет P1.6
│   ├── dep_graph_check/            # workspace-член, НЕ публикуется
│   │   ├── pubspec.yaml
│   │   ├── bin/dep_graph_check.dart
│   │   ├── lib/src/allowed_matrix.dart   # §6.2 — ЕДИНСТВЕННОЕ место матрицы §3.1 в коде
│   │   ├── lib/src/checker.dart
│   │   └── test/dep_graph_check_test.dart
│   ├── assembly/.gitkeep           # генератор registry.g.dart — наполняет Этап сборки (§6.3 канона)
│   ├── api_baselines/.gitkeep      # dart_apitool extract-артефакты — наполняет P1.5+
│   ├── copybara/.gitkeep           # copy.bara.sky — наполняет экспорт contracts
│   └── schema_export/.gitkeep      # дамп Drift-схемы — наполняет P2+
├── docs/
│   ├── adr/.gitkeep                # наполняют P1.9/P1.10
│   ├── contracts/.gitkeep          # документы-контракты IT-7
│   ├── api/public_v1/.gitkeep      # openapi.yaml — позже (канон §5.5)
│   └── dev/.gitkeep                # module-template, error-handling, DI — позже
└── examples/
    ├── example_plugin/             # скелет §4; deps: axioma_dev_sdk
    └── playground_app/             # мини-Flutter-app; lib/main.dart; БЕЗ test/ в P1
```

`.gitignore`:

```gitignore
.dart_tool/
build/
.idea/
*.iml
# pubspec.lock НЕ игнорируется — коммитится (единый граф резолюции, канон §2.1)
```

---

## 1. Root `pubspec.yaml` — ГОТОВЫЙ (копировать как есть)

Модель melos 7+: весь конфиг в корневом pubspec, `melos.yaml` НЕ существует. Глобы в `workspace:` поддерживаются с Dart 3.11 (RAG §1.2). Скрипты с `:` в имени — кавычить, иначе YAML съест как map.

```yaml
name: axioma_erp_sdk_workspace
publish_to: none

environment:
  sdk: ^3.12.0   # Dart 3.12.0 = Flutter 3.44.0 stable (2026-05-18); RAG подтв. 2026-07-12

workspace:
  - packages/*                 # 16 пакетов ядра
  - contracts/*                # 5 contracts
  - tools/axioma_lints         # tools/* НЕ глобом: assembly/api_baselines/copybara — не пакеты
  - tools/dep_graph_check
  - examples/example_plugin
  - examples/playground_app

dev_dependencies:
  melos: ^7.8.2                # НЕ 8.x (вышла 2026-07-12, breaking; апгрейд — отдельным решением)
  very_good_analysis: ^10.3.0  # чтобы include в корневом analysis_options резолвился

melos:
  ide:
    intellij: false
  command:
    bootstrap:
      hooks:
        post: melos run generate --no-select
  scripts:
    generate:
      description: build_runner во всех пакетах, где он есть
      run: melos exec -c 1 --depends-on=build_runner -- dart run build_runner build --delete-conflicting-outputs
    analyze:
      description: dart analyze, fatal-infos (паритет с melos 8 default)
      run: melos exec -c 4 -- dart analyze --fatal-infos .
    format:
      description: проверка форматирования (CI) — без записи
      run: melos exec -c 4 -- dart format --set-exit-if-changed .
    "test:unit":
      description: юнит-тесты всех пакетов с test/
      run: melos exec -c 4 --dir-exists=test -- dart test --exclude-tags="sqlite,pg,property,golden"
    "test:sqlite":
      description: интеграционные на SQLite (тег sqlite)
      run: melos exec -c 1 --dir-exists=test -- dart test -t sqlite
    "test:pg":
      description: интеграционные на PostgreSQL (тег pg; требует поднятый PG)
      run: melos exec -c 1 --dir-exists=test -- dart test -t pg
      env:
        AXIOMA_PG_URL: postgres://postgres:postgres@localhost:5432/axioma_test
    "test:property":
      description: property-тесты glados (тег property)
      run: melos exec -c 2 --dir-exists=test -- dart test -t property
    "golden:tax":
      description: golden-suite налогового движка (тег golden; красный до P6 — тестов нет)
      run: melos exec -c 1 --scope="axioma_tax*" -- dart test -t golden
    compat:
      description: матрица совместимости SDK-продукты (заглушка → наполняет P1.5)
      run: dart run tool/compat_check.dart
    "api:diff":
      description: диф публичного API против последнего тега (заглушка → P1.5)
      run: dart run tool/api_diff.dart
    "deps:check":
      description: pubspec-зависимости ⊆ матрицы §3.1
      run: dart run --directory=tools/dep_graph_check bin/dep_graph_check.dart
    bootstrap:
      description: alias для CI-единообразия (bootstrap встроен; post-hook делает generate)
      run: melos bootstrap
```

---

## 2. `analysis_options.yaml` (корень; пакеты наследуют вверх по дереву — своих файлов НЕ создавать)

```yaml
include: package:very_good_analysis/analysis_options.yaml

analyzer:
  plugins:
    - custom_lint        # активирует tools/axioma_lints в пакетах, где он в dev_dependencies
  exclude:
    - '**/*.g.dart'
    - '**/*.freezed.dart'

custom_lint:
  rules: []
  # P1.6 включает здесь: axioma_no_src_import, axioma_dep_matrix, axioma_no_double_money,
  # axioma_no_raw_sql, axioma_no_autoincrement, axioma_no_temporal_update, axioma_no_tax_literals,
  # axioma_contracts_isolated, axioma_no_dynamic_public, axioma_no_flutter_in_domain (канон §3.2)
```

---

## 3. `versions.yaml` — 8 lanes D34 (machine-readable, канон §6.4)

```yaml
# Реестр version lanes (D34). Каждый lane — отдельный compatibility gate.
# Читают: plugins/compat_gate, sync/protocol, regcontent/validate, data/migrator.
# Меняется ТОЛЬКО осознанным PR с пометкой lane-bump в заголовке.
sdkVersion: 0.1.0-dev      # SemVer продуктового SDK (BoM); движется release train'ом
schemaVersion: 1           # ОДНО число итоговой Drift-схемы (канон §2.5)
syncProtocolVersion: 1     # N-1: облако принимает N−1
pluginManifestVersion: 1   # несовместимость ⇒ plugin disabled, НЕ падение
aiToolSchemaVersion: 1
hardwareDriverVersion: 1
installerVersion: 1
contentPackVersion: 1      # N-1: SDK принимает мажор схемы контента N и N−1
```

---

## 4. Скелет пакета (шаблон ×21; канон §2.3)

### 4.1 Дерево (до файла)

```text
packages/axioma_<name>/          # или contracts/axioma_<name>/
├── pubspec.yaml                 # §4.2
├── README.md                    # 1 экран: ответственность, публичная поверхность, владелец-слой
├── dart_test.yaml               # §4.4 — теги тестов
├── lib/
│   ├── axioma_<name>.dart       # ЕДИНСТВЕННЫЙ публичный баррел — §4.3
│   └── src/
│       ├── domain/.gitkeep         # чистые модели: без Drift, без Flutter, без IO
│       ├── application/.gitkeep    # сервисы, Result-границы, di/providers.dart
│       └── infrastructure/.gitkeep # Drift-таблицы, репозитории, FFI, транспорт
└── test/
    ├── unit/smoke_test.dart     # §4.5
    ├── integration/.gitkeep
    ├── property/.gitkeep
    └── golden/.gitkeep
```

Отступления (канон §2.3): `axioma_utils`, `axioma_events` — плоский `lib/src/.gitkeep` вместо трёхслойки; `axioma_ui` — `lib/src/widgets/.gitkeep` вместо `infrastructure/`; contracts-пакеты — подпапки `lib/src/` из §0 вместо трёхслойки; `axioma_dev_sdk` — pubspec + баррел + README без `lib/src/`, но `test/unit/smoke_test.dart` и `dart_test.yaml` оставить (чтобы пакет попадал в `test:unit`).

### 4.2 Шаблон `pubspec.yaml` пакета ядра

```yaml
name: axioma_<name>
description: <одна строка ответственности из канона §2.4/§3.3>
version: 0.1.0
publish_to: none          # приватное ядро; contracts/ переключат при экспорте (не в P1)
resolution: workspace

environment:
  sdk: ^3.12.0

dependencies:
  # СТРОГО по матрице §3.1 — literal-список в §5 этого файла. Пример для axioma_events:
  axioma_utils: ^0.1.0    # интра-workspace: резолвится локально, версия = 0.1.0 членов

dev_dependencies:
  test: any               # пин закрывает P1.2 по `dart pub info test`
  very_good_analysis: ^10.3.0
  custom_lint: ^0.8.1
  axioma_lints: ^0.1.0    # workspace-член; включает кастом-линты в этом пакете
```

Для 5 contracts-пакетов добавить в dependencies: `meta: any` (пин P1.2), а в `axioma_contracts` ещё `freezed_annotation: ^3.1.0`, `decimal: ^3.2.4`; dev: `freezed: ^3.2.5` (НЕ 4.0.0-dev.3), `build_runner: any` (пин P1.2). Zero-Flutter/zero-Drift во всей contracts-группе (RAG §3.3). Прочие 3rd-party пины (drift ^2.34.1, drift_postgres ^1.3.1, sqlite3 ^3.4.0, riverpod ^3.3.2, mcp_dart ^2.2.2, uuid ^4.5.3, cryptography ^2.9.0, expressions ^0.2.5, go_router ^17.3.0, flutter_riverpod ^3.3.2, reactive_forms ^18.2.2, glados 1.1.7 точный, benchmark_harness ^2.4.0) в P1 НЕ добавлять — их вводят предметные blueprint'ы P2+ по мере первого использования; ❌ `sqlcipher_flutter_libs` — EOL, никогда (RAG §1.4).

### 4.3 Баррел `lib/axioma_<name>.dart`

```dart
/// axioma_<name> — <ответственность одной строкой>.
///
/// Единственная точка экспорта пакета: баррел = контракт (канон §3.3).
/// Публичная поверхность появляется в P2+; до тех пор экспортов нет.
library;
```

### 4.4 `dart_test.yaml` (одинаковый во всех 24 пакетах с test/)

```yaml
tags:
  sqlite: {timeout: 2x}
  pg: {timeout: 2x}
  property: {timeout: 4x}
  golden: {timeout: 2x}
```

### 4.5 `test/unit/smoke_test.dart`

```dart
import 'package:test/test.dart';

// Баррел НЕ импортируем: он пуст, unused_import завалит analyze --fatal-infos.
void main() {
  test('skeleton smoke', () {
    expect(1 + 1, equals(2));
  });
}
```

---

## 5. Per-package dependencies — LITERAL (матрица §3.1, не интерпретировать)

`dependencies:` каждого пакета = ровно этот список интра-workspace деп (все `^0.1.0`) + 3rd-party из §4.2. Транзитивные вниз по графу разрешены автоматически (проверяет `dep_graph_check` замыканием), но в pubspec пишутся ТОЛЬКО прямые из таблицы.

| Пакет | dependencies (интра-workspace, literal) | Слой |
|:---|:---|:---|
| `contracts/axioma_contracts` | — (только meta, freezed_annotation, decimal) | public |
| `contracts/axioma_module_api` | axioma_contracts | public |
| `contracts/axioma_dev_runtime` | axioma_contracts, axioma_module_api | public |
| `contracts/axioma_cli` | axioma_contracts, axioma_module_api (+ `args: any` — CLI allowlist) | public |
| `contracts/axioma_dev_sdk` | axioma_contracts, axioma_module_api, axioma_dev_runtime, axioma_cli | public |
| `packages/axioma_utils` | axioma_contracts | core |
| `packages/axioma_events` | axioma_utils | core |
| `packages/axioma_core` | axioma_events, axioma_utils, axioma_module_api | core |
| `packages/axioma_plugins` | axioma_core, axioma_module_api | core |
| `packages/axioma_router` | axioma_core | core |
| `packages/axioma_data` | axioma_core | data |
| `packages/axioma_sync` | axioma_data | data |
| `packages/axioma_authz` | axioma_data | data |
| `packages/axioma_tax` | axioma_data | tax |
| `packages/axioma_regcontent` | axioma_tax, axioma_data | tax |
| `packages/axioma_finance` | axioma_tax, axioma_data | finance |
| `packages/axioma_fiscal` | axioma_tax, axioma_core | hardware |
| `packages/axioma_receipt` | axioma_core | hardware |
| `packages/axioma_ui` | axioma_router, axioma_core | UI/AI |
| `packages/axioma_mcp` | axioma_core | UI/AI |
| `packages/axioma_assistant` | axioma_mcp, axioma_core | UI/AI |
| `examples/example_plugin` | axioma_dev_sdk | example |
| `examples/playground_app` | освобождён от матрицы (skip-list в checker) + `flutter: {sdk: flutter}` | example |
| `tools/axioma_lints` | — (только `custom_lint_builder: ^0.8.1`) | tooling |
| `tools/dep_graph_check` | — (только `yaml: any` — пин P1.2) | tooling |

Ключевые инварианты матрицы (зашиты в checker, §6.2): contracts-группа НЕ импортирует `packages/` ни при каких условиях (`axioma_contracts_isolated`); потребители authz (core/router/ui/mcp) зовут грань `Authz` из contracts, НЕ пакет `axioma_authz` — цикла нет; горизонтальные связи доменов — только события/command bus, никогда прямой импорт.

---

## 6. tools/ — сигнатуры и алгоритм

### 6.1 `tools/axioma_lints/lib/axioma_lints.dart` (скелет; правила наполняет P1.6)

```dart
import 'package:custom_lint_builder/custom_lint_builder.dart';

PluginBase createPlugin() => _AxiomaLintsPlugin();

class _AxiomaLintsPlugin extends PluginBase {
  @override
  List<LintRule> getLintRules(CustomLintConfigs configs) => <LintRule>[
        // P1.6: AxiomaNoSrcImport(), AxiomaDepMatrix(), AxiomaNoDoubleMoney(),
        // AxiomaNoRawSql(), AxiomaNoAutoincrement(), AxiomaNoTemporalUpdate(),
        // AxiomaNoTaxLiterals(), AxiomaContractsIsolated(), AxiomaNoDynamicPublic(),
        // AxiomaNoFlutterInDomain()  — канон §3.2
      ];
}
```

pubspec `axioma_lints`: name/version 0.1.0/publish_to none/resolution workspace/sdk ^3.12.0; dependencies: `custom_lint_builder: ^0.8.1`; dev: `test: any`, `very_good_analysis: ^10.3.0`.

### 6.2 `tools/dep_graph_check/lib/src/allowed_matrix.dart` — матрица §3.1 константой

```dart
/// Нормативная матрица зависимостей (канон 02 §3.1). Менять ТОЛЬКО вместе с каноном.
const Map<String, Set<String>> kAllowedDeps = {
  'axioma_contracts': {},
  'axioma_module_api': {'axioma_contracts'},
  'axioma_dev_runtime': {'axioma_contracts', 'axioma_module_api'},
  'axioma_cli': {'axioma_contracts', 'axioma_module_api'},
  'axioma_dev_sdk': {'axioma_contracts', 'axioma_module_api', 'axioma_dev_runtime', 'axioma_cli'},
  'axioma_utils': {'axioma_contracts'},
  'axioma_events': {'axioma_utils'},
  'axioma_core': {'axioma_events', 'axioma_utils', 'axioma_module_api'},
  'axioma_plugins': {'axioma_core', 'axioma_module_api'},
  'axioma_router': {'axioma_core'},
  'axioma_data': {'axioma_core'},
  'axioma_sync': {'axioma_data'},
  'axioma_authz': {'axioma_data'},
  'axioma_tax': {'axioma_data'},
  'axioma_regcontent': {'axioma_tax', 'axioma_data'},
  'axioma_finance': {'axioma_tax', 'axioma_data'},
  'axioma_fiscal': {'axioma_tax', 'axioma_core'},
  'axioma_receipt': {'axioma_core'},
  'axioma_ui': {'axioma_router', 'axioma_core'},
  'axioma_mcp': {'axioma_core'},
  'axioma_assistant': {'axioma_mcp', 'axioma_core'},
  'example_plugin': {'axioma_dev_sdk'},
};

/// Contracts-группа: не смеет зависеть от чего-либо из packages/ (канон §2.2).
const Set<String> kContractsGroup = {
  'axioma_contracts', 'axioma_module_api', 'axioma_dev_runtime', 'axioma_cli', 'axioma_dev_sdk',
};

/// Освобождены от матрицы (внутренние песочницы/тулинг).
const Set<String> kExempt = {'playground_app', 'axioma_lints', 'dep_graph_check'};

/// Разрешён как dev_dependency где угодно (тулинг, не рантайм-зависимость).
const Set<String> kDevToolingAllowed = {'axioma_lints'};
```

### 6.3 `tools/dep_graph_check/lib/src/checker.dart` — сигнатуры + алгоритм

```dart
class DepViolation {
  DepViolation({required this.package, required this.dep, required this.reason});
  final String package;
  final String dep;
  final String reason; // 'not-in-matrix' | 'contracts-isolation' | 'unknown-package'
}

/// Рефлексивно-транзитивное замыкание разрешённых зависимостей.
Set<String> closureOf(String pkg, Map<String, Set<String>> matrix) {
  final seen = <String>{};
  void visit(String p) {
    if (!seen.add(p)) return;
    for (final d in matrix[p] ?? const <String>{}) visit(d);
  }
  visit(pkg);
  return seen..remove(pkg);
}

/// Алгоритм: (1) найти все pubspec.yaml в packages/, contracts/, examples/;
/// (2) для каждого пакета собрать deps + dev_deps с префиксом 'axioma_' и 'example_';
/// (3) dev-тулинг из kDevToolingAllowed — пропустить;
/// (4) пакет в kExempt — пропустить целиком;
/// (5) имя не в kAllowedDeps — DepViolation 'unknown-package';
/// (6) dep не входит в closureOf(pkg) — 'not-in-matrix';
/// (7) pkg из kContractsGroup зависит от имени вне kContractsGroup — 'contracts-isolation';
/// (8) violations пусто → exit 0; иначе печать таблицы и exit 1.
List<DepViolation> checkWorkspace(String rootPath);
```

`bin/dep_graph_check.dart`: `void main(List<String> args)` — вызывает `checkWorkspace(Directory.current.path)`, печатает нарушения, выставляет exitCode.

### 6.4 `tools/dep_graph_check/test/dep_graph_check_test.dart` — скелет

```dart
import 'package:dep_graph_check/src/allowed_matrix.dart';
import 'package:dep_graph_check/src/checker.dart';
import 'package:test/test.dart';

void main() {
  test('матрица покрывает 21 публикуемый пакет + example_plugin', () {
    expect(kAllowedDeps.length, equals(22));
  });
  test('транзитивное замыкание: finance достигает utils через tax→data→core→events', () {
    expect(closureOf('axioma_finance', kAllowedDeps), containsAll(<String>[
      'axioma_tax', 'axioma_data', 'axioma_core', 'axioma_events',
      'axioma_utils', 'axioma_contracts', 'axioma_module_api',
    ]));
  });
  test('contracts-группа не достигает packages/', () {
    for (final c in kContractsGroup) {
      expect(closureOf(c, kAllowedDeps).where((d) => !kContractsGroup.contains(d)), isEmpty);
    }
  });
  test('живой workspace без нарушений', () {
    expect(checkWorkspace('../..'), isEmpty);
  });
}
```

---

## 7. Bootstrap-последовательность (порядок обязателен)

Всё выполнять dart'ом из Flutter SDK (`which dart` → `.../flutter/bin/dart`): в workspace есть Flutter-app (playground_app). Melos НЕ активировать глобально (`dart pub global activate melos` теперь ставит 8.x — RAG §3.2); звать только `dart run melos` из workspace.

```bash
# 0. Преусловие
flutter --version          # ожидание: Flutter 3.44.x • Dart 3.12.x — иначе СТОП

# 1. P1.1 — каркас в СУЩЕСТВУЮЩЕМ репо (D13 2026-07-27 — заменяет mkdir+git init ниже)
cd ~/projects/packages/erp-sdk && git status   # ожидание: репо существует, remote axiomasoft/erp-sdk
# УСТАРЕЛО (до D13): mkdir -p ~/projects/packages/axioma_erp_sdk && cd ~/projects/packages/axioma_erp_sdk && git init -b main
# ... создать ВСЕ файлы §0–§6 этого blueprint ...

# 2. P1.2 — резолюция workspace
dart pub get
# ожидание: Resolving dependencies... / Downloading packages... / Got dependencies!
# side-effect: ЕДИНЫЙ pubspec.lock в корне (у членов workspace СВОЕГО lock НЕ появляется);
# закрыть any-пины: dart pub info test | build_runner | meta | args | yaml → вписать ^X.Y.Z

# 3. Бутстрап melos
dart run melos bootstrap
# ожидание: melos bootstrap → "Running pub get..." → 25 packages bootstrapped → SUCCESS;
# post-hook: melos run generate → build_runner только в axioma_contracts (freezed) →
# "Succeeded after Ns with 0 outputs" (генерить пока нечего — это норма)

# 4. Гейты зелёности (критерии §2.6 шагов 1–3)
dart run melos run analyze     # ожидание: "No issues found!" ×25, melos SUCCESS
dart run melos run format      # ожидание: exit 0 (ничего не переформатировано)
dart run melos run test:unit   # ожидание: "All tests passed!" в 24 пакетах (playground_app без test/ — отфильтрован --dir-exists)
dart run melos run deps:check  # ожидание: exit 0, нарушений нет

# 5. Фиксация
git add -A && git commit -m "chore: scaffold monorepo — 16 packages + 5 contracts + tools + examples (P1.1-P1.3)"
```

Известные грабли: (а) `melos run golden:tax` в P1 КРАСНЫЙ («No tests ran», нет golden-тестов) — это ожидаемо до P6, в критерии P1 не входит; (б) если `dart pub get` даст конфликт sqlite3 3.4.0 ↔ drift — в P1 sqlite3 ещё не подключён, конфликт невозможен; (в) hook `generate` упадёт, если НИ ОДИН пакет не имеет build_runner — поэтому build_runner обязан стоять в dev_deps axioma_contracts с первого коммита.

---

## 8. Как использовать (привязка к items)

| Item | Что брать из этого файла | Критерий готово (канон §2.6) |
|:---|:---|:---|
| **P1.1** | §0 целиком: git init, дерево, .gitignore, .gitkeep-ы, имена workflows (файлы-заглушки no-op), заглушки CLAUDE.md/AGENTS.md/PR-template/README, tool/*.dart-заглушки | дерево = §0, git-репо на ветке main |
| **P1.2** | §1 root pubspec КАК ЕСТЬ + §2 analysis_options + §3 versions.yaml; закрыть `any`-пины по `dart pub info`; шаги 0/2 из §7 | `dart pub get` резолвит workspace; `dart run melos --version` = 7.8.x |
| **P1.3** | §4 шаблоны (pubspec/баррел/dart_test/smoke_test) ×21 + §5 таблица деп LITERAL + §6 tools (axioma_lints скелет, dep_graph_check полностью) + examples; шаги 3–5 из §7 | `melos run analyze` и `melos run test:unit` зелёные на 25 членах; `deps:check` exit 0 |
| P1.5–P1.7 (справочно) | Получают от P1.1–P1.3 заглушки: имена workflows (§0), melos-скрипты compat/api:diff (§1), createPlugin-скелет (§6.1), versions.yaml (§3). Наполнение — их собственные ТЗ, здесь НЕ делать | — |

Запреты исполнителю: не переименовывать пакеты/скрипты/lanes; не добавлять зависимости сверх §5 («лишняя зависимость = провал dep_graph_check»); не поднимать melos до 8.x и freezed до 4.0.0-dev; не создавать melos.yaml; не создавать analysis_options.yaml внутри пакетов.
