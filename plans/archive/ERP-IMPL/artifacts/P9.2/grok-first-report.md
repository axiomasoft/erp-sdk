Начинаю read-only аудит принятого SDK scope P1–P8: сначала прочитаю канон, фазу P9 и prompt из runbook, затем сверю scope по evidence.Prompt принят: независимый отчёт по первичным носителям, без findings P9.1 и без Task lifecycle. Сначала соберу инвентарь 64 items и принятые контракты.D76 всё ещё proposed; D78 меняет toolchain. Дальше сверю пины и критические стыки по коду, без отчёта P9.1.Независимый read-only обзор P1–P8. Файлы не менялись, Task lifecycle не исполнялся, acceptance-лейны runbook не запускались. Отчёт Sol и `artifacts/P9.1/{coverage,fixes,validation}.json` не использовались как доказательство.

## Вердикт

В текущем дереве есть один подтверждённый статически дефект принятого денежного контракта: `Money.+` и `Money.-` не отвергают выход за int64 на native Dart. Остальные просмотренные стыки (SQL в `axioma_data`, `supersede`/`asOf`, tenant RLS, tax fail-closed, finance RC, TUF threshold, пины D39/D78) согласованы с принятыми спецификациями в пределах статического чтения.

Binding unit/SQLite/PG/property/golden, lint и dependency lanes в этом проходе **unknown**. Исторический GREEN и synthetic fixtures не считаются текущим PASS. Внешняя приёмка D64/D67/D68/D70/D71 и OQ-3 остаются вне SDK scope.

## D39, D76, D78

D76 по-прежнему `proposed`. Описанный им конфликт в текущих декларациях отсутствует: в workspace нет `freezed`/`freezed_annotation`/`build_runner`/`drift_dev`/`dependency_overrides`, CLI-пин — `analyzer: 13.3.0` (`contracts/axioma_cli/pubspec.yaml`), root SDK — `^3.13.0`.

Принятый remedy — D78, не «принять proposed D76 целиком». D39 при этом сохранён в той части, которую D78 прямо оставляет: native plugin `axioma_lints` в корневом `analysis_options.yaml`, overrides нет. D78 адресно меняет generator/Flutter-часть D39: CI Flutter `3.47.3` (`.github/workflows/ci.yaml`), `melos: ^8.9.0`, неиспользуемый Freezed снят. Generate-скрипт явно описывает ноль пакетов с `build_runner`; сам скрипт здесь не запускался.

## Findings

### G-1 — Major

Принятый контракт: `plans/ERP-IMPL/research/10-P4-money-deep.md` Δ1 и свойство M7: `Money(maxInt64) + Money(1)`, `Money(minInt64) + Money(-1)` и `Money(maxInt64) - Money(-1)` бросают `MoneyOverflowError`. То же требует тест `packages/axioma_utils/test/property/money_arithmetic_test.dart`.

Место: `contracts/axioma_contracts/lib/src/values/money.dart`, операторы `+` и `-`.

Обоснование: guard ловит только two's-complement wrap (`знак суммы отличается от знака операндов`). На native Dart `int` не заворачивается на границе 2^63: `9223372036854775807 + 1` остаётся `9223372036854775808`. Условие guard ложно, метод возвращает `Money` вне int64. Умножение идёт через `checkedToInt`; сложение и вычитание — нет. Референсный фрагмент в research/10 описывает тот же wrap-guard и одновременно утверждает, что native/wasm молча заворачивает int64; второе утверждение неверно, и скопированный guard не выполняет M7.

Воздействие: граничное переполнение не становится ошибкой. Обычные суммы далеко ниже 2^63 это не задевает. Значение вне int64 может уйти в память и дальше в BIGINT.

Fix: считать `+` и `-` через `BigInt` и ту же проверку диапазона `[-2^63, 2^63)`, что и `*`. На этом SDK отдельно напечатать `BigInt.from(maxInt64).isValidInt` и `(BigInt.from(maxInt64) + BigInt.one).isValidInt`: если `isValidInt` истинен за пределами int64, сузить и `checkedToInt`.

Recheck: `dart test packages/axioma_utils/test/property/money_arithmetic_test.dart -j1`. Ожидание — throw с точным `MoneyOverflowError.value` на всех семи кейсах M7. Этот тест в обзоре не запускался.

### G-2 — Minor

Принятый контракт: research/10 Δ4 — непарный суррогат не должен схлопываться через `utf8.encode` в U+FFFD. `CanonicalJson` это отвергает. `tufCanonical` в `packages/axioma_regcontent/lib/src/verify/tuf.dart` отвергает только `rune < 32` и затем подписывает `utf8.encode(tufCanonical(signed))`.

Воздействие: два signed-объекта, различающиеся суррогатом и U+FFFD, могут дать одни байты подписи. Подмена файла всё ещё упирается в raw SHA-256 binding snapshot/timestamp, поэтому это не обход TUF threshold.

Fix: в `tufCanonical` отклонять непарные суррогаты так же, как `CanonicalJson._validateString`, до кодирования подписи.

Recheck: unit на `'\uD800'` и `'\uFFFD'` — разные входы, первый `FormatException`; существующий `client_test` canonical-кейс остаётся зелёным.

### G-3 — Minor

`FxConverter.convert` (`packages/axioma_finance/lib/src/application/fx.dart`) округляет каждую ногу отдельно через `divRounded`. `Ledger._balance` затем требует равенство functional debit и credit.

Сбалансированная в валюте документа проводка из нескольких ног может быть отвергнута из-за остатка округления. Это fail-closed: несбалансированный functional журнал не проводится. Остаток между ногами одного курса не распределяется largest-remainder.

Fix: после конвертации ног с одним `exchange_rate_id` раздать остаток до functional-баланса тем же `allocate`, либо явно требовать, чтобы host передавал уже функциональные суммы.

Recheck: проводка из двух дебетов и одного кредита в одной иностранной валюте, курс с ненулевым остатком на каждой ноге; сумма functional debit равна credit, запись проводится.

### G-4 — Nit

Текст Validation P5.3 требует пустой `grep BEGIN IMMEDIATE` по `packages/axioma_data/lib`. Строка есть в `packages/axioma_data/lib/src/telemetry/ring_buffer.dart`: это отдельное sqlite3-соединение, не Drift-транзакция `supersede`. Temporal-путь сам `BEGIN IMMEDIATE` не пишет и берёт lock через `pg_advisory_xact_lock` на PG (`temporal_dialect.dart`). Предикат P5.3 устарел относительно принятой телеметрии, дыры в `supersede` от этого нет.

### G-5 — Nit

Комментарий в `contracts/axioma_cli/pubspec.yaml` всё ещё объясняет запрет `custom_lint` конфликтом с `melos ^7.8.2`. Рабочий пин уже `melos: ^8.9.0`, lint — native plugin.

## Стыки, которые сходятся со спецификацией

Деньги, кроме G-1. `divRounded` покрывает шесть режимов на `BigInt` с усечением к нулю. `allocate` считает largest-remainder на модуле суммы, tie-break — меньший индекс, сумма частей равна входу. `rateNanoFromDecimal` отвергает точность тоньше 10^-9. `double` в utils/contracts на просмотренных путях нет. Единственная production-граница — ATOL wire в `packages/axioma_fiscal/lib/src/adapters/ru_ffd/drivers/atol/money_ffi.dart`: явный lint-ignore, диапазон, без налоговой арифметики.

`CanonicalJson` сортирует ключи по байтам UTF-8, `int` проверяет до прочих чисел, непарные суррогаты отвергает. Это совпадает с research/10 §1.7, включая сознательное отличие от JCS. Поведение `jsonEncode` для U+2028/U+2029 этим проходом не исполнялось; если Dart экранирует их как `\u2028`, это расходится с правилом «не-ASCII сырым UTF-8». До прогона это не finding.

SQL. Drift/postgres/sqlite3 в production `lib` workspace сидят в `axioma_data`. `CREATE POLICY` рендерится из `packages/axioma_data/lib/src/rls/policy_sql.dart`: `ENABLE` + `FORCE`, tenant-политика `RESTRICTIVE`, GUC `axioma.org_id`. `packages/agentools_bridge` в workspace `packages/axioma_*` не входит.

Temporal. `supersede` в одной транзакции: валидация до записи, на PG advisory xact-lock до чтения, overlap в приложении, EXCLUDE `no_overlap`, `recorded_at` в микросекундах, sentinel 9999-12-31 отвергается числом, не строкой. `asOf` берёт календарные компоненты `validAt` без `toUtc()`, как требует ловушка Т-2 research/22. `requireNew: true` у Drift — savepoint внутри внешней транзакции, пара закрытия Δ6 остаётся на вызывающем. На SQLite отдельного key-lock нет: сериализация — `BEGIN IMMEDIATE` drift 2.34.4; changelog это фиксирует, исходник пакета в этом проходе не открывался.

Authz. `can()` при `resource.orgId != subject.orgId` уходит в deny, не подставляя `''`. Делегации depth-one, не транзитивны (`directOnly` у родителя). Инвалидация `putRole`/`putPolicy`/`putDelegation`/`putGrant` есть. RLS и PDP здесь не прогонялись на PG, эквивалентность E1–E5 — unknown.

Tax. `calculate` в `domain/` не вызывает `DateTime.now`, `Random` или Drift. Stale watermark и отсутствующий накопитель — ошибки, не ноль. Шкала — `F(y+a) - F(y)`. `perPayerPeriod` идёт через `applyCumulative`. `validateSchedule` требует старт в 0, непрерывность и запрет `fixed`/`min` на marginal. Finance подставляет нулевой накопитель только после `watermark == head` (`vat_facade.dart`); чистый движок сам ноль не выдумывает.

Finance RC. `post` проводит ноги, tax snapshot, payer groups и document stamp в одной транзакции. Functional-баланс обязателен. Retry сверяет hash команды. Reversal не пересчитывает FX/tax, а инвертирует сохранённые дельты. `prepare` читает контент вне lock; внутри транзакции используется закреплённый snapshot и повторная сверка stamp (D58).

Sync / plugin / TUF. `SyncEngine` пишет conflict для append-only и custom. `PluginRegistry` сериализует load/unload, несовместимый manifest lane даёт `disabled`, revoke снимает contributions и не удаляет данные модуля. Подпись образа плагина в registry нет: доверие на compiled registry / approved image. TUF: sequential root, threshold Ed25519, rollback по version, hash/length raw bytes, delegations отвергаются. Это SDK-verifier, не publisher acceptance.

P8. Research/10, /22 и /31 согласованы с кодом по пунктам выше, кроме G-1, где код повторяет ошибочный wrap-фрагмент research и расходится с его же M7. Первичная owner-команда исторических P8.2–P8.6 здесь не восстанавливалась.

## Coverage

Уверенность — статическая. «unknown» значит, что команда Validation не исполнялась. PoC в `spikes/` не считаются production.

| ID | Primary | Принятый claim | Проверка | Уверенность |
|:--|:--|:--|:--|:--|
| P1.0 | `plans/ERP-IMPL/` | SSOT плана в репо | дерево фаз и decisions на месте | medium; closure history не переигрывалась |
| P1.1 | корень §2.1 | каркас монорепо | `contracts/`, `packages/`, `tools/`, `examples/`, `.github/` | medium |
| P1.2 | `pubspec.yaml`, lock | пины workspace | SDK `^3.13.0`, drift `2.34.4` в `axioma_data`; solver не запускался | medium / resolve unknown |
| P1.3 | `contracts/`, `packages/axioma_*` | пакеты и contracts | Money/Result и пакетное дерево есть; полный счётчик 16/17 не пересчитывался | medium |
| P1.4 | `CLAUDE.md`, `AGENTS.md` | инварианты I1–I12 в правилах | файлы задают canon, minor/nano, SQL, `supersede`, tenant | high для текста |
| P1.5 | `.github/workflows/ci.yaml` | CI, PG блокирующий | lanes unit/sqlite/pg/plugin, Flutter 3.47.3, `continue-on-error` на pg не найден; workflow не запускался | medium / CI unknown |
| P1.6 | `analysis_options.yaml`, `tools/axioma_lints` | native lint после провала custom_lint | plugin `axioma_lints`; overrides нет | high статически; пробы P-1/P-2/P-3 unknown |
| P1.7 | `versions.yaml` / lanes | version lanes D34 | в этом проходе lane-файл не сверялся побайтно | low |
| P1.8 | PR template | branch/PR правила | не открывался | low |
| P1.9 | `docs/adr/` | ADR-раунд 1 | ADR существуют; полнота раунда не сверялась | low |
| P1.10 | ADR-097/D41, package count | evaluator в utils, счётчик пакетов | `axioma_utils/src/expr/` есть | medium |
| P1.11 | `examples/` | два примера в workspace | `example_plugin`, `playground_app` в root workspace | medium |
| P2.1–P2.22 | `spikes/sp*` | риск-спайки, не production | каталоги спайков отдельно от `packages/axioma_*`; вердикты в коде ядра, не как runtime SDK | medium; каждый PoC не переигрывался |
| P3.1 | sync contract + `axioma_sync` | H9 envelope/conflict | `SyncEngine` пишет conflict; документ контракта побайтно не сверялся | medium |
| P3.2 | perf/test contract | harness и volume-model | `tools/perf` есть; цифры UV-10 не измерялись | low |
| P3.3 | update/signature | auto-update contract | не читался целиком | low |
| P4.1 | `axioma_utils`, `money.dart` | int minor, 6 режимов, allocate, CanonicalJson | см. G-1 и стык денег | high статически; M7/M8 unknown |
| P4.2 | `axioma_events` | EventBus, изоляция подписчиков | пакет не читался построчно | low |
| P4.3 | `axioma_core` | PEP middleware, kernel | finance вызывает authorize; core FSM не читалась | low |
| P5.1 | `axioma_plugins` | manifest, load/unload, deny-by-default | `PluginRegistry.load/unload/refreshActivation` | medium |
| P5.2 | `axioma_data` | единственная точка SQL | dialect/connection/schema; SQL-imports см. стык | high статически |
| P5.3 | `drift_temporal_repository.dart` | supersede/asOf, non-overlap | алгоритм и Т-2 сверены с research/22 | high статически; property/PG unknown |
| P5.4 | `ext/`, settings, projections | ext index, settings, rebuild каркас | файлы в data; D49 побайтно не сверялся | medium |
| P5.5 | `axioma_authz`, `policy_sql.dart` | PDP, FORCE/RESTRICTIVE, GUC | `can()`, invalidation, renderer | high статически; E1–E5/PG unknown |
| P5.6 | reporting compiler | PDP на metric SQL, org filter | `query_compiler.dart` + `bindOrg` в `semantic_query.dart` | medium |
| P6.1 | `tax_rule_resolver.dart` | as-of resolver, tie | resolver вызывается из finance; tie-детектор не трассировался построчно | medium |
| P6.2 | `calculate.dart`, `schedule_eval.dart` | чистый calculate, incremental brackets, trace | domain без IO; stale/missing fail-closed | high статически; golden unknown |
| P6.3 | `rounding.dart`, `payer_state.dart` | cumulative rounding, rebuild | `applyCumulative`; rebuild-тест есть, не запускался | medium |
| P6.4 | golden tax lane | два диалекта, golden | `golden_tax_test.dart` есть; lane unknown | low |
| P7.1 | `ledger.dart`, `fx.dart` | атомарный RC, SQLite/PG | транзакция post/reverse; G-3 | high статически; PT-14/15 unknown |
| P7.2 | host/UI/MCP | composition, guarded tools | `axioma_mcp` использует CanonicalJson; UI-поток не проходился | low |
| P7.3 | document H/P contracts | docs до UI | фазовый контракт прочитан; документные файлы не сверялись | low |
| P7.4 | offline/fiscal | SDK queue; hardware вне scope | ATOL double-граница; hardware receipt не принимается | medium |
| P7.5 | regcontent validator | SDK contract; external deferred D67 | граница D67 подтверждена решением | medium |
| P7.6 | `tuf.dart` | pinned TUF/apply; publisher deferred | threshold, rollback, hash; G-2 | high статически |
| P7.7 | telemetry ring buffer | consent/redaction SDK; soak вне scope | consent gate и allow-list в `ring_buffer.dart`; product soak unknown | medium |
| P7.8 | `axioma_cli` | devkit/CLI; platform receipts deferred | SHA-256 артефакта, `upload pending`; publisher не принят | medium |
| P8.1 | D76 + RAG 2026-09-28 | зафиксировать несовместимость, не чинить продукт в P8.1 | конфликт снят позже D78, не «старым GREEN» | high |
| P8.2 | research/10 | спецификация денег | код следует тексту, M7 — нет (G-1) | high |
| P8.3 | research/22 | спецификация temporal | supersede/asOf совпадают с Δ2–Δ6 и Т-2 | high |
| P8.4 | research/24 | спецификация authz | выборочно: cross-org, RLS names, invalidation | medium |
| P8.5 | research/31 | спецификация tax | calculate/rounding/accumulators совпадают с Δ1–Δ6 | high |
| P8.6 | roadmap/reconcile | сведение фаз | roadmap описывает P1–P8 и внешние границы P7 | medium |

Итого 64 ID: P1.0–P1.11 (12), P2.1–P2.22 (22), P3.1–P3.3 (3), P4.1–P4.3 (3), P5.1–P5.6 (6), P6.1–P6.4 (4), P7.1–P7.8 (8), P8.1–P8.6 (6).

## Что этот отчёт не закрывает

- Ни один melos lane, PG, golden и property-тест не исполнялся. Unknown не равен PASS.
- Production, hardware, publisher и Regulatory Cloud не принимаются.
- OQ-3 и отсутствующая первичная команда P8.2–P8.6 не реконструировались.
- Это не закрытие P9.2 и не разрешение править код.
