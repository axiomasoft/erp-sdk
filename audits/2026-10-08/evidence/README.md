# Evidence текущего аудита

Полный отчёт: [../README.md](../README.md). Интерпретация запусков: [../03-validation.md](../03-validation.md).

## Что находится в папке

| Носитель | Назначение |
|:--|:--|
| `inventory.json`, `imports-ast.json`, `architecture-signals.json` | Состав основных пакетов, LOC, AST dependencies, fan-in, source digest и change hotspots |
| `environment.json`, `source-preservation.json` | Фактическое окружение и совпадение source/config digest |
| `validation-summary.json` | Итоги основных suites: 772 PASS, 1 environment failure, 3 skip; дополнительные проверки отдельно |
| `native-suite.json`, `suite-*.log/json`, `core-direct-tests.*` | Команды и результаты существующих native tests |
| `static-suite.json`, `analyze*.log/json` | Static analyzer: 19 native SDK packages |
| `deps-check.*`, `format-tracked-scope.*` | Dependency gate и check-only formatting SDK |
| `format.*` | Первоначальный широкий check-only scope с ignored agentools_bridge; не source fix |
| `lint-suite.*`, `perf-harness-tests.*` | Проверки собственных инструментов |
| `golden-sqlite.*`, `golden-postgres.*` | Metadata и логи golden запусков |
| `golden-result-sqlite.json`, `golden-result-postgres.json`, `golden-parity.*` | Actual golden outputs и побайтовое сравнение |
| `architecture_probes_test.dart`, `architecture-probes.*` | Девять исполняемых свидетельств текущих дефектов AUD-01…07 |
| `lint_export_probe/`, `lint-export-probe.*` | Реэкспортируемая declaration и inline positive control для AUD-09 |
| `core-tests.*`, `api-extractor.*`, `api-diagnostic.*` | Неуспешные запуски с реальной причиной ограничения окружения |
| `postgres-stop.*`, `cleanup-status.json` | Остановка собственного fixture и отклонённое удаление |

## Семантика результатов

`run_check.py` сохраняет фактические command/cwd/start/duration/exit code и stdout+stderr. Полный environment не сохраняется. Неуспешный exit не превращается в PASS. Ненулевой exit у lint probe ожидаем из-за inline control; ошибка CLI/API не ожидаемая проверка поведения, а ограничение текущего environment.

Characterization probes намеренно утверждают наблюдаемое **неправильное** поведение. Их успешное выполнение подтверждает доказательство finding; при исправлении production code они должны перестать проходить в нынешнем виде. Это не предложенный постоянный regression suite без изменения ожиданий.

Длительности команд получены на общей машине и не являются benchmark/SLO. Metadata и логи содержат абсолютные локальные пути для воспроизведения; пользовательские/production данные не использовались. Credentials в test harness — только локальные тестовые.

## Скрипты

- `collect_inventory.py` вызывает `collect_imports.dart`, считает inventory и source digest. Читает git и текущий код; пишет evidence рядом с собой.
- `run_check.py` запускает одну явно переданную команду и сохраняет её outcome.
- `run_native_suite.py` использует существующий resolved test runner; нуждается в выделенном PG fixture и не заменяет bootstrap Flutter workspace.
- `run_static_suite.py` исполняет native analyze в сохранённом scope.
- `api_diagnostic.dart` показывает стадию исключения настоящего CLI API checker.

Скрипты не являются новой инфраструктурой SDK и не добавлены в workspace/CI. Повторный запуск перезаписывает одноимённые evidence: для следующей даты создавать отдельную папку. Локальные `.dart_tool` и build caches fixture не нужны для чтения отчёта и не предназначены для version control.
