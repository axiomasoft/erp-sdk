Продолжаю тот же аудит: отдельно закрою пропущенные ID и заново сверю G-1 с семантикой закреплённого Dart и уже записанными overflow-кейсами.Документация закреплённого Dart 3.13.4 описывает int как 64-bit с wrap. Дальше сверю это с M7 и доберу отдельные carriers, которые в первом проходе были слиты.G-1 снимается по документации закреплённого Dart 3.13.4. Остальные G-2…G-5 сохраняются. Ниже — доведённая coverage-таблица всех 64 ID по первичным specs, коду и закодированным тестам. Команды acceptance не запускались.

## G-1, пересмотр

В `/usr/lib/dart/version` записано `3.13.4`. Класс `int` в этом SDK описан как 64-битное дополнение до двух: операции заворачиваются в этот диапазон при переполнении. `BigInt.toInt()` для числа вне диапазона зажимается к `9223372036854775807`, а `isValidInt` означает «представимо как `int` без потери точности».

`Money.+` и `Money.-` ловят именно этот wrap по смене знака и бросают `MoneyOverflowError` с точной суммой через `BigInt`, а не с завернутым `int`. Умножение и `applyRateNano` идут через `checkedToInt`, который отвергает значение при `!isValidInt`. Закодированный M7 ждёт тот же `MoneyOverflowError` и ту же точную величину `9223372036854775808` для `max+1`. Это согласованная семантика SDK и регрессии, а не дыра. Прогон теста не выполнялся, поэтому M7 остаётся encoded evidence, не PASS.

## Сохранённые findings

| ID | Класс | Факт |
|---|---|---|
| G-1 | снят | Wrap-детектор совпадает с native `int` Dart 3.13.4 и с M7. |
| G-2 | Minor | `tufCanonical` отвергает руны `< 32`, но не проверяет непарные суррогаты до `utf8.encode`. Подпись файла связана raw SHA-256 и длиной, поэтому подмена содержимого файла этим не обходится. |
| G-3 | наблюдение | FX округляет каждую ногу отдельно; проводка требует функционального `дебет == кредит`. Сбалансированная валютная запись может быть отвергнута. Это fail-closed, отдельного принятого правила раздачи FX-остатка нет. |
| G-4 | Nit | Текст проверки P5.3 требует пустой grep `BEGIN IMMEDIATE` в `axioma_data/lib`. `ring_buffer.dart` содержит его, потому что пишет в raw sqlite3, не через Drift. Temporal-путь сам оператор не пишет. |
| G-5 | Nit | Комментарии в `contracts/axioma_cli/pubspec.yaml` и `packages/axioma_mcp/pubspec.yaml` всё ещё описывают конфликт `melos ^7.8.2` / `custom_lint`. Текущий корень — `melos ^8.9.0`, нативный lint без `dependency_overrides`. |

Новых дефектов поведения по этому проходу нет.

## Coverage

Уверенность: **H** — первичный файл и стык в коде прочитаны; **M** — spec и один несущий consumer; команда не запускалась. Тест в колонке «проверка» — только закодированное ожидание.

| ID | Primary | Принятый claim | Статическая проверка | Уверенность | Ограничение |
|---|---|---|---|---|---|
| P1.0 | `pubspec.yaml`, `versions.yaml` | Корневой workspace, пины, 8 lanes | Корень `sdk: ^3.13.0`, `melos: ^8.9.0`; `dependency_overrides` в pubspec нет | H | `dart pub get` не запускался |
| P1.1 | `contracts/axioma_contracts` | Контракты без Flutter и без freezed | `decimal: ^3.2.4`; freezed в pubspec нет; комментарий — native lints, ADR-097 | H | `dart analyze` пакета не запускался |
| P1.2 | `packages/axioma_utils` | Деньги, ставки nano, CanonicalJson | `+`/`-` wrap-guard; `divRounded` шесть режимов; `allocate` largest remainder; JSON UTF-8 sort, int раньше num, отказ суррогатов | H | M7/M8 не прогонялись |
| P1.3 | `packages/axioma_mcp` | Каркас MCP-пакета | Пакет в workspace; зависимости только contracts/core/utils | M | Сервер `mcp_dart` — отдельный PoC P2.1 |
| P1.4 | `packages/axioma_data` | SQL только здесь; drift pin | `drift: 2.34.4`; production SQL imports вне `axioma_data` не найдены | H | PG-lane не запускался |
| P1.5 | `packages/axioma_authz` | PDP deny cross-org, делегации глубина 1 | `can()` при `resource.orgId != subject.orgId`; `put*` сбрасывает snapshot | H | p99 не измерялся |
| P1.6 | `tools/axioma_lints`, `analysis_options.yaml` | D39: native plugin, без overrides | Плагин `axioma_lints`; analyzer lint-графа `14.4.0`; базовые правила `no_raw_sql`, `no_double_money`, `no_temporal_update` | H | `melos run analyze` не запускался |
| P1.7 | `tools/hooks/pre-commit`, `.github/workflows/ci.yaml` | Локальный hook и CI lanes | Hook вызывает `dart run melos run format` и `analyze`. CI: Flutter `3.47.3`, `postgres:17-alpine`, `continue-on-error` нет | H | Hook и workflow не исполнялись; `.pre-commit-config.yaml` нет |
| P1.8 | `versions.yaml`, `docs/dev/versioning.md`, `docs/dev/branching.md`, `.github/PULL_REQUEST_TEMPLATE.md` | 8 lanes и PR-гейт | Восемь версий lanes; trunk + Conventional Commits; шаблон: инварианты, unit+sqlite+PG, lane bump, ADR, scope | H | Branch protection на сервере не виден |
| P1.9 | `docs/adr/ADR-013`…`023` | Карта статусов ADR | Accepted: 016, 018, 019, 020, 022, 023. Drafted: 013, 014, 015, 017. Deferred: 021. ADR-014 drafted: rule-as-data, чистая функция, отказ от enum-ставок | H | Тела 013–023 сверены по Status и решению 014; не построчно |
| P1.10 | `docs/adr/ADR-024`…`031` | Заголовки приняты после P1.9 | 024 accepted; 025/028/029 amended; 026/027 accepted | M | Тела 024–031 не перечитывались целиком |
| P1.11 | `docs/contracts/test-perf-strategy.md` | 6 разделов и 13 parity-trap | Разделы 1–7 есть; 13 ловушек с владельцем, в основном `axioma_data`, trap 6 — `axioma_finance` | H | Ловушки не исполнялись |
| P2.1 | `spikes/sp1_mcp_dart/` | PoC `mcp_dart ^2.2.2`, argsSchema отвергает битый ввод | Зависимость есть в spike pubspec. Production `axioma_mcp` `mcp_dart` не импортирует; item Files — только spike | H | `dart test` spike не запускался; PoC не production |
| P2.2 | `spikes/sp2_namespace/` | Диалектный namespace подтверждён в scope SP-2 | Consumer: dialect в `axioma_data` (`temporal_dialect`, `data_dialect`) | M | Spike-тесты не запускались |
| P2.3 | `spikes/sp3_querybuilder/` | Query builder подтверждён в scope SP-3 | Consumer: Drift-репозитории и `query_compiler`, не сырой SQL от вызывающего | M | Spike не запускался |
| P2.4 | `spikes/sp4_rounding/` | PoC exact Decimal | Consumer: `money_decimal.dart` `divRounded`, шесть режимов, trunc к нулю, halfEven по `q.isOdd` | H | PoC и SDK-тест M8 не запускались |
| P2.5 | `spikes/sp5_reversal/` | `Reversal.of()` в PoC | Consumer: `Ledger.reverse` не пересчитывает FX и налог | H | Spike не запускался |
| P2.6 | `spikes/sp6_eventbus/` | Синхронная изоляция подписчиков | `EventBusImpl._guarded` ловит ошибку подписчика, пишет `events.subscriber_failed`, не рвёт остальных | H | Тест шины не запускался |
| P2.7 | `spikes/sp7_riverpod_scope/` | Три независимых scope в PoC | Consumer: один `ProviderContainer` в core; `contextScopeProvider` по умолчанию `ContextScope.system()`; GetIt в `axioma_core/lib` нет | H | Spike не запускался |
| P2.8 | `spikes/sp8_llm_provider/` | Провайдер за mock HTTP | Consumer: `LLMProvider` / `AsyncLlmProvider` — порт; HTTP — отдельный адаптер, не зашитый вызов в оркестрации | M | Живой LLM не проверялся |
| P2.9 | `tools/axioma_lints` | Пять линтов сверх P1.6 | Файлы: `no_tax_literals`, `no_dynamic_public`, `contracts_isolated`, `no_flutter_in_domain`, `dep_matrix` | H | Фикстуры линтов не прогонялись |
| P2.10 | `spikes/sp10_temporal/` | PoC I3/I4, replay SQLite и PG | Consumer: `DriftTemporalRepository.supersede`, `requireNew: true`, advisory lock, `asOf` без `toUtc` | H | PoC и PG replay не запускались |
| P2.11 | `spikes/sp11_resolver_latency/` | PoC warm-cache p99, `source_loads=1` | Число p99 остаётся результатом PoC. Production-резолвер налога этот бюджет здесь не измерялся | M | Цифру p99 за production не принимаю |
| P2.12 | `spikes/sp12_rls/REPORT.md` | PoC: FORCE ограничивает owner; PDP⊆RLS | Consumer: `policy_sql.dart` ENABLE+FORCE, RESTRICTIVE, GUC `axioma.org_id`. Отчёт: 96k сравнений, CLI diff exit 1 | H | 96k не перезапускались |
| P2.13 | `spikes/sp13_pdp_latency/REPORT.md` | PoC AOT `can()` p99 = 2 µs при пороге 1000 | Production PDP есть; этот отчёт — отдельный пакет вне workspace | M | Production p99 unknown |
| P2.14 | `spikes/sp14_grid/` | OSS-first, D43: `trina_grid`/`fl_chart`, не Syncfusion | `axioma_ui`: `trina_grid: 2.2.2`, `fl_chart: 1.2.0`; syncfusion нет. Типы PoC не SDK-контракт | H | Скриншоты и benchmark не открывались |
| P2.15 | `spikes/sp15_tokens/` | DTCG → `AxTokens` | `axioma_ui/lib/theme/generated/ax_tokens.dart`: `GENERATED CODE`; оси mode/density | H | `contrast_lint` / `check_generated` не запускались |
| P2.16 | `spikes/sp16_i18n/` | PoC, десять тестов SQLite | Consumer: `name_sort_key` как `trim().toLowerCase()` с заменой `ё`→`е`; колонки `*_i18n` | M | Десять тестов spike не запускались |
| P2.17 | `spikes/sp17_semantic_perf/` | PoC 100k строк/org; API SDK не менялся | Нагрузка ссылается на volume-model. `tools/perf` — harness, не acceptance | M | Perf не запускался |
| P2.18 | `spikes/sp18_pdp_inject/` | `can()` до SQL; отказ без предиката | Consumer: `query_compiler.dart` `authorizeQuery` до compile, `bindOrg` внутри транзакции, partial-org aggregate denied | H | SQLite/PG прогон spike не запускался |
| P2.19 | `spikes/sp19_orchestration/` | Mock control-layer, без исполнения | Consumer: `orchestration.dart` не переносит confirmation через границу; `confirmation_required` ведёт в reconfirm | M | Mock-прогон не повторялся |
| P2.20 | `spikes/sp20_explanation/` | Структурированный ответ из trace | `explanation.dart`: `AccessReason` allowed / missingAbility / scopeDenied / confirmationRequired | M | Mock execution не запускался |
| P2.21 | `spikes/sp_ui_1_axf/` | Шесть примитивов; неизвестный узел и незарегистрированное действие выключены | Consumer: evaluator в `axioma_utils`; view в `axioma_ui` читает `AxTokens` | M | YAML→form прогон не запускался |
| P2.22 | `spikes/sp27_obs_sink/` | OTel-free sink; сбой sink не меняет команду | Consumer: `Observability` в utils; `ring_buffer.dart` allow-list, consent на export. Allow-list логгера в core сейчас только `events.subscriber_failed` | H | Кольцо не прогонялось |
| P3.1 | `packages/axioma_events`, `packages/axioma_core` | Шина, цепочка команд, kernel FSM, без authz/data внутри core | `publish` изолирует подписчика. Цепочка в `providers.dart`: correlation → authz → idempotency → audit. `KernelBootstrap` требует config→db→migrated→plugins→projections. Импортов `axioma_authz`/`axioma_data` в `axioma_core/lib` нет. Негатив: нет correlation → `OBS_CORRELATION_MISSING` (тест закодирован); idempotency пишет только `isOk`; audit пишет только успех | H | Тесты core не запускались |
| P3.2 | `plans/ERP-IMPL/findings/P2-volume-model.md` | Шесть сценариев объёма, оценка, не телеметрия | На этот файл ссылаются SP-14 и SP-17: journal/receipts/metrics по micro/small/medium | M | Сам volume-model в этом проходе не перечитывался построчно; цифры взяты из SP-17, который его цитирует |
| P3.3 | `docs/contracts/app-autoupdate-signing.md` | Подпись кода и подпись контента разделены | Четыре раздела; RAG 2026-09-25; ADR-024 отдельно от TUF/ADR-016 | H | Живая подпись не проверялась |
| P4.1 | `packages/axioma_utils` money/json | I1/I2: minor int, nano, канонический JSON | См. P1.2. Негатив M7: overflow → `MoneyOverflowError` с точным `BigInt` | H | Прогон unknown; G-1 снят по SDK docs |
| P4.2 | `packages/axioma_utils/lib/src/money/` | Аллокация и шесть режимов | `allocation.dart`: largest remainder по модулю, ничья — меньший индекс, остаток `< weights.length`. Golden-таблица M8 закодирована | H | M8 не запускался |
| P4.3 | `packages/axioma_fiscal/.../atol/money_ffi.dart` | Double только на проводе ATOL | `ignore: axioma_no_double_money`; диапазон рублей/количества. Ядро денег этот файл не использует | H | FFI-драйвер не вызывался |
| P5.1 | `drift_temporal_repository.dart` | `supersede()` в одной транзакции | `requireNew: true`; org AND scope, org расширить нельзя; PG `pg_advisory_xact_lock` через `fnv1a32.toSigned(32)` | H | Конкурентный прогон unknown |
| P5.2 | `temporal_repository.dart`, research/22 | `asOf` — календарные компоненты, не `toUtc` | Дата берётся из `toIso8601String` без перевода в UTC. `9999-12-31` режется числовой проверкой | H | DST-кейс не исполнялся |
| P5.3 | `temporal_dialect.dart`, `data_dialect.dart` | SQLite: Drift `BEGIN IMMEDIATE`; PG: EXCLUDE | SQLite lock в dialect — no-op, IMMEDIATE отдаётся Drift. `configureSqlite`: WAL, `busy_timeout` 5000, FK ON. G-4: raw `BEGIN IMMEDIATE` остаётся в ring buffer | H | Два процесса SQLite не запускались |
| P5.4 | `packages/axioma_data` schema/migrations | Миграции и protect колонок | `protect` снимает UPDATE/DELETE кроме `valid_to`, `superseded_by_id`, `superseded_at` | M | Миграционный прогон unknown |
| P5.5 | `policy_sql.dart` | RLS ENABLE+FORCE+RESTRICTIVE | Политика только в `axioma_data/lib/src/rls/` и тестах `/rls/` | H | LOGIN без SUPERUSER не поднимался |
| P5.6 | `packages/axioma_data/lib/src/reporting/` | D52: authorize до SQL | `authorizeQuery` до compile; aggregate по части org отвергается | H | Query-тесты не запускались |
| P6.1 | `packages/axioma_tax/lib/src/domain/` | Чистый расчёт, fail-closed накопители | В `domain/` нет `DateTime.now`, `Random`, `package:drift`. Stale и missing accumulator бросают | H | Golden tax не запускался |
| P6.2 | `rounding.dart`, `schedule_eval.dart` | Инкремент `F(y+a)-F(y)`, скобки, `perPayerPeriod` | `applyCumulative` для perPayerPeriod. `metricKey` запрещает `::` | H | Числовые скобки не пересчитывались вручную |
| P6.3 | `packages/axioma_finance` ledger/fx/vat | Проводка атомарна; D58 snapshot | Ноги, tax snapshot, payer groups и stamp в одной транзакции. `prepare()` вне lock; нулевой накопитель только после watermark==head | H | RC-прогон unknown |
| P6.4 | `packages/axioma_tax/test/property/` | Свойства §9.2 отдельными тестами; seed не в домене | Закодированы PT-1…PT-17 в `canon_domain/storage/stateful/journal`. `dev_seed` импортируется только тестами; loader помечен illustrative и не экспортируется из barrel | H | Property-lane не запускался. Имя workflow: `golden_tax.yaml` |
| P7.1 | `packages/axioma_regcontent` TUF | Последовательный root, threshold, rollback, raw hash | Делегации отвергаются. G-2: суррогаты в `tufCanonical` | H | Криптопрогон unknown |
| P7.2 | `axioma_router`, `axioma_ui`, `axioma_mcp`, `axioma_assistant` | Guarded navigation, MCP tier, confirm | Router: unknown → `unknown_intent`; cross-org → `cross_org`; `can()` до навигации; obligations не гасятся роутером. MCP `invoke`: `ai_forbidden` на деньгах, `cross_org`, `confirmation_required`, `policy_changed` если hash слепка не совпал. Assistant: reconnect требует новый осмотр, старый confirm не принимается | H | UI-поток в браузере не гонялся |
| P7.3 | `docs/contracts/it7-index.md` и носители H/P | У каждого сценария один owner и файл | H6: timeout не доказательство, retry только после сверки устройства, restart executing → uncertain. Notifications: dedup `(org, audience, producer, dedup key, revision)`, тот же key с другим телом — conflict. Index не закрывает runtime/production recovery | H | Это контракты, не исполненные сценарии |
| P7.4 | `docs/contracts/AiResto_Fiscal_Recovery_Contract.md`, D67 | SDK-контракт, не приёмка кассы | Состояния prepared → executing → confirmed / failed-no-effect / uncertain → reconciling | H | Аппарат и HIL не принимаются |
| P7.5 | D67, `docs/backlog/regcloud-external-acceptance.md` | Внешняя приёмка Regulatory Cloud вынесена из terminal | SDK: валидатор и negative corpus. Внешний backlog остаётся внешним | M | Backlog не перечитывался в этом проходе; граница взята из принятого D67 |
| P7.6 | plugin registry, CLI | Жизненный цикл модуля; CLI не publisher | Несовместимый manifest lane → disabled; `refreshActivation` снимает вклад без удаления данных модуля. CLI пишет `.sha256` и «upload pending» | H | Реестр подписей образов внутри registry нет |
| P7.7 | `versions.yaml`, D78 | Пины генерации и runtime | Generate-lane при нуле пакетов `build_runner` означает отсутствие генераторов. Freezed из D39 снят D78 | H | Generate-команда не запускалась |
| P7.8 | D64 | Terminal GREEN только в SDK-scope | Аппаратные, publisher и продуктовые receipts в terminal не входят | H | Внешние gates не переопределялись |
| P8.1 | D76, D78 | D76 proposed; лечит принятый D78 | Конфликта analyzer 12.1.0 с `drift_dev` в текущих pubspec нет. Исторический GREEN P1.6 на ту комбинацию не переносится | H | D76 не принят |
| P8.2 | research, без owner-команды | Исследование, команда не восстанавливается | Отдельной owner-команды в specs нет | M | Команду не выдумываю; прогон unknown |
| P8.3 | research, без owner-команды | То же | Первичный research согласован с кодом денег/temporal/tax там, где research цитировался в P4–P6 | M | Отдельный executable owner отсутствует |
| P8.4 | research, без owner-команды | То же | PoC-цифры P2 не подняты до production SLA | M | Команда не восстанавливалась |
| P8.5 | research, без owner-команды | То же | Синтетические фикстуры не читаются как production/hardware/publisher acceptance | M | Команда не восстанавливалась |
| P8.6 | research, без owner-команды | То же | D64/D67 остаются внешними воротами | M | Команда не восстанавливалась |

P3.2: сам `findings/P2-volume-model.md` в этом проходе не открывался; строка опирается на цитату в прочитанном `spikes/sp17_semantic_perf/README.md`. Это единственная ячейка, где первичный носитель объёма прочитан через цитирующий spike, а не напрямую.

## Что доказано кодом

Дефект поведения SDK, который держится на прочитанном коде:

- **G-2.** Каноническая форма TUF не отсекает непарные суррогаты перед `utf8.encode`. Это разрыв инъективности preimage относительно правила CanonicalJson. Обход порога подписей и подмена файла этим не доказаны: длина и raw SHA-256 остаются.

## Не дефекты

- **G-1** снят: закреплённый native `int` заворачивается, детектор и M7 описывают одну семантику.
- **G-3** — предложение новой публичной семантики (раздача остатка FX между ногами). Текущий отказ проводить несходящуюся функциональную сумму соответствует записанному инварианту.
- **G-4, G-5** — расхождение текста проверки и устаревшие комментарии. Поведение temporal-пути и резолвера зависимостей они не ломают.
- **P2.1 без `mcp_dart` в production** — принятый deliverable spike, не дефект `axioma_mcp`. Поздний контракт P7.2 — host registry, tier и confirm.

## Внешние ворота без изменений

D64, D67, D68, D70, D71, OQ-3, аппаратная приёмка, publisher upload и продуктовые receipts остаются вне SDK-terminal. Синтетические фикстуры, PoC-p99 и исторический GREEN их не закрывают. Все acceptance-команды этого отчёта — **unknown**.
