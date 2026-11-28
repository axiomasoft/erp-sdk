# Принятые решения, прежняя приёмка и открытые границы

## 1. Как читать этот аудит вместе с ERP-IMPL

ERP-IMPL завершён. Основные исторические источники: [handoff](https://github.com/axiomasoft/erp-sdk/blob/73cf647462003aee38d9df15b08326fa71d16c4b/plans/archive/ERP-IMPL/handoff.md) и [P9 final SDK acceptance](https://github.com/axiomasoft/erp-sdk/blob/73cf647462003aee38d9df15b08326fa71d16c4b/plans/archive/ERP-IMPL/findings/P9-final-sdk-acceptance.md). Текущий аудит запрошен отдельно, исследует рабочее дерево на 2026-10-08 и не переоткрывает исполненный план автоматически. Приоритет P1 в новом реестре не является задним числом изменённым вердиктом исторического P9.

| Пересечение с P9 | Что принято тогда | Что установлено сейчас |
|:--|:--|:--|
| Idempotency F003 | Shared-store reservation убирает concurrent duplicate в одном процессе; cross-process остаётся host responsibility | AUD-01 исследует другой failure window: audit падает **после** handler effect; AUD-02 — повтор ключа с другим payload. Существующий concurrent fix не объявлен регрессировавшим |
| Test lanes F002/F010 | Разделены Dart/Flutter и добавлены реальные tagged tests, FX cases и coverage receipts | AUD-10 обнаруживает конкретный исключённый finance SQLite scope; AUD-12 — отсутствие постоянного enforcement для новой версии исходников |
| API F005 | Исполняемый API gate для пяти contracts, совместимые baseline models | Gate существует. AUD-14 касается host surfaces; текущая невозможность API extraction вызвана локальным Flutter environment |
| Toolchain F001 / D78 | Совместимый workspace, два analyzer graphs, отсутствие ненужных generators | Принятое решение сохраняется; локальная утрата pinned Flutter не делает прежний PASS ложным |
| Coverage F007/F010 | Измерения критических пакетов на тогдашних inputs | Старые проценты не выдаются за новые; текущий аудит не измерял новый coverage |
| External acceptance | Hardware/product/publisher/platform gates pending | Состояние не повышается до accepted на основании native unit/integration tests |

Нет оснований заменять новое доказательство ссылкой «прошлый аудит был зелёным». Равно как новое наблюдение не требует переписывать прошлые receipts: они относятся к своей версии, сценариям и условиям.

## 2. Решения, которые стоит сохранить

| Решение | Основание и польза | Когда пересматривать |
|:--|:--|:--|
| 16 core + 5 contracts, направленные dependencies | Canonical gate проходит; package graph ацикличен, consumer ownership понятен | При появлении двух реальных потребителей нового самостоятельного модуля и доказанном выигрыше от extraction |
| SQL только в data | Централизует tenant predicates, temporal guards, dialects и migration ownership | Разделять внутренние обязанности; вынос SQL в domain callers не рекомендуется |
| Typed runtime SchemaModule / отсутствие Freezed builders | Явно принято [D78](https://github.com/axiomasoft/erp-sdk/blob/73cf647462003aee38d9df15b08326fa71d16c4b/plans/archive/ERP-IMPL/decisions/D78-p91-compatible-stable-toolchain.md); текущих моделей, нуждающихся в таком codegen, не было | При конкретном повторяющемся codec/model случае, измеримом сокращении ошибок и проверяемом generated output |
| Два analyzer dependency graphs | Ограничение совместимости принятых CLI и native lint toolchain | После подтверждения совместимого resolve; общая матрица dependencies не требует их немедленного объединения |
| int minor / nano и bounded arithmetic | Денежные инварианты и отсутствие тихого округления | Native и Wasm контракты проверять на их target; dart2js не объявлять поддерживаемым без изменения принятой модели |
| Temporal supersede и append-only history | Обеспечивает knowledge-time, auditability и воспроизводимость | Оптимизировать queries/storage, сохраняя наблюдаемую историю и запрет destructive updates |
| Ledger-local atomicity и explicit balancing | Finance владеет своим commit/retry/reversal и не принимает произвольную внешнюю транзакцию | Согласовать с общим command protocol; не менять FX-семантику ради абстрактного выравнивания слоёв |
| Compiled plugins и доверенный composition root | Plugin lifecycle даёт ownership и tenant activation; не обещает sandbox для произвольного native Dart-кода | Изоляция недоверенного executable потребует отдельной process/security архитектуры при реальной потребности |
| Distinct fiscal/print/assistant FSM | У каждого разная семантика неизвестного внешнего эффекта, подтверждения и retry | Обобщать только общие, уже повторяющиеся storage/lifecycle механизмы |
| Telemetry отдельно от audit | Opt-in, allowlist, redaction и encryption policy могут отличаться от обязательного audit ledger | Проверять реальные product fields и consent paths, не использовать telemetry как доказательство бизнес-операции |
| Private host packages, отдельный public contracts train | Позволяет координировать внутреннюю эволюцию и стабильный модульный API | Сохранить уровни стабильности, добавив обозримый host interface inventory |

Отсутствие новой абстракции, общего workflow engine, очередного packages/* или генератора само по себе не технический долг. Внешний vendor replacement в этом аудите не выбран: текущий source не показывает необходимость смены Drift/Riverpod/Dart/Flutter. Их актуальные upstream возможности и цены не исследовались.

## 3. Внешние gates остаются открытыми

Ниже перечислены уже принятые границы SDK scope. Это не новые 18-е и последующие дефекты. Владельцы указаны по существующим ролям; новых donor pins и чужих approvals аудит не создаёт.

| Gate | Требуемый внешний результат | Живой контракт / источник |
|:--|:--|:--|
| D64 / AiResto, fiscal hardware | Реальные product builds, device/vendor outcomes и recovery на оборудовании | [AiResto Fiscal Recovery](../../docs/contracts/AiResto_Fiscal_Recovery_Contract.md), [Installer and Upgrade](../../docs/contracts/AiResto_Installer_and_Upgrade_Runbook.md), P9 handoff |
| D67 / publisher/X5 | Принятые publisher identity/keys, donor pins и production receipts | [regcloud-external-acceptance](../../docs/backlog/regcloud-external-acceptance.md) |
| D68 / production RC/ETL/AiFina | Реальный production content и product ETL acceptance | [p76-external-acceptance](../../docs/backlog/p76-external-acceptance.md) |
| D70 / R/F/SP, soak/restore | Реальные drills, 16h soak, restore и calibration на продуктовых средах | [productionization-acceptance](../../docs/contracts/productionization-acceptance.md) |
| D71 / platform donors | Приёмка в owning products/repos: marketplace, billing и vertical donors | [platform-expansion-acceptance](../../docs/contracts/platform-expansion-acceptance.md) |
| OQ-3 / standalone encryption | Отдельное решение по продуктовой модели шифрования | [архив open questions](https://github.com/axiomasoft/erp-sdk/blob/73cf647462003aee38d9df15b08326fa71d16c4b/plans/archive/ERP-IMPL/open-questions.md), P9 handoff |

Текущие skips относятся к Cipher и двум native smoke tests официального ATOL SDK без операций с устройством; hardware/HIL отдельно остаётся вне текущего запуска. Linux SQLite probe не доказывает установку всех desktop/mobile FFI binaries. Unit-тест signed synthetic regulatory pack не удостоверяет правовую актуальность его production аналога. Privacy model следует сверять с фактическим продуктовым deployment, юрисдикциями и составом данных в отдельной задаче.

## 4. До первого внешнего релиза

[release.yaml](../../.github/workflows/release.yaml), [export_contracts.yaml](../../.github/workflows/export_contracts.yaml) и [compat.yaml](../../.github/workflows/compat.yaml) сейчас явно содержат no-op/TODO. Это честно обозначенная незавершённая автоматизация, согласованная с отсутствием принятых продуктовых releases. Их exit 0 нельзя использовать как evidence опубликованного SDK или совместимости с AiFina/AiResto.

Перед первым релизом потребуется:

1. Реальный полный CI на принятом toolchain, включая Flutter, текущие API/coverage и все selected suites.
2. Исполняемый export/publish процесс, проверка состава публичного artifact и воспроизводимой версии.
3. Product compatibility с закреплёнными версиями существующих consumers, а не только example_plugin.
4. Принятые внешние receipts там, где релиз заявляет hardware/production/platform возможности.

Аудит не публиковал пакеты, не менял tags/branches, не запускал production deployment и не принимал внешние результаты.

## 5. Что проверено и не стало замечанием

| Сигнал | Почему не включён отдельным дефектом |
|:--|:--|
| CLI ↔ dev_sdk cycle при текстовом поиске | CLI импорт находился в строковом шаблоне; AST cycle отсутствует |
| Высокий fan-in contracts/utils | Соответствует их роли; проблема возможна в interface evolution, а не самом количестве потребителей |
| Большие source files | Размер не равен дефекту; AUD-08 основан на общей private library и смешении ответственности |
| Missing Flutter/API failure | Локальное toolchain ограничение; оно не доказывает repository API break или CI failure |
| Ignored agentools_bridge format differences | Это отдельный локальный контур вне tracked SDK; файлы сохранены |
| Локальная SQLite `:memory:` в probes | Достаточна для показанного object-capability escape; не выдаётся за disk durability/crash proof |
| Event bus backlog | Потенциальный load scenario; текущая production перегрузка или утечка не установлена |
| Regcontent full-history scan | Форма запроса подтверждена; performance finding AUD-17 имеет низкий приоритет и измеримый trigger |
| Отсутствие всех code generators | Принято D78; generate с нулём builders не является мёртвым кодом автоматически |
| API baseline только для contracts | Соответствует их особой стабильности; AUD-14 предлагает отдельный более мягкий host inventory, не одинаковые release правила для всех packages |

## 6. Решения для следующего ADR, не препятствующие аудиту

Эти вопросы следует решать на примерах будущей реализации, а не блокировать ими нынешний отчёт:

- Какой минимальный DB-command completion interface поддерживает простой write и Ledger, сохраняя один audit/receipt commit? Какие состояния receipt видны после crash?
- Как namespace/fingerprint повторной команды связывается с actor, schema revision и повторной авторизацией результата?
- Как ограниченный runtime DataAccess создаётся и передаётся host-ом без достижимости privileged graph?
- Каковы budgets drain и overlap policy для sync, fiscal, print и maintenance? Какая durable recovery запись остаётся при timeout?
- Какие host exports считаются поддерживаемыми для двух продуктов, какие остаются internal/experimental?
- Какое поведение очереди требуется для job-local denial с учётом порядка печати: terminal failure, parking или блокировка только своей ordering group?

Для каждого решения достаточно небольшого ADR с контрастными сценариями, принятой гарантией и исполняемым acceptance test. Записывать все обсуждения как новые уровни платформы не требуется.
