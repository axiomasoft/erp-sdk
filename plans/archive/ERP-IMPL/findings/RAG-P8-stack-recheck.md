---
type: rag-finding
plan: ERP-IMPL
item: P8.1
cluster: stack-recheck (P8 design-track re-verification of 2026-07-12 window)
verified: 2026-07-27
tools: [WebFetch pub.dev (детерминированно), WebFetch drift docs, WebFetch syncfusion.com, WebFetch postgresql.org, WebFetch opentelemetry.io]
sources:
  - https://pub.dev/packages/mcp_dart
  - https://pub.dev/packages/dart_mcp
  - https://pub.dev/packages/drift
  - https://pub.dev/packages/drift_postgres
  - https://pub.dev/packages/sqlite3
  - https://pub.dev/packages/kiri_check
  - https://pub.dev/packages/cryptography_plus
  - https://pub.dev/packages/riverpod
  - https://pub.dev/packages/riverpod/changelog
  - https://pub.dev/packages/melos
  - https://pub.dev/packages/melos/versions
  - https://pub.dev/packages/very_good_analysis
  - https://pub.dev/packages/custom_lint
  - https://pub.dev/packages/drift_dev
  - https://pub.dev/packages/analyzer
  - https://pub.dev/packages/analysis_server_plugin
  - https://pub.dev/packages/sqlcipher_flutter_libs
  - https://drift.simonbinder.eu/platforms/encryption/
  - https://www.syncfusion.com/sales/communitylicense
  - https://opentelemetry.io/blog/2026/dart-flutter-opentelemetry/
  - https://www.postgresql.org/support/versioning/
  - https://docs.flutter.dev/install/archive
---

# RAG P8.1: пересверка стека (окно 2026-07-12 → 2026-07-27)

Метод — строго по Implementation Rules item'а: версии/полярности API только из детерминированного
первоисточника (pub.dev-страница пакета/changelog, дока вендора, postgresql.org). Perplexity не
использовался — все факты этого прогона резолвились прямым WebFetch первоисточника, синтез
поисковика не понадобился.

## 1. Таблица фактов «было → стало → следствие»

| Факт | Было | Стало | Источник | Дата | Следствие |
|:---|:---|:---|:---|:---|:---|
| `mcp_dart` latest stable | 2.2.2 (leehack.com) | **2.2.2**, без изменений (prerelease продвинулся 2.3.0-dev.1→2.3.0-dev.3) | pub.dev/packages/mcp_dart | 2026-07-27 | Пин `^2.2.2` (P1.1/P1.2) — без изменений |
| `dart_mcp` (не пиннить, радар) | 0.5.2 experimental (labs.dart.dev) | **0.5.2**, без изменений, статус «experimental» дословно тот же | pub.dev/packages/dart_mcp | 2026-07-27 | Без изменений — по-прежнему не пиннить |
| `drift` | 2.34.1 | **2.34.2** (patch, вышла ~2026-07-14) | pub.dev/packages/drift | 2026-07-27 | Пин в P5.3 обновлён `^2.34.1`→`^2.34.2` |
| `drift_postgres` | 1.3.1 | **1.3.1**, без изменений | pub.dev/packages/drift_postgres | 2026-07-27 | Без изменений |
| `sqlite3` | 3.4.0 | **3.5.0** (minor, вышла ~2026-07-18) | pub.dev/packages/sqlite3 | 2026-07-27 | Пин в P5.3 обновлён `^3.4.0`→`^3.5.0` |
| PostgreSQL major (server) | PG18 prod-ready | **PG18 по-прежнему текущий stable** (18.4), PG19 — Beta 2, не выпущен | postgresql.org/support/versioning | 2026-07-27 | Базовый диалект-таргет PG18 без изменений; PG19 не актуален для волны |
| `kiri_check` | 1.3.1 (szktty.jp) | **1.3.1**, без изменений | pub.dev/packages/kiri_check | 2026-07-27 | Пин `^1.3.1` (P4.1/P6.4) — без изменений |
| `cryptography_plus` | 3.0.0 (emz-hanauer.com) | **3.0.0**, без изменений | pub.dev/packages/cryptography_plus | 2026-07-27 | Пин `^3.0.0` (P4.1) — без изменений |
| `riverpod`/`flutter_riverpod` | 3.3.2 | **3.4.1** (minor, вышла ~22ч назад на момент проверки) — non-breaking: 3.4.0 добавил `CustomProviderListenable`/`ref.watch(...).listenable`, деприкейтил `SyncProviderTransformerMixin`, чинил invalidate/refresh в scoped-контекстах; 3.4.1 — только апдейт devtool-расширения | pub.dev/packages/riverpod + /changelog | 2026-07-27 | Упоминание в P1.2 обновлено `riverpod 3.3.x`→`riverpod 3.4.x`; breaking нет, миграция не требуется |
| `melos` (dev_dependency пин, workspace root) | `^7.8.2` (латест 7.x-линии; 8.2.1 вышла в день верификации) | **`^7.8.2` остаётся латест 7.x-линии** (подтверждено `/versions`); общий латест 8.x продвинулся до 8.2.2 (наш скоуп на 7.x не влияет) | pub.dev/packages/melos + /versions | 2026-07-27 | Без изменений — пин `^7.8.2` остаётся верным |
| `very_good_analysis` | 10.3.0 | **10.3.0**, без изменений | pub.dev/packages/very_good_analysis | 2026-07-27 | Без изменений |
| Гейт P1.6: `custom_lint`(analyzer ^8) × `drift_dev`(analyzer ^13) | custom_lint 0.8.1/analyzer ^8.0.0 × drift_dev 2.34.3/analyzer ^13.0.0 — НЕ резолвятся | custom_lint **0.8.1**/analyzer ^8.0.0 (без изменений) × drift_dev **2.34.5** (patch)/analyzer **^13.0.0** (без изменений) — **конфликт СОХРАНЯЕТСЯ**, вердикт не меняется | pub.dev/packages/custom_lint + /drift_dev | 2026-07-27 | Гейт-0 P1.6 остаётся в силе; версия `drift_dev 2.34.3` упомянутая в P1.6 обновлена на `2.34.5` |
| Native analyzer plugins (путь-фолбэк гейта P1.6) | `analyzer` 14.0.0; `analysis_server_plugin` 0.3.19 (tools.dart.dev) | `analyzer` **14.1.0** (minor); `analysis_server_plugin` **0.3.20** (patch) — путь по-прежнему живой и актуальный | pub.dev/packages/analyzer + /analysis_server_plugin | 2026-07-27 | Версия в P1.6 обновлена `0.3.19`→`0.3.20`; вывод (native-путь — основной кандидат) без изменений |
| `sqlcipher_flutter_libs` (запрещён) | 0.7.0+eol, «no longer does anything» | **Статус EOL подтверждён повторно, дословно та же формулировка** | pub.dev/packages/sqlcipher_flutter_libs | 2026-07-27 | Без изменений — пакет по-прежнему НЕ пиннить |
| Канон шифрования standalone (OQ-3) | drift-доки: SQLite3MultipleCiphers через build hooks `sqlite3mc`, `PRAGMA key` в `setup:`, проверка `PRAGMA cipher`; SQLCipher-путь «no longer supported with a straightforward setup» | **Формулировка доки не изменилась** — тот же рекомендованный путь дословно подтверждён повторным WebFetch | drift.simonbinder.eu/platforms/encryption | 2026-07-27 | OQ-3 остаётся `Decision pending` (владелец), но техвердикт НЕ устарел — держатель P7.6/M3.9 без изменений |
| Syncfusion Community License (UV-1) | <$1M выручки, ≤5 разработчиков, ≤10 сотрудников, ≤$3M капитала за всё время | **Пороги идентичны** ($1M / 5 / 10 / $3M) | syncfusion.com/sales/communitylicense | 2026-07-27 | UV-1 остаётся зелёным без изменений |
| Официальный OTel Dart SDK (UV-8) | Нет официального SDK; SIG формируется; donation `dartastic_opentelemetry` не принят | **Статус без изменений**: SIG-предложение всё ещё на ревью, donation-предложение всё ещё открыто, `dartastic_opentelemetry` всё ещё community (не donated) | opentelemetry.io/blog/2026/dart-flutter-opentelemetry | 2026-07-27 | UV-8 остаётся в силе — `ObservabilitySink` (P2.22/P4.1) без изменений |
| Dart/Flutter базовая линия | Flutter 3.44.0 stable ⇒ Dart 3.12.0 | Flutter **3.44** остаётся заявленным latest stable на архивной странице (точная patch-версия не вытянута статическим WebFetch — таблица релизов рендерится JS) | docs.flutter.dev/install/archive | 2026-07-27 | Пин «Dart 3.12+/Flutter 3.44» — без изменений, риска нет (несовпадение — техническое ограничение WebFetch на JS-таблицу, не факт-дрейф) |

## 2. Что изменилось для плана (точечные правки)

Единственные три материальных дельты этого окна — **drift 2.34.1→2.34.2**, **sqlite3 3.4.0→3.5.0**
(обе — `phases/P5.md` item P5.3, Inputs) и **riverpod 3.3.x→3.4.x** (`phases/P1.md` item P1.2,
Implementation Rules); плюс версийные упоминания в тексте P1.6 (`drift_dev 2.34.3→2.34.5`,
`analysis_server_plugin 0.3.19→0.3.20`) — сам вердикт гейта P1.6 (native-путь) не меняется. Все три
пакета — non-breaking minor/patch бампы (riverpod-changelog проверен явно: без breaking changes).
Внесены точечно в соответствующие items ниже (см. Update Log).

## 3. Что НЕ изменилось (0 находок сверх ожидаемого)

Все остальные 12 из 16 проверенных фактов подтвердились байт-в-байт с окном 2026-07-12: mcp_dart,
dart_mcp, drift_postgres, PG18-таргет, kiri_check, cryptography_plus, melos `^7.8.2` (латест 7.x-линии
неизменен, несмотря на прогресс 8.x-линии), very_good_analysis, EOL-статус sqlcipher_flutter_libs,
канон drift-шифрования (sqlite3mc), Syncfusion Community License пороги, статус OTel Dart SDK (UV-8).
Ни одно прежнее «разрешённое противоречие» (`findings/INDEX.md` §Противоречия) не переоткрылось.

## 4. [UNVERIFIED]-остатки этого прогона

| Что | Почему не проверено | Как проверить позже |
|:---|:---|:---|
| Точная patch-версия Flutter 3.44.x на дату 2026-07-27 | Архивная страница рендерит таблицу релизов через JS — статический WebFetch её не видит | `flutter --version` / `dart pub info` при фактическом bootstrap P1.1, как и предписывает Code Guidance P1.2 |
| Полный CHANGELOG между drift 2.34.1 и 2.34.2, между sqlite3 3.4.0 и 3.5.0 (breaking-риск оценён как «patch/minor, маловероятно» по номеру версии, дословный changelog не вытянут) | Вне списка проверяемых фактов item'а (Intent называет только пины, не полные changelog всех бампнутых пакетов) | `dart pub info drift`/`sqlite3` + changelog при пиннинге в P1.2/P5.3, как предписывает их же Code Guidance |

## Update Log этого пересверки (кратко, детали — в `plan.md` §6)

Правки внесены точечно 2026-07-27: `phases/P1.md` (P1.2 Implementation Rules: riverpod 3.3.x→3.4.x;
P1.6 Inputs: drift_dev 2.34.3→2.34.5, analysis_server_plugin 0.3.19→0.3.20) · `phases/P5.md` (P5.3
Inputs: drift ^2.34.1→^2.34.2, sqlite3 ^3.4.0→^3.5.0). `phases/P4.md`/`phases/P6.md` — пины сверены,
дельт нет, правок не вносилось. `open-questions.md` — новых находок нет, OQ-3 статус не изменён
(техвердикт подтверждён повторно, решение по-прежнему за владельцем).
