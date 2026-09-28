---
type: blueprint
plan: ERP-IMPL
id: BP-P1.5-ci-workflows
verified: 2026-07-12
canon:
  - "05-Projects/03-Packages/AxiomaErpSdk/plans/erp/02_Codebase_Architecture.md §6.1 — стадии CI (8 лейнов, гейты)"
  - "05-Projects/03-Packages/AxiomaErpSdk/plans/erp/02_Codebase_Architecture.md §6.2 — релиз ядра и экспорт contracts"
  - "05-Projects/03-Packages/AxiomaErpSdk/plans/erp/02_Codebase_Architecture.md §2.1 — состав .github/workflows и tools/"
  - "05-Projects/03-Packages/AxiomaErpSdk/plans/erp/00_MASTER_PLAN_V3.md §8 Фаза 0, строка 0.5 — golden-tax lane + compat-матрица «SDK × продуктовый слой» (D30)"
rag: "05-Projects/03-Packages/AxiomaErpSdk/plans/ERP-IMPL/findings/RAG-P1-stack-melos.md — ПРОЧИТАН (melos ^7.8.2 через dart run, --diff + fetch-depth 0, теги sqlite/pg/property/golden, AXIOMA_PG_URL)"
consumers: [P1.5]
depends_on: [P1.1 (репо), P1.2 (root pubspec + melos-скрипты), P1.3 (scaffold tools/)]
---

# BP-P1.5: CI-workflows монорепо `axioma_erp_sdk`

Транскрипция канона §6.1/§6.2 в 6 готовых workflow-файлов. Реальные лейны P1: `lint`,
`test:unit`, `test:sqlite`, `test:pg`. Остальные — **честные no-op заглушки**
(`echo TODO && exit 0`): лейн виден в каждом PR, наполнение — по канонному расписанию.

## 1. Дерево папок (что создаёт P1.5; остальное — контекст P1.2/P1.3)

```text
axioma_erp_sdk/
├── .github/
│   ├── actions/
│   │   └── setup-workspace/
│   │       └── action.yaml            # ← P1.5: композит Flutter+pub get+melos bootstrap
│   └── workflows/                     # ← P1.5: ровно 6 файлов (канон §2.1)
│       ├── ci.yaml                    #    lint / test:unit / test:sqlite / test:pg (+стабы лейнов 7–8)
│       ├── golden_tax.yaml            #    стаб → IT-4 (эпик T)
│       ├── compat.yaml                #    стаб → матрица «SDK × продуктовый слой» (D30)
│       ├── api_diff.yaml              #    стаб → dart_apitool vs tools/api_baselines
│       ├── export_contracts.yaml      #    стаб → Copybara-экспорт contracts/
│       └── release.yaml               #    стаб → пайплайн §6.2 по тегу sdk-v*
├── pubspec.yaml                       # P1.2: melos-скрипты (RAG §2.1) — CI зеркалит их через exec
├── tool/
│   ├── compat_check.dart              # ← P1.5: dart-стаб (цель melos-скрипта `compat`, RAG §2.1)
│   └── api_diff.dart                  # ← P1.5: dart-стаб (цель melos-скрипта `api:diff`)
└── tools/
    ├── axioma_lints/                  # P1.3: custom_lint-пакет — lint-лейн зовёт
    ├── dep_graph_check/               # P1.3: валидатор матрицы §3.1 — lint-лейн зовёт
    │   └── test/
    │       └── ci_workflows_guard_test.dart   # ← P1.5: guard-тест workflow-файлов (§9)
    ├── api_baselines/                 # P1.3: артефакты dart_apitool (пустая папка + README до 1-го релиза)
    └── copybara/copy.bara.sky         # P1.3: конфиг экспорта contracts/
```

Примечание о `tool/` vs `tools/`: канон §2.1 фиксирует состав `tools/` (пакеты-инструменты);
корневой `tool/` — dart-конвенция для repo-скриптов, его вводит RAG-cookbook §2.1 (melos-скрипты
`compat`/`api:diff` из P1.2 указывают именно на `tool/*.dart`). Не конфликт — дополнение.

## 2. Сквозные решения (транскрипция, не пересмотр)

| Решение | Значение | Источник |
|:---|:---|:---|
| melos-вызов | **`dart run melos …`** из корня workspace (dev_dependency `^7.8.2`). ЗАПРЕЩЕНО `dart pub global activate melos` без версии — с 2026-07-12 глобально ставится 8.x (breaking) | RAG §1.5/§3.2 |
| Toolchain | Flutter `3.44.0` stable = Dart 3.12.0; patch-линия 3.44.x допустима | RAG §1.2 + adversarial №4 |
| Selective | PR → `--diff=origin/<base_ref>...HEAD`, checkout c `fetch-depth: 0`; push в main/release → полный прогон (без `--diff`) | канон §6.1 шапка; RAG §2.2 |
| Теги тестов | `sqlite` / `pg` / `property` / `golden` (объявляет `dart_test.yaml` пакетов, P1.3) | RAG §2.1 |
| PG-env | `AXIOMA_PG_URL` (канонична по RAG) **и** `DATABASE_URL` (алиас, то же значение) | RAG §2.1/§3.4 |
| Concurrency | PG/golden-лейны `-c 1` (общая БД, детерминизм), остальное `-c 4` | RAG §2.1 |
| Анти-самообман | no-op job = `echo "TODO: …" && exit 0` — виден в checks, не притворяется работой | задание P1.5 |
| Ловушка required+paths | required-check у workflow с `paths:`-фильтром = вечный `pending` на PR вне paths. Поэтому golden_tax/api_diff гоняются на КАЖДЫЙ PR (стаб дешёвый; после наполнения — внутренний skip через `--scope`/git diff c exit 0) | механика GitHub |

Маппинг канон §6.1 → файлы/джобы (имена `name:` = имена status-checks):

| Лейн канона | Гейт | Workflow / job `name:` | Статус в P1.5 |
|:--|:---|:---|:---|
| 1 `lint` | блокирующий | ci.yaml / `lint` | ✅ реальный |
| 2 `test:unit` (unit+property) | блокирующий | ci.yaml / `test:unit` | ✅ реальный |
| 3 `test:matrix` SQLite | блокирующий | ci.yaml / `test:sqlite` | ✅ реальный |
| 3 `test:matrix` PG | блокирующий | ci.yaml / `test:pg` | ✅ реальный |
| 4 `golden:tax` | **блокирующий** (DoD Этапа 1) | golden_tax.yaml / `golden:tax` | ⬜ стаб → IT-4 (эпик T) |
| 5 `compat` | блокирующий на release-ветке | compat.yaml / `compat` | ⬜ стаб → D30-матрица |
| 6 `api:diff` | блокирующий для contracts | api_diff.yaml / `api:diff` | ⬜ стаб |
| 7 `contract:plugin` | блокирующий | ci.yaml / `contract:plugin` | ⬜ стаб → example_plugin |
| 8 `schema:export` | информирующий | ci.yaml / `schema:export` | ⬜ стаб |
| — релиз §6.2 | по тегу `sdk-v*` | release.yaml + export_contracts.yaml | ⬜ стабы |

## 3. `.github/actions/setup-workspace/action.yaml`

```yaml
name: setup-workspace
description: >-
  Flutter 3.44 (Dart 3.12) + резолв pub workspace + melos bootstrap.
  melos — ТОЛЬКО через dart run (dev_dependency ^7.8.2); global activate ставит 8.x — запрещено.
runs:
  using: composite
  steps:
    - uses: subosito/flutter-action@v2
      with:
        channel: stable
        flutter-version: 3.44.0        # patch-линия 3.44.x допустима (RAG adversarial №4)
        cache: true
    - name: Resolve workspace (единый pubspec.lock)
      shell: bash
      run: flutter pub get
    - name: melos bootstrap (post-hook = melos run generate → build_runner)
      shell: bash
      run: dart run melos bootstrap
```

## 4. `.github/workflows/ci.yaml`

```yaml
name: ci

on:
  pull_request:
  push:
    branches: [main, 'release/**']

concurrency:
  group: ci-${{ github.workflow }}-${{ github.ref }}
  cancel-in-progress: ${{ github.event_name == 'pull_request' }}

defaults:
  run:
    shell: bash

jobs:
  lint:
    name: "lint"
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
        with:
          fetch-depth: 0                 # обязателен для melos --diff (RAG §2.2)
      - uses: ./.github/actions/setup-workspace
      - name: Selective-фильтр (PR = diff против base, push = полный)
        run: |
          if [ "${{ github.event_name }}" = "pull_request" ]; then
            echo "MELOS_DIFF=--diff=origin/${{ github.base_ref }}...HEAD" >> "$GITHUB_ENV"
          else
            echo "MELOS_DIFF=" >> "$GITHUB_ENV"
          fi
      # Зеркала melos-скриптов P1.2 (format/analyze) + custom_lint + dep_graph_check — канон §6.1 лейн 1
      - name: format check
        run: dart run melos exec $MELOS_DIFF -c 4 -- dart format --set-exit-if-changed .
      - name: analyze (very_good_analysis, fatal-infos)
        run: dart run melos exec $MELOS_DIFF -c 4 -- dart analyze --fatal-infos .
      - name: custom_lint (tools/axioma_lints, канон §3.2)
        run: dart run melos exec $MELOS_DIFF -c 4 --depends-on=custom_lint -- dart run custom_lint --fatal-infos
      - name: dep_graph_check (зависимости ⊆ матрицы §3.1; всегда весь workspace — дёшево)
        working-directory: tools/dep_graph_check
        run: dart run bin/dep_graph_check.dart

  test_unit:
    name: "test:unit"
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
        with:
          fetch-depth: 0
      - uses: ./.github/actions/setup-workspace
      - name: Selective-фильтр
        run: |
          if [ "${{ github.event_name }}" = "pull_request" ]; then
            echo "MELOS_DIFF=--diff=origin/${{ github.base_ref }}...HEAD" >> "$GITHUB_ENV"
          else
            echo "MELOS_DIFF=" >> "$GITHUB_ENV"
          fi
      # Канон §6.1 лейн 2 = unit + property. Dart- и Flutter-пакеты гоняются раздельно
      # (dart test в Flutter-пакете падает) — фильтры --no-flutter/--flutter melos.
      - name: unit (dart-пакеты)
        run: >-
          dart run melos exec $MELOS_DIFF -c 4 --dir-exists=test --no-flutter --
          dart test --exclude-tags="sqlite,pg,property,golden"
      - name: unit (flutter-пакеты)
        run: >-
          dart run melos exec $MELOS_DIFF -c 4 --dir-exists=test --flutter --
          flutter test --exclude-tags="sqlite,pg,property,golden"
      - name: property (glados, тег property)
        # Если пакет без property-тестов валит шаг кодом "no tests ran" — перейти на
        # конвенцию test/property/ + --dir-exists=test/property (решение исполнителя P1.5).
        run: dart run melos exec $MELOS_DIFF -c 2 --dir-exists=test --no-flutter -- dart test -t property

  test_sqlite:
    name: "test:sqlite"
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
        with:
          fetch-depth: 0
      - uses: ./.github/actions/setup-workspace
      - name: Selective-фильтр
        run: |
          if [ "${{ github.event_name }}" = "pull_request" ]; then
            echo "MELOS_DIFF=--diff=origin/${{ github.base_ref }}...HEAD" >> "$GITHUB_ENV"
          else
            echo "MELOS_DIFF=" >> "$GITHUB_ENV"
          fi
      - name: интеграционные SQLite (тег sqlite, -c 1)
        run: dart run melos exec $MELOS_DIFF -c 1 --dir-exists=test -- dart test -t sqlite

  test_pg:
    name: "test:pg"
    runs-on: ubuntu-latest
    services:
      postgres:
        image: postgres:17-alpine      # [UNVERIFIED] мажор PG — сверить с drift_postgres 1.3.1 при первом реальном тесте
        env:
          POSTGRES_USER: postgres
          POSTGRES_PASSWORD: postgres
          POSTGRES_DB: axioma_test
        ports:
          - 5432:5432
        options: >-
          --health-cmd "pg_isready -U postgres -d axioma_test"
          --health-interval 5s
          --health-timeout 5s
          --health-retries 10
    env:
      AXIOMA_PG_URL: postgres://postgres:postgres@localhost:5432/axioma_test   # канон RAG §2.1
      DATABASE_URL:  postgres://postgres:postgres@localhost:5432/axioma_test   # алиас (требование лейна)
    steps:
      - uses: actions/checkout@v4
        with:
          fetch-depth: 0
      - uses: ./.github/actions/setup-workspace
      - name: Selective-фильтр
        run: |
          if [ "${{ github.event_name }}" = "pull_request" ]; then
            echo "MELOS_DIFF=--diff=origin/${{ github.base_ref }}...HEAD" >> "$GITHUB_ENV"
          else
            echo "MELOS_DIFF=" >> "$GITHUB_ENV"
          fi
      - name: интеграционные PostgreSQL (тег pg, -c 1 — общая БД)
        run: dart run melos exec $MELOS_DIFF -c 1 --dir-exists=test -- dart test -t pg

  contract_plugin:
    name: "contract:plugin"
    runs-on: ubuntu-latest
    steps:
      - name: no-op заглушка (честная)
        run: |
          echo "TODO: наполняется вместе с examples/example_plugin + PluginContractTests на dev_runtime (канон §6.1 лейн 7, блокирующий)"
          exit 0

  schema_export:
    name: "schema:export"
    runs-on: ubuntu-latest
    steps:
      - name: no-op заглушка (честная)
        run: |
          echo "TODO: наполняется вместе с tools/schema_export — дамп DDL SQLite+PG -> артефакт + diff в комментарий PR (канон §6.1 лейн 8, информирующий)"
          exit 0
```

## 5. `.github/workflows/golden_tax.yaml`

```yaml
name: golden-tax

on:
  pull_request:        # БЕЗ paths-фильтра: required-check + paths = вечный pending (см. §2)
  push:
    branches: [main, 'release/**']

concurrency:
  group: golden-tax-${{ github.ref }}
  cancel-in-progress: ${{ github.event_name == 'pull_request' }}

jobs:
  golden_tax:
    name: "golden:tax"
    runs-on: ubuntu-latest
    steps:
      - name: no-op заглушка (честная)
        run: |
          echo "TODO: наполняется IT-4 (эпик T) — golden-suite темпорального налогового движка,"
          echo "детерминизм SQLite<->PG бит-в-бит, блокирующий гейт = DoD Этапа 1"
          echo "(00_MASTER_PLAN_V3 §8 Фаза 0 строка 0.5; 02 §6.1 лейн 4)."
          exit 0
    # ---- структура lane для IT-4 (раскомментировать, no-op шаг удалить) ----
    # services:
    #   postgres: { ...как в ci.yaml test:pg, включая health-check и env... }
    # env:
    #   AXIOMA_PG_URL: postgres://postgres:postgres@localhost:5432/axioma_test
    # steps:
    #   - uses: actions/checkout@v4
    #     with: { fetch-depth: 0 }
    #   - uses: ./.github/actions/setup-workspace
    #   - name: golden на SQLite и PG (melos-скрипт P1.2: -c 1 --scope="axioma_tax*" dart test -t golden)
    #     run: dart run melos run golden:tax
    #   - name: бит-в-бит сравнение артефактов SQLite vs PG (harness эпика T)
    #     run: dart run melos exec --scope="axioma_tax*" -- dart test -t golden --reporter expanded
```

## 6. `.github/workflows/compat.yaml`

```yaml
name: compat

on:
  pull_request:
    branches: ['release/**']   # канон §6.1 лейн 5: блокирующий НА RELEASE-ВЕТКЕ
  push:
    branches: ['release/**']
  workflow_dispatch:            # ручной прогон матрицы с main — по желанию

concurrency:
  group: compat-${{ github.ref }}
  cancel-in-progress: true

jobs:
  compat:
    name: "compat"
    runs-on: ubuntu-latest
    steps:
      - name: no-op заглушка (честная)
        run: |
          echo "TODO: compat-матрица «SDK × продуктовый слой» (D30; 00 §8 Фаза 0 строка 0.5):"
          echo "checkout aifina_sdk/airesto_sdk по тегу их ПОСЛЕДНЕГО релиза (продукт-репо, канон §4.1),"
          echo "сборка против ТЕКУЩЕГО ядра + их smoke; заполняется когда существуют продуктовые SDK."
          echo "Локальное зеркало: melos-скрипт compat -> tool/compat_check.dart (стаб, §8 blueprint)."
          exit 0
```

## 7. `.github/workflows/api_diff.yaml`, `export_contracts.yaml`, `release.yaml`

```yaml
# ---------- .github/workflows/api_diff.yaml ----------
name: api-diff

on:
  pull_request:        # каждый PR; после наполнения — внутренний skip (exit 0) при неизменённых contracts/
  push:
    branches: [main]

concurrency:
  group: api-diff-${{ github.ref }}
  cancel-in-progress: true

jobs:
  api_diff:
    name: "api:diff"
    runs-on: ubuntu-latest
    steps:
      - name: no-op заглушка (честная)
        run: |
          echo "TODO: dart_apitool против tools/api_baselines (канон §6.1 лейн 6):"
          echo "contracts/* — строгий diff (любой breaking = fail); packages/* — с --ignore-requiredness."
          echo "Наполняется после первого экспорта baselines (первый релиз contracts, §6.2)."
          echo "[UNVERIFIED] версия dart_apitool — dart pub info dart_apitool при наполнении (RAG §4)."
          exit 0
```

```yaml
# ---------- .github/workflows/export_contracts.yaml ----------
name: export-contracts

on:
  push:
    tags: ['sdk-v*']
  workflow_dispatch:

jobs:
  export_contracts:
    name: "export:contracts"
    runs-on: ubuntu-latest
    steps:
      - name: no-op заглушка (честная)
        run: |
          echo "TODO: Copybara-экспорт contracts/ -> репо axioma_sdk_public, squash (канон §6.2);"
          echo "конфиг: tools/copybara/copy.bara.sky (scaffold P1.3). Наполняется к первому релизу contracts."
          exit 0
```

```yaml
# ---------- .github/workflows/release.yaml ----------
name: release

on:
  push:
    tags: ['sdk-v*']

jobs:
  release:
    name: "release"
    runs-on: ubuntu-latest
    steps:
      - name: no-op заглушка (честная)
        run: |
          echo "TODO: пайплайн релиза по тегу sdk-vX.Y.Z (канон §6.2), порядок жёсткий:"
          echo "  1) полный CI (все лейны §6.1, без selective);"
          echo "  2) melos version уже проставил версии/CHANGELOG (conventional commits; contracts — linked);"
          echo "  3) Copybara-экспорт contracts/ (см. export_contracts.yaml);"
          echo "  4) dart pub publish 5 контрактных пакетов (pub.dev + реестр RegHub);"
          echo "  5) compat-строка ('aifina_sdk A.B <-> модули X..Y') в release notes;"
          echo "  6) обновление tools/api_baselines (dart_apitool extract per contract-пакет)."
          exit 0
```

⚠ Осознанный риск exit 0 в release/export: зелёный стаб на теге НЕ публикует ничего.
По директиве P1.5 все стабы — `exit 0`; владелец плана может решить перевести именно эти два
на `exit 1` (тег не должен притворяться отрелизенным). Зафиксировать выбор в handoff P1.5.

## 8. Dart-стабы `tool/` (цели melos-скриптов `compat` / `api:diff` из P1.2)

```dart
// tool/compat_check.dart
import 'dart:io';

/// Стаб P1.5. Наполнение: матрица «SDK × продуктовый слой» (D30) —
/// сборка aifina_sdk/airesto_sdk по тегу их последнего релиза против текущего ядра + smoke.
Future<void> main(List<String> args) async {
  stdout.writeln('TODO: compat-матрица «SDK × продуктовый слой» (D30) — заглушка P1.5');
  exit(0);
}
```

```dart
// tool/api_diff.dart
import 'dart:io';

/// Стаб P1.5. Наполнение: dart_apitool diff против tools/api_baselines
/// (contracts — строгий; ядро — --ignore-requiredness). Канон §6.1 лейн 6.
Future<void> main(List<String> args) async {
  stdout.writeln('TODO: dart_apitool против tools/api_baselines — заглушка P1.5');
  exit(0);
}
```

## 9. Тест-скелет: guard workflow-файлов

Живёт в `tools/dep_graph_check/test/` — единственный dart-инструмент репо-инвариантов;
отдельный пакет не заводим (состав `tools/` зафиксирован каноном §2.1).

```dart
// tools/dep_graph_check/test/ci_workflows_guard_test.dart
import 'dart:io';
import 'package:test/test.dart';

const _dir = '../../.github/workflows';
const _canonWorkflows = [
  'ci.yaml', 'golden_tax.yaml', 'compat.yaml',
  'api_diff.yaml', 'export_contracts.yaml', 'release.yaml',
]; // канон §2.1 — ровно 6
const _requiredCheckNames = [
  'lint', 'test:unit', 'test:sqlite', 'test:pg',
  'golden:tax', 'api:diff', 'contract:plugin',
]; // реестр §10 blueprint

void main() {
  group('CI-workflows guard (канон 02 §2.1/§6.1)', () {
    test('существуют все 6 файлов канона, лишних нет', () {
      for (final f in _canonWorkflows) {
        expect(File('$_dir/$f').existsSync(), isTrue, reason: 'нет $f');
      }
      final actual = Directory(_dir)
          .listSync()
          .whereType<File>()
          .map((f) => f.uri.pathSegments.last)
          .toSet();
      expect(actual, equals(_canonWorkflows.toSet()),
          reason: 'состав workflows разошёлся с каноном §2.1');
    });

    test('no-op стабы честные: exit 0 всегда в паре с TODO-маркером', () {
      for (final f in _canonWorkflows) {
        final src = File('$_dir/$f').readAsStringSync();
        if (src.contains('exit 0') && !src.contains('TODO')) {
          fail('$f: exit 0 без TODO — молчаливый no-op (анти-самообман нарушен)');
        }
      }
    });

    test('имена required-checks присутствуют в workflow-файлах', () {
      final all = _canonWorkflows
          .map((f) => File('$_dir/$f').readAsStringSync())
          .join('\n');
      for (final name in _requiredCheckNames) {
        expect(all, contains('name: "$name"'),
            reason: 'required check "$name" не найден — branch protection повиснет');
      }
    });
  });
}
```

## 10. Branch protection — required status checks

Имя check'а = поле `name:` джоба (поэтому все `name:` заданы явно и в кавычках).

**Ветка `main` — required:**

| Check | Откуда | Почему required уже сейчас |
|:--|:---|:---|
| `lint` | ci.yaml | реальный, блокирующий (§6.1 лейн 1) |
| `test:unit` | ci.yaml | реальный, блокирующий (лейн 2) |
| `test:sqlite` | ci.yaml | реальный, блокирующий (лейн 3) |
| `test:pg` | ci.yaml | реальный, блокирующий (лейн 3) |
| `golden:tax` | golden_tax.yaml | стаб, но required с первого дня — лейн-гейт DoD Этапа 1 не должен «появиться потом» (00 §8 стр. 0.5) |
| `api:diff` | api_diff.yaml | стаб; блокирующий для contracts (лейн 6); после наполнения сам скипает при неизменённых contracts |
| `contract:plugin` | ci.yaml | стаб; блокирующий (лейн 7) |

**НЕ required на `main`:** `schema:export` (информирующий, лейн 8), `compat` (блокирующий
только на release-ветке, лейн 5), `export:contracts`/`release` (тег-триггеры, не PR-checks).

**Ветки `release/**` — required:** всё из списка main **+ `compat`**.

**Теги `sdk-v*`:** защита не через checks, а через protected tags / GitHub environment
с required reviewers на джобы publish (заметка исполнителю наполнения release.yaml).

## 11. Как использовать (привязка к items)

1. **P1.5 (исполнитель этого blueprint):** создать 6 workflow-файлов §4–§7 + композит §3 +
   dart-стабы §8 + guard-тест §9 — копировать как есть. Настроить branch protection по §10
   (можно `gh api repos/.../branches/main/protection`). DoD P1.5: PR в main показывает 9 checks
   (7 required + schema:export + compat отсутствует вне release), реальные 4 лейна зелёные на
   scaffold-репе, стабы честно печатают TODO.
2. **Зависимости:** P1.1 — репо и ветки существуют; P1.2 — root `pubspec.yaml` с melos
   `^7.8.2` и скриптами RAG §2.1 (CI зовёт `dart run melos`, без него всё красное);
   P1.3 — `tools/axioma_lints`, `tools/dep_graph_check` (иначе lint-лейн падает на двух
   последних шагах; допустим временный skip этих шагов до мержа P1.3 — вернуть до закрытия P1.5).
3. **Наполнение стабов (вне P1):** `golden:tax` → IT-4 (эпик T), закомментированная структура
   в §5; `contract:plugin` → вместе с examples/example_plugin + dev_runtime; `api:diff` +
   `export:contracts` + `release` → первый релиз contracts (канон §6.2); `compat` → когда
   существуют aifina_sdk/airesto_sdk (D30). Правило замены: удалить no-op шаг → guard-тест §9
   продолжает следить за составом файлов и честностью оставшихся стабов.
4. **Не делать:** `dart pub global activate melos` (притащит 8.x); paths-фильтры на required
   workflows; `sqlcipher_flutter_libs` в любых CI-зависимостях (EOL, RAG §1.4).

[UNVERIFIED]-остатки: мажор образа postgres (17-alpine — выбор blueprint, сверить с
drift_postgres при первом реальном pg-тесте); версия dart_apitool (RAG §4, `dart pub info`
при наполнении api_diff).
