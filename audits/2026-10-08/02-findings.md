# Реестр замечаний

Дата: 2026-10-08. База: `c554ffc72494da3a49b6a0c4f0d3eddc96f92ed9` и текущее рабочее дерево. Исходники SDK в рамках аудита не исправлялись.

Приоритет означает порядок работы: **P1** — исправить перед использованием затронутого сценария в продукте; **P2** — запланировать при ближайшем развитии соответствующего модуля; **P3** — улучшение сопровождения либо работа по измеримому триггеру. P0 не установлен. Это не шкала CVSS и не утверждение о доступности атаки извне.

Время ниже — предварительная инженерная оценка, включая предметные проверки, без согласования продуктовых интеграций. Владельцы указаны по роли, персональные назначения не выдумываются. Все записи имеют статус **open / proposed**; исправлений этот аудит не заявляет.

| ID | Приоритет | Основной тип | Проблема | Основание | Оценка |
|:--|:--:|:--|:--|:--|:--|
| AUD-01 | P1 | architectural | Эффект команды, аудит и receipt не образуют атомарный протокол | Исполняемый сценарий | M, 5–10 дней |
| AUD-02 | P2 | architectural | Ключ идемпотентности не связан с содержимым запроса | Исполняемый сценарий | S, 1–3 дня |
| AUD-03 | P1 | code | Ошибки bootstrap обходят освобождение ресурсов | Два исполняемых сценария | S, 1–2 дня |
| AUD-04 | P1 | architectural | Scheduler завершает stop до завершения задач | Два исполняемых сценария | S/M, 2–5 дней |
| AUD-05 | P1 | architectural | Ограниченный data-фасад раскрывает привилегированную БД | Исполняемый сценарий | S/M, 2–5 дней |
| AUD-06 | P2 | code | Offline-действие объявляется queued без хранилища | Исполняемый сценарий | XS/S, 0.5–1 день |
| AUD-07 | P2 | code | Отозванное право на первый print job блокирует очередь | Исполняемый сценарий | S, 1–3 дня |
| AUD-08 | P2 | architectural | В data одна библиотека связывает 28 файлов | AST, измерения, чтение кода | M/L, 10–20 дней по частям |
| AUD-09 | P2 | test | Линт публичных dynamic не проверяет реэкспорты | Анализатор с положительным контролем | S, 1–3 дня |
| AUD-10 | P2 | test | FX-тест не попадает ни в один CI-прогон | Workflow + теги + selectors | XS, до дня |
| AUD-11 | P2 | test | Selective unit CI не включает зависимых потребителей | Workflow + исходники Melos 8.9.0 | S, 1–2 дня |
| AUD-12 | P2 | process | Обязательная coverage-policy не полностью исполняется CI | Контракт H10 + workflows | S/M, 3–5 дней |
| AUD-13 | P2 | code | Финансовый аудит подменяет correlation ID ID объекта | Чтение write path | S, 1–2 дня |
| AUD-14 | P2 | architectural | Публичная поверхность ядра шире обещанной и не имеет baseline | Баррелы + API-gate | M, 4–8 дней |
| AUD-15 | P3 | process | Onboarding-документы отстают от действующего инструментария | README, pubspec, текущий запуск | S, 1–2 дня |
| AUD-16 | P3 | process | Матрица зависимостей поддерживается в нескольких копиях | Две реализации + канон | S, 1–2 дня |
| AUD-17 | P3 | architectural | Regcontent читает всю историю для проверки одного канала | Чтение query path; без нагрузочного доказательства | S/M, 3–5 дней по триггеру |

## AUD-01 — единый command boundary не гарантирует атомарность результата

**Где:** [IdempotencyMiddleware:62](../../packages/axioma_core/lib/src/commands/middleware/idempotency_middleware.dart#L62), [AuditMiddleware:61](../../packages/axioma_core/lib/src/commands/middleware/audit_middleware.dart#L61), [сборка цепочки:183](../../packages/axioma_core/lib/src/di/providers.dart#L183).

Внешняя идемпотентность делает `find → next → put`. Внутри `next` аудит делает `handler → sink.record`. Если handler уже зафиксировал изменение, а sink упал, receipt не сохраняется. Повтор с тем же ключом снова вызывает handler. Аналогичное окно существует при сбое `put` после успешного handler и аудита. Блокировка через `Expando` сериализует одновременные вызовы в одном процессе, но не закрывает эти окна.

**Доказательство:** `AUD-01` в [architecture_probes_test.dart](https://github.com/axiomasoft/erp-sdk/blob/c739fba5278cf709e0fa90efafd5becd76ffdb87/audits/2026-10-08/evidence/architecture_probes_test.dart) моделирует отказ sink после эффекта. Первый dispatch завершается ошибкой; повтор увеличивает счётчик эффектов до двух. Это проверка общего контракта middleware, а не доказательство двойной финансовой проводки: `Ledger` дополнительно защищает собственный журнал ключом и хэшем внутри транзакции.

**Последствие:** новый handler может правильно следовать интерфейсу `CommandBus`, но оказаться небезопасным при повторе. Каждый продукт вынужден самостоятельно восстанавливать скрытый транзакционный протокол. README core обещает подключение реальных adapters, однако общего исполнимого host-adapter для такого протокола в SDK не обнаружено.

**Рекомендация:** явно разделить команды с транзакционным эффектом в БД и команды с внешним эффектом. Для первых нужен один проверенный способ атомарно фиксировать изменение, audit и устойчивый receipt. Для внешних эффектов использовать уже имеющийся подход durable intent → execution → reconciliation. Согласовать его с запретом вложенной внешней транзакции у `Ledger`; простая обёртка всего dispatch в `db.transaction` несовместима с текущим ledger boundary и опасна для сетевых/аппаратных вызовов.

**Приёмка:** отказ audit/receipt/commit, повтор после перезапуска и два процесса не приводят к повторному эффекту; неизвестный исход остаётся явно неизвестным. **Владелец:** core + data, с проверкой finance/fiscal. **Триггер:** до подключения новых записывающих handlers. Риск инцидента высокий; выигрыш — единая проверенная схема вместо её повторения у каждого потребителя.

## AUD-02 — результат retry не привязан к исходному payload

**Где:** [ключ и поиск receipt:55](../../packages/axioma_core/lib/src/commands/middleware/idempotency_middleware.dart#L55), [IdempotencyStore:27](../../packages/axioma_core/lib/src/commands/middleware/idempotency_middleware.dart#L27).

Идентичность lookup содержит организацию, команду и ключ. В ней нет отпечатка исходного payload; интерфейс `find/put` тоже не принимает такой отпечаток. Запрос с payload `10`, а затем `99` под одним ключом возвращает `10` во второй раз без ошибки. Сценарий исполняется в `AUD-02`.

**Последствие:** случайное переиспользование ключа маскируется под успешную новую операцию. Если receipt содержит данные конкретного запроса или пользователя, требуется также явная политика привязки к инициатору и повторной авторизации возвращаемого результата. Межорганизационный обход этим сценарием не доказан: org входит в ключ.

**Рекомендация:** хранить fingerprint канонического запроса и его версии вместе с receipt; несовпадение возвращать как conflict. Определить, входят ли principal и command schema revision в fingerprint/namespace. Переиспользовать `CanonicalJson` и существующую hash-утилиту; образец уже есть в `Ledger._retry`, где сравнивается `request_hash`.

**Приёмка:** одинаковые payload возвращают прежний результат; отличающиеся payload, смена организации и значимые изменения principal/version проверяются отдельно. **Владелец:** core. **Триггер:** рядом с AUD-01 или до новых внешних consumers. Основной риск — неверно подтверждённый результат операции.

## AUD-03 — bootstrap не гарантирует rollback при исключении

**Где:** [KernelBootstrap:174](../../packages/axioma_core/lib/src/lifecycle/kernel_bootstrap.dart#L174), [buildContext:204](../../packages/axioma_core/lib/src/lifecycle/kernel_bootstrap.dart#L204), [DI missing override](../../packages/axioma_core/lib/src/di/providers.dart#L20).

Стадии и запуск scheduler перехватывают только `Exception`. Проект широко использует `StateError` и `ArgumentError`; они проходят мимо этой ветки. `_buildContext()` вообще выполняется вне блока обработки ошибок. Реальный пример — отсутствующий override в DI после открытия БД и активации plugins.

**Доказательство:** два probes вызывают `StateError` из migration stage и из `buildContext`. Оба завершаются исключением без единого `stop` ранее завершённых стадий.

**Последствие:** остаются instance locks, соединения и подписки; повторный запуск в том же процессе может оказаться невозможен. Наличие корректного rollback для `Result.failure` не закрывает эти сценарии.

**Рекомендация:** охватить весь startup протокол одной гарантией cleanup при любом непройденном запуске. Ошибки программирования можно повторно выбрасывать после cleanup; не требуется превращать все ошибки в retryable infrastructure failure. Сохранять исходную причину и отдельно диагностировать ошибки cleanup.

**Приёмка:** failure/Exception/StateError на каждой стадии, в context builder и scheduler start освобождают уже приобретённые ресурсы ровно один раз. Включить сценарий повторного открытия файловой SQLite после неуспешного bootstrap. **Владелец:** core. **Триггер:** до продуктового bootstrap. Риск отказа доступности высокий.

## AUD-04 — lifecycle не ждёт выполняющиеся фоновые задачи

**Где:** [Timer.periodic:54](../../packages/axioma_core/lib/src/profiles/scheduler/in_process_scheduler.dart#L54), [stop:86](../../packages/axioma_core/lib/src/profiles/scheduler/in_process_scheduler.dart#L86), [shutdown](../../packages/axioma_core/lib/src/lifecycle/shutdown.dart).

Тики запускают `_run` через `unawaited`. `stop()` только отменяет таймеры; завершение уже запущенных futures не отслеживается. Kernel после этого закрывает остальные ресурсы. Периодические задачи также могут перекрываться, когда длительность задачи больше интервала. Ошибка task не получает локальной обработки scheduler.

**Доказательство:** один probe удерживает задачу через Completer и показывает, что `stop` уже завершился; второй одновременно удерживает два вызова одной periodic task. Это детерминированные сценарии с барьерами, а не вывод из одного большого файла.

**Рекомендация:** определить политику overlap per task — например, serial/coalesce для sync/flush; вести набор активных executions. `stop` должен закрыть admission, отменить будущие тики и дождаться активных задач в явном бюджете. При истечении бюджета требуется понятный результат shutdown и сохранение durable recovery, а не обещание успешного завершения. CommandBus также нуждается в определённом host drain для уже принятых команд перед закрытием БД.

**Приёмка:** БД не закрывается до окончания допущенной задачи; один task не запускается повторно при serial policy; исключения наблюдаемы; поведение timeout проверено. **Владелец:** core / host lifecycle. **Триггер:** до периодического sync, printing или maintenance в продукте. Риск — выполнение на уже закрытых ресурсах и повторяющиеся внешние вызовы.

## AUD-05 — authorized data capability раскрывает исходный host capability

**Где:** [OrgDataAccess.authorized:11](../../packages/axioma_data/lib/src/tenancy/org_data_access.dart#L11), [public database:52](../../packages/axioma_data/lib/src/tenancy/org_data_access.dart#L52), [ADR-101](../../docs/adr/ADR-101.md).

Authorized-фасад запрещает `finance`, `sync`, tax storage и authority. Но у того же объекта публично доступно поле `database`. Через `authorized.database.forOrganization(otherOrg)` можно создать новый неавторизованный host-фасад и получить защищённые storage capabilities.

**Доказательство:** probe создаёт фасад org A с deny-PDP, проверяет отказ `restricted.finance`, затем через `restricted.database` читает существующую party org B и получает `FinanceStorage`. Чтение выполнено на настоящей SQLite с composition SDK, а не через mock SQL.

**Граница вывода:** это обход ограничения объектного интерфейса для Dart-кода, уже получившего соответствующий объект и доступ к SDK типам. Это не доказательство обхода удалённого HTTP endpoint, не эксплойт PostgreSQL RLS и не требование изолировать произвольный native plugin внутри одного процесса. Принятый compiled-plugin trust model сохраняется.

**Рекомендация:** отделить ограниченный `DataAccess` от host storage authority как два runtime-типа. Ограниченный объект не должен предоставлять путь к исходному database, смене org и выдаче trusted repositories. Простого изменения статического return type недостаточно, если фактический объект можно привести к прежнему публичному типу. Проверить также доступные через repositories поля `access`.

**Приёмка:** публичный граф объектов от authorized facet не выдаёт database/host scope; denied и cross-org чтение остаётся denied на SQLite и PG. **Владелец:** data + authz. **Триггер:** до передачи фасада пользовательскому или plugin-контексту. Риск ошибки интеграции высокий.

## AUD-06 — ложное подтверждение постановки offline-действия в очередь

**Где:** [AssistantOrchestrator:240](../../packages/axioma_assistant/lib/src/orchestration/orchestration.dart#L240), [существующий offline unit-тест](../../packages/axioma_assistant/test/unit/orchestration_test.dart).

При offline Tier 2+ вызывается `queueOffline?.call(...) ?? Future<void>.value()`, после чего всегда возвращается `queuedReconfirmation`. При отсутствии sink ничего не сохраняется. Более того, штатный unit-тест закрепляет именно такое поведение без durable adapter.

**Доказательство:** `AUD-06` показывает `queueOffline == null`, результат queued и отсутствие исполнения. После завершения turn в SDK нет сохранённого предложения, которое можно найти после reconnect.

**Рекомендация:** отсутствие sink должно давать явный blocked/unavailable результат. Queued возвращать только после подтверждения durable write; полезно вернуть ID созданного предложения в типизированном результате. Существующий `AssistantPendingActions` уже предоставляет нужную механику, новый механизм очередей не нужен.

**Приёмка:** null sink, отказ записи, успешная запись и restart/reconnect проверяются раздельно; статус queued всегда связан с доступным proposal ID. **Владелец:** assistant. **Триггер:** ближайшее подключение offline UX. Риск — незаметная потеря ожидаемой пользователем операции.

## AUD-07 — отказ одного print job блокирует все последующие

**Где:** [PrintDispatcher:146](../../packages/axioma_receipt/lib/src/dispatcher.dart#L146), [authorize:172](../../packages/axioma_receipt/lib/src/dispatcher.dart#L172), [pending order](../../packages/axioma_data/lib/src/repositories/sync.dart#L619).

Обработка выбранных заданий идёт последовательно. Отказ `authorize` или mismatch profile revision выходит из всего прохода без перевода этого задания в состояние, исключённое из pending scan. На следующем проходе та же ранняя запись снова останавливает очередь.

**Доказательство:** `AUD-07` ставит два задания от разных пользователей одному принтеру, отзывает право первого и дважды запускает drain. Второе всё ещё queued, вызовов принтера ноль. На fiscal path имеется сходный общий цикл и ряд throw до terminal transition; это кандидат для отдельной проверки, а не автоматически второй доказанный дефект.

**Рекомендация:** ввести явный job-local blocked/rejected/manualRecovery переход для такого отказа и решить, допускается ли обработка следующего задания. Если порядок обязателен, surfaced device-blocked состояние и operator action должны быть частью контракта. Не обходить авторизацию и не повторять uncertain external effects.

**Приёмка:** revoked actor и смена профиля не порождают молчаливый бесконечный retry первого job; разрешённое следующее задание либо выполняется, либо очередь объяснимо заблокирована. **Владелец:** receipt; review аналогии — fiscal. **Триггер:** до multi-user print worker. Риск — недоступность печати для остальных пользователей.

## AUD-08 — data имеет одну чрезмерно широкую область приватности

**Где:** [27 part directives](../../packages/axioma_data/lib/src/db/axioma_database.dart#L25), [метрики](https://github.com/axiomasoft/erp-sdk/blob/c739fba5278cf709e0fa90efafd5becd76ffdb87/audits/2026-10-08/evidence/inventory.json).

28 файлов и 7 522 строки разделяют одну Dart library и доступ ко всем `_private` именам. В ней одновременно находятся schema lowering, migrations, tenant repositories, finance/tax storage, sync и durable jobs, reporting, projections и ETL. Весь data содержит 11 165 строк `lib`; текущая композиция связывает большую их часть. За последние 100 коммитов data barrel менялся 12 раз, основной facade — 11. Частота изменений — сигнал места для рассмотрения, не измерение числа инцидентов.

**Последствие:** SQL скрыт от потребителей успешно, но внутри data почти нет проверяемых границ. Изменение reporting или fiscal queues требует понимания общего private namespace и состояния транзакции. Публичный facade пополняется domain-specific возможностями.

**Рекомендация:** сначала устранить AUD-05, затем выделять внутренние библиотеки по уже существующим обязанностям. Сохранить `axioma_data` единственным владельцем SQL; внутренний storage kernel не экспортировать. Первый разумный срез — вынести durable jobs/authority из `repositories/sync.dart`, где они смешаны с transport outbox/inbox. Следующие — reporting и migration/ETL. Не создавать отдельный пакет на каждый repository и не добавлять пустые forwarding interfaces.

**Приёмка:** публичные сценарии и транзакционные свойства остаются прежними; число межмодульных private связей сокращается; targeted suites SQLite/PG проверяют каждый перенос. **Владелец:** data. **Триггер:** после correctness-работ, по одному срезу при его развитии. Главный эффект — локализация изменений; большого переписывания не требуется.

## AUD-09 — lint проверяет файл баррела вместо экспортированного интерфейса

**Где:** [_isBarrel:50](../../tools/axioma_lints/lib/src/no_dynamic_public.dart#L50), [реальный AxfCompiler](../../packages/axioma_ui/lib/axf/compiler.dart#L20), [CommandRegistry.spec](../../packages/axioma_core/lib/src/commands/command_registry.dart#L103).

Линт `axioma_no_dynamic_public` проверяет declaration только тогда, когда declaration физически находится в `lib/<package>.dart`. Основные баррелы SDK состоят из `export`, поэтому типы и методы в `src/` обходят эту проверку. Публичные `Map<String, dynamic>` и `CommandSpec<dynamic, dynamic>` уже существуют.

**Доказательство:** [lint_export_probe](https://github.com/axiomasoft/erp-sdk/blob/c739fba5278cf709e0fa90efafd5becd76ffdb87/audits/2026-10-08/evidence/lint_export_probe/lib/axioma_export_probe.dart) содержит положительный контроль прямо в барреле и аналогичный dynamic в реэкспортированном `src/model.dart`. [Вывод анализатора](https://github.com/axiomasoft/erp-sdk/blob/c739fba5278cf709e0fa90efafd5becd76ffdb87/audits/2026-10-08/evidence/lint-export-probe.log) содержит два diagnostics только для inline-контроля, ни одного для экспортированного объявления. Шесть штатных lint-тестов при этом проходят.

**Рекомендация:** анализировать экспортированное namespace через analyzer elements с учётом show/hide и транзитивных exports. Не запрещать dynamic глобально во внутренних codec/FFI участках. Уточнить принятые исключения публичной AXF authoring surface; текущий канон абсолютнее реализации.

**Приёмка:** fixtures покрывают direct declaration, export, reexport, show/hide, getter/constructor/typedef, inferred dynamic и разрешённый внутренний dynamic. **Владелец:** tools/axioma_lints. **Триггер:** ближайшее изменение публичного интерфейса. Риск — незаметное ослабление типового контракта.

## AUD-10 — FX-policy regression полностью выпадает из CI

**Где:** [тег sqlite](../../packages/axioma_finance/test/fx_policy_test.dart#L1), [test:unit и test:sqlite](../../pubspec.yaml#L39), [CI unit](../../.github/workflows/ci.yaml#L79).

`fx_policy_test.dart` имеет library tag `sqlite`. Unit-прогон исключает sqlite/pg/property/golden. `test:sqlite` перечисляет authz, data, fiscal, receipt и tax, но не finance. Property-прогон finance выбирает только property; golden workflow — только tax. Следовательно, этот FX-тест не выбран ни одним текущим workflow, включая full push.

**Предмет потерянной проверки:** exact-date rate/source, minor exponents разных валют, отказ при отсутствии policy/reference. Это содержательный регрессионный тест, а не пустой smoke. В локальном полном native-прогоне аудита он исполнен успешно.

**Рекомендация:** исправить текущий selector и добавить небольшую проверку того, что каждый объявленный tag попадает хотя бы в один lane. Лучше формировать матрицу по inventory/metadata, чем разносить списки пакетов по командам вручную.

**Приёмка:** deliberate failure FX-теста делает CI красным; тестовая матрица не допускает невыбранных tagged suites. **Владелец:** CI + finance. **Триггер:** немедленно при следующей работе с CI. Низкая стоимость, высокий эффект против регрессий.

## AUD-11 — изменение общей зависимости не запускает все проверки потребителей

**Где:** [MELOS_DIFF](../../.github/workflows/ci.yaml#L71), [unit exec:81](../../.github/workflows/ci.yaml#L81).

На PR unit-команды используют `--diff`, но не `--include-dependents`. В установленном Melos 8.9.0 `PackageFilters.includeDependents` по умолчанию false; соответствующий filter добавляет consumers только по явному флагу. Изменение core может не запустить unit-поведение mcp/assistant, хотя они продолжают компилироваться. Full analyze, фиксированные DB/property lanes и contract-plugin suite частично страхуют этот риск, но не исполняют все consumer behaviors. Full push на main обнаруживает проблему позже PR.

**Рекомендация:** использовать downstream closure для изменённых пакетов. Для root lockfile, shared analysis/CI configuration и генераторов определить fallback на весь затронутый workspace. Проверить scope собственными fixtures списка выбранных пакетов, не только положиться на наличие флага.

**Приёмка:** PR только с изменением core выбирает unit suites соответствующих consumers; root dependency/toolchain change не выбирает пустой набор. **Владелец:** CI. **Триггер:** до следующего рефакторинга общих модулей. Риск — зелёный PR при поведенческой регрессии в зависимом пакете.

## AUD-12 — coverage-политика существует отдельно от CI

**Где:** [H10 §2](../../docs/contracts/test-perf-strategy.md#2-coverage-policy-и-dod), [.github/workflows/ci.yaml](../../.github/workflows/ci.yaml).

H10 требует per-package ≥80%, для data/authz/tax/finance/fiscal/receipt ≥90%, и явные исходы изменений инвариантов. В workflows присутствуют coverage scripts для utils/events/contracts. Аналогичного обязательного расчёта/пороговой проверки остальных пакетов в текущем CI нет. Архивные P9 receipts содержат отдельную приёмку coverage; это историческое доказательство, а не автоматический gate для нового PR.

**Граница вывода:** актуальный процент покрытия критических пакетов этим аудитом не измерялся. Замечание не утверждает, что он ниже порога. Установлен разрыв enforcement.

**Рекомендация:** подключить общий расчёт покрытия выбранных пакетов и проверить сохранение denominator, исключение только согласованного generated code и объединение нужных test lanes. Сохранить существующую policy, либо отдельно пересмотреть её как архитектурное решение; не опускать порог ради зелёного CI. Добавить failure-oriented contract scenarios AUD-01…07, которым строковый процент не является заменой.

**Приёмка:** временное выпадение исполняемых critical lines или исключение critical suite проваливает CI; отчёт привязан к текущему HEAD и пакетам. **Владелец:** H10 / SDK validation. **Триггер:** вместе с CI-исправлениями до крупных переносов data.

## AUD-13 — финансовый audit теряет исходную correlation

**Где:** [FinanceContext.audit:92](../../packages/axioma_finance/lib/src/application/context.dart#L92), [correlation_id:106](../../packages/axioma_finance/lib/src/application/context.dart#L106).

Финансовый audit записывает `correlation_id: objectId`. `FinanceContext` не принимает command correlation, хотя запись содержит actor/action и выполняется в правильной финансовой транзакции. Один business object и trace запроса — разные идентичности. Связь UI/MCP → command → financial audit не сохраняется этим полем автоматически.

**Рекомендация:** передавать типизированную correlation от command boundary; при необходимости также causation/command ID. `objectId` оставить в `object_id`. Для системных команд mint root в одном существующем EnvelopeFactory, не создавать независимый идентификатор внутри финансового storage.

**Приёмка:** цепочка human/AI command → ledger → audit имеет один root correlation; ID объекта отличается и остаётся отдельно; retry сохраняет понятную связь с исходным эффектом. **Владелец:** finance + core. **Триггер:** подключение продуктового аудита и диагностических traces. Риск — потеря связности расследования, не нарушение баланса проводки.

## AUD-14 — публичный host interface шире заявленного

**Где:** [канон §3.3](https://github.com/axiomasoft/erp-sdk/blob/73cf647462003aee38d9df15b08326fa71d16c4b/plans/erp/02_Codebase_Architecture.md#33-public-api-surface-пакетов), [core barrel](../../packages/axioma_core/lib/axioma_core.dart), [data barrel](../../packages/axioma_data/lib/axioma_data.dart), [API baseline index](../../tools/api_baselines/index.json).

Канон перечисляет context implementation/middleware, dialect mechanics и внутренние схемы как закрытые детали. Реальные баррелы экспортируют `AxiomaContextImpl`, отдельные middleware, schema modules/policies и множество host storage типов; UI экспортирует compiler и конкретные adapters. Часть расширений оправдана нынешним composition root, но новая фактическая host surface не собрана в единый перечень обещаний. API baseline содержит только пять contracts-пакетов; для 16 private host packages аналогичного обозримого diff нет.

**Последствие:** внутреннее изменение может потребовать одновременной правки продукта, а review не увидит её как изменение интерфейса. Публичность класса заставляет поддерживать его конфигурационные и транзакционные предпосылки, даже если implementation небольшой.

**Рекомендация:** разделить supported module interface, host composition interface и внутреннюю реализацию; сверить это с ADR. Сохранять нужные host seams, остальные помечать internal/experimental или выводить из экспорта по совместимому переходу. Добавить host API inventory/diff с более мягкой политикой, чем строгие public contracts. Не удалять exports механически по старой таблице.

**Приёмка:** каждый экспорт имеет назначенного потребителя и категорию стабильности; reviewer видит public/host delta; compiled example и реальные host composition tests подтверждают совместимость. **Владелец:** SDK API + владельцы пакетов. **Триггер:** перед AUD-08 и первым релизом для нескольких продуктов.

## AUD-15 — документы запуска и комментарии отстают от реализации

**Где:** [README «Стек»](../../README.md), [актуальный pubspec](../../pubspec.yaml), [core README](../../packages/axioma_core/README.md), [data README](../../packages/axioma_data/README.md), [fiscal README](../../packages/axioma_fiscal/README.md).

README упоминает Dart 3.12+/Flutter 3.44 и Melos 7; workspace и CI используют другую линию. Во многих pubspec сохранён временный комментарий «не подключать custom_lint до P1.6», хотя уже действует native plugin. Некоторые README/barrel comments всё ещё объявляют поверхность пустой до P2+. Главная навигация ведёт к прежним спецификациям без столь же явного предупреждения, как CLAUDE.md. Ссылки существуют; проблема именно в нормативном статусе и актуальности, а не в битых файлах.

В текущем окружении pinned Flutter отсутствует, `.dart_tool/package_config.json` содержит четыре несуществующих Flutter root URI. Нормальный `dart test` и API extractor поэтому не запускаются. Это **локальное ограничение**, не доказательство поломанного CI: имеющийся Dart позволил выполнить native tests обходным прямым запуском resolved runner.

**Рекомендация:** краткий актуальный bootstrap/preflight с проверкой Dart/Flutter pair, resolved roots, PG и отдельного graph инструментов. Версии брать из одного поддерживаемого источника; исторические handoff paths оставить историческими. Обновить только активную документацию и временные комментарии.

**Приёмка:** новый checkout приводит к однозначной команде bootstrap либо понятной missing-tool diagnostic; obsolete scaffold claims отсутствуют. **Владелец:** SDK maintainers. **Триггер:** ближайшее обновление onboarding. Эффект — меньше ошибочных действий и времени на диагностику.

## AUD-16 — матрица слоёв имеет несколько ручных реализаций

**Где:** [kAllowedDirect](../../tools/dep_graph_check/lib/dep_graph_check.dart#L9), [_direct в IDE lint](../../tools/axioma_lints/lib/src/dep_matrix.dart#L12), [канон §3.1](https://github.com/axiomasoft/erp-sdk/blob/73cf647462003aee38d9df15b08326fa71d16c4b/plans/erp/02_Codebase_Architecture.md#31-нормативный-граф-пакетов).

Текущие копии согласованы, executable graph check проходит. Однако следующее изменение требует независимо синхронизировать таблицу, CLI checker и analyzer plugin, находящиеся в разных dependency graphs. Расхождение приведёт к разным решениям IDE и CI. Текущий дрейф не заявляется.

**Рекомендация:** один машиночитаемый descriptor или проверяемая генерация обеих реализаций и документационной таблицы. Альтернатива с меньшим вмешательством — parity-test двух нормализованных матриц. Не сливать два analyzer dependency graphs только ради общей константы: они разделены осознанно.

**Приёмка:** несогласованная смена ребра или числа пакетов обнаруживается автоматически. **Владелец:** architecture tooling. **Триггер:** следующее изменение графа. Риск текущего инцидента низкий; выигрыш — меньше точек ручного сопровождения.

## AUD-17 — проверка regulatory state зависит от размера всей истории

**Где:** [RegulatoryClient._floors:98](../../packages/axioma_regcontent/lib/src/application/regulatory_client.dart#L98), [_verificationTime:133](../../packages/axioma_regcontent/lib/src/application/regulatory_client.dart#L133), [RegcontentStorage.rows:49](../../packages/axioma_data/lib/src/repositories/regcontent.dart#L49).

Версионные floors и доверенное время читают целые `regc_tuf_state` и `regc_apply_log`, затем фильтруют jurisdiction/channel в Dart. Верификация выполняет оба обхода, apply повторяет их под writer lock; дополнительные проверки вновь читают историю. С ростом числа пакетов и каналов стоимость растёт по всей истории. Надёжность anti-rollback за счёт append-only log здесь полезна и должна сохраниться.

**Граница вывода:** численный production bottleneck не измерен. Это подтверждённая форма запроса и условная оптимизация, не доказанный NFR failure.

**Рекомендация:** сначала измерить сценарии с 1/10/100 тыс. applied records и несколькими каналами; затем дать data точные операции `trustState(jurisdiction, channel)`/`appliedPackage(id)` с фильтрацией и индексами. Историю использовать для восстановления и проверки материального state; не удалять audit evidence и не ослаблять монотонный trusted time.

**Приёмка:** anti-rollback, clock rollback и restart cases одинаковы до/после; ограниченная выборка не зависит от чужих каналов; время writer lock измерено. **Владелец:** regcontent + data. **Триггер:** превышение согласованного apply budget или планируемый рост каталога. При текущем малом объёме допустимо отложить.
