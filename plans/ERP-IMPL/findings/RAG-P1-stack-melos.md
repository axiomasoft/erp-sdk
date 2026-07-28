---
type: rag-finding
plan: ERP-IMPL
cluster: stack-pins + melos/workspace
verified: 2026-07-12
tools: [pub.dev WebFetch (детерминированно), perplexity-web (2 запроса), context7 /invertase/melos]
sources:
  - https://pub.dev/packages/mcp_dart
  - https://pub.dev/packages/dart_mcp
  - https://pub.dev/packages/drift
  - https://pub.dev/packages/drift_postgres
  - https://pub.dev/packages/riverpod
  - https://pub.dev/packages/flutter_riverpod
  - https://pub.dev/packages/melos
  - https://pub.dev/packages/melos/changelog
  - https://pub.dev/packages/go_router
  - https://pub.dev/packages/freezed
  - https://pub.dev/packages/freezed_annotation
  - https://pub.dev/packages/very_good_analysis
  - https://pub.dev/packages/uuid
  - https://pub.dev/packages/decimal
  - https://pub.dev/packages/custom_lint
  - https://pub.dev/packages/custom_lint_builder
  - https://pub.dev/packages/reactive_forms
  - https://pub.dev/packages/expressions
  - https://pub.dev/packages/cryptography
  - https://pub.dev/packages/sqlite3
  - https://pub.dev/packages/sqlcipher_flutter_libs
  - https://pub.dev/packages/glados
  - https://pub.dev/packages/benchmark_harness
  - https://drift.simonbinder.eu/platforms/encryption/
  - https://docs.flutter.dev/install/archive
  - https://github.com/invertase/melos (docs via context7)
---

# RAG P1: стек-пины + melos/workspace (verified 2026-07-12)

## 1. Вердикты

Все версии — детерминированный WebFetch pub.dev 2026-07-12 (даты «N дней назад» — относительно этой даты).

### 1.1 🔴 OQ-1 РАЗРЕШЁН: mcp_dart vs dart_mcp

| Факт | Вердикт | Источник | Дата |
|:---|:---|:---|:---|
| `mcp_dart` (community, publisher **leehack.com**) latest stable = **2.2.2** (~16 дн. назад), prerelease 2.3.0-dev.1 | ✅ Канон «mcp_dart 2.2.0» имел в виду ИМЕННО этот пакет — линия 2.x существует и жива | pub.dev/packages/mcp_dart | 2026-07-12 |
| `dart_mcp` (официальный, publisher **labs.dart.dev**, Dart team) latest = **0.5.2** (~13 дн. назад), статус «experimental, likely to evolve quickly» | ✅ Это ДРУГОЙ пакет; официальный, но экспериментальный 0.x | pub.dev/packages/dart_mcp | 2026-07-12 |
| «mcp_dart 0.6.1» из прошлого RAG (D9/OQ-1) | ❌ Стейл-данные Perplexity: сегодняшний PPLX-ответ снова выдал «mcp_dart 0.6.1 / dart_mcp 0.4.1» — прямо опровергнуто детерминированным pub.dev (2.2.2 / 0.5.2). Расхождение канона было ложной тревогой | pub.dev (детерминизм) vs perplexity | 2026-07-12 |
| Рекомендация для production MCP server в Dart (mid-2026): community mcp_dart — стабильнее и полнее; dart_mcp — следить, мигрировать при стабилизации | ✅ PPLX-синтез (вывод валиден независимо от его стейл-версий) | perplexity: pub.dev, linkedin | 2026-07-12 |

**ВЕРДИКТ ДЛЯ ПЛАНА: пиннить `mcp_dart: ^2.2.2` (leehack.com). OQ-1 закрыть: конфликта нет, канон корректен, 2.2.0→2.2.2 — patch-дельта. `dart_mcp` НЕ пиннить (0.x experimental); занести в радар как кандидат миграции при стабилизации.**

### 1.2 Dart/Flutter

| Факт | Вердикт | Источник | Дата |
|:---|:---|:---|:---|
| Flutter **3.44.0 stable** вышел **2026-05-18**, в комплекте **Dart 3.12.0** | ✅ Канон «Dart 3.12+/Flutter 3.44» подтверждён | docs.flutter.dev/install/archive (via PPLX) | 2026-07-12 |
| Глобы в `workspace:`-списке pubspec поддерживаются с Dart 3.11 | ✅ На Dart 3.12 можно `packages/*` | context7 /invertase/melos (getting-started.mdx) | 2026-07-12 |

### 1.3 Таблица «пакет → версия к пиннингу»

| Пакет | Канон (00 §6) | Latest stable (pub.dev 2026-07-12) | Опубл. | Пиннить | Δ против канона |
|:---|:---|:---|:---|:---|:---|
| mcp_dart | 2.2.0 | **2.2.2** (leehack.com) | ~16 дн. | `^2.2.2` | patch-бамп; OQ-1 закрыт |
| dart_mcp | — | 0.5.2 (labs.dart.dev, experimental) | ~13 дн. | НЕ пиннить | справочно |
| drift | 2.34 | **2.34.1** (simonbinder.eu) | ~5 дн. | `^2.34.1` | patch-бамп (= прошлый RAG) |
| drift_postgres | 1.3.x | **1.3.1** (simonbinder.eu) | ~13 мес. | `^1.3.1` | без изменений |
| riverpod | 3.2.1 | **3.3.2** (dash-overflow.net) | ~32 дн. | `^3.3.2` | minor-бамп (= прошлый RAG) |
| flutter_riverpod | 3.2.1 | **3.3.2** (dash-overflow.net) | ~32 дн. | `^3.3.2` | minor-бамп |
| melos | 7.8 | 7.x-линия: **7.8.2**; НО вышла **8.2.1** (8.2.1 — сегодня!) | 8.2.1 ~7 ч. | `^7.8.2` (см. §3.2) | 🟡 новая major-линия 8.x |
| go_router | 17.3 | **17.3.0** (flutter.dev) | ~39 дн. | `^17.3.0` | без изменений |
| freezed | 3.2.5 | **3.2.5**; prerelease 4.0.0-dev.3 | ~5 мес. | `^3.2.5`, НЕ брать 4.0.0-dev | без изменений |
| freezed_annotation | — | **3.1.0** (dash-overflow.net) | ~12 мес. | `^3.1.0` | добавить в lockfile явно |
| very_good_analysis | 10.2 | **10.3.0** (Very Good Ventures) | ~24 дн. | `^10.3.0` | minor-бамп |
| uuid | 4.5.3 | **4.5.3** (yuli.dev) | ~4 мес. | `^4.5.3` | без изменений |
| decimal | 3.2.4 | **3.2.4** (uploader без verified-publisher) | ~12 мес. | `^3.2.4` | без изменений |
| custom_lint | — | **0.8.1** (invertase.io) | ~10 мес. | `^0.8.1` (0.x — pub трактует ^0.8.1 как >=0.8.1 <0.9.0) | добавить |
| custom_lint_builder | — | **0.8.1** (invertase.io) | ~10 мес. | `^0.8.1` | добавить |
| reactive_forms | — | **18.2.2** (uploader) | ~6 мес. | `^18.2.2` | добавить |
| expressions | — | **0.2.5+3** (appsup.be) | ~9 мес. | `^0.2.5` | добавить; редкие релизы |
| cryptography | — | **2.9.0** (dint.dev) | ~7 мес. | `^2.9.0` | добавить |
| sqlite3 | — | **3.4.0** (simonbinder.eu) | ~7 ч.(!) | `^3.4.0` | добавить; см. §1.4 |
| sqlcipher_flutter_libs | — | **0.7.0+eol** — ПАКЕТ МЁРТВ | ~4 мес. | ❌ НЕ добавлять | 🔴 см. §1.4 |
| glados | — | **1.1.7** (uploader) | ~2 года | `1.1.7` (точный пин) | 🟡 стейл 2 года, см. §4 |
| benchmark_harness | — | **2.4.0** (tools.dart.dev) | ~7 мес. | `^2.4.0` | добавить |

### 1.4 🔴 Шифрование SQLite: sqlcipher_flutter_libs = EOL

| Факт | Вердикт | Источник | Дата |
|:---|:---|:---|:---|
| `sqlcipher_flutter_libs` 0.7.0+eol: «Not used anymore, update to version 3.x of package:sqlite3 instead» — с 0.7.0 пакет «no longer does anything» | 🔴 Если где-то в каноне/плане заложен sqlcipher_flutter_libs — заменить | pub.dev/packages/sqlcipher_flutter_libs | 2026-07-12 |
| Современный путь: **SQLite3MultipleCiphers** через build hooks пакета sqlite3 3.x (`hooks: user_defines: sqlite3: source: sqlite3mc`); drift ≥2.32.0 не требует sqlcipher_flutter_libs | ✅ Официальная дока drift | drift.simonbinder.eu/platforms/encryption/ | 2026-07-12 |

### 1.5 melos 8.x (вышла ПОСЛЕ заморозки канона)

| Факт | Вердикт | Источник | Дата |
|:---|:---|:---|:---|
| melos 8.2.1 опубликован 2026-07-12 (7 ч. назад); breaking в 8.0.0: (1) retain+increment build numbers при versioning (#1018), (2) конфиг exec через `exec.command` (#1025); 8.1.0: команда `melos test`; 8.2.0: `melos analyze` по умолчанию `--fatal-infos` | ✅ Факты подтверждены changelog | pub.dev/packages/melos/changelog | 2026-07-12 |
| Latest 7.x = **7.8.2** | ✅ | pub.dev/packages/melos/changelog | 2026-07-12 |

---

## 2. Cookbook для исполнителя

### 2.1 Root `pubspec.yaml` (P1.2) — pub workspace + melos, БЕЗ melos.yaml

Канон §2.1 «melos.yaml НЕ существует» = модель melos 7+: весь конфиг в корневом `pubspec.yaml`. Копировать как есть (пути пакетов — из канона §2.2/§2.3):

```yaml
name: axioma_erp_sdk_workspace
publish_to: none

environment:
  sdk: ^3.12.0   # Dart 3.12.0 = Flutter 3.44.0 stable (2026-05-18)

# Dart pub workspaces: глобы поддерживаются с Dart 3.11
workspace:
  - packages/*    # 16 пакетов ядра
  - contracts/*   # 5 contracts

dev_dependencies:
  melos: ^7.8.2

melos:
  # содержимое бывшего melos.yaml, БЕЗ полей name/packages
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
      description: golden-suite темпорального налогового движка (тег golden)
      run: melos exec -c 1 --scope="axioma_tax*" -- dart test -t golden
    compat:
      description: матрица совместимости SDK-продукты (заглушка → наполняет P1.5)
      run: dart run tool/compat_check.dart
    "api:diff":
      description: диф публичного API против последнего тега (заглушка → P1.5)
      run: dart run tool/api_diff.dart
    bootstrap:
      description: alias — melos bootstrap и так встроен, hook post делает generate
      run: melos bootstrap
```

Подводные камни:
- `melos bootstrap` — встроенная команда; отдельный script `bootstrap` не обязателен (оставлен как алиас для CI-единообразия). Hook `command.bootstrap.hooks.post` — канонический способ post-bootstrap генерации (context7: docs/commands/bootstrap.mdx).
- В melos 7 конфиг живёт ТОЛЬКО в `pubspec.yaml` (поля `packages`/`name` из старого melos.yaml НЕ переносятся — их заменяет `workspace:`).
- Скрипты с `:` в имени — кавычить ключ YAML (`"test:pg":`), иначе парсер YAML съест как map.
- `-c N` = concurrency; для PG/golden держать `-c 1` (общая БД, детерминизм golden).
- Теги тестов объявлять в `dart_test.yaml` каждого пакета:

```yaml
# dart_test.yaml (в пакете)
tags:
  sqlite: {timeout: 2x}
  pg: {timeout: 2x}
  property: {timeout: 4x}
  golden: {timeout: 2x}
```

### 2.2 Selective CI по изменённым пакетам (P1.5)

`--diff` — фильтр melos, работает у `exec`/`bootstrap`/скриптов (context7: docs/filters.mdx):

```bash
# только пакеты, изменённые против remote main
melos exec --diff=origin/main...HEAD -- dart test
melos bootstrap --diff="main"
# в скрипте: melos run test:unit -- --diff=origin/main...HEAD  (доп. args прокидываются в exec)
```

GitHub Actions лейн (skeleton P1.5; checkout с полной историей — иначе `--diff` не видит ref):

```yaml
- uses: actions/checkout@v4
  with: {fetch-depth: 0}
- run: dart pub global activate melos 7.8.2
- run: melos bootstrap
- run: melos exec --diff=origin/main...HEAD -- dart analyze --fatal-infos .
```

### 2.3 Шифрованный SQLite БЕЗ sqlcipher_flutter_libs (если понадобится в P2+)

drift ≥2.32: `sqlcipher_flutter_libs` не нужен. Путь — SQLite3MultipleCiphers через build hooks sqlite3 3.x:

```yaml
# pubspec.yaml приложения
dependencies:
  drift: ^2.34.1
  sqlite3: ^3.4.0
hooks:
  user_defines:
    sqlite3:
      source: sqlite3mc   # бандлит SQLite3MultipleCiphers вместо ванильного SQLite
```

```dart
NativeDatabase.createInBackground(
  myDatabaseFile,
  setup: (rawDb) {
    assert(_debugCheckHasCipher(rawDb));
    rawDb.execute("PRAGMA key = 'your_passphrase';");
  },
);

bool _debugCheckHasCipher(Database database) =>
    database.select('PRAGMA cipher;').isNotEmpty;
```

Камень: assert на `PRAGMA cipher` обязателен — если хук не отработал, слинкуется ванильный SQLite и БД молча останется НЕзашифрованной.

### 2.4 Блок пинов для `packages/*/pubspec.yaml` (P1.3) — копировать выборочно по §3.1 канона

```yaml
environment:
  sdk: ^3.12.0
dependencies:
  # только то, что разрешено §3.1 для конкретного пакета:
  drift: ^2.34.1
  drift_postgres: ^1.3.1     # только пакеты с PG-лейном
  riverpod: ^3.3.2           # flutter_riverpod ^3.3.2 — только Flutter-пакеты
  go_router: ^17.3.0         # только Flutter app-shell
  freezed_annotation: ^3.1.0
  uuid: ^4.5.3
  decimal: ^3.2.4
  mcp_dart: ^2.2.2           # только MCP-серверный пакет
  reactive_forms: ^18.2.2    # только формы (Flutter)
  expressions: ^0.2.5
  cryptography: ^2.9.0
  sqlite3: ^3.4.0
dev_dependencies:
  freezed: ^3.2.5            # НЕ 4.0.0-dev.3
  build_runner: any          # версию пиннит P1.2 по dart pub info
  very_good_analysis: ^10.3.0
  custom_lint: ^0.8.1
  custom_lint_builder: ^0.8.1  # только пакет собственных линтов
  glados: 1.1.7              # точный пин — пакет 2 года без релизов
  benchmark_harness: ^2.4.0
  test: any                  # версию пиннит P1.2 по dart pub info
```

---

## 3. Что это меняет для плана

### 3.1 OQ-1 (несущий) → закрыть
- `open-questions.md` OQ-1 «mcp_dart 2.2.0 ↔ 0.6.1»: конфликта НЕТ. «0.6.1» — стейл Perplexity (дважды воспроизведён, дважды опровергнут pub.dev). Канон корректен: community `mcp_dart` (leehack.com), линия 2.x, пиннить `^2.2.2`. Валидация в P1.2 через `dart pub info mcp_dart` (как и предписывает Code Guidance) подтвердит.
- В D9/Decision Log — снять 🔴, зафиксировать: официальный `dart_mcp` (labs.dart.dev) = 0.5.2 experimental, наблюдать, не пиннить.

### 3.2 P1.2 (workspace + melos + versions.yaml)
- Пин melos: **`^7.8.2`** (не голое 7.8). Валидация плана «`melos --version` = 7.8.x» остаётся валидной.
- 🟡 melos **8.2.1 вышла сегодня**: breaking (versioning build numbers, `exec.command`) не задевает наш скоуп P1, но глобальная активация `dart pub global activate melos` теперь ставит 8.x → в CI и доках активировать ЯВНО `melos 7.8.2` или звать через `dart run melos` из workspace (dev_dependency — предпочтительно: версия из pubspec, без глобального стейта). Апгрейд на 8.x — отдельным решением после P1 (бонус: встроенный `melos test`, `analyze --fatal-infos` по умолчанию).
- Root pubspec — брать шаблон §2.1 Cookbook; `workspace:` глобами (`packages/*`, `contracts/*`) — Dart 3.12 поддерживает.
- Дельты пиннинга против Lockfile: riverpod/flutter_riverpod 3.2.1→**3.3.2**, drift 2.34→**2.34.1**, very_good_analysis 10.2→**10.3.0**, mcp_dart 2.2.0→**2.2.2**. Остальные пины канона (go_router 17.3, freezed 3.2.5, uuid 4.5.3, decimal 3.2.4, drift_postgres 1.3.x, Dart 3.12/Flutter 3.44) — подтверждены без изменений.
- freezed: НЕ поднимать на 4.0.0-dev.3 (prerelease major); freezed_annotation = 3.1.0.

### 3.3 P1.3 (scaffold 16+5)
- Блок пинов §2.4 Cookbook — раздавать по пакетам строго через фильтр §3.1 канона (лишняя зависимость = провал dep_graph_check).
- `axioma_contracts`: zero-Flutter/zero-Drift — из списка только `freezed_annotation`/`freezed`/`decimal` (+meta).

### 3.4 P1.5 (CI-лейны)
- Лейны lint→test(SQLite+PG)→golden→compat мапятся 1:1 на melos-скрипты §2.1 (analyze/format → test:unit/test:sqlite/test:pg → golden:tax → compat). Selective-запуск — `--diff=origin/main...HEAD` + `fetch-depth: 0` (§2.2).
- PG-лейн: тег `pg` + env `AXIOMA_PG_URL`; concurrency 1.
- Если в CI или каноне встречается `sqlcipher_flutter_libs` — 🔴 не использовать (EOL), путь §2.3.
- `api:diff`/`compat` — оставить заглушками `tool/*.dart` (инструмент API-диффа не верифицирован, см. §4).

### 3.5 Риск-заметки по хвосту стека
- `glados` 2 года без релизов, uploader без verified publisher → пин точный `1.1.7`, вписать в тех-радар как кандидат на замену/форк, property-тесты изолировать тегом `property`, чтобы вырезались одним флагом.
- `decimal`, `reactive_forms` — uploader без verified publisher (сам код живой); `expressions` 0.x (9 мес. без релизов) — API нестабилен по SemVer, pin `^0.2.5` держит <0.3.0.
- `sqlite3` 3.4.0 вышла сегодня — свежак; если `dart pub get` в P1.2 даст конфликты с drift 2.34.1, допустим откат на 3.3.x (drift сам тянет совместимый диапазон — конфликтов не ожидается).

## 4. [UNVERIFIED]-остатки

| Что | Почему не проверено | Как проверить позже |
|:---|:---|:---|
| [UNVERIFIED] Минимальный Dart SDK для melos 7.8.2 / 8.2.1 | не запрашивал отдельно (окно) | `dart pub info melos` в P1.2; примеры доков используют `sdk: ^3.9.0` — Dart 3.12 заведомо ок |
| [UNVERIFIED] Инструмент api:diff (кандидат `dart_apitool`) — версия/статус | вне списка заданий | `dart pub info dart_apitool` при наполнении P1.5 |
| [UNVERIFIED] Совместимость custom_lint 0.8.1 с analyzer, который притянет Dart 3.12 toolchain | матрица analyzer↔custom_lint не запрашивалась | `dart pub get` в P1.6 покажет резолв; фолбэк — пин analyzer из решённого графа |
| [UNVERIFIED] Точные даты публикации (pub.dev отдаёт «N days ago» — абсолютные даты вычислены от 2026-07-12 ±1 дн.) | формат pub.dev | `dart pub info <pkg>` даёт точный published-timestamp |
| [UNVERIFIED] riverpod_lint / riverpod_generator версии под riverpod 3.3.2 | вне списка заданий | `dart pub info riverpod_lint` в P1.2, если lints riverpod входят в скоуп |
| [UNVERIFIED] Работа `hooks: user_defines` (sqlite3mc) на всех целевых платформах AiResto (Linux desktop) | нужен живой сборочный тест | спайк в P2 (SP-* по шифрованию), не блокирует P1 |

## Adversarial verify (2026-07-12)

Независимая проверка несущих утверждений другими путями (pub.dev /versions-страницы, releases_linux.json Flutter, иначе сформулированный PPLX-запрос).

| № | Утверждение (кратко) | Вердикт | Источник (независимый) |
|:--|:---|:---|:---|
| 1 | mcp_dart = community-пакет leehack.com; latest stable 2.2.2 (~16 дн.), prerelease 2.3.0-dev.1; пин ^2.2.2, OQ-1 — ложная тревога | ✅ ПОДТВЕРЖДЕНО | pub.dev/packages/mcp_dart/versions (WebFetch 2026-07-12): 2.2.2 stable «16 days ago», 2.3.0-dev.1 «21 days ago», verified publisher leehack.com, 44 версии 0.0.1→2.2.2 |
| 2 | dart_mcp = официальный labs.dart.dev, latest 0.5.2 (~13 дн.), «experimental, likely to evolve quickly» — не пиннить | ✅ ПОДТВЕРЖДЕНО | pub.dev/packages/dart_mcp (WebFetch 2026-07-12): 0.5.2, «13 days ago», verified publisher labs.dart.dev, цитата experimental дословно |
| 3 | «mcp_dart 0.6.1» из прошлого RAG = стейл Perplexity; pub.dev детерминированно 2.2.2/0.5.2 | ✅ ПОДТВЕРЖДЕНО (по существу) | pub.dev /versions обоих пакетов (2026-07-12): 0.6.1 — не latest (старая версия из 0.x-трека, latest = 2.2.2). Независимый PPLX-запрос иной формулировки частично воспроизвёл стейл: mcp_dart дал верно 2.2.2, но dart_mcp снова стейл 0.4.1 против фактических 0.5.2 — паттерн стейл-данных PPLX реален |
| 4 | Flutter 3.44.0 stable 2026-05-18 ⇒ Dart SDK 3.12.0; пин Dart 3.12+/Flutter 3.44 корректен | ✅ ПОДТВЕРЖДЕНО | storage.googleapis.com/flutter_infra_release/releases/releases_linux.json (WebFetch 2026-07-12): 3.44.0 stable release_date 2026-05-18T17:04:36Z, dart_sdk_version 3.12.0. Нюанс: свежайший stable уже 3.44.6 (2026-07-09, Dart 3.12.2) — пину не противоречит |
| 5 | melos latest 7.x = 7.8.2; 8.2.1 вышла 2026-07-12; breaking 8.0.0 = build numbers versioning + exec.command; 8.1.0 melos test; 8.2.0 analyze --fatal-infos default; пин ^7.8.2, глобальную активацию в CI фиксировать версией | ✅ ПОДТВЕРЖДЕНО | pub.dev/packages/melos/versions + /changelog (WebFetch 2026-07-12): 8.2.1 «7 hours ago», 8.0.0 «19 days ago» (breaking: retain+increment build numbers; exec через exec.command), 8.1.0 «9 days ago» (melos test), 8.2.0 «5 days ago» (--fatal-infos default), последний 7.x = 7.8.2 («32 days ago») |

Итог: 5/5 подтверждено, опровержений нет. Единственная поправка-нюанс — по п.4: текущий stable Flutter уже 3.44.6/Dart 3.12.2 (patch-линия), канонный пин «3.12+/3.44» остаётся корректным.
