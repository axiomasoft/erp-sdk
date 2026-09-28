---
verified: 2026-09-28
method: pub.dev API + official vendor documentation + isolated native pub solver
item: P8.1
attempt: 2
historical_report: RAG-P8-stack-recheck.md
---

# P8.1 — повторная пересверка стека, 2026-09-28

Пересверка выполнена после отдельного admission D75: attempt 2, run
`9d94e650f53589ee70e78e55274cb0bd25da988ac2fb19faa0188917a455be8a`.
Маршрут provider-thread-state `gpt-6-sol/high`; N1 исправлен, штатный finish
`gpt-6-astra/high` и независимый audit `gpt-6-astra/xhigh` дали новый GREEN
`72fc8ca30472319b9712cf6d4765cf86fb81c86884754f7ec38111615b3e6389`.
Исторический отчёт 2026-07-27 и первоначальное закрытие P8 сохраняются.

Тридцать опубликованных исторических версий существуют. Проверены исходные
пины P1.2/P1.6/P4.1/P5.3/P6.4 и их findings, включая базовые 22 пакета P1.
«Было» — минимальный/точный пин в исторических findings, «стало» — latest
pub.dev на дату проверки и фактический root lock. Это разные значения:
наличие latest не разрешает менять продукт и не является acceptance API.
Сырые ответы, HTTP-результаты, время и SHA-256 —
`../artifacts/P8.1-repeat-2026-09-28/sources/manifest.json`;
package-summary.json хранит и pinned, и latest pubspec/SDK/dependencies.

| факт | было | стало | источник | дата | следствие |
|:--|:--|:--|:--|:--|:--|
| `mcp_dart` | `2.2.2` | latest `2.4.2`; root `не в root lock`; SDK `^3.4.0` | [pub.dev API](https://pub.dev/api/packages/mcp_dart) | 2026-09-28 | Minor входит в ^2.2.2; это upstream freshness, не разрешение менять продукт. |
| `dart_mcp` | `0.5.2` | latest `0.5.2`; root `не в root lock`; SDK `^3.7.0` | [pub.dev API](https://pub.dev/api/packages/dart_mcp) | 2026-09-28 | Experimental alternative D10; не заменять mcp_dart. |
| `drift` | `2.34.2` | latest `2.35.0`; root `2.34.4`; SDK `>=3.10.0 <4.0.0` | [pub.dev API](https://pub.dev/api/packages/drift) | 2026-09-28 | Пин существует; та же major-линия. Сохранить нижнюю границу; latest не доказывает совместимость всего workspace. |
| `drift_dev` | `2.34.5` | latest `2.35.0`; root `не в root lock`; SDK `>=3.10.0 <4.0.0` | [pub.dev API](https://pub.dev/api/packages/drift_dev) | 2026-09-28 | Диапазон analyzer >=13 <15 пересекается с Freezed 4; не пересекается с axioma_cli analyzer 12.1.0: D76. |
| `drift_postgres` | `1.3.1` | latest `1.3.1`; root `1.3.1`; SDK `>=3.0.0 <4.0.0` | [pub.dev API](https://pub.dev/api/packages/drift_postgres) | 2026-09-28 | ^drift 2.0.0 и ^postgres 3.0.0 допускают текущие minors; SQL/PG-паритет отдельно, не доказывается resolver. |
| `sqlite3` | `3.5.0` | latest `3.6.0`; root `3.6.0`; SDK `>=3.10.0 <4.0.0` | [pub.dev API](https://pub.dev/api/packages/sqlite3) | 2026-09-28 | 3.6.0 входит в ^3.5.0, уже root-resolved; hooks encryption доступны, binary acceptance не выполнена. |
| `postgres` | `3.5.12` | latest `3.5.17`; root `3.5.17`; SDK `^3.9.0` | [pub.dev API](https://pub.dev/api/packages/postgres) | 2026-09-28 | Patch входит в ^3.5.12, root lock уже 3.5.17; серверная версия — отдельный факт. |
| `kiri_check` | `1.3.1` | latest `1.3.1`; root `1.3.1`; SDK `^3.4.0` | [pub.dev API](https://pub.dev/api/packages/kiri_check) | 2026-09-28 | Пин существует; та же major-линия. Сохранить нижнюю границу; root уже разрешает patch. |
| `cryptography_plus` | `3.0.0` | latest `3.0.0`; root `3.0.0`; SDK `^3.5.0` | [pub.dev API](https://pub.dev/api/packages/cryptography_plus) | 2026-09-28 | Пин существует; та же major-линия. Сохранить нижнюю границу; root уже разрешает patch. |
| `riverpod` | `3.4.1` | latest `3.4.3`; root `3.4.3`; SDK `^3.12.0` | [pub.dev API](https://pub.dev/api/packages/riverpod) | 2026-09-28 | Patch входит в ^3.4.1, root lock уже 3.4.3; менять нижний bound не нужно. |
| `flutter_riverpod` | `3.4.1` | latest `3.4.3`; root `не в root lock`; SDK `^3.12.0` | [pub.dev API](https://pub.dev/api/packages/flutter_riverpod) | 2026-09-28 | Patch входит в ^3.4.1; Flutter API/build совместимость отдельно. |
| `melos` | `7.8.2` | latest `8.9.0`; root `7.8.2`; SDK `^3.9.0` | [pub.dev API](https://pub.dev/api/packages/melos) | 2026-09-28 | Major 8.x вне ^7.8.2; сохранить 7.8.2, конфликт cli_util не лечится апгрейдом. |
| `very_good_analysis` | `10.3.0` | latest `11.0.0`; root `10.3.0`; SDK `^3.13.0` | [pub.dev API](https://pub.dev/api/packages/very_good_analysis) | 2026-09-28 | Major 11 вне ^10.3.0; массовый апгрейд без проверки правил не разрешён. |
| `analyzer` | `14.1.0` | latest `14.4.0`; root `12.1.0`; SDK `^3.11.0` | [pub.dev API](https://pub.dev/api/packages/analyzer) | 2026-09-28 | Root lock 12.1.0 и точный axioma_cli 12.1.0; автономные axioma_lints объявляют 14.4.0. Не объединять графы. |
| `analysis_server_plugin` | `0.3.20` | latest `0.3.23`; root `не в root lock`; SDK `^3.9.0` | [pub.dev API](https://pub.dev/api/packages/analysis_server_plugin) | 2026-09-28 | Latest 0.3.23 требует точный analyzer 14.4.0; текущий автономный lint-контур уже на этой паре. |
| `custom_lint` | `0.8.1` | latest `0.8.1`; root `не в root lock`; SDK `>=3.0.0 <4.0.0` | [pub.dev API](https://pub.dev/api/packages/custom_lint) | 2026-09-28 | Latest прежний; analyzer ^8 и cli_util ^0.4.2 несовместимы с generator/melos графом. |
| `custom_lint_builder` | `0.8.1` | latest `0.8.1`; root `не в root lock`; SDK `>=3.0.0 <4.0.0` | [pub.dev API](https://pub.dev/api/packages/custom_lint_builder) | 2026-09-28 | Latest прежний; analyzer ^8. Native fallback сохраняется. |
| `go_router` | `17.3.0` | latest `18.0.1`; root `не в root lock`; SDK `^3.12.0` | [pub.dev API](https://pub.dev/api/packages/go_router) | 2026-09-28 | Major 18 вне ^17.3.0; не менять закрытый app-shell контракт. |
| `freezed` | `3.2.5` | latest `4.0.2`; root `3.2.6-dev.1`; SDK `>=3.13.0 <4.0.0` | [pub.dev API](https://pub.dev/api/packages/freezed) | 2026-09-28 | Major 4 требует Dart >=3.13 и analyzer >=14; D39 уже требует ^4.0.2, но текущий axioma_contracts объявляет ^3.2.5: D76. |
| `freezed_annotation` | `3.1.0` | latest `3.1.0`; root `3.1.0`; SDK `>=3.0.0 <4.0.0` | [pub.dev API](https://pub.dev/api/packages/freezed_annotation) | 2026-09-28 | Пин существует; та же major-линия. Сохранить нижнюю границу; root уже разрешает patch. |
| `uuid` | `4.5.3` | latest `4.6.0`; root `4.6.0`; SDK `>=3.0.0 <4.0.0` | [pub.dev API](https://pub.dev/api/packages/uuid) | 2026-09-28 | Пин существует; та же major-линия. Сохранить нижнюю границу; root уже разрешает patch. |
| `decimal` | `3.2.4` | latest `3.2.6`; root `3.2.6`; SDK `>=3.3.0 <4.0.0` | [pub.dev API](https://pub.dev/api/packages/decimal) | 2026-09-28 | Пин существует; та же major-линия. Сохранить нижнюю границу; root уже разрешает patch. |
| `reactive_forms` | `18.2.2` | latest `18.2.2`; root `18.2.2`; SDK `^3.7.0` | [pub.dev API](https://pub.dev/api/packages/reactive_forms) | 2026-09-28 | Пин существует; та же major-линия. Сохранить нижнюю границу; root уже разрешает patch. |
| `expressions` | `0.2.5+3` | latest `0.2.5+3`; root `0.2.5+3`; SDK `>=3.0.0 <4.0.0` | [pub.dev API](https://pub.dev/api/packages/expressions) | 2026-09-28 | Пин существует; та же major-линия. Сохранить нижнюю границу; root уже разрешает patch. |
| `cryptography` | `2.9.0` | latest `2.9.0`; root `не в root lock`; SDK `>=3.3.0 <4.0.0` | [pub.dev API](https://pub.dev/api/packages/cryptography) | 2026-09-28 | Пин существует; та же major-линия. Сохранить нижнюю границу; latest не доказывает совместимость всего workspace. |
| `sqlcipher_flutter_libs` | `0.7.0+eol` | latest `0.7.0+eol`; root `не в root lock`; SDK `>=3.10.0 <4.0.0` | [pub.dev API](https://pub.dev/api/packages/sqlcipher_flutter_libs) | 2026-09-28 | EOL: не добавлять; encrypted standalone требует sqlite3mc hooks и ключ до открытия. |
| `sqlite3_flutter_libs` | `0.6.0+eol` | latest `0.6.0+eol`; root `не в root lock`; SDK `>=3.10.0 <4.0.0` | [pub.dev API](https://pub.dev/api/packages/sqlite3_flutter_libs) | 2026-09-28 | EOL: build hooks sqlite3 3.x; не возвращать legacy native plugin. |
| `glados` | `1.1.7` | latest `1.1.7`; root `не в root lock`; SDK `>=2.12.0 <3.0.0` | [pub.dev API](https://pub.dev/api/packages/glados) | 2026-09-28 | Точный исторический 1.1.7 существует; P4 property tests используют kiri_check. |
| `benchmark_harness` | `2.4.0` | latest `2.4.0`; root `не в root lock`; SDK `^3.10.0` | [pub.dev API](https://pub.dev/api/packages/benchmark_harness) | 2026-09-28 | Пин существует; та же major-линия. Сохранить нижнюю границу; latest не доказывает совместимость всего workspace. |
| `cli_util` | `0.5.0` | latest `0.6.0`; root `0.5.2`; SDK `^3.7.0` | [pub.dev API](https://pub.dev/api/packages/cli_util) | 2026-09-28 | Пин существует; та же major-линия. Сохранить нижнюю границу; latest не доказывает совместимость всего workspace. |

| факт | было | стало | источник | дата | следствие |
|:--|:--|:--|:--|:--|:--|
| Syncfusion eligibility | revenue < $1M; developers ≤5; employees ≤10; outside capital ever ≤$3M | Пороги сохранены; gross annual revenue, не profit; capital проверяется за всю историю | [Community FAQ](https://www.syncfusion.com/products/communitylicense), [sales](https://www.syncfusion.com/sales/communitylicense) | 2026-09-28 | Условия подтверждены; eligibility конкретного владельца/клиента не принималась. Для open-source нужна регистрация через vendor; SDK-distribution требует отдельной проверки IP/redistribution. Flutter обозначен add-on. |
| OQ-3 standalone encryption | sqlcipher_flutter_libs EOL; SQLite3MultipleCiphers | Официальный путь: sqlite3 3.x hooks source sqlite3mc; NativeDatabase setup устанавливает PRAGMA key до запросов; проверка PRAGMA cipher | [drift encryption](https://drift.simonbinder.eu/platforms/encryption/), [EOL package](https://pub.dev/packages/sqlcipher_flutter_libs) | 2026-09-28 | Вердикт технологии подтверждён; ключевая политика, rollout/migration и бинарная внешняя приёмка остаются OQ-3. PRAGMA key на уже plaintext-файле не выполняет миграцию. |
| UV-8 official OTel Dart SDK | Официального SDK нет; SIG proposal under review | В официальной таблице SDK Dart отсутствует; SIG bootstrap PR merged 2026-09-04; donation #2718 и onboarding #3674 всё ещё open | [official languages](https://opentelemetry.io/docs/languages/), [SIG PR](https://github.com/open-telemetry/community/pull/3517), [donation](https://github.com/open-telemetry/community/issues/2718), [onboarding](https://github.com/open-telemetry/community/issues/3674) | 2026-09-28 | Исправлена свежесть статуса SIG. Вывод: наличие SIG не доказывает delivered official SDK. ObservabilitySink/no-op и отсутствие новой OTel-зависимости сохраняются. |
| native analyzer plugins | Начиная с Dart 3.10; IDE + CLI | Официальная документация подтверждает plugins top-level и dart analyze/flutter analyze; API analysis_server_plugin | [Dart analyzer plugins](https://dart.dev/tools/analyzer-plugins) | 2026-09-28 | Native-путь P1.6 остаётся; факт поддерживаемой платформы не заменяет реальные fixture diagnostics, историческая приёмка P1.6 не переписывается. |
| Dart SDK | ^3.13.0 по D39; standalone 3.13.4 | Latest stable 3.13.4 от 2026-09-15; локальный /usr/bin/dart 3.13.4 | [Dart release VERSION](https://storage.googleapis.com/dart-archive/channels/stable/release/latest/VERSION), native dart --version | 2026-09-28 | ^3.13.0 допускает текущий SDK. Корень и CI не изменены. |
| Flutter stable / local | D39/CI 3.47.0; default local старый | Official docs отражают 3.47; manual install предлагает 3.47.3; default flutter локально 3.35.7/Dart 3.9.2 | [release notes](https://docs.flutter.dev/release/release-notes), [manual install](https://docs.flutter.dev/install/manual), native flutter --version | 2026-09-28 | Проверить не удалось — точную bundled Dart версию latest Linux stable: официальный release JSON вернул HTTP 404, archive таблица динамическая. D39 3.47.0 не повышается; build acceptance не заявлена. |
| PostgreSQL server | CI lane PostgreSQL 17 | Official supported minors 17.11 и 18.6; 19 пока beta4 | [PostgreSQL versioning](https://www.postgresql.org/support/versioning/) | 2026-09-28 | Поддержка 17 подтверждена; latest major не повод менять CI lane. Dart postgres package — отдельная строка выше. |

## Resolver evidence и границы выводов

Полные root/path/workspace декларации скопированы в plan-owned scratch
`artifacts/P8.1-repeat-2026-09-28/probes/`. Продуктовые pubspec/lockfile не тронуты.
Текущие latest выбраны из сохранённого pub.dev API, никаких overrides.
Нативный `dart pub get --dry-run` дал:

| проба текущего workspace | exit | наблюдение |
|:--|:--|:--|
| baseline без probe-зависимостей | 69 | Проверить не удалось — standalone Dart не обнаруживает совместимый Flutter SDK для flutter_test. Старый default Flutter 3.35.7 несовместим с текущим analyzer по meta. |
| custom_lint ^0.8.1 | 1 | custom_lint требует cli_util ^0.4.2, melos 7.8.2 требует ^0.5.0; пересечение пустое. |
| drift_dev ^2.35.0 | 1 | Требует analyzer >=13 <15; axioma_cli точно требует analyzer 12.1.0. |
| оба | 1 | cli_util-конфликт; full graph недопустим. |

Чтобы отделить dependency-конфликты от отсутствующего локального Flutter,
выполнены четыре самостоятельных чистых Dart solver-пробы с точными пакетами:
`isolated-results.json` и полные `isolated-*.log`.
`drift_dev 2.35.0` отдельно — exit 0; custom_lint 0.8.1 + melos 7.8.2 — exit 1;
custom_lint 0.8.1 + drift_dev 2.35.0 — exit 1 по analyzer ^8 vs >=13;
drift_dev 2.35.0 + analyzer 12.1.0 — exit 1. Это подтверждает два исторических
конфликта и новый точный blocker, не доказывает GREEN всего ERP workspace.
Скачанный Flutter 3.47.0 source-only архив не имеет native-generated SDK version
carrier и не использовался как успешная SDK-проба; metadata не подделывалась.

D76 proposed фиксирует несовместимость generator vs axioma_cli, декларацию
Freezed ^3.2.5 против принятого D39 ^4.0.2 и ограничение локальной Flutter-пробы.
Remedy требует отдельного разрешения на продуктовый/toolchain scope.
Пересверка P8.1 завершена как документационная проверка фактов, не как повтор
приёмки линтов, продукта, hardware или платформ.

## Изменение плановых носителей

Проверенные historical нижние bounds остаются существующими версиями; minors
mcp_dart/drift/sqlite3/postgres/riverpod/uuid/decimal входят в их caret-диапазоны.
Поднимать нижние bounds до latest без API/solver acceptance не требуется.
Majors melos 8, very_good_analysis 11, go_router 18 и Freezed 4 не вводятся
автоматически. Уже принятое исключение Freezed 4 по D39 отражено отдельно в D76
как расхождение реальной декларации с решением, без исправления продукта.
Числовые contracts исторически закрытых P1.2/P1.6/P4.1/P5.3/P6.4 остаются
неизменны; текущая фактура записана настоящим отчётом, INDEX, Update Log
`brief/01-refinements.md`, execution-sheet и generated open-questions по D76.
Так сохраняются исторические spec digests и текущий audited design fingerprint.

Dry bundle P8.1 PASS; raw plan-lint содержит ровно пять принятых D72 missing-label
диагностик, новых ошибок нет. Валидация и source/log hashes:
`../artifacts/P8.1-repeat-2026-09-28/validation.json`.
