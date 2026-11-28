# Архитектура: текущее состояние и целевое улучшение

## 1. Граница аудита и критерий качества

Рассмотрены все **16 пакетов ядра и 5 contracts-пакетов**, корневая конфигурация, шесть workflows, custom lints, dependency/API tools, examples, активные архитектурные документы, ADR и границы завершённого ERP-IMPL. Spikes и архив использовались для понимания принятых решений; исторические копии исходников не смешивались с исполняемым SDK. Сгенерированные FFI bindings не оценивались как рукописный архитектурный долг.

Это полный аудит основных архитектурных аспектов репозитория с инвентаризацией всех пакетов и углублённым чтением критических путей. Он не означает построчное доказательство корректности всех файлов, независимый pentest, проверку действующего законодательства или продуктовую сертификацию. Подробные границы запуска находятся в [03-validation.md](03-validation.md).

Требование «идеальная архитектура» здесь переводится в проверяемые свойства: безопасное завершение и повтор операции, явная передача полномочий, соответствие public interface фактическим гарантиям, локальность изменений и автоматическое обнаружение нарушений. Количество классов, слоёв и используемых паттернов само по себе не является показателем качества.

## 2. Измеренный состав

| Метрика | Результат | Метод и ограничение |
|:--|--:|:--|
| Tracked files | 3 564 | `git ls-files`; включает большой архив реализации |
| Основные пакеты | 21 | `packages/axioma_*` и `contracts/axioma_*` |
| Dart-файлы в lib этих пакетов | 252 | Исключены `*.g.dart`, `*.freezed.dart` |
| Строки lib | 40 409 | Физические строки вместе с документацией; не метрика сложности |
| Dart-файлы под test | 161 | Включает test helpers; это не число test cases |
| Строки под test | 25 802 | Без suffix-generated files |
| Фактические межпакетные import/export edges | 52 | AST direct URI graph; основные lib, без test/dev dependencies |
| Циклы в этом графе | 0 | Обход AST-графа; отдельный canonical dependency check также PASS |
| Data library с общим private namespace | 28 файлов / 7 522 строки | Основной файл и 27 `part` |
| Всего lib в data | 51 файл / 11 165 строк | Около 28% измеренного lib-кода основных пакетов |

Исходные данные: [inventory.json](https://github.com/axiomasoft/erp-sdk/blob/c739fba5278cf709e0fa90efafd5becd76ffdb87/audits/2026-10-08/evidence/inventory.json), [imports-ast.json](https://github.com/axiomasoft/erp-sdk/blob/c739fba5278cf709e0fa90efafd5becd76ffdb87/audits/2026-10-08/evidence/imports-ast.json), [architecture-signals.json](https://github.com/axiomasoft/erp-sdk/blob/c739fba5278cf709e0fa90efafd5becd76ffdb87/audits/2026-10-08/evidence/architecture-signals.json). Парсер analyzer не обнаружил синтаксических diagnostics в анализируемых файлах. Conditional URI alternatives отдельно не разворачивались; dependency gate проверяет допустимость pubspec edges.

AST использован намеренно: регулярное выражение первоначально увидело ложное ребро CLI → dev_sdk внутри шаблона генерируемого плагина. После проверки настоящих directives оно исключено. Вывод о циклах сделан по AST, а не по текстовому grep.

Наибольшее число прямых потребителей в фактических imports: contracts — 17, utils — 13, data — 8. Это ожидаемые общие модули. Их ширина сама по себе не дефект; она объясняет важность consumer CI и аккуратной эволюции интерфейсов.

## 3. Слои и композиция

Упрощённая карта ниже показывает направление основных разрешённых зависимостей. Полная матрица — в каноне §3.1; реальные прямые import/export edges — в evidence.

```mermaid
flowchart BT
  C[contracts: values, context facets]:::pub
  M[module_api: manifests, plugin contract]:::pub --> C
  U[utils: money, IDs, JSON, expressions] --> C
  E[events] --> U
  K[core: lifecycle, commands, DI] --> E
  K --> M
  D[data: SQL, schema, scoped storage] --> K
  T[tax: pure calculation, resolver] --> D
  F[finance: ledger, periods, FX] --> T
  RC[regcontent: verified content] --> T
  A[authz: PDP and persistence] --> D
  S[sync] --> D
  P[plugins] --> K
  MC[mcp] --> K
  AI[assistant] --> MC
  AI --> D
  R[router] --> K
  UI[ui] --> R
  FI[fiscal] --> T
  PR[receipt] --> D
  DR[dev_runtime]:::pub --> M
  CLI[cli]:::pub --> M
  DEV[dev_sdk]:::pub --> DR
  DEV --> CLI
  classDef pub fill:#eef6ef,stroke:#477850
```

Граф решает существенную проблему: core/router/UI/MCP получают `Authz` как contract facet и не зависят от concrete authz package. Цикл `core → authz → data → core` не возникает. Plugins регистрируют contributions через owning adapters. Денежная математика и canonical JSON находятся в utils; domain-код не нуждается во Flutter.

`axioma_data` остаётся единственной точкой SQL в текущем production lib. Проверка известных raw SQL entry points вне data не дала совпадений. Это узкое наблюдение, дополненное чтением критических путей и native lints; оно не является универсальным доказательством отсутствия любой возможной SQL-строки.

Корневой workspace дополнительно включает tools/dep_graph_check и два examples. `tools/axioma_lints` имеет отдельный dependency graph с analyzer 14.4.0; workspace CLI — analyzer 13.3.0. Разделение обусловлено принятым toolchain и не требует механического устранения.

## 4. Состояние каждого пакета

Число тестовых файлов включает вспомогательные Dart-файлы. Динамические результаты приведены отдельно, чтобы размер suite не подменял качество проверок.

| Пакет | lib LOC | test files | Оценка роли и основной следующий шаг |
|:--|--:|--:|:--|
| axioma_contracts | 2 191 | 5 | Хорошее общее основание values/facets; сохранять отсутствие реализации и обязательный API baseline. Расширения authz/sync рассматривать как стабильные контракты. |
| axioma_module_api | 468 | 3 | Нормативный manifest parser отделён от runtime plugin registry; поддерживать один parser и строгую wire-валидацию. |
| axioma_dev_runtime | 878 | 2 | FakeAxiomaContext полезен для независимой разработки; contract tests не должны обещать host atomicity, отсутствующую в реальном runtime. |
| axioma_cli | 751 | 3 | Проверяет artifact paths, symlinks, manifest и API. Улучшить диагностику unavailable toolchain; текущий API-check ограничен отсутствующим Flutter. |
| axioma_dev_sdk | 7 | 2 | Осознанный meta-package с exact pins четырёх contracts, а не лишний абстрактный слой. Проверять согласованность train. |
| axioma_utils | 1 163 | 9 | Точное money/decimal, canonical JSON, clock/IDs, bounded expressions. Сохранять предметно нейтральным; не превращать в склад доменных сервисов. |
| axioma_events | 319 | 4 | Небольшой in-process bus, явные owners и отмена subscriptions. Для медленных consumers нужен host policy по backlog и shutdown; bus не обещает durable delivery. |
| axioma_core | 1 836 | 7 | Правильная центральная точка dispatch, DI и readiness. Наивысший приоритет — AUD-01…04. |
| axioma_data | 11 165 | 32 | Сильные schema/tenant/temporal механизмы и реальные DB suites. Устранить capability escape (AUD-05); затем уменьшать shared library (AUD-08). |
| axioma_authz | 3 152 | 12 | Общий deny-by-default PDP, snapshots и resource/query checks. Сохранять единство решения и явное обновление committed policy state host-ом. |
| axioma_tax | 4 568 | 29 | Чистый engine отделён от read port, temporal content и bounded LRU. Сильные property/golden tests; freshness между процессами — обязанность согласованного host protocol. |
| axioma_regcontent | 2 109 | 9 | Хорошо разделены parse/verify/apply, доверенный capability и staged golden. Улучшить точность storage queries при росте истории (AUD-17). |
| axioma_finance | 2 272 | 6 | Локальная транзакционная идемпотентность сильнее общей core-механики. Сохранить ledger ownership; исправить correlation и CI FX lane (AUD-10/13). |
| axioma_sync | 981 | 5 | Bounded protocol, explicit acknowledgments, parking, fencing и retry classification. Согласовать drain с host shutdown; не добавлять автоматическую authority election. |
| axioma_plugins | 617 | 3 | Компилируемые плагины, org-scoped activation, owner cleanup и recovery failed cleanup. Composition остаётся доверенным host-кодом. |
| axioma_mcp | 1 025 | 3 | Resource/actor/arguments/revision-bound confirmations и command-only writes. Большой HostMcpRegistry делить только по реальному policy/codec seam, сохранив один PEP. |
| axioma_assistant | 1 264 | 7 | Frozen write scope, budgets, cancellation, fresh confirmation и pending-actions queue. Исправить false queued (AUD-06); отделить proposal receipt от прогресса UI. |
| axioma_router | 140 | 3 | Небольшой semantic intent resolver с tenant/PDP/capability checks. В lib нет зависимости на Flutter API; возможное облегчение pubspec — малая будущая оптимизация, не блокер. |
| axioma_ui | 2 044 | 6 | Host-owned slots и tokens, finite AXF blocks, vendor adapters. Согласовать actual compiler exports с typing rule (AUD-09/14). Flutter-тесты сейчас не запускались. |
| axioma_fiscal | 3 020 | 9 | Durable FSM и reconciliation до retry — верный подход к неизвестному внешнему эффекту. HIL остаётся внешней приёмкой; рассмотреть отказ отдельного queue item и drain. |
| axioma_receipt | 439 | 2 | PrintAccepted отделён от physical PrintConfirmed; immutable bytes и profile binding. Исправить обработку job-local denial (AUD-07). |

Приватный `packages/agentools_bridge` находится в локально игнорируемом контуре и не входит в tracked SDK/workspace. Его наличие выявлено при инвентаризации, но он не включён в 21 пакет, итоги форматирования SDK и архитектурные выводы об исполняемом ядре. Интеграционные исходники не менялись.

## 5. Инварианты и надёжность

| Контракт | Наблюдение аудита | Практический вывод |
|:--|:--|:--|
| I1, I7: баланс и точные деньги | Ledger балансирует functional minor amounts; utilities используют checked integer/BigInt/decimal; native/property tests проходят | Сохранить представление; не предлагать double или вычисление денежного округления в SQL |
| I2: append-only | Schema/storage guards, ledger/reversal и audit paths; реальные DB tests проходят | Не подменять audit disposable telemetry и не удалять историю при оптимизации |
| I3, I4: temporal | supersede, overlap guards, rollback, knowledge time; 500-sequence tests на двух БД | Удачный глубокий модуль; не распространять temporal update на вызывающий код |
| I5, I6, I9: post contract | Версионные ссылки, period/account checks в finance, отдельная транзакция ledger | Сохранить ownership при AUD-01; generic outer transaction не добавлять вслепую |
| I8: tenant isolation | Scoped predicates, composite refs и PG RLS проверяются; AUD-05 нарушает ограничение выдаваемого интерфейса | DB guards и безопасная capability composition нужны одновременно |
| I10, I11: regulatory content | Strict field validation, legal-source refs, signed candidate, staged verification | Это техническое доказательство обработки данных; правовая корректность production pack вне аудита |
| I12: reversal neutrality | Finance/property suites проверяют нейтральность и version grain | Сохранить модель сторно; не заменять обновлением исходной проводки |
| Command single write surface | Центральная цепочка существует, но AUD-01/02 раскрывают скрытые требования к handlers | Поднять требуемый протокол до явного, тестируемого interface |
| Lifecycle | Readiness и обратный порядок cleanup есть, но не все failures/drain покрыты | AUD-03/04 исправить до структурных переносов |

Наличие нескольких собственных FSM — не автоматическая причина сделать общий «workflow engine». Fiscal, print и assistant имеют разные доказательства external effect и правила безопасного повторения. Обобщать следует уже общий durable storage, а предметные переходы сохранять у владельцев.

## 6. Trust, I/O, privacy и supply chain

Наблюдаемые сильные решения:

- Authz callbacks получают доверенные subject/resource/context; authorization и obligations проверяются до effect. Неизвестные зависимости не дают allow по умолчанию.
- MCP confirmation связывается с tool, tenant, actor, argument hash, resource revision и policy. Неподписанные model suggestions не создают полномочий. Tier 3 имеет post-hoc review port.
- HTTP sync ограничивает envelope 100 items / 4 MiB, acknowledgment — 64 KiB; transports ограничивают время, отключают redirects и проверяют допустимый endpoint. LLM adapter также ограничивает bytes/time и возвращает конечный набор безопасных ошибок.
- Content parser отклоняет неизвестные поля, неподдерживаемые файлы и некорректную структуру. ZIP reader ограничивает реальное распаковывание, проверяет CRC и unsafe entries. TUF состояние сверяется при apply повторно под writer lock.
- Telemetry отделена от audit. Allowlist operational fields, opt-in и cipher-required contour не должны разрушаться ради удобства логирования.
- Plugins статически скомпилированы; unload удаляет contributions, но не является sandbox для уже выполняемого произвольного native-кода. Это принятая граница доверия.

Основные изменения trust contract нужны в AUD-05 и атомарном command protocol. P1 не означает, что подтверждена внешняя эксплуатация; у каждого замечания описан необходимый доступ и сценарий.

Внешняя актуальность CVE, состояние upstream-проектов и последние версии зависимостей не проверялись; утверждения «уязвимостей нет» или «пакеты устарели» не делаются. Для текущего архитектурного вывода достаточно установленного source/lock graph. Перед выпуском полезна отдельная проверка advisory по конкретному lockfile. Broad replacement зависимостей без доказанного ограничения не рекомендуется.

## 7. Производительность и эксплуатация

У data есть реальные reporting limits, tenant/filter lowering, query authorization freshness, rollup watermarks и source-prefix проверки. У tax есть bounded LRU с generation invalidation. У sync/queues имеются ограниченные batch scans, deadlines и explicit unknown outcomes. Это полезные ограничения, их следует сохранить.

Рассмотрены `tools/perf` и его методика: warm/cold разделены, samples и environment фиксируются, SQL fixtures честно названы упрощёнными. Прогон correctness-tests harness не является новым production benchmark. Не выводить продуктовый SLA из старого SP-17 или текущей общей машины с другими containers.

Первый кандидат на измерение роста — AUD-17. Второй — отставание in-process event subscribers: async fan-out сейчас не ограничивает число незавершённых callbacks. Это потенциальное ограничение при нагрузке, не установленная текущая утечка; определить допустимый backlog/coalesce/drop policy у реального consumer до введения общей очереди.

Число shared library parts, повторные JSON decode и размеры отдельных файлов — сигналы стоимости сопровождения. Они не доказывают slow query, расход памяти или необходимость caches. Менять их по измеримому change/performance сценарию.

## 8. Целевой интерфейс без смены стека

```mermaid
flowchart LR
  Host[Trusted composition root] --> Admission[Command admission: identity, authz, fingerprint]
  Admission --> Tx[Transactional DB command + audit + receipt]
  Admission --> Intent[Durable external intent + reconciliation]
  Host --> Restricted[Restricted tenant DataAccess]
  Host --> Trusted[Host storage authority]
  Restricted --> Reads[Authorized repositories]
  Trusted --> Kernel[Private data storage kernel]
  Reads --> Kernel
  Kernel --> DB[(SQLite / PostgreSQL)]
  Life[Lifecycle supervisor] --> Admission
  Life --> Workers[Tracked scheduler / queue workers]
  Life --> Close[Drain then close resources]
```

Это предлагаемая форма дальнейшего развития, не новый принятый ADR и не выполненная реализация. Различение host и restricted capabilities должно существовать в runtime-объектах, а не только в комментариях. Транзакционные и внешние effects используют разные recovery-пути, сохраняя один authorization boundary.

Для data предлагается следующий внутренний разрез в том же пакете:

| Внутренний модуль | Что знает | Что скрывает |
|:--|:--|:--|
| storage kernel | executor, typed schema, dialect, transaction lifetime | Drift/SQL/connection details |
| tenant access | bound org, authorized read principal, repository set | исходный host capability |
| temporal | supersede/as-of и row codecs | overlap/retirement/savepoint mechanics |
| durable jobs + authority | atomic intent/revision/journal, fencing | таблицы и SQL locking |
| reporting | certified requests, permit, result/explanation | metric compilation, SQL и rollup state |
| migration + ETL | dedicated host operation, receipts, mode transfer | privileged schema lifecycle |

Новый interface оправдан, когда реально скрывает обязанности и уменьшает знания вызывающего кода. Простое перемещение класса или добавление forwarding wrapper этому критерию не соответствует. Внешние API и package graph менять только при доказанной пользе и совместимом переходе.
