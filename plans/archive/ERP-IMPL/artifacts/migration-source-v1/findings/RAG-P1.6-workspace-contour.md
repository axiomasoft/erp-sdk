---
type: rag-finding
plan: ERP-IMPL
cluster: custom-lint / pub-workspace
items: [P1.6, P1.11]
verified: 2026-07-28
sources:
  - https://pub.dev/api/packages/custom_lint
  - https://pub.dev/api/packages/melos
  - https://pub.dev/api/packages/melos/versions/7.8.2
  - https://dart.dev/tools/pub/workspaces
  - замер на дереве репо `~/projects/packages/erp-sdk` (2026-07-28, команды ниже)
---

# RAG+замер: второй конфликт ГЕЙТ-0 (cli_util) и жизнеспособность автономного контура линтов

Дополняет `RAG-P1-custom-lint.md` (2026-07-12) и `RAG-P8-stack-recheck.md` (2026-07-27), НЕ
заменяет их. Повод — находка item'а P1.3 (`phases/P1.md` P1.3 Completion Notes): `dart pub get`
всего workspace падает, как только `custom_lint` попадает в dev-deps ЛЮБОГО члена, причём
причина — НЕ канонический analyzer-конфликт D11/D21.

## 1. Вердикты (внешние факты)

| Факт | Вердикт | Источник | Дата |
|:---|:---|:---|:---|
| `custom_lint` последний релиз — **0.8.1** (2025-09-09), новее нет | ✅ verified | pub.dev API `/api/packages/custom_lint` | 2026-07-28 |
| `custom_lint 0.8.1` → `cli_util: ^0.4.2` (плюс `analyzer ^8.0.0`, `analyzer_plugin ^0.13.0`, `custom_lint_core 0.8.1`, `rxdart ^0.28.0`) | ✅ verified | там же | 2026-07-28 |
| `melos 7.8.2` (2026-06-10, пин канона) → `cli_util: ^0.5.0`, SDK `^3.9.0` | ✅ verified | pub.dev API `/api/packages/melos/versions/7.8.2` | 2026-07-28 |
| `melos` последний релиз — **8.2.2** (2026-07-13), тоже `cli_util: ^0.5.0` ⇒ **апгрейд melos конфликт НЕ лечит** | ✅ verified | pub.dev API `/api/packages/melos` | 2026-07-28 |
| ⛔ **Конфликт (б):** `^0.4.2` и `^0.5.0` не пересекаются ⇒ `custom_lint` и `melos` не живут в одном pub-резолве. В pub workspace dev-deps ВСЕХ членов резолвятся вместе с корневым pubspec (где `melos` — dev-dep) ⇒ `custom_lint` в любом члене валит корневой `dart pub get` | ✅ verified (ограничения) + замер P1.3 | pub.dev API + `phases/P1.md` P1.3 | 2026-07-28 |
| dart.dev/pub/workspaces: «стрей»-pubspec ломает резолв, только если лежит **между корнем и членом** workspace («If any directory between the workspace root and a workspace package contains a 'stray' `pubspec.yaml` … `pub get` will report an error»); про пакет-сосед члена дока молчит | ✅ verified (цитата) / пробел доки закрыт замером §2 | dart.dev/tools/pub/workspaces | 2026-07-28 |
| Локальный тулчейн: Dart **3.12.2**, Flutter **3.35.7** с бандлированным **Dart 3.9.2** (канон требует Flutter 3.44) | ✅ замер | `dart --version`, `flutter --version` | 2026-07-28 |

## 2. Замеры на дереве репо (2026-07-28, воспроизводимо)

**З-1. Не-член внутри дерева workspace резолвится автономно.**

```bash
mkdir -p tools/_probe_ws                      # pubspec БЕЗ resolution: workspace, analyzer ^14.0.0
dart pub get --directory=tools/_probe_ws
# → Changed 18 dependencies in `tools/_probe_ws`!  (analyzer 14.1.0, _fe_analyzer_shared 105.0.0)
```

Вывод: пакет с `analyzer ^14` живёт в дереве репо со своим `pubspec.lock`, не участвуя в
резолве монорепо.

**З-2. Корневой `dart pub get` зелёный ПРИ наличии такого «стрея»-соседа.**

```bash
# временно: workspace = packages/* + contracts/* + tools/_probe_member (член, resolution: workspace),
# при этом рядом лежит НЕ-член tools/_probe_ws (analyzer ^14)
dart pub get      # → Changed 84 dependencies!  (без ошибок про стрей)
```

Вывод: сосед-не-член в `tools/` корневой резолв не ломает (условие доки — стрей на ПУТИ к
члену; у `tools/` собственного `pubspec.yaml` нет). Обе временные правки откачены,
`git status` по `pubspec.yaml`/`pubspec.lock`/`tools/` — чисто.

**З-3. Текущее состояние корня (унаследовано от P1.2/P1.3/P1.5):** `workspace:` перечисляет
`tools/axioma_lints`, `tools/dep_graph_check`, `examples/example_plugin`, `examples/playground_app`
— ни одного из четырёх каталогов физически нет ⇒ корневой `dart pub get` красный, а с ним
`melos bootstrap`, `melos run analyze` и все CI-джобы (подтверждено P1.5 Completion Notes).

## 3. Что из этого следует для ГЕЙТ-0

1. **Конфликтов два, вердикт один.** (а) `custom_lint 0.8.1`(analyzer ^8) × `drift_dev 2.34.5`
   (analyzer ^13) — D11/D21; (б) `custom_lint 0.8.1`(cli_util ^0.4.2) × `melos 7.8.2`
   (cli_util ^0.5.0) — эта выжимка. Оба живут в ОДНОМ workspace-lockfile.
2. **Автономный контур обязателен в любом исходе** (BP-P1-lints §0 требовал этого до находки (б);
   замеры З-1/З-2 доказывают, что он физически возможен внутри дерева репо). Как только
   `tools/axioma_lints`/`tools/axioma_lints_fixtures` не члены workspace, конфликт (б) из
   корневого резолва исчезает структурно — он остаётся только внутри автономного контура, где
   `melos` отсутствует.
3. **Классический путь не даёт workspace-wide enforcement** даже при живом автономном контуре:
   чтобы плагин работал у потребителей (`packages/axioma_data` и др.), `custom_lint` обязан быть
   их dev-dep — а это ровно то, что валит корневой резолв по (б), а после IT-3 (появление
   `drift_dev`) ещё и по (а). Реальный enforcement на всей волне даёт только native-путь
   (`analysis_server_plugin`, объявление в `analysis_options.yaml`, вне pubspec).
4. **Запрещённые обходы (подтверждаются этой выжимкой):** понижение `melos` — не помогает
   (8.x тоже `cli_util ^0.5.0`, а вниз от 7.8 уходит канон-пин D-стека); `dependency_overrides`
   на `cli_util`/`analyzer` — запрещены `RAG-P1-custom-lint.md §2.7.4`; понижение `drift_dev`
   ради custom_lint — запрещено там же §2.0.
5. **Флаттер-граница:** член workspace с зависимостью от Flutter SDK потребует `flutter pub get`
   бандлированным Dart 3.9.2 < корневого `sdk: ^3.12.0` ⇒ локально корень станет красным.
   Значит `examples/playground_app` на IT-0 заводится чистым Dart-скелетом, Flutter-изация — при
   подходе UI-фазы (носитель — OQ-9).

## 4. [UNVERIFIED]-остатки

| Что не проверено | Как проверить |
|:---|:---|
| Работает ли native-плагин в **CLI** `dart analyze` (а не только в analysis server IDE) — от этого зависит CI-гейт и «канарейка» M-2 | эмпирически в P1.6: фикстура-нарушение + `dart analyze` в CI-режиме; при провале — вердикт исхода (3), а не «обход» |
| Точный синтаксис `plugins:`-секции и включения диагностик native-плагина | `RAG-P1-custom-lint.md §4` (та же строка); dart.dev/tools/analyzer-plugins целиком |
| Наследуется ли top-level `plugins:` через `include:` в дочерние `analysis_options.yaml` | в этом репо вопрос не возникает: у пакетов собственных `analysis_options.yaml` НЕТ (замер 2026-07-28), анализатор поднимается по дереву к корневому файлу |
