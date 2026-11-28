# H10: пакетное покрытие

`python3 tools/coverage/check.py` запускает все уровни тестов 21 SDK-пакета,
последовательно, на установленном pinned Flutter/Dart и реальном PostgreSQL.
Пороги: 80% каждому пакету, 90% data/authz/tax/finance/fiscal/receipt.
Источник политики — `docs/contracts/test-perf-strategy.md` §2; пороги не являются
подменой проверок отказов, tenant isolation, temporal и monetary invariants.

Артефакты `build/h10/`: logs каждого пакета, raw VM coverage, Flutter LCOV,
`summary.json` с порогами/исходами и `uncovered.json` со строками для разбора.
SHA-256 Dart-исходников/tests/lockfile сверяет входы до и после прогона.
CI загружает артефакты даже при FAIL и не зависит от selective test scopes.

Генерируемый loader импортирует каждую библиотеку `lib/`, включая неиспользуемые.
VM collector `forceCompile` сохраняет нулевые hits; поведенческие suites дают hits.
Регрессия на реальном VM доказывает, что никогда не вызванная функция входит в
знаменатель. Parts попадают через owning library. Коллекторы разных пакетов имеют
разные каталоги: одинаковое имя `test/unit/smoke_test.dart` не затирает evidence.
Результаты объединяются по `(source,line)`, а не суммированием LF/LH. Исключаются
только `*.g.dart`. Отсутствие denominator для функционального пакета — FAIL;
export-only пакет получает N/A после проверки, что в исходнике лишь directives.
VM не выдаёт исполняемые строки для некоторых interfaces/enums/barrels: их
полный список и import manifest остаются в summary для review.

`--native-only --resolved-graph` позволяет получить частичное evidence при
отсутствующем Flutter из имеющегося package_config. Такой запуск **всегда**
возвращает NOT ACCEPTED, даже когда все доступные проценты выше порога.
`--evaluate-only` пересчитывает существующие артефакты; изменение источников
инвалидирует приёмку. Эта опция не является заменой свежего полного CI-прогона.

Контроль регрессий инструмента:
`python3 -m unittest discover -s tools/coverage -p 'test_*.py'`.
