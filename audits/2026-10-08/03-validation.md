# Проверки, воспроизведение и границы доказательств

## 1. Окружение

| Параметр | Фактическое состояние |
|:--|:--|
| Дата | 2026-10-08; времена запусков в metadata — UTC |
| HEAD | `c554ffc72494da3a49b6a0c4f0d3eddc96f92ed9` |
| Standalone Dart | 3.13.5 stable, Linux x64 |
| Закреплённый Flutter | 3.47.3 по проекту; `/home/vostrikov/.cache/erp-sdk/flutter-3.47.3/bin/flutter` отсутствует |
| Системный Flutter | Сохранённая локальная версия 3.35.7 / Dart 3.9.2; не соответствует требуемому workspace toolchain |
| Workspace config | Уже существующий `.dart_tool/package_config.json`; отсутствуют roots `flutter`, `flutter_localizations`, `flutter_test`, `sky_engine` |
| Native test runner | Уже разрешённый `test-1.31.1/bin/test.dart`, прямой запуск через `dart --packages=…` |
| PostgreSQL | Реально запущен **17.10**, image `postgres:17-alpine`, отдельный временный fixture на `127.0.0.1:55452` |
| Analyzer graphs | CLI/workspace 13.3.0, отдельный native lint plugin 14.4.0 |
| API extractor | Установленный dart_apitool 0.23.2; запуск остановился на Flutter dependency resolution |

Фактическая OS, missing roots, image ID и версия сервера сохранены в [environment.json](https://github.com/axiomasoft/erp-sdk/blob/c739fba5278cf709e0fa90efafd5becd76ffdb87/audits/2026-10-08/evidence/environment.json). Native suites использовали только тестовые fixtures: они создают свои БД/roles и очищают их. Production БД не использовалась. После проверки контейнер остановлен: [postgres-stop.json](https://github.com/axiomasoft/erp-sdk/blob/c739fba5278cf709e0fa90efafd5becd76ffdb87/audits/2026-10-08/evidence/postgres-stop.json). Попытка удаления была отклонена до исполнения hook-ом `security.safe-dirs`: [cleanup-status.json](https://github.com/axiomasoft/erp-sdk/blob/c739fba5278cf709e0fa90efafd5becd76ffdb87/audits/2026-10-08/evidence/cleanup-status.json).

Обычный `dart test` из core завершился exit 65 из-за Flutter SDK dependency: [core-tests.log](https://github.com/axiomasoft/erp-sdk/blob/c739fba5278cf709e0fa90efafd5becd76ffdb87/audits/2026-10-08/evidence/core-tests.log). Поэтому для native suites использован существующий resolved runner. Это позволяет проверять их поведение без изменения root dependencies, но **не эквивалентно locked resolve и полному CI на закреплённом Flutter**.

## 2. Статические проверки

| Проверка | Результат | Evidence |
|:--|:--|:--|
| Canonical package dependencies | PASS, 16 core + 5 contracts | [deps-check.log](https://github.com/axiomasoft/erp-sdk/blob/c739fba5278cf709e0fa90efafd5becd76ffdb87/audits/2026-10-08/evidence/deps-check.log) |
| AST import/export graph | 52 ребра, 0 циклов; parse diagnostics отсутствуют | [imports-ast.json](https://github.com/axiomasoft/erp-sdk/blob/c739fba5278cf709e0fa90efafd5becd76ffdb87/audits/2026-10-08/evidence/imports-ast.json), [architecture-signals.json](https://github.com/axiomasoft/erp-sdk/blob/c739fba5278cf709e0fa90efafd5becd76ffdb87/audits/2026-10-08/evidence/architecture-signals.json) |
| Analyze core | PASS, `--fatal-infos` | [analyze.log](https://github.com/axiomasoft/erp-sdk/blob/c739fba5278cf709e0fa90efafd5becd76ffdb87/audits/2026-10-08/evidence/analyze.log) |
| Analyze ещё 18 native SDK packages | Все PASS, `--fatal-infos` | [static-suite.json](https://github.com/axiomasoft/erp-sdk/blob/c739fba5278cf709e0fa90efafd5becd76ffdb87/audits/2026-10-08/evidence/static-suite.json), отдельные `analyze-*.log` |
| Format SDK + tool + dep_graph_check | PASS, 434 файла, 0 изменений | [format-tracked-scope.log](https://github.com/axiomasoft/erp-sdk/blob/c739fba5278cf709e0fa90efafd5becd76ffdb87/audits/2026-10-08/evidence/format-tracked-scope.log) |
| Native lint tests и canary | 6 PASS | [lint-suite.log](https://github.com/axiomasoft/erp-sdk/blob/c739fba5278cf709e0fa90efafd5becd76ffdb87/audits/2026-10-08/evidence/lint-suite.log) |
| Export-aware lint probe | Подтверждён пропуск экспортируемой declaration | [lint-export-probe.log](https://github.com/axiomasoft/erp-sdk/blob/c739fba5278cf709e0fa90efafd5becd76ffdb87/audits/2026-10-08/evidence/lint-export-probe.log) |

AST scanner учитывает primary URI настоящих `ImportDirective`/`ExportDirective`, исключает suffix-generated files. Он не делает semantic resolution и не разворачивает conditional alternatives. `pubspec`-граф дополнительно проверяет существующий dependency gate. Текстовый шаблон CLI не считается исполняемым import.

Первый широкий format-check включил ignored `packages/agentools_bridge` и показал 19 отличий: [format.log](https://github.com/axiomasoft/erp-sdk/blob/c739fba5278cf709e0fa90efafd5becd76ffdb87/audits/2026-10-08/evidence/format.log). Использовался `--output=none`, поэтому файлы не менялись. Повторный scope ограничен tracked SDK. Ошибки локального ignored bridge не перенесены в реестр замечаний SDK.

## 3. Существующие тесты

Сводка сформирована из итоговых строк логов: [validation-summary.json](https://github.com/axiomasoft/erp-sdk/blob/c739fba5278cf709e0fa90efafd5becd76ffdb87/audits/2026-10-08/evidence/validation-summary.json). Основные suites дают **772 успешных выполнения**, **1 failure**, **3 skip**. Дополнительные golden/subset прогоны и аудиторские probes в это число не входят. Это не процент покрытия и не число доказанных требований.

| SDK package | PASS | SKIP | FAIL | Примечание |
|:--|--:|--:|--:|:--|
| axioma_contracts | 14 | 0 | 0 | Native |
| axioma_module_api | 5 | 0 | 0 | Native |
| axioma_dev_runtime | 11 | 0 | 0 | Native |
| axioma_dev_sdk | 3 | 0 | 0 | Native |
| axioma_cli | 8 | 0 | 1 | API extraction: отсутствует Flutter SDK |
| axioma_utils | 39 | 0 | 0 | Native |
| axioma_events | 22 | 0 | 0 | Native |
| axioma_core | 27 | 0 | 0 | Отдельный direct-run |
| axioma_data | 155 | 1 | 0 | SQLite/PG, property; Cipher skip |
| axioma_authz | 65 | 0 | 0 | Включая реальные DB checks |
| axioma_tax | 147 | 0 | 0 | Полный native suite; default golden SQLite |
| axioma_finance | 18 | 0 | 0 | Включая tagged FX test, пропущенный текущим CI scope |
| axioma_regcontent | 96 | 0 | 0 | Verification/apply/rollback и negative cases |
| axioma_sync | 12 | 0 | 0 | Native |
| axioma_plugins | 17 | 0 | 0 | Native |
| axioma_mcp | 17 | 0 | 0 | Native |
| axioma_assistant | 24 | 0 | 0 | Native |
| axioma_fiscal | 57 | 2 | 0 | Два vendor native smoke без device I/O skipped |
| axioma_receipt | 11 | 0 | 0 | Native |
| **SDK subtotal** | **748** | **3** | **1** | 19 packages; 18 полностью PASS, CLI частично |

UI и router, а также Flutter playground не исполнялись. Static analyze native router source в отдельности не заменяет Flutter package suite; package-level PASS для него не заявляется.

| Дополнительный основной suite | PASS | Evidence |
|:--|--:|:--|
| tools/dep_graph_check | 8 | [suite-dep_graph_check.log](https://github.com/axiomasoft/erp-sdk/blob/c739fba5278cf709e0fa90efafd5becd76ffdb87/audits/2026-10-08/evidence/suite-dep_graph_check.log) |
| examples/example_plugin | 3 | [suite-example_plugin.log](https://github.com/axiomasoft/erp-sdk/blob/c739fba5278cf709e0fa90efafd5becd76ffdb87/audits/2026-10-08/evidence/suite-example_plugin.log) |
| tools/axioma_lints | 6 | [lint-suite.log](https://github.com/axiomasoft/erp-sdk/blob/c739fba5278cf709e0fa90efafd5becd76ffdb87/audits/2026-10-08/evidence/lint-suite.log) |
| tools/perf | 7 | [perf-harness-tests.log](https://github.com/axiomasoft/erp-sdk/blob/c739fba5278cf709e0fa90efafd5becd76ffdb87/audits/2026-10-08/evidence/perf-harness-tests.log) |
| **Subtotal** | **24** | 748 + 24 = 772 |

Пакетные commands, working directory, начало, длительность и реальные exit codes находятся в [native-suite.json](https://github.com/axiomasoft/erp-sdk/blob/c739fba5278cf709e0fa90efafd5becd76ffdb87/audits/2026-10-08/evidence/native-suite.json) и соседних `suite-*.json`. Выбор выполнялся по всем default tests выбранного пакета, `--concurrency 1`, без исключения sqlite/postgres/property/golden tags. Core запускался отдельно без принудительного изменения его стандартной concurrency.

Самостоятельный API extractor воспроизвёл ту же причину CLI failure: [api-extractor.log](https://github.com/axiomasoft/erp-sdk/blob/c739fba5278cf709e0fa90efafd5becd76ffdb87/audits/2026-10-08/evidence/api-extractor.log). В нём явно указана невозможность разрешить `flutter_test from sdk`. [api-diagnostic.log](https://github.com/axiomasoft/erp-sdk/blob/c739fba5278cf709e0fa90efafd5becd76ffdb87/audits/2026-10-08/evidence/api-diagnostic.log) подтверждает стадию failure. Это не доказательство API incompatibility, stale baseline или поломки удалённого GitHub CI.

## 4. Дополнительные DB и golden проверки

| Проверка | Результат | Что именно подтверждено |
|:--|:--|:--|
| Isolated SQLite property subset | 3 PASS | В том числе 500 sequences; повтор части data suite |
| Tax golden SQLite | 14 PASS | Dev-seed check + 13 сохранённых сценариев |
| Tax golden PostgreSQL 17.10 | 14 PASS | Те же сценарии на фактическом PG17 |
| `cmp` сохранённых golden JSON | Exit 0 | Побайтовая идентичность результатов двух диалектов |
| Perf harness correctness | 7 PASS | Seed, exact amounts, FK, index gate, watermarks, rollback, rollup parity |

Логи: [data-sqlite-tests.log](https://github.com/axiomasoft/erp-sdk/blob/c739fba5278cf709e0fa90efafd5becd76ffdb87/audits/2026-10-08/evidence/data-sqlite-tests.log), [golden-sqlite.log](https://github.com/axiomasoft/erp-sdk/blob/c739fba5278cf709e0fa90efafd5becd76ffdb87/audits/2026-10-08/evidence/golden-sqlite.log), [golden-postgres.log](https://github.com/axiomasoft/erp-sdk/blob/c739fba5278cf709e0fa90efafd5becd76ffdb87/audits/2026-10-08/evidence/golden-postgres.log), [golden-parity.json](https://github.com/axiomasoft/erp-sdk/blob/c739fba5278cf709e0fa90efafd5becd76ffdb87/audits/2026-10-08/evidence/golden-parity.json). Сравнивались [golden-result-sqlite.json](https://github.com/axiomasoft/erp-sdk/blob/c739fba5278cf709e0fa90efafd5becd76ffdb87/audits/2026-10-08/evidence/golden-result-sqlite.json) и [golden-result-postgres.json](https://github.com/axiomasoft/erp-sdk/blob/c739fba5278cf709e0fa90efafd5becd76ffdb87/audits/2026-10-08/evidence/golden-result-postgres.json), а не metadata команды.

Environment golden запусков: `DIALECT=sqlite` или `postgres`, `AXIOMA_GOLDEN_OUTPUT` указывал на соответствующий `golden-result-*.json`. Для perf tests `PERF_PG_URL` указывал на временный fixture с тестовыми credentials из harness. Полный environment и сторонние секреты не выгружались.

Correctness suite `tools/perf` не является новым измерением NFR. Production load, 16h soak, hardware, restore, cross-machine calibration и SLO не запускались. Старые benchmark receipts не переименованы в результаты текущего аудита.

## 5. Воспроизводимые архитектурные дефекты

Исходник: [architecture_probes_test.dart](https://github.com/axiomasoft/erp-sdk/blob/c739fba5278cf709e0fa90efafd5becd76ffdb87/audits/2026-10-08/evidence/architecture_probes_test.dart). Лог: [architecture-probes.log](https://github.com/axiomasoft/erp-sdk/blob/c739fba5278cf709e0fa90efafd5becd76ffdb87/audits/2026-10-08/evidence/architecture-probes.log). Все **9 probes PASS**: они намеренно фиксируют текущее неправильное поведение. Для regression tests исправлений ожидания нужно инвертировать; переносить нынешний PASS как целевую гарантию нельзя.

| ID | Контролируемый сценарий | Наблюдаемый результат |
|:--|:--|:--|
| AUD-01 | Audit sink падает после эффекта; тот же idempotency key повторён | Два handler effects |
| AUD-02 | Один ключ с payload 10, затем 99 | Второй ответ содержит прежние 10 без conflict |
| AUD-03a | StateError в context builder после успешных стадий | Ни одна предыдущая стадия не остановлена |
| AUD-03b | StateError внутри startup stage | Ранее завершённые стадии не остановлены |
| AUD-04a | Task удерживается Completer во время stop | stop завершается раньше task |
| AUD-04b | Первый periodic execution удерживается барьером | Второй execution начинается до завершения первого |
| AUD-05 | Deny-authorized org A facet, затем public database → org B | Получен host finance storage и прочитана party org B на SQLite |
| AUD-06 | Offline operational action, queue sink отсутствует | Возвращён queuedReconfirmation без persistence |
| AUD-07 | У первого print job отозван actor; второй разрешён | Два drain подряд падают на первом, второй не передан printer |

У AUD-09 отдельный fixture: [lint_export_probe](https://github.com/axiomasoft/erp-sdk/blob/c739fba5278cf709e0fa90efafd5becd76ffdb87/audits/2026-10-08/evidence/lint_export_probe/pubspec.yaml). В barrel объявлен inline `dynamic` positive control и сделан export аналогичной declaration из `src/model.dart`. Analyzer выдаёт две AXIOMA_NO_DYNAMIC_PUBLIC diagnostics только для inline control; exported declaration пропущена. Exit 3 здесь ожидается из-за positive control и **не** означает, что export-aware lint работает.

## 6. Как воспроизвести

Для текущего SDK используются закреплённый Flutter и [команды репозитория](../../README.md). Команды и пути, применённые 8 октября к прежнему состоянию SDK, сохранены в [исторической инструкции](https://github.com/axiomasoft/erp-sdk/blob/c739fba5278cf709e0fa90efafd5becd76ffdb87/audits/2026-10-08/03-validation.md#6-как-воспроизвести).

## 7. Сохранность и пределы

Digest 622 source/config файлов до и после совпадает: [source-preservation.json](https://github.com/axiomasoft/erp-sdk/blob/c739fba5278cf709e0fa90efafd5becd76ffdb87/audits/2026-10-08/evidence/source-preservation.json). Scope: `packages`, `contracts`, `tools`, `tool`, `examples`, `.github`; `.dart/.yaml/.sh/.py`, без build/cache directories. Tracked status до аудита содержал только чужие изменения `.gitignore`, `CLAUDE.md`, untracked `.grok/`; по завершении добавилась папка `audits/`.

Этот аудит не заявляет:

- locked resolve, полный Flutter analyze/test, native packaging, web/Wasm compilation или удалённый GitHub Actions PASS;
- актуальные per-package coverage percentages, mutation score или исчерпывающий набор fault-injection/crash tests;
- подтверждение Cipher/vendor HIL, production keys/legal packs, deployment/restore/soak и platform donors;
- актуальность security advisories и лицензий внешних releases, юридическое соответствие или независимый pentest;
- построчное доказательство корректности всего архива, сгенерированных FFI bindings и ignored локальных интеграций.

Эти границы не скрывают failures: причина единственного текущего CLI failure сохранена, skip перечислены, probes интерпретированы как дефекты. Архитектурные рекомендации опираются на текущий source и наблюдаемое поведение, а не на обещание «все тесты зелёные».
