# MASTER PLAN v2 — Разработка экосистемы Axioma (AxiomaErpSdk + AiFina + AiResto)

> **Живой документ.** Любая модель, подхватывающая работу, начинает ЧТЕНИЕ ОТСЮДА.
> Версия: 2
> Обновлён: 2026-07-07
>
> Цель этой версии — не просто зафиксировать канон ТЗ, а **добавить первый слой инженерной глубины**: скрытые технические допущения, неочевидные эксплуатационные риски, ограничения платформ, пограничные состояния, требования к сетям, печати, синхронизации, observability, installer-слою, лицензированию, rollback-процедурам, multi-device concurrency, schema evolution и safe AI execution.

---

## 1. Миссия

Построить **AI-native Dart/Flutter ERP-экосистему** для МСБ: управленческий финансовый контур (**AiFina**) и offline-first ресторанный контур (**AiResto**) на общем приватном SDK **AxiomaErpSdk**. Канонический принцип остаётся прежним: продукты не пишутся как изолированные приложения, а собираются из единого набора модулей, контрактов, политик безопасности и shared runtime primitives.[cite:28]

Эта версия мастер-плана расширяет предыдущий документ и добавляет инженерный слой, который нужен Claude Code или другой модели для более глубокой декомпозиции задач: что именно может сломаться, где нужны guardrails, какие контракты нельзя оставлять неявными, и какие части системы должны быть спроектированы заранее, а не «допридумываться» по мере реализации.[cite:36]

---

## 2. Что добавлено в v2

Версия 2 расширяет v1 в пяти направлениях:

1. **Операционный слой** — сеть заведения, локальный hub, принтеры, KDS, power/network failure domains, OTA, rollback, резервные процедуры.
2. **Data & sync слой** — ownership записей, sequence ordering, идемпотентность, conflict policy, schema version compatibility, replay safety.
3. **Инсталляционный слой** — локальный installer, preflight checks, системные зависимости Linux, udev/serial permissions, healthchecks, upgrade choreography.
4. **Продуктовый слой глубины** — station config, printer routing, coursing, multi-org on-prem, локальная лицензия, tenant bootstrap, degraded mode.
5. **AI и plugin guardrails** — ограничения сервер-драйвена UI, App Store/AOT-ограничения Flutter, безопасный plugin shell, auditability и deterministic execution boundaries.[cite:50][cite:62][cite:66]

---

## 3. Зафиксированные архитектурные дополнения v2

| # | Решение | Причина |
|---|---|---|
| D16 | **Offline-модель разделяется по типам сбоя:** local LAN outage, internet outage, cloud outage, single-device isolation — это разные режимы, а не один «offline». | Иначе поведение POS/KDS/принтеров будет недетерминированным.[cite:72][cite:71] |
| D17 | **Локальный ресторанный контур обязан иметь local hub / local authority node.** Даже если все клиенты работают peer-to-peer по LAN, должен существовать один процесс, который является order-routing authority. | Этот паттерн подтверждается enterprise POS-практикой локального sync/hub подхода.[cite:72] |
| D18 | **POS не должен ждать физическое завершение печати кухонных тикетов.** Печать должна быть вынесена в printer dispatcher / KDS print service. | Иначе многопринтерные сценарии тормозят POS в пиковую нагрузку.[cite:59] |
| D19 | **Маршрутизация кухни — first-class домен.** Нельзя делать её как «пару полей в настройках принтера». Нужны отдельные сущности station, route rule, KOT policy, bump/serve semantics, coursing offsets. | В production-сценариях печать и KDS управляют жизненным циклом заказа, а не просто выводом бумаги.[cite:52][cite:59][cite:65] |
| D20 | **Remote-code plugin model в Flutter ограничен AOT и store policy.** Для мобильных клиентов плагинная модель v1/v2 должна быть server-driven/config-driven, а не real remote code loading. | Flutter AOT и store policies ограничивают динамическую загрузку кода; безопаснее идти через manifest, feature flags и server-driven UI.[cite:50][cite:66] |
| D21 | **Каждый офлайн-критичный device-class должен иметь degrade policy.** POS, waiter handheld, KDS, printer bridge, fiscal device, local server — для каждого описывается работа при partial outage. | Production-поведение зависит от класса устройства, а не только от общего статуса сети.[cite:72][cite:71] |
| D22 | **Station-level hardware profile обязателен.** Конфигурация оборудования задаётся не глобально по ресторану, а минимум на уровень station/terminal. | Практика production POS показывает необходимость per-terminal hardware mapping.[cite:45] |
| D23 | **Нужен explicit install/upgrade contract между SDK и продуктами.** Миграции БД, schemaVersion, pluginManifestVersion, protocolVersion и hardwareDriverVersion должны проверяться отдельно. | Без этого on-prem и OTA-обновления будут ломаться на несовместимостях. |

---

## 4. Скрытые инженерные зоны, которые теперь считаются частью ТЗ

### 4.1 Failure domains

Система должна проектироваться не только вокруг happy-path, но и вокруг независимых failure domains:

- Падение интернета при живой LAN
- Падение локальной сети при живом интернете
- Обрыв одного handheld при рабочем ресторане
- Потеря связи с принтером при живом KDS
- Потеря связи с ККТ при живом POS
- Деградация диска/local DB corruption
- Несовпадение schemaVersion между AiResto и AiFina
- Несовпадение plugin manifest между сервером и desktop/web клиентом
- OTA update applied but plugin registry not migrated
- Восстановление после split-brain локального контура

Для каждого такого класса нужен не просто лог, а заранее описанный **режим продолжения работы**, пользовательское уведомление, rollback и support playbook.[cite:72][cite:70]

### 4.2 Наблюдаемость как часть продукта

Observability не является «последующим улучшением». Для этой экосистемы она входит в definition of done:

- structured logging с correlation id
- request id / sync batch id / fiscal operation id / printer job id / KOT id
- device heartbeat
- backlog depth for SyncQueue
- age of oldest unsynced event
- printer queue lag
- local disk free space
- migration status
- license status / next validation deadline
- AI tool execution audit trail

Для AiFina это можно частично опереть на встроенные возможности Serverpod: logging, slow query visibility, caching, migrations, streams, future calls и typed endpoints уже входят в платформу, что делает Serverpod пригодным как облачный backend-слой при условии обёртки tenancy и политики безопасности поверх стандартных примитивов.[cite:40]

---

## 5. Архитектура контуров — уточнение v2

### 5.1 AiResto локальный контур: authority model

AiResto нельзя мыслить как «на каждом устройстве SQLite и потом как-нибудь синк». Для production ресторана нужен минимум один **local authority process**:

- принимает все мутации заказа
- назначает sequence/order event numbers
- управляет routing в KDS/принтеры
- сериализует обращения к фискальному драйверу
- ведёт локальную outbox/sync queue
- публикует LAN updates handheld/KDS/POS

Это может быть Shelf server на выделенном mini-PC, основном POS-узле или серверном устройстве в заведении. Но логика authority должна быть одной, иначе при нескольких устройствах появятся гонки: двойная отправка на кухню, конфликт статусов, повторные фискальные попытки, рассинхрон table state и duplicated print jobs.[cite:72][cite:39]

### 5.2 Local sync против internet sync

Офлайн-режим должен иметь как минимум два самостоятельных канала синхронизации:

1. **Local sync** — между устройствами ресторана внутри LAN.
2. **Cloud sync** — между рестораном и AiFina / внешними сервисами.

Это критично, потому что internet outage не должен автоматически означать остановку KDS и принтеров, если LAN жива. Production POS-практика показывает, что кухонные принтеры продолжают работать при потере интернета, если локальная сеть остаётся доступной; зато при полном локальном network outage они уже недоступны независимо от состояния облака.[cite:71][cite:72]

### 5.3 Printer/KDS dispatcher

Кухонная печать и KDS-routing должны обслуживаться отдельным диспетчером, а не потоком UI POS. В enterprise-практиках это ускоряет интерфейс кассира, потому что POS не блокируется ожиданием нескольких принтеров и не держит пользователя в критической секции оформления заказа.[cite:59]

Значит в AiResto нужны отдельные сущности и сервисы:

- `KitchenRoutingService`
- `PrinterDispatcher`
- `KdsProjectionBuilder`
- `CoursePlanner`
- `StationLoadTracker`
- `ExpeditorCoordinator`

---

## 6. Неочевидные домены AiResto, которые надо включить в план

### 6.1 Kitchen routing как полноценная модель данных

Минимальная предметная модель кухни в production-версии должна включать:

| Сущность | Назначение |
|---|---|
| `prep_station` | Гриль, бар, холодный цех, пицца, экспедиция |
| `printer_endpoint` | физический принтер, IP/port, command set, width, charset |
| `kds_station` | экран кухни/экспедиции |
| `routing_rule` | какие категории/modifier groups/items идут куда |
| `course_policy` | hold/fire, delayed send, grouped fire |
| `kot_policy` | separate KOT или общий, serve semantics |
| `production_offset` | смещение показа/печати по времени приготовления |
| `station_capability` | что умеет станция готовить/обрабатывать |
| `terminal_hardware_profile` | какой POS/handheld к какому железу привязан |

Документация production POS-систем показывает, что routing часто зависит не только от принтера, но и от статуса KOT, separate-vs-shared kitchen order tickets, expeditor bump semantics и времени приготовления между разными станциями.[cite:59][cite:52]

### 6.2 KOT и item-level states

Одного статуса заказа недостаточно. Нужны как минимум две state-машины:

- **Order state**: draft → sent → partially_in_progress → ready_partial → ready → paid / void / refunded
- **Kitchen item state**: pending → held → fired → in_progress → completed → voided

Подтверждение такого item-level жизненного цикла встречается в production KDS-практиках, где разные позиции внутри одного чека проходят отдельные стадии и могут отправляться/задерживаться отдельно.[cite:52]

### 6.3 Coursing и hold/fire

В ресторане блюда не всегда должны уходить на кухню мгновенно. Нужны сценарии:

- отправить напитки сразу, блюда позже
- удержать курс до команды официанта
- авто-fire второго курса после закрытия первого
- offset send based on prep time
- expeditor-controlled release

Если это не спроектировать в core data model заранее, потом придётся ломать order schema. Production kitchen systems используют first-class coursing и time offsets для синхронизации готовности между станциями.[cite:59]

### 6.4 Станционные профили и per-terminal hardware config

Для ресторана нельзя ограничиться «настройками ресторана». Нужны hardware profiles на терминал/станцию:

- receipt printer
- kitchen printer set
- KDS screen target
- cash drawer
- barcode/DataMatrix scanner
- card terminal binding
- fiscal device binding
- fallback printer policy

Практика POS360 и аналогичных POS внедрений показывает, что per-terminal hardware configuration — базовая необходимость для multi-station ресторанных и retail систем.[cite:45]

### 6.5 Сетевой слой ресторана

В плане разработки нужно отдельно включить сеть заведения как подсистему, а не как «infra outside scope». Требуются:

- статические IP или DHCP reservations для принтеров
- TCP 9100 / LPR policy
- единая VLAN / запрет guest isolation для POS-периферии
- приоритет wired Ethernet для KDS/принтеров/основного POS
- Wi-Fi допустим для handheld, но не должен быть single point of failure для кухни
- ping/self-test flows для принтеров
- network discovery cache

Практика production POS показывает, что частые причины сбоев — смена IP принтера, VLAN isolation, блокировка порта 9100, неверный command set ESC/POS vs StarPRNT и полагание на Wi-Fi там, где нужен cable-first подход.[cite:70][cite:77][cite:80]

### 6.6 Печать как очередь, а не как side effect

Печать должна моделироваться как durable jobs:

- `print_job` created
- `dispatched`
- `accepted_by_endpoint`
- `printed_confirmed` или `timeout`
- `manual_recovery_required`

Это нужно, потому что в реальности «test print works but kitchen orders don’t print» — отдельный тип ошибки маршрутизации, не совпадающий с аппаратной доступностью принтера.[cite:78]

### 6.7 Фискализация как serial resource

Фискальное устройство — это не обычный I/O endpoint. Для него нужны дополнительные guardrails:

- single-writer access
- per-operation lock
- persisted fiscal intent before execution
- idempotency key per fiscal attempt
- status reconciliation after timeout
- explicit recovery flow after uncertain outcome
- separate journal of fiscal commands and responses

Именно потому, что повторный blind retry опасен: при неясном результате возможен двойной чек. Этот слой должен проектироваться отдельно от обычной печати и отдельно от оплаты.

---

## 7. Неочевидные домены AiFina, которые надо включить в план

### 7.1 Cloud и on-prem — это не только deploy_mode

В каноне AiFina уже зафиксировано, что Cloud и On-Premise используют один код и отличаются в основном runtime-конфигурацией.[cite:28] Но для production-ready плана этого недостаточно. Нужно дополнительно описать:

- bootstrap пустой on-prem инсталляции
- создание первой организации и первого владельца
- local SMTP / no SMTP режим
- backup/restore политика локальной PostgreSQL
- local file retention
- offline license renewal grace period
- реакция на истёкшую лицензию: read-only vs hard-stop
- air-gapped plugin install
- health dashboard для локального администратора
- export/import migration between on-prem and cloud

### 7.2 Multi-tenancy и single-tenant on-prem

Row-level isolation `org_id` + PG RLS остаётся каноном для облака.[cite:28] Но для v2 нужно отдельно описать режимы:

- **Cloud multi-tenant** — много организаций, жёсткая RLS
- **On-prem single-tenant** — один org, но те же таблицы и API
- **On-prem multi-org** — опционально, если клиент группа компаний

Это важно, потому что схему лучше не ветвить. Даже single-tenant режим должен использовать тот же `org_id`, чтобы не плодить forked data model и не ломать совместимость отчётов, интеграций и AI-tools.

### 7.3 Плагины в Flutter: ограничения и правильная модель

В AiFina уже сформулирована server-side plugin model с `plugin_manifest.json` и `PluginShell`.[cite:28] Версия 2 должна явно зафиксировать инженерное ограничение: на мобильных платформах и в AOT-сборках Flutter реальная загрузка произвольного нового кода во время исполнения ограничена, а store policies обычно делают это рискованным или недопустимым.[cite:50]

Следствие для плана:

- **v1**: battery-included features + feature flags + manifest-based activation
- **v2**: server-driven UI для ограниченного набора заранее известных primitives
- **v3**: desktop/web-only расширенный plugin shell, если потребуется

Для этого подходят config/UI-driven подходы наподобие server-driven UI и remote widgets, где клиент рендерит заранее встроенные примитивы на основе JSON/manifest, а не загружает новый произвольный код.[cite:62][cite:66]

### 7.4 OCR и document lifecycle

OCR не должен заканчиваться на «файл распознан». Нужна полная модель документа:

- upload received
- virus scan / file validation
- OCR extracted
- parsed into draft transaction
- confidence score assigned
- human reviewed
- accepted → posted
- rejected / needs clarification
- linked to source file hash
- archived with retention metadata

Иначе потом не получится доказуемо вести источник происхождения проводки и безопасно работать с AI-assisted categorization.

### 7.5 Финансовое закрытие периодов

В плане разработки нужно явно добавить механики:

- soft close периода
- hard close периода
- late adjustment workflow
- reversal in next period
- FX revaluation cutoff
- accrual snapshots
- source-of-truth hierarchy между bank import, AiResto sync, manual adjustments

Это не обязано попасть в MVP интерфейс, но должно быть заложено в data contracts и audit model с самого начала.

---

## 8. AxiomaErpSdk — дополнительные технические контракты

### 8.1 Версионные контракты

Помимо обычного SemVer нужны отдельные version lanes:

| Версия | Где используется |
|---|---|
| `sdkVersion` | версия пакетов `axioma_*` |
| `schemaVersion` | локальная/облачная БД |
| `syncProtocolVersion` | формат SyncQueue пакетов |
| `pluginManifestVersion` | формат manifest для client shell |
| `aiToolSchemaVersion` | контракт MCP tools |
| `hardwareDriverVersion` | libfptr10 / printer profiles / serial layer |
| `installerVersion` | локальный setup/upgrade bundle |

Claude Code должен трактовать это как отдельные compatibility gates, а не как одну строку version.

### 8.2 Namespace и ownership данных

Для offline sync нужен явный ownership contract. Каждая запись должна иметь минимум:

- `id`
- `originNodeId`
- `originDeviceId`
- `originSessionId`
- `createdAt`
- `logicalVersion`
- `schemaVersion`
- `syncState`
- `tombstone` / `isReversed`

Иначе невозможно безопасно расследовать конфликты, строить replay и объяснять пользователю, почему произошло «последнее изменение победило».

### 8.3 Event sourcing light, а не full event sourcing

Полный event sourcing не обязателен для всей платформы, но отдельные зоны должны иметь append-only event journals:

- order mutation journal
- fiscal journal
- payment intent journal
- inventory movement journal
- sync transmission journal
- AI action journal

Это даст replay/forensics без тотального усложнения всей модели.

### 8.4 Deterministic command handlers

Все критичные write-пути должны быть оформлены как явные command handlers, а не как случайная бизнес-логика в виджетах и сервисах. Минимум для:

- create / update / send / void order
- fire / hold / bump kitchen item
- open / close shift
- register payment
- start fiscal receipt / finalize fiscal receipt / correction receipt
- import bank statement
- approve OCR draft
- reverse journal entry

Это особенно важно для AI-layer: MCP tools должны вызывать те же command handlers, что и UI, а не обходить их.

---

## 9. Installer, deployment и upgrade choreography

### 9.1 AiResto installer contract

Для коробочной версии нужен отдельный install contract, который включает:

- preflight OS check (Debian/Ubuntu version, arch, libc)
- disk space check
- serial/USB permissions check
- printer discovery check
- local network interface check
- local timezone/clock drift check
- DB bootstrap
- service registration (systemd)
- local admin creation
- backup folder initialization
- smoke test: DB / printer / fiscal device / LAN publish

Для Linux-драйверов ККТ нужно заранее учитывать системные детали вроде установки `libfptr10` пакетов и настройки udev/group permissions для USB-устройств, иначе аппаратная интеграция будет «ломаться не в коде, а в окружении».[cite:60]

### 9.2 Upgrade choreography

Обновление локальной системы должно быть staged и атомарным по шагам:

1. скачать bundle
2. проверить подпись
3. проверить compatibility matrix
4. freeze write operations
5. backup DB + config
6. apply binary update
7. apply schema migration
8. run smoke checks
9. unfreeze writes
10. при провале → rollback binary + restore DB if needed

Особое правило: update never starts if shift is open and fiscal queue not empty.

### 9.3 AiFina on-prem deployment

Для On-Premise AiFina нужен не только `docker compose up`, но и полноценный ops contract:

- supported PostgreSQL versions
- compose profile for MinIO/no-MinIO
- secret management policy
- TLS termination modes
- backup rotation
- restore drill
- plugin bundle cache
- offline license verification path
- local monitoring page

---

## 10. AI слой — глубина v2

### 10.1 AI как оператор, а не как внутренний root

Tier-модель из канона сохраняется.[cite:28] Но в v2 нужно усилить правила:

- AI не читает таблицы напрямую
- AI не вызывает raw repository API
- AI не пишет без command boundary
- каждый tool имеет declared side effects
- каждый tool имеет compensating procedure, если он write-capable
- AI получает domain DTO, а не ORM entities
- AI logs include prompt context fingerprint, tool args hash, result hash, actor identity, tenant identity

### 10.2 Voice pipeline для ресторана

Для AiResto voice нельзя сводить к «speech-to-text + LLM». Нужна explicit pipeline:

- wake intent / push-to-talk
- ASR stream
- slot extraction
- intent confidence threshold
- kitchen-noise rejection heuristics
- command confirmation policy
- device-local fallback UI

Иначе voice-навигация в шумной кухне будет ненадёжной даже при хорошем LLM.

### 10.3 AI read models

AI tools не должны работать по боевым transactional tables, если можно подготовить read models. Для обоих продуктов нужны AI-friendly projections:

- sales summary by interval
- cash gaps forecast projection
- open kitchen workload projection
- station throughput projection
- unpaid orders view
- draft OCR queue view
- anomalous expense view

Это снизит риск тяжёлых запросов и утечки лишнего контекста.

---

## 11. Security и compliance слой

### 11.1 Device trust

Для коробочных сценариев нужно ввести trust model устройств:

- trusted POS terminal
- trusted KDS terminal
- trusted backoffice node
- handheld managed device
- unknown browser session

От этого зависит, что можно делать без повторной авторизации, где нужен manager PIN, где допустим Tier 2 AI, и можно ли выполнять фискальные или возвратные операции.

### 11.2 Manager override и break-glass

Нужен отдельный механизм экстренного override:

- скидка выше лимита
- void после отправки на кухню
- возврат после смены
- повторный печатный тикет
- ручное подтверждение uncertain fiscal state
- ручная разморозка stuck sync queue

Каждый break-glass сценарий должен писать отдельное audit событие с reason code.

### 11.3 Секреты и ключи

В плане должны появиться explicit правила по секретам:

- локальные секреты не хранятся в UI app storage
- hardware credentials / OAUTH tokens / license secrets — только в local server secure store
- rotation path for cloud API keys
- export bundle must redact secrets
- support diagnostics package must scrub PII and financial payloads

---

## 12. Test strategy, которую нужно включить в roadmap

### 12.1 Помимо unit/integration нужны типы тестов

| Тип | Что покрывает |
|---|---|
| Contract tests | sync protocol, MCP tools, plugin manifest, fiscal adapter boundary |
| Replay tests | повтор прогонки sync/event/fiscal journals |
| Chaos tests | printer offline, LAN split, clock skew, cloud unavailable |
| Soak tests | длинная смена 12–16 часов, memory leaks, queue growth |
| Golden tests | UI компонентов и station screens |
| Migration tests | upgrade from N-1 / N-2 schema |
| Installer tests | clean install / dirty upgrade / failed rollback |
| Hardware-in-the-loop | принтер / сканер / ККТ на физическом стенде |

### 12.2 Shadow mode

Для опасных модулей нужен shadow mode до production enable:

- OCR categorization suggestions
- AI expense classification
- kitchen load balancing heuristics
- anomaly detection in finance

То есть сначала система считает и логирует рекомендации без применения, и только потом переводится в active mode.

---

## 13. Дополнительные эпики, которых не было в v1, но теперь нужны

### Этап 0.5 — Architecture hardening

| Эпик | Смысл | Статус |
|---|---|---|
| H1 Failure mode matrix | Таблица: component × outage type × allowed actions × recovery | ☐ |
| H2 Version contract registry | schema/protocol/plugin/tool/driver versions | ☐ |
| H3 Device trust model | Классы устройств и их права | ☐ |
| H4 Installer blueprint | Linux install/upgrade/rollback design | ☐ |
| H5 Printer/KDS routing spec | Полный домен станций, KOT, coursing, print jobs | ☐ |
| H6 Fiscal recovery spec | uncertain-result reconciliation, retry policy | ☐ |
| H7 Observability contract | correlation IDs, metrics, heartbeat schema | ☐ |
| H8 Support bundle spec | лог-пакет без секретов/PII leakage | ☐ |

### Этап 1.5 — Platform internals

| Эпик | Смысл | Статус |
|---|---|---|
| P1 Command handler framework | единый write-path для UI/AI/API | ☐ |
| P2 Event journal lite | append-only журналы в критичных доменах | ☐ |
| P3 Projection builder layer | AI/read-model projections | ☐ |
| P4 Station hardware profiles | terminal-specific equipment bindings | ☐ |
| P5 Local discovery service | discovery printers/KDS/fiscal endpoints | ☐ |
| P6 Degraded mode UX | баннеры, action restrictions, operator guidance | ☐ |

### Этап 2.5 — Restaurant productionization

| Эпик | Смысл | Статус |
|---|---|---|
| R1 Network contract for venue | IP policy, VLAN, wired/wifi guidance | ☐ |
| R2 Print spooler service | queue, retries, diagnostics | ☐ |
| R3 KDS orchestration | bump/serve/fire/hold/expeditor | ☐ |
| R4 Long-shift resilience | 16h soak, printer heat/load, offline recovery | ☐ |
| R5 Field support toolkit | ping, self-test, queue inspect, printer remap | ☐ |

### Этап 3.5 — AiFina productionization

| Эпик | Смысл | Статус |
|---|---|---|
| F1 On-prem bootstrap | first admin / first org / first storage / first backup | ☐ |
| F2 Plugin shell v1 policy | what can be activated remotely, what cannot | ☐ |
| F3 Document lifecycle | OCR → review → posting → archive | ☐ |
| F4 Period close model | close/lock/reversal contracts | ☐ |
| F5 Cloud-to-box portability | import/export / tenant migration bundles | ☐ |

---

## 14. Матрица неожиданных мест, которые Claude должен учитывать

| Зона | Что часто забывают | Почему это важно |
|---|---|---|
| Printers | IP churn, RAW 9100, wrong command set, overheating, VLAN isolation | Это реальная причина kitchen failures.[cite:70][cite:77] |
| KDS | display-only vs printer+display mixed topology, expeditor bump semantics | Влияет на state model и routing.[cite:59] |
| Fiscal | uncertain outcome after timeout, serial access lock, correction receipts | Ошибки тут дорогие и юридически чувствительные |
| Offline | internet down ≠ LAN down ≠ one device down | Разные allowed actions.[cite:72][cite:71] |
| Flutter plugins | AOT/store policy limits remote code | Нельзя проектировать нереализуемую plugin strategy.[cite:50][cite:66] |
| Serverpod | good built-ins, but tenancy/RLS/policy layer надо строить поверх | Иначе backend будет удобным, но не production-secure для multi-tenant SaaS.[cite:40] |
| Installers | udev/USB rights, system libs, service registration | Половина «багов» окажется проблемой окружения.[cite:60] |
| Sync | schema mismatch, replay duplicates, stale projections | Без явных версий и журналов support будет слепым |
| AI | tool misuse, silent writes, no compensating flow | Нужен строгий operational perimeter |
| Support | нет sanitised diagnostic bundle | Каждый сложный выезд будет ручным расследованием |

---

## 15. Следующая глубина документов после v2

После этого мастер-плана логично разложить материалы на отдельные документы второго слоя:

1. `Axioma_Failure_Mode_Matrix.md`
2. `AiResto_Kitchen_Routing_and_KOT_Model.md`
3. `AiResto_Fiscal_Recovery_Contract.md`
4. `AiResto_Installer_and_Upgrade_Runbook.md`
5. `AiResto_Local_Network_Contract.md`
6. `Axioma_Sync_Protocol_and_Versioning.md`
7. `AiFina_OnPrem_Bootstrap_and_License_Model.md`
8. `AiFina_Plugin_Shell_and_Server_Driven_UI_Policy.md`
9. `Axioma_Observability_and_Support_Bundle_Spec.md`
10. `Axioma_AI_Tool_Guardrails.md`

Именно эти документы будут следующим шагом углубления, потому что они переводят общий master plan в инженерные контракты, по которым уже можно стабильно генерировать task-cards и implementation blueprints.

---

## 16. Резюме статуса

v2 фиксирует, что канонический архитектурный каркас уже есть: единый SDK-first подход, два контура исполнения, Cloud/On-Prem для AiFina, offline-first ресторанный контур для AiResto и общий AI/MCP слой.[cite:28][cite:40]

Но теперь дополнительно признано, что production-ready разработка требует явного проектирования кухонной маршрутизации, station hardware profiles, local hub authority, печати как очереди, многоуровневых offline-режимов, installer/upgrade choreography, server-driven plugin policy, AI guardrails и support/observability contracts. Без этого система останется красивой на уровне BRD, но уязвимой в эксплуатации.[cite:59][cite:72][cite:70]
