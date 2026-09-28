# План

## 0. Meta

| Поле | Значение |
|:--|:--|
| Plan ID | ERP-IMPL |
| Title | Кодовая волна Axioma ERP: bootstrap монорепо `axioma_erp_sdk` → спайки риска → критпуть SDK Core → tax → finance → продукты (исполнение дизайн-программы `plans/erp/` от IT-0) |
| Document Type | Executable Master Plan |
| Authoring Model | opus (прогон 1) · opus/high (прогон 2 — code-level P4–P6, последовательно) · claude-fable-5 (прогон 3 — доводка несущего, фаза P8) · opus/high (`finish` 2026-07-27 — закрытие находок аудита захода 1; второй свип `finish` 2026-07-28 — находки захода 2) |
| Design Passes | Текущий реестр: 9 фаз / 67 items (P9 добавлена D77; finish сведён 2026-09-28, независимый design GREEN впереди). История: 3/3 — 8 фаз / 64 items после добавления P1.0 и P1.11 (первоначально 62), ядро экосистемы + cross-repo: прогон 1 = план + P1/P2/P3 детально, P4–P7 скелеты (2026-07-12); прогон 2 = code-level детализация P4/P5/P6 (2026-07-27); прогон 3 = фаза P8: RAG-пересверка (P8.1), frontier-доводка несущего research/10·22·24·31 (P8.2–P8.5), reconcile контрактов + Batch-ids + `roadmap.md` (P8.6, закрыт 2026-07-27, D17). Исторический дизайн-бюджет тех прогонов исчерпан; `finish` (2026-07-27) — не четвёртый прогон, а канонический финальный свип §5 (закрытие находок `plan-audit design`, D20–D26; второй короткий свип 2026-07-28 — находки захода 2, D27) |
| Repository | `~/projects/packages/erp-sdk` (приватное монорепо, СУЩЕСТВУЕТ — `axiomasoft/erp-sdk`, D13; каркас монорепо внутри него закладывает P1.1). Publisher-контур (RegCloud/RegHub/billing-backend) — вне 16 модулей, отдельные репо (Этап X/4) |
| Related Packages | 16 ядро `axioma_{utils,events,core,plugins,data,sync,authz,tax,regcontent,finance,router,ui,mcp,assistant,fiscal,receipt}` + 5 contracts `axioma_{contracts,module_api,dev_runtime,cli,dev_sdk}` |
| Execution Mode | phase-first |
| Target Operator Models | Codex GPT-6 Sol/medium для `plan-exec`, GPT-6 Sol/high для manual `implementation/high`, GPT-6 Astra/high для `frontier/high`; GPT-6 Astra/xhigh для отдельно авторизованного Task-аудита. Terra, Composer и Claude исключены по выбору/условиям владельца (D36–D38). P9.1–P9.3 — Sol/high; P9.2 дополнительно вызывает независимого read-only Grok 4.7/high (D77). Grok не исполняет Task: прямой Cursor Task-маршрут остаётся ограниченным D38; Grok 4.6 и GPT-5.6 Sol не назначены. |
| Approval Owner | Dmitry Vostrikov |
| Home | `repo:~/projects/packages/erp-sdk/plans/ERP-IMPL` (D29 перенёс переезд SSOT с шага 0 P4.1 на P1.0 — канон `plan-protocol` §12 «at exec start репо-копия становится SSOT», exec-старт авторизован D28). Переезд выполнен item'ом P1.0; vault-копия — зеркало `brain sync`, не источник истины |
| visibility | private |
| supersedes | — (не сменяет план; исполняет дизайн-канон `plans/erp/`, который остаётся живым источником ТЗ) |
| Paused By | — |
| Layout | v2 |
<!-- migration-version: 0.4.1 -->

Whole-plan finish: первоначальный D57 (GPT-6 Sol/high по явному выбору владельца);
refresh 2026-09-27, D65/D66, после D58–D64. Проверка finish использует
явные исключения D66: лимиты чтения по указанию владельца и совместимость
проверенных исторических terminal receipts. После finish нужен GREEN нового fingerprint.
Refresh 2026-09-28, D72: сведение SDK scope D70/D71, согласование всех live
носителей и проверенная совместимость пяти historical write-site labels.
Новый finish не заменяет независимый design audit.
Refresh 2026-09-28 после D77: 9 фаз / 67 items / 52 admissions сведены;
P9.1 → P9.2 → P9.3 — три solo implementation/high/full.
Evidence: `artifacts/finish-P9-2026-09-28/`; следующий шаг — независимый
`task:plan-audit ERP-IMPL design` текущего fingerprint.

P7 detail pass: 2026-09-27, явный запрос `task:plan-design ERP-IMPL P7`, D56; отдельное уточнение прежних скелетов, не пересмотр D1–D89.

P9: 2026-09-28, D77 — подготовлены два независимых аудита реализации с
автофиксами и финальная проверка их дельты. Исполнение только будущими командами
в новых сессиях; сейчас P9.1–P9.3 Not started. Добавление фазы меняет fingerprint:
finish сведён, нужен GREEN независимого design audit; прежний GREEN не переносится.

## 1. Context

Дизайн-программа Axioma ERP (`plans/erp/` — 14 доков 00–13, RUNBOOK_LAUNCHES.md) завершена:
GATE-2 = **READY к IT-0 (GREEN)**, RV-1..RV-9 закрыты (2026-07-08). Дизайн заморожен —
89 решений D1–D89 + ADR-001..096 + инварианты I1–I12/INV-* неприкосновенны. Настал этап
**кода**: `00_MASTER_PLAN_V3.md §9` определяет итерационный протокол IT-0..IT-12 по жёсткому
критпути `utils → events → core → data → tax → finance`. Репозиторий волны — существующий
приватный `~/projects/packages/erp-sdk` (D13); каркас Dart-монорепо внутри него закладывает Фаза 0 (IT-0).

Этот план **транскрибирует** IT-протокол в исполнимые items для назначенных Codex-моделей,
у которых нет доступа к дизайн-чату: каждый item несёт полное ТЗ + Code Guidance с конкретикой
(сигнатуры Dart, структуры пакетов, паттерны Drift), Required Reads конечны и упорядочены,
Validation — прогоняемые команды. **Дизайн не пересматривается**: конфликт входа с кодом →
`open-questions.md` + эскалация, НЕ самовольная правка канона (`plans/erp/` — SSOT дизайна).

Скоуп волны: **P1 = IT-0** (bootstrap, ADR-раунды #1/#2, базовый lint), **P2 = IT-1** (спайки
риска SP-1..27), **P3 = ранние сквозные design-контракты** (дыры 00 §12.2: sync/test-perf/auto-update),
**P4–P7 = IT-2..IT-12** (критпуть кода; детализируются дизайн-прогонами до code-level —
сигнатуры, раскладка файлов, паттерны, тест-матрицы). Исторический design-дом был Brain;
SSOT уже перенесён в `erp-sdk/plans/ERP-IMPL/` при exec-старте P1.0 (D29),
vault-копия остаётся зеркалом `brain sync`.

**Граница готовности на 2026-09-28:** журнал фиксирует закрытия P1–P6 и P8;
P7.1/P7.2/P7.3 GREEN; P7.4 closed-deviations по D64, AiResto/hardware pending.
P7.5–P7.8 закрыты в SDK scope по D67/D68/D70/D71. Внешние SP-21/X5/AiFina,
R/F/SP productionization и platform donor outcomes остаются deferred/unaccepted
в соответствующих backlog/acceptance contracts. Finish D72 сводит эти решения;
для нового Task execution нужен GREEN design audit его текущего fingerprint.
Повтор P8.1 attempt 2 от 2026-09-28 завершён отдельно по D73–D75; историческое
Done от 2026-07-27 не подтверждает факты на новую дату. Команда владельца на
исторические P8.2–P8.6 не подтверждена первичным вводом; reconstructed D17/brief
не заменяют его. Их результаты существуют, полную приёмку проверяет P9.
P9 подготовлена, не исполнена: Sol и Grok независимо проверят весь P1–P8 SDK
scope с автофиксами, затем Sol проверит итоговую дельту. Это не новые release gates.
Граница agentools_bridge остаётся D35; SDK GREEN не подтверждает
production/product/release readiness.

## 2. Execution Rules

- Один item за раз; статус в ПЛАНЕ обновляется до завершения работы (коммит-гейт закрытия §6 скилла).
- Статусы — 6 канонических строк байт-в-байт (plan-protocol §6).
- **Дизайн заморожен**: D1–D89/ADR-001..096/I1–I12/INV-* НЕ пересматривать. Конфликт входа-канона
  с реализацией → строка в `open-questions.md` (статус `Decision pending`) + эскалация (§10 скилла),
  НЕ править `plans/erp/*` молча. Новое решение = новый D# со ссылкой «supersedes», старый не редактируется.
- **Не трогать ничего вне колонки Scope item'а** (§9 мастер-плана): входы читать полностью, остальное — нет.
- Коммит-гейт: `🟢`/`🟠` только при закоммиченном диффе item'а (Conventional Commits ru, атомарно),
  `validate.sh`/`melos run analyze test` зелёный ДО коммита, review-fix отдельным коммитом (не amend).
  **Коммитить только пути своего item'а**; при `git index.lock` — подождать и повторить.
- После закрытия item/фазы — перезаписать `plans/ERP-IMPL/handoff.md`; рекомендован `/clear`.
- **P8 (дизайн-доводка) исполняется ПЕРВОЙ — до любого `plan-exec`** (design-трек, как P3; D17). Порядок внутри P8 строгий: P8.1 → P8.2 → P8.3 → P8.4 → P8.5 → P8.6.
- **P9 (D77):** P9.1 → P9.2 → P9.3, отдельные solo commands из новых сессий. Проверить текущую реализацию P1–P8; исторические terminal записи не переисполнять и не присваивать им новую авторизацию. Автофиксы только принятых SDK требований в P9.1/P9.2; P9.3 — дельта/acceptance. Grok — read-only reviewer внутри P9.2, Sol остаётся Task root; обычные route/authority/evidence gates обязательны.
- Порядок IT жёсткий (§9): IT-0→IT-1→IT-2→IT-3→IT-4→IT-5; IT-6/IT-7 ∥ после IT-5; IT-9 после IT-4.
  Фазы плана закрываются последовательно; P3 (design-контракты) — параллельный design-трек, не на критпути кода.
- После IT-0 обновлять и статус-борд `plans/erp/00_MASTER_PLAN_V3.md §8` (☑) — двойная бухгалтерия дизайн↔код.
- **Пути после переезда SSOT (D29, выполняет P1.0).** Дом плана — корень репо
  `~/projects/packages/erp-sdk`; все пути в **живых** носителях пишутся от него
  (`plans/erp/…`, `plans/ERP-IMPL/…`, `packages/…`, `contracts/…`). Живые носители: поля items
  и `## Phase Context` в `phases/Pn/Pn.md`, item spec в `phases/Pn/Pn.m.md`,
  `roadmap.md`, `index.md`, `handoff.md`, а в `plan.md` —
  секции 0–4 и 7. **Исторические носители не переписываются** (провенанс «как было»): `plan.md`
  §5 Decision Log, §6 Update Log, блоки `## Audit …`, а также `brief/**`, `research/**`,
  `findings/**`. Правило отображения для них: обозначим `{VP}` = `05-Projects/03-Packages/AxiomaErpSdk/plans`
  (vault-префикс; записан БЕЗ хвостового слэша намеренно — иначе замена P1.0 съела бы само это
  правило). Тогда `{VP}/erp/X` ≡ `plans/erp/X`, а `{VP}/ERP-IMPL/X` ≡ `plans/ERP-IMPL/X`
  (обе пары зеркалятся `brain sync` побайтово — замер `research/32-P1-writesite-conflict.md §6`).
  Пути на ЧУЖИЕ vault-планы (делегат `2026.07.27-AIFINA`) в репо не зеркалятся вовсе и несут
  явный префикс `vault:` — переписывать их в репо-относительную форму запрещено.
- **Validation не несёт host-bound путей** (абсолютные, `~`, `../`, `/tmp/`, URL): такой пункт
  получает `scope=internal`, и при отсутствии хотя бы одного публичного пункта closure-гейт
  `pre_final` даёт `block:ACCEPTANCE_NOT_PUBLIC` (механика — `research/32 §1`). Формулируй
  проверки от корня репо.
- **Переходное правило Layout v2 (до P6):** закрытие пункта фиксируется записью в `journal.jsonl`, находкой или решением при необходимости и регенерацией видов; поля исхода в файле ТЗ запрещены и ловятся линтером.

## 3. Routing

Отклонения от SSOT-матрицы (plan-protocol §9: exec = implementation/medium по умолчанию).
Схема таблицы — каноническая (`plan-protocol` §9, парсится `task_contract.build`): колонка `Items`
несёт ТОЛЬКО id или диапазон (`Pn.a–Pn.b`), колонка маршрута — ровно `<класс>/<effort>` без разметки.
`Batch` ниже — машинный Task workset: одна фаза, соседние ID и одинаковый Exec (D36).
Недоступный в Codex W1 заменён B2M/B2UI и отдельным P2.1 (D37); P3.1/P3.3
идут двумя отдельными вызовами в одной сессии. Полный маршрут — `execution-sheet.md`.

| Batch | Items | Model class/effort | Exec | Review | Почему |
|:--|:--|:--|:--|:--|:--|
| solo | P1.0 | implementation/medium | plan-exec | full | Переезд SSOT плана в репо (D29): открытых design-решений нет — маршрут и форма правки заданы D29 и `research/32 §7`, поэтому не frontier. `Review = full` и solo: item трогает пути во ВСЕХ фазах (~250 вхождений) и переключает дом плана — ошибка тихо ломает Required Reads всей волны, а слить его в B1a нельзя, потому что B1a закрывается уже В НОВОМ доме (P1.0 — предусловие closure P1.1) |
| B1a | P1.1–P1.5 | implementation/medium | plan-exec | light | Детерминированный scaffold монорепо, workspace, contracts, инварианты и CI по готовому ТЗ item'а |
| solo | P1.6 | frontier/high | manual | full | ⛔ ГЕЙТ-0, ДВА конфликта — один вердикт: `custom_lint 0.8.1 (analyzer ^8)` × `drift_dev 2.34.5 (analyzer ^13)` (переподтверждено P8.1) и `custom_lint 0.8.1 (cli_util ^0.4.2)` × `melos 7.8.2 (cli_util ^0.5.0)` (D31). У item'а ОТКРЫТОЕ design-решение (выбор пути линтования), а его провал молча обесценивает условные Validation P4–P6 (D21) |
| B1b | P1.7–P1.8 | implementation/medium | plan-exec | light | Конфигурация процесса поверх готового каркаса: pre-commit + SemVer + version lanes (дизайн-канон D34, реестр `versions.yaml`) и PR-шаблон + branch-правила — оба items детерминированы своим ТЗ, открытых решений нет |
| solo | P1.9 | frontier/high | manual | full | ADR-раунды #1/#2: приёмка ADR-024..096, 4 амендмента, evaluator-placement — несущие решения, меняющие счётчик пакетов |
| solo | P1.10 | frontier/high | manual | full | ADR-раунды #1/#2: приёмка ADR-024..096, 4 амендмента, evaluator-placement — несущие решения, меняющие счётчик пакетов |
| solo | P1.11 | implementation/medium | plan-exec | light | Два примера SDK и их строки workspace; корень уже резолвится без них (`dart pub get --dry-run`, 2026-09-23). Исполняется после P1.10 по D34; не блокирует ГЕЙТ-0 P1.6. |
| solo | P2.1 | implementation/medium | plan-exec | light | PoC MCP-сервера по готовому cookbook'у findings |
| B2PG | P2.2 | frontier/high | manual | full | Риск R-3 (диалект-паритет Drift+PG): вердикт ложится в фундамент слоя данных |
| B2PG | P2.3 | frontier/high | manual | full | Риск R-3 (диалект-паритет Drift+PG): вердикт ложится в фундамент слоя данных |
| solo | P2.4 | implementation/high | manual | full | SP-4 задаёт Rounding Contract T5, который норматив P6.3 потом реализует: фискальная арифметика не батчится под `light` (D6-инвариант §9) |
| B2M | P2.5–P2.9 | implementation/medium | plan-exec | light | Пять механических PoC с собственным Validation и закрытием каждого item (D37) |
| solo | P2.10 | frontier/high | manual | full | Темпоральность, латентность налогов, PDP и RLS — инварианты I3/I4 и периметр прав |
| solo | P2.11 | implementation/high | manual | full | Ограниченный PoC TaxRuleResolver: детерминированный tie и p99<10 мс на volume-model P2.14; провал порога — находка и эскалация (D38) |
| B2AZ | P2.12 | frontier/high | manual | full | Темпоральность, латентность налогов, PDP и RLS — инварианты I3/I4 и периметр прав |
| B2AZ | P2.13 | frontier/high | manual | full | Темпоральность, латентность налогов, PDP и RLS — инварианты I3/I4 и периметр прав |
| B2 | P2.14–P2.15 | implementation/high | manual | full | UI-стек и лицензионные условия: вердикт влияет на весь клиентский слой, но решение уже зафиксировано RAG-жатвой |
| solo | P2.16 | frontier/high | manual | full | Freeze схемы i18n, perf-базлайн, PDP-inject, оркестрация — замеры и решения, переписывающие ядро при ошибке |
| B2RPT | P2.17 | frontier/high | manual | full | Freeze схемы i18n, perf-базлайн, PDP-inject, оркестрация — замеры и решения, переписывающие ядро при ошибке |
| B2RPT | P2.18 | frontier/high | manual | full | Freeze схемы i18n, perf-базлайн, PDP-inject, оркестрация — замеры и решения, переписывающие ядро при ошибке |
| B2AI | P2.19 | frontier/high | manual | full | Freeze схемы i18n, perf-базлайн, PDP-inject, оркестрация — замеры и решения, переписывающие ядро при ошибке |
| B2AI | P2.20 | frontier/high | manual | full | Freeze схемы i18n, perf-базлайн, PDP-inject, оркестрация — замеры и решения, переписывающие ядро при ошибке |
| B2UI | P2.21–P2.22 | implementation/medium | plan-exec | light | AXF-компилятор PoC и obs-сублой по готовым блюпринтам (D37) |
| solo | P3.1 | implementation/medium | plan-exec | light | Документ-контракт H9 по прописанной дыре 00 §12.2; исполним сразу после P1 |
| solo | P3.2 | implementation/medium | plan-exec | light | Документ-контракт H10: тот же класс работы, но ЖДЁТ артефакты P2.14/P2.17 (volume-model, методика харнесса) — в батч с P3.1/P3.3 не сводится |
| solo | P3.3 | implementation/medium | plan-exec | light | Документ-контракт auto-update+подпись по прописанной дыре 00 §12.2; исполним сразу после P1 |
| solo | P4.1 | implementation/high | manual | full | Канон и код заморожены блюпринтами BP-P4-*; но деньги (I7), INV-OBS-1 и порядок middleware — correctness-critical |
| solo | P4.2 | implementation/high | manual | full | Канон и код заморожены блюпринтами BP-P4-*; но деньги (I7), INV-OBS-1 и порядок middleware — correctness-critical |
| solo | P4.3 | implementation/high | manual | full | Канон и код заморожены блюпринтами BP-P4-*; но деньги (I7), INV-OBS-1 и порядок middleware — correctness-critical |
| solo | P5.1 | implementation/medium | plan-exec | light | Загрузка модулей по готовому ТЗ; deny-by-default проверяется тестами |
| solo | P5.2 | implementation/high | manual | full | Единственная точка SQL платформы и изоляция R-3: ошибка расползается по всем потребителям |
| solo | P5.3 | frontier/high | manual | full | TemporalRepository — единственный write-path темпоральных таблиц: обход `supersede()` ломает I3/I4 молча, а частичный EXCLUDE/advisory-lock не проверяются тестами фич; цена ошибки — переделка ядра |
| solo | P5.4 | implementation/medium | plan-exec | light | ext-поля, настройки и каркас проекций по готовому ТЗ |
| solo | P5.5 | frontier/high | manual | full | PDP и RLS-компилятор: расхождение решения и политики = кросс-организационная утечка |
| solo | P5.6 | frontier/high | manual | full | Общий human/MCP SQL-компилятор с PDP-предикатом: ошибка раскрывает строки другой организации (D38) |
| solo | P6.1 | frontier/high | manual | full | Резолвер версий, чистый расчёт и округление с накопителями: неверный результат правдоподобен и проходит тесты фич |
| solo | P6.2 | frontier/high | manual | full | Резолвер версий, чистый расчёт и округление с накопителями: неверный результат правдоподобен и проходит тесты фич |
| solo | P6.3 | frontier/high | manual | full | Резолвер версий, чистый расчёт и округление с накопителями: неверный результат правдоподобен и проходит тесты фич |
| solo | P6.4 | implementation/high | manual | full | Тест-контур по готовому списку свойств канона; полнота покрытия — DoD фазы |
| solo | P7.1 | implementation/high | manual | full | recommended: Финансовая атомарность, SQLite/PG и exact tax journal по dossier; открытые реализации pinned. |
| solo | P7.2 | implementation/high | manual | full | recommended: Host composition, manifest и UI/MCP/PDP integration; после P7.3. |
| solo | P7.3 | implementation/medium | plan-exec | light | recommended: Документные H/P contracts из замороженного канона; до P7.2. |
| solo | P7.4 | implementation/high | manual | full | recommended: Offline queue/fiscal recovery и SDK-product integration; внешние milestones по receipts. |
| solo | P7.5 | implementation/medium | manual | light | D67: SDK acceptance tooling; external publisher/X5 вынесен в docs/backlog. |
| solo | P7.6 | implementation/high | manual | full | D68: SDK TUF/apply/ETL на synthetic fixtures; external acceptance deferred/unaccepted, production readiness pending. |
| solo | P7.7 | implementation/high | manual | full | recommended: Soak/restore/redaction tests и измеримые R/F gates. |
| solo | P7.8 | implementation/high | manual | full | recommended: Developer kit/public compatibility и внешние platform gates. |
| solo | P8.1 | implementation/high | manual | light | Пересверка стека по конечному списку фактов; решений нет, но источник обязан быть детерминированным (RAG: context7 → perplexity-web/WebFetch) |
| solo | P8.2 | frontier/high | manual | full | Доводка несущего (деньги, темпоральность, права, налоги) и кросс-фазовый синтез — договорённость владельца 2026-07-27 (D17) |
| solo | P8.3 | frontier/high | manual | full | Доводка несущего (деньги, темпоральность, права, налоги) и кросс-фазовый синтез — договорённость владельца 2026-07-27 (D17) |
| solo | P8.4 | frontier/high | manual | full | Доводка несущего (деньги, темпоральность, права, налоги) и кросс-фазовый синтез — договорённость владельца 2026-07-27 (D17) |
| solo | P8.5 | frontier/high | manual | full | Доводка несущего (деньги, темпоральность, права, налоги) и кросс-фазовый синтез — договорённость владельца 2026-07-27 (D17) |
| solo | P8.6 | frontier/high | manual | full | Доводка несущего (деньги, темпоральность, права, налоги) и кросс-фазовый синтез — договорённость владельца 2026-07-27 (D17) |
| solo | P9.1 | implementation/high | manual | full | recommended: первый полный аудит реализации P1–P8 и автофиксы по принятым контрактам; Sol выбран владельцем, D77 |
| solo | P9.2 | implementation/high | manual | full | recommended: Sol Task root + независимый Grok read-only review всего scope; подтверждённые автофиксы и Grok recheck, D77 |
| solo | P9.3 | implementation/high | manual | full | recommended: свежий Sol проверяет итоговую дельту/evidence и закрывает SDK scope; третий полный аудит не нужен, D77 |

**Сквозные правила инструментов** (не маршрут items, поэтому вне таблицы): внешние факты — версии
пакетов Dart/Flutter, CVE, лицензии — берутся через `context7` → `perplexity-web`/`WebFetch`;
Perplexity-гейт RUNBOOK: инструмент недоступен → СТОП, а не факт из памяти. Статус-правки борда
`plans/erp` §8 и docs-sync исполняются economy/low (thinking вредит — plan-protocol §9).

## 5. Decision Log

Решения находятся в `decisions/`. Из корня этого репозитория виды собирает соседний локальный Swissknifeman: `python3 ../swissknifeman/packages/task/scripts/plan-views.py decisions --plan-dir plans/ERP-IMPL`; для проверки свежести добавить `--check`. Перед вызовом проверить `skiller version` и наличие скрипта по указанному пути; не предполагать, что `packages/task` находится внутри ERP SDK.

OQ-5: **Resolved → [D48](decisions/D48-pagination-validators-ownership.md)** —
`Pagination` → contracts; Validators формы реквизитов → data,
регуляторные правила → regcontent.

## 7. Contracts

Заведена `finish` 2026-07-27 (D23). Носитель кросс-планового уведомления по `plan-protocol` §11:
обязанность, названная только в D-логе или в скелет-item'е, до адресата не доходит.

### Exported

| Контракт | Версия | Статус | Потребители | Уведомлены |
|:--|:--|:--|:--|:--|
| **Контракт фактов налогового ядра** — `TaxFacts` на границе `axioma_tax`: обязательные `minorPerMajor` (Δ3) и **составные** ключи накопителей (Δ4). Производят P6.2/P6.3; норматив — `research/31-P6-tax-deep.md §11` | v1 (P6.2/P6.3, D54–D55, ADR-104–105) | 🟢 заморожен | P7.1 (`axioma_finance`) · P7.4 (`axioma_fiscal`, 54-ФЗ) · P7.6 → план `2026.07.27-AIFINA` | P7.1/P7.4/P7.6 — Inputs items несут ссылку (D19); `2026.07.27-AIFINA` — уведомлён 2026-07-27 (D23) строкой `Consumed`; внесение `research/31 §11` в Required Reads его item'а сбора фактов — обязательство на его прогон 2/3 (item M3.8 ещё не заведён) |
| **База trace-hash** — `CanonicalJson` + `sha256Hex` из `axioma_utils` как единственный источник канонизации для PDP-trace (Δ5 `research/24`) и tax-trace (Δ8 `research/31`). Производит P4.1 | v1 (frozen, P4.1) | 🟢 заморожен 2026-09-26 | Внутриплановые: P5.5, P6.2 | Контракт-блоки P4/P5/P6 сведены (D19) — вне плана потребителей нет |

### Consumed

| Контракт | Донор-план | Pinned | Замечено | Реакция |
|:--|:--|:--|:--|:--|
| Дизайн-канон Axioma ERP: D1–D89 + ADR-001..096 + I1–I12/INV-* | — (не план, а замороженная дизайн-программа `plans/erp/`) | GATE-2 GREEN, RV-1..RV-9 закрыты 2026-07-08 | заморожен D2 | конфликт входа-канона с реализацией → `open-questions.md` + эскалация, НЕ правка канона |
| WIP-limit программы (exec-старт кодовой волны) | `plans/2026.07.17-AXIOMA-ORCHESTRA` (§5 D2) | 2026-07-17 | D12 | exec не запускается без явной D-записи владельца |
| **Closure-гейт плановой системы** — таблица код→действие `commands/plan-close.md`:103 + машинный `lib/task/plan_lint.py` `_lint_write_site_codes_44` (D91/D76) | swissknifeman `packages/task` (корень `~/projects/packages/swissknifeman/plans/`, точный план-донор не установлен — правило живёт в командах и линтере) | `plan-lint` 0.9.0 · `WRITE_SITE_CODES_CANON_DATE = 2026-07-27` | **2026-07-28 — противоречие:** `allow`/`block:ACCEPTANCE_NOT_PUBLIC` разрешён строкой 103 и запрещён линтером (OQ-8, D30) | ERP-IMPL резолюции не ждёт — D29 выводит все items из этого сочетания. Уведомление донора — обязанность **владельца**, `plan-lint` кросс-корневую связь не сверяет (§11); дублирующий носитель — строка Open risks `handoff.md` |

**Граница честно:** делегат `2026.07.27-AIFINA` живёт в ДРУГОМ корне `plans/`
(`05-Projects/01-Products/AiFina/plans/`) — `plan-lint` в root-режиме эту связь не сверяет
(§11). Дублирующий носитель обязательства один — строка Open risks в `handoff.md` донора
(в `open-questions.md` строки об этом контракте нет и не заводится: это не открытый вопрос,
а принятое обязательство с адресатом).

---
