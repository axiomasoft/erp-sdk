# Migration inventory archive

## 1

ERP-IMPL

## 2

Кодовая волна Axioma ERP: bootstrap монорепо `axioma_erp_sdk` → спайки риска → критпуть SDK Core → tax → finance → продукты (исполнение дизайн-программы `plans/erp/` от IT-0)

## 3

0.4.1

## 4

🟡 In progress

## 5

Executable Master Plan

## 6

opus (прогон 1) · opus/high (прогон 2 — code-level P4–P6, последовательно) · claude-fable-5 (прогон 3 — доводка несущего, фаза P8) · opus/high (`finish` 2026-07-27 — закрытие находок аудита захода 1; второй свип `finish` 2026-07-28 — находки захода 2)

## 7

3/3 — 8 фаз / 62 items, ядро экосистемы + cross-repo: прогон 1 = план + P1/P2/P3 детально, P4–P7 скелеты (2026-07-12); прогон 2 = code-level детализация P4/P5/P6 (2026-07-27); прогон 3 = фаза P8: RAG-пересверка (P8.1), frontier-доводка несущего research/10·22·24·31 (P8.2–P8.5), reconcile контрактов + Batch-ids + `roadmap.md` (P8.6, закрыт 2026-07-27, D17). Дизайн-бюджет исчерпан; `finish` (2026-07-27) — не четвёртый прогон, а канонический финальный свип §5 (закрытие находок `plan-audit design`, D20–D26; второй короткий свип 2026-07-28 — находки захода 2, D27)

## 8

2026-07-28

## 9

`~/projects/packages/erp-sdk` (приватное монорепо, СУЩЕСТВУЕТ — `axiomasoft/erp-sdk`, D13; каркас монорепо внутри него закладывает P1.1). Publisher-контур (RegCloud/RegHub/billing-backend) — вне 16 модулей, отдельные репо (Этап X/4)

## 10

16 ядро `axioma_{utils,events,core,plugins,data,sync,authz,tax,regcontent,finance,router,ui,mcp,assistant,fiscal,receipt}` + 5 contracts `axioma_{contracts,module_api,dev_runtime,cli,dev_sdk}`

## 11

phase-first

## 12

sonnet/medium (scaffold/механика exec) · opus/high (несущие срезы: temporal/PDP/tax/Money) · opus/xhigh (review несущих + plan-audit) · haiku/low (docs/status)

## 13

Dmitry Vostrikov

## 14

`repo:~/projects/packages/erp-sdk/plans/ERP-IMPL` (D29 перенёс переезд SSOT с шага 0 P4.1 на P1.0 — канон `plan-protocol` §12 «at exec start репо-копия становится SSOT», exec-старт авторизован D28). Переезд выполнен item'ом P1.0; vault-копия — зеркало `brain sync`, не источник истины

## 15

private

## 16

— (не сменяет план; исполняет дизайн-канон `plans/erp/`, который остаётся живым источником ТЗ)

## 17

—

## 18

🟢 Done

## 19

Сделать каталог `plans/` репозитория SDK домом плана ERP-IMPL: привести репо-копию к текущему состоянию vault'а, переписать пути в ЖИВЫХ носителях плана на репо-относительные, переключить Meta `Home`, завести `plans/ACTIVE.md` и ключ `plansDirectory`, закоммитить `plans/` в git и вернуть результат в vault синком. С момента item-коммита источник истины плана — репо; vault-копия становится зеркалом `brain sync`.

## 20

`plan-protocol` §12 предписывает: при exec-старте репо-копия становится SSOT — exec-старт авторизован D28 (2026-07-28), а D22(а) отложил переезд до P4.1. Из-за этого рассинхрона (код пишется в репо SDK, истина живёт в Brain) ни одна проверка дерева репо не может быть публично проверяемой, и closure-гейт `pre_final` структурно даёт `block:ACCEPTANCE_NOT_PUBLIC` — P1.1 невозможно закрыть (D29; механика и замер — `plans/ERP-IMPL/research/32-P1-writesite-conflict.md` §1 и §5). RAG:— (repo-grounded: `plan-protocol` §12; прогон `task_contract.evaluate` по всем items плана — `research/32 §3`).

## 21

(1) правка путей в живых носителях — две буквальные замены, где `{VP}` = vault-префикс из `plan.md` §2 Execution Rules: `{VP}/erp/` → `plans/erp/` и `{VP}/ERP-IMPL/` → `plans/ERP-IMPL/`; (2) Meta `Home` → `repo:` + путь из Meta `Repository` с хвостом `/plans/ERP-IMPL` (оговорка «до закрытия P1.0» снимается); (3) `plans/ACTIVE.md` по канону 4 строк (`**Active:** ERP-IMPL`); (4) ключ `"plansDirectory": "plans"` в `.claude/settings.json` (`plan-protocol` §15); (5) строка `.claude/settings.local.json` в `.gitignore`; (6) первый коммит каталога `plans/` в git (`plans/ERP-IMPL/**` + `plans/erp/**` как есть); (7) возврат результата в vault синком.

## 22

удаление или архивирование vault-копии — планы не удаляются (`plan-protocol` §12), копия остаётся зеркалом `brain sync`; правка ИСТОРИЧЕСКИХ носителей (`plan.md` §5 Decision Log, §6 Update Log и блоки `## Audit …`, а также `brief/**`, `research/**`, `findings/**`) — провенанс «как было» не переписывается (`plan.md` §2); правка путей на ЧУЖИЕ vault-планы (делегат `2026.07.27-AIFINA`) — в репо не зеркалятся, ни одна из двух замен их не задевает; `git push` в remote; любые файлы `.claude/`, кроме `settings.json`; любой код монорепо (P1.1+); правка чужого канона swissknifeman (OQ-8/D30 — не этим item'ом и не этим планом).

## 23

решение и его Consequences — `plans/ERP-IMPL/plan.md` §5 D29; определение `{VP}`, граница «живое/историческое» и правило отображения — `plans/ERP-IMPL/plan.md` §2 Execution Rules (два последних буллета); замеры поверхности правки — `plans/ERP-IMPL/research/32-P1-writesite-conflict.md` §6; конфигурация синка (folder-id `plans`) — вывод `brain status AxiomaErpSdk`.

## 24

всё от корня репо: `plans/ERP-IMPL/plan.md · plans/ERP-IMPL/phases/P1.md · plans/ERP-IMPL/phases/P2.md · plans/ERP-IMPL/phases/P3.md · plans/ERP-IMPL/phases/P4.md · plans/ERP-IMPL/phases/P5.md · plans/ERP-IMPL/phases/P6.md · plans/ERP-IMPL/phases/P7.md · plans/ERP-IMPL/phases/P8.md · plans/ERP-IMPL/roadmap.md · plans/ERP-IMPL/index.md · plans/ERP-IMPL/handoff.md · plans/ACTIVE.md · .claude/settings.json · .gitignore` (+ `plans/erp/**` — только `git add`, содержимое не меняется)

## 25

1) `plans/ERP-IMPL/plan.md` §5 D29 (решение + Consequences) 2) `plans/ERP-IMPL/plan.md` §2 Execution Rules — последние два буллета (определение `{VP}`, граница живого/исторического, запрет host-bound путей в Validation) 3) `plans/ERP-IMPL/research/32-P1-writesite-conflict.md` §6 (замеры) и §7 (граница правки)

## 26

Порядок жёсткий, шаги не переставлять. **Шаг 1** — `brain sync plans AxiomaErpSdk --prefer vault`: на входе в item vault опережает репо (в нём лежит ре-дизайн 2026-07-28), синк выравнивает. **Шаг 2** — `diff -rq` каталога плана в vault и в репо: расхождений быть не должно; разошлись — СТОП и эскалация, руками файлы не копировать. **Шаг 3** — ВСЯ дальнейшая правка ведётся в РЕПО-копии (не в vault): две замены из Scope Included п.1 по файлам списка Files. Для `plans/ERP-IMPL/plan.md` замена применяется ТОЛЬКО к строкам выше заголовка `## 5. Decision Log` и к строкам между `## 7. Contracts` и следующим заголовком уровня `## ` — §5, §6 и блоки `## Audit …` не трогаются (Scope Excluded). Остальные файлы списка обрабатываются целиком. **Шаг 4** — точечные правки: Meta `Home` (п.2), `plans/ACTIVE.md` (п.3), `plansDirectory` в `.claude/settings.json` (п.4 — существующие ключи `hooks`/`autoMemoryEnabled` сохранить), строка в `.gitignore` (п.5). **Шаг 5** — item-коммит (п.6). **Шаг 6** — бухгалтерия закрытия (Status, Completion Notes, Phase Status, Status Board, Update Log, `handoff.md`) — правится там же, в репо-копии. **Шаг 7** — `brain sync plans AxiomaErpSdk --prefer project`: результат возвращается в vault; затем bookkeeping-коммит. Vault-копия после шага 7 — зеркало, самостоятельных правок в ней больше не делается.

## 27

Абсолютный путь к репо берётся из `plan.md` Meta `Repository` и **в тексте этого item'а не повторяется** — ни в Validation, ни здесь. Причина не косметическая: абсолютный/`~`-путь в поле item'а делает acceptance-пункт `internal` и воспроизводит ровно тот дефект, ради устранения которого item заведён (`research/32 §1`); заодно это позволяет проверкам ниже честно требовать «ноль вхождений». По той же причине обе замены записаны здесь через `{VP}`, а не полным литералом: полный литерал в тексте item'а был бы съеден его же заменой и сломал бы проверку. `git add` — **только по путям Files**, перечисленными аргументами; `git add -A`/`git commit -a` ЗАПРЕЩЕНЫ (`plan-protocol` §6): в дереве репо лежит незакоммиченный чужой дифф (`docs/**` под `brain sync`, каталог `.claude/`, `.mcp.json.bak`) — он не трогается, не стэшится и не «прибирается», а называется в отчёте. Замену делать скриптом с ПРОВЕРКОЙ СЧЁТЧИКА: до замены посчитать вхождения, после — убедиться, что остаток `0` и число изменённых строк сошлось; «на глаз» не сверять. НЕ переписывать пути в исторических носителях — даже если они выглядят устаревшими: это провенанс, а не ошибка. НЕ удалять vault-копию. НЕ править содержимое `plans/erp/**` — замороженный дизайн-канон (D2), каталог только добавляется в git. Если `brain sync` даёт конфликт (exit 3) — СТОП и эскалация (`plan-protocol` §10, trigger «rule conflict»): ручное разрешение конфликта синка вне компетенции item'а. Item-коммит: `chore(plan): SSOT ERP-IMPL переезжает в репо (D29)`; bookkeeping-коммит — отдельный (`plan-protocol` §8, случай «item без кодового диффа: Scope = сам план» — топология из двух коммитов сохраняется).

## 28

проверки прогоняются от корня репо. Обе grep-проверки ниже намеренно записаны через класс `[…]`, чтобы **шаблон не совпадал сам с собой** (эти строки лежат внутри проверяемого дерева — прямой литерал дал бы вечную единицу вместо нуля). `git ls-files plans/ERP-IMPL/plan.md plans/erp/00_MASTER_PLAN_V3.md plans/ACTIVE.md` — все три файла в индексе; `grep -rc '05-Projects/03-Packages/AxiomaErpSdk/plans[/]' plans/ERP-IMPL/phases plans/ERP-IMPL/roadmap.md plans/ERP-IMPL/index.md plans/ERP-IMPL/handoff.md` — суммарно `0`; `grep -rc 'projects/packages/erp[-]sdk' plans/ERP-IMPL/phases` — `0` по всем файлам; `grep -n '^| Home |' plans/ERP-IMPL/plan.md` — значение начинается с `repo:`; `grep -c 'plansDirectory' .claude/settings.json` — `1`, и `python3 -c "import json;json.load(open('.claude/settings.json'))"` отрабатывает без исключения; `head -4 plans/ACTIVE.md` — канон 4 строк со строкой `**Active:** ERP-IMPL`; `git status --short -- plans .claude/settings.json .gitignore` — пусто после item-коммита; `python3 -m task.plan_lint plans/ERP-IMPL` — новых ERROR от диффа item'а `0` (K=0, `plan-protocol` §8 п.5; модуль берётся из установленного пакета `task`, PYTHONPATH задаётся окружением — абсолютный путь в этот пункт не вписывать); `python3 -c "from task import task_contract,route_evidence; c=task_contract.build('plans/ERP-IMPL','P1.1',actual_route=route_evidence.capture_actual('implementation','medium',source='self-attested',model='sonnet')); print(task_contract.evaluate(c))"` — `pre_mutation: allow`, `pre_final: allow`; он же для `P4.1` с маршрутом `frontier`/`high` — `allow`/`allow`.

## 29

каталог `plans/` (план + замороженный дизайн-канон) в git репо SDK; `plans/ACTIVE.md`; ключ `plansDirectory`; Meta `Home = repo:…`; живые носители плана с репо-относительными путями; vault-копия, выровненная синком; item-коммит + bookkeeping-коммит; закрытый гейт `pre_final` у P1.1 и P4.1 (`allow`/`allow`).

## 30

`brain sync plans AxiomaErpSdk --prefer vault` → `diff -rq` vault/репо `plans/` — 0 расхождений. Две замены (`{VP}/erp/` → `plans/erp/`, `{VP}/ERP-IMPL/` → `plans/ERP-IMPL/`) применены скриптом со счётчиком по `phases/P1–P8.md · roadmap.md · index.md · handoff.md` + точечно по `plan.md` (только строки выше `## 5. Decision Log` и между `## 7. Contracts` и следующим `## `-заголовком — §5/§6/audit-блоки не тронуты, сверено вручную: 2 и 4 вхождения старой формы там сохранены). Остаток замены `0` (на `20efaf8`): `grep -rc '05-Projects/03-Packages/AxiomaErpSdk/plans[/]' plans/ERP-IMPL/phases plans/ERP-IMPL/roadmap.md plans/ERP-IMPL/index.md plans/ERP-IMPL/handoff.md` = 0; `grep -rc 'projects/packages/erp[-]sdk' plans/ERP-IMPL/phases` = 0. Meta `Home` → `repo:~/projects/packages/erp-sdk/plans/ERP-IMPL`. `plans/ACTIVE.md` создан (канон 4 строк). `.claude/settings.json` получил `"plansDirectory": "plans"` (существующие `hooks`/`autoMemoryEnabled` сохранены), `python3 -c "import json;json.load(...)"` — без исключения. `.gitignore` получил строку `.claude/settings.local.json` (файл был untracked — `git rm --cached` не требовался). Item-коммит `20efaf8` (`chore(plan): SSOT ERP-IMPL переезжает в репо (D29)`, 103 файла — весь `plans/ERP-IMPL/**` + `plans/erp/**` как есть, `plans/ACTIVE.md`, `.claude/settings.json`, `.gitignore`); посторонний дифф (`docs/**`, прочие файлы `.claude/`, `.mcp.json.bak/.example`) не тронут. `brain sync plans AxiomaErpSdk --prefer project` вернул результат в vault, повторный `diff -rq` — 0 расхождений. Pre-mutation/pre-final task-контракт (`task_contract.evaluate`, `plans/ERP-IMPL`/`P1.0`, `implementation/medium`) — `allow`/`allow`; тот же прогон для `P1.1` (`implementation/medium`) и `P4.1` (`frontier/high`) — оба `allow`/`allow` (гейт `block:ACCEPTANCE_NOT_PUBLIC` снят), на дереве item-коммита `20efaf8`:
write-site: pre_mutation: allow · pre_final: allow.

## 31

—

## 32

Процессное отклонение (`plan-protocol` §6): финал-запись журнала (`--result closed-green`) добавлена ПОСЛЕ bookkeeping-коммита `2291f3e`, а не внутри него (append журнала выполнялся по факту готовой бухгалтерии) — ушла третьим коммитом `a007c15` (`plans/ERP-IMPL/journal.jsonl`, carve-out `plans/<PLAN-ID>/**`, содержательно план не меняет). Двухкоммитная топология (item + bookkeeping) по существу сохранена — третий коммит несёт только журнал.

## 33

no

## 34

🟢 Done

## 35

Заложить каркас Dart-монорепо `axioma_erp_sdk` ВНУТРИ существующего приватного репо `erp-sdk` (D13, Meta `Repository`) по `02 §2.1`: директории `contracts/ packages/ tools/ examples/`, `.github/`, `LICENSE-notices/`, `.gitignore` (Dart/Flutter), правка `README.md`, коммит.

## 36

Дом всей кодовой волны; без каркаса ни один последующий item не исполним. Топология фиксирована 02 §2.1 (RAG:✅ мельком через V4 2026-07-07: melos 7/workspaces, source-centric Dart). Репо СУЩЕСТВУЕТ и синкается с vault (D13) — `git init` не нужен.

## 37

дерево каталогов §2.1 поверх существующего репо; README (1 экран: что это, приватность, порядок чтения → CLAUDE.md) — дополняется, не затирается; `.gitignore`; `LICENSE-notices/` заготовка (contracts=Apache-2.0 позже).

## 38

содержимое пакетов (P1.3); pubspec workspace (P1.2); CI (P1.5); ADR (P1.9). Push в remote — НЕ в scope (remote существует; публикация — по решению владельца). Существующие `docs/` и `plans/` — НЕ трогать: они под `brain sync` (D13).

## 39

топология корня — `02 §2.1` (дерево); реестр репо — `02 §1.1`; факт репо и синка — D13.

## 40

от корня репо: `README.md · .gitignore · LICENSE-notices/.gitkeep · {contracts,packages,tools,examples,.github}/.gitkeep`

## 41

1) `plans/erp/02_Codebase_Architecture.md §2.1` (дерево корня) 2) `plans/erp/02_Codebase_Architecture.md §1.1` (реестр репо) 3) `plans/erp/00_MASTER_PLAN_V3.md §8 Фаза 0` (0.1)

## 42

дерево строго по §2.1 (не выдумывать доп. папок); README ссылается на CLAUDE.md как источник правил; `.gitignore` — стандартный Dart+Flutter (`.dart_tool/ build/ .packages pubspec.lock?`) — НО `pubspec.lock` коммитится (§2.1: «единый граф резолюции») → НЕ игнорировать его; `docs/` и `plans/` уже существуют в репо (синк с vault) — их содержимое не переписывать и не добавлять в `.gitignore`.

## 43

пустые папки держать через `.gitkeep` (git не хранит пустые директории); коммит — `chore(repo): каркас монорепо axioma_erp_sdk (02 §2.1)`; НЕ создавать `melos.yaml` (§2.1: «melos.yaml НЕ существует» — конфиг живёт в `pubspec.yaml`); НЕ добавлять пакеты/код (это P1.2/P1.3); `git add` только по путям Files (в дереве лежит синканый vault-контент — `git add -A` затащит чужой дифф). Если структура §2.1 конфликтует с чем-то — НЕ импровизировать, эскалировать (D2, plan-protocol §10).

## 44

проверки прогоняются от корня репо. `git status --short -- README.md .gitignore LICENSE-notices contracts packages tools examples .github` — пусто (дифф item'а закоммичен); `git ls-files LICENSE-notices contracts packages tools examples .github` — содержит `.gitkeep` в каждом из шести каталогов; `ls -la` в корне показывает `contracts packages tools examples .github docs plans` + `README.md` + `.gitignore` (дерево = `plans/erp/02_Codebase_Architecture.md §2.1`); `git log --oneline -1 c6a8835` — коммит каркаса существует в истории.

## 45

каркас корня §2.1 в репо `erp-sdk` + коммит.

## 46

код-дифф ВЫПОЛНЕН 2026-07-28: дерево §2.1 создано в репо — `contracts/ packages/ tools/ examples/ .github/` (по `.gitkeep`), `LICENSE-notices/.gitkeep`; `.gitignore` дополнен стандартными Dart/Flutter-игнорами (`pubspec.lock` НЕ игнорируется — его ещё нет); `README.md` дополнен (не переписан) строкой статуса и ссылкой на `CLAUDE.md`. Item-коммит `c6a8835` (8 файлов, `chore(repo): каркас монорепо axioma_erp_sdk (02 §2.1)`). Ручная проверка на `c6a8835`: `git status` по путям Files — чисто; дерево = `contracts packages tools examples .github docs plans` + README + .gitignore — совпадает с §2.1. **Item закрыт после P1.0** (переезд SSOT, D29): Validation прогнана в репо-относительной форме на дереве закрытия — все 4 пункта зелёные (`git status --short` по путям Files — пусто; `git ls-files` — `.gitkeep` в каждом из шести каталогов; `ls -la` корня = `contracts packages tools examples .github docs plans` + README + .gitignore; `git log --oneline -1 c6a8835` — коммит существует). Task-контракт (`task_contract.evaluate`, `implementation/medium`) — `pre_mutation: allow · pre_final: allow`.
write-site: pre_mutation: allow · pre_final: allow.

## 47

—

## 48

Процессное отклонение (`plan-protocol` §6): код-дифф item'а закоммичен 2026-07-28 в сессии `plan-exec`, которая закрыть item не смогла — closure упёрлась в `pre_final: block:ACCEPTANCE_NOT_PUBLIC` (D29, `research/32 §5`). Между коммитом кода и закрытием item'а вклинился item P1.0. Сам дифф проверен и не менялся; закрытие выполнено этой сессией без нового кодового диффа.

## 49

no

## 50

🟢 Done

## 51

Собрать корневой `pubspec.yaml` как pub-workspace (`workspace: [...]` с 21 путём) + секцию `melos:` (7.8, скрипты §2.1), `analysis_options.yaml` (`include: very_good_analysis` + analyzer plugin `axioma_lints`), `versions.yaml` (реестр version lanes D34).

## 52

Единый граф резолюции всех 21 пакета; melos-скрипты — интерфейс всех последующих CI/exec-прогонов; `versions.yaml` machine-readable — источник для compat-гейтов (§2.5).

## 53

корневой `pubspec.yaml` (`workspace:` перечень 21 + `melos:` скрипты `bootstrap/analyze/test:{unit,sqlite,pg,property}/golden:tax/compat/api:diff/format`); `analysis_options.yaml`; `versions.yaml` (lanes: sdk/schema/syncProtocol/pluginManifest/aiToolSchema/hardwareDriver/installer/contentPack).

## 54

сами пакеты и их pubspec'ы (P1.3); custom-lint реализация (P1.6); CI (P1.5).

## 55

корень+скрипты — `02 §2.1`; version lanes — `00 D34 (§3.2)`; стек — `00 §6` Stack Lockfile; **канон версий на дату bootstrap — `plans/ERP-IMPL/findings/RAG-P1-stack-melos.md`** (LIVE pub.dev + adversarial ✅ 2026-07-12: пины 22 пакетов, mcp_dart ^2.2.2 — OQ-1 закрыт D10, готовый root pubspec + melos-скрипты); готовый скелет — `findings/BP-P1-repo-skeleton.md`.

## 56

`pubspec.yaml · analysis_options.yaml · versions.yaml`

## 57

1) **`plans/ERP-IMPL/findings/BP-P1-repo-skeleton.md`** (готовый root pubspec/versions.yaml/дерево — основной шаблон) 2) **`plans/ERP-IMPL/findings/RAG-P1-stack-melos.md`** (базовый набор пинов 22 пакетов, 2026-07-12) 2а) **`plans/ERP-IMPL/findings/RAG-P8-stack-recheck.md`** (пересверка 2026-07-27 — ДЕЛЬТЫ поверх п.2: drift `^2.34.2`, sqlite3 `^3.5.0`, riverpod 3.4.x; §4 — что обязательно перепроверить `dart pub info` при пиннинге; при расхождении с п.2 побеждает этот файл) 3) `plans/erp/02_Codebase_Architecture.md §2.1` (сверка с каноном) 4) `plans/erp/00_MASTER_PLAN_V3.md §3.2 D34` (version lanes) 5) `…/AxiomaErpSdk/docs/03_Dev/Master_Implementation_Plan…` — **только «§1 Stack Lockfile»** (остальное partially-superseded, VS-1). (`findings/P1-stack-lockfile-rag.md` — УСТАРЕЛ, только история D9.)

## 58

версии — из `RAG-P1-stack-melos.md` (mcp_dart `^2.2.2`, riverpod 3.4.x, drift 2.34.x — все с pub.dev-источником; riverpod 3.3.x→3.4.x сверено P8.1 `findings/RAG-P8-stack-recheck.md`, non-breaking), финальная сверка `dart pub info <pkg>` при пиннинге; `dart_mcp` (labs.dart.dev 0.5.2 experimental) НЕ пиннить (D10); melos 7.8 конфиг в `pubspec.yaml` (не `melos.yaml`); `workspace:` = ровно 21 публикуемый (16+5) + tools/examples отдельно (§2.6 шаг 1); каждый пакет позже несёт `resolution: workspace`.

## 59

**ШАГ 0 — гейт свежести фактуры (D22):** сверить сегодняшнюю дату с датой последней RAG-пересверки (`RAG-P8-stack-recheck.md`, frontmatter `verified:` = 2026-07-27). Прошло **> 30 дней** → пины считаются `[UNVERIFIED]`, и ДО пиннинга повторяется пересверка тем же детерминированным методом (`dart pub info` + changelog вендора по списку `§4` того же файла), результат дописывается новым `findings/RAG-<дата>-stack-recheck.md`; пропустить шаг и пиннить по устаревшему файлу — дефект (D12 не фиксирует дату exec-старта, разрыв может оказаться полугодовым). Далее: источник версии при пиннинге — детерминированный `dart pub info <pkg>` (не Perplexity), findings/RAG — только сигнал что проверять; если версия Lockfile не существует на pub.dev (кандидат — mcp_dart 2.2.0) → находка канона: строка в `open-questions.md` + эскалация (D2), НЕ молчаливая замена; melos-скрипты — заглушки-обёртки над `dart`/`flutter`, наполняются P1.5; `versions.yaml` — плоский `lane: version` (`0.1.0`/`1`); НЕ придумывать lanes сверх D34.

## 60

`dart pub get` в корне резолвит workspace без ошибок (после P1.3 появятся пакеты — до P1.3 проверка на минимальном наборе допускается частичной, отметить); `melos --version` = 7.8.x; `versions.yaml` парсится (`dart -e` или yq).

## 61

корневой pubspec workspace + melos-секция + analysis_options + versions.yaml.

## 62

Гейт свежести фактуры (D22) пройден: последняя пересверка 2026-07-27, exec-старт 2026-07-28 (разрыв 1 день < 30) — повторная пересверка не требуется. Три файла созданы по `BP-P1-repo-skeleton.md` §1–§3 как есть (пины `RAG-P1-stack-melos.md`+дельты `RAG-P8-stack-recheck.md` — root pubspec несёт только `melos ^7.8.2`/`very_good_analysis ^10.3.0`, обе дельты пересверки P8.1 (drift/sqlite3/riverpod) их не касаются — они входят в per-package pubspec'ы P1.3/P5.3). `dart pub get` в корне: `No workspace packages matching packages/*` — ожидаемо и явно допущено самим Validation item'а («до P1.3 проверка… допускается частичной, отметить»): `packages/*`/`contracts/*` пока содержат только `.gitkeep`, путей `tools/axioma_lints`/`tools/dep_graph_check`/`examples/*` ещё не существует (заводит P1.3). `melos --version` не прогнан по той же причине (резолюция workspace недостижима до P1.3). `versions.yaml` парсится (`python3 -c "import yaml; yaml.safe_load(...)"` — без исключения, все 8 lanes D34 присутствуют). Item-коммит `36bd01f`. Task-контракт `implementation/medium` — `pre_mutation: allow · pre_final: allow`.
write-site: pre_mutation: allow · pre_final: allow.

## 63

Полная Validation (`dart pub get` резолвит весь workspace, `melos --version` = 7.8.x) — переносится на закрытие P1.3, когда появятся все члены workspace; это не отклонение, а порядок, предписанный самим item'ом.

## 64

—

## 65

—

## 66

🟠 Done with deviations

## 67

Сгенерировать 5 пакетов `contracts/` (скелеты §2.2: интерфейсы-заглушки, пустые схемы, `axioma_dev_sdk` = re-export) + 16 пакетов `packages/` (скелет §2.3: единственный публичный баррел `lib/axioma_<name>.dart`, `src/{domain,application,infrastructure}/`, README 1 экран, test-заглушка), каждый с `resolution: workspace` и deps строго по матрице §3.1.

## 68

21 пакет — несущий каркас; их границы/зависимости (§3.1) фиксируют критпуть и запрет циклов. Пустые пакеты нужны, чтобы `melos run test:unit` был зелёным (DoD Фазы 0) и последующие IT наполняли готовые скелеты.

## 69

21 pubspec (deps по §3.1-матрице); баррелы-заглушки; `src/`-скелет (utils/events — плоские `src/<topic>/`; ui — `widgets/`); README на каждый (ответственность/поверхность/слой); test-заглушка (`test('scaffolds', () => expect(true, isTrue))`).

## 70

реальная логика/схемы/типы (это IT-2+); custom-lint (P1.6); наполнение `contracts/` реальными сигнатурами сверх заглушек.

## 71

структура contracts — `02 §2.2` (таблица 5 пакетов); скелет ядра — `02 §2.3`; per-пакет раскладка — `02 §2.4.1–2.4.16`; матрица зависимостей — `02 §3.1`; чек-лист scaffold — `02 §2.6`.

## 72

`contracts/axioma_{contracts,module_api,dev_runtime,cli,dev_sdk}/**` · `packages/axioma_{utils,events,core,plugins,data,sync,authz,tax,regcontent,finance,router,ui,mcp,assistant,fiscal,receipt}/**`

## 73

1) `plans/erp/02_Codebase_Architecture.md §2.6` (чек-лист scaffold — пошагово) 2) `§2.2` (contracts) 3) `§2.3` (скелет ядра) 4) `§3.1` (матрица deps — какой пакет на что зависит) 5) `§2.4` (внутренняя раскладка `src/` по пакетам — как ориентир папок)

## 74

deps в каждом pubspec — РОВНО из §3.1 (лишняя зависимость = провал `dep_graph_check`); `axioma_contracts` — zero-Flutter/zero-Drift (только meta/freezed/decimal); баррел экспортирует только `src/` через `show`; НЕ реализовывать интерфейсы (заглушки-сигнатуры допустимы в contracts, но без бизнес-логики); счётчик пакетов = 16 ядро — но если P1.10 добавит `axioma_expr` (#17, evaluator-placement) — скелет добавляется тогда, здесь фиксировать 16 (open-questions).

## 75

генерировать через `dart create --template=package` затем правка pubspec/баррел (или `axioma create` появится позже — сейчас вручную/скриптом); `axioma_dev_sdk` — только re-export баррелов четырёх contracts-пакетов (ADR-032), без своего кода; НЕ копировать `src/`-подпапки из §2.4 с реальными файлами — только пустой каркас папок + `.gitkeep`; каждый баррел компилируется (`dart analyze` пакета зелёный). Анти-подгонка: если §3.1-зависимость создаёт цикл — это сигнал ошибки чтения, разобрать (цикла в §3.1 нет), не «обойти».

## 76

`melos run analyze` зелёный на всех 21; `melos run test:unit` зелёный (заглушки проходят); `dart run tools/dep_graph_check` (если готов) или ручная сверка pubspec-deps ⊆ §3.1; `dart pub get` в корне резолвит полный workspace.

## 77

21 пакет-скелет (5 contracts + 16 ядро) с баррелами, README, test-заглушками, deps по §3.1.

## 78

21 пакет сгенерирован по `BP-P1-repo-skeleton.md` §4–§5 (шаблон пакета + literal-матрица §5). **Найден и обойдён НОВЫЙ конфликт резолюции** (не документированный в D11/D21 ⛔ ГЕЙТ-0, который про `custom_lint`×`drift_dev`/analyzer): `custom_lint 0.8.1` требует `cli_util ^0.4.2`, а корневой `melos ^7.8.2` требует `cli_util ^0.5.0` — диапазоны не пересекаются, любой `dev_dependency: custom_lint`/`axioma_lints` в ЛЮБОМ члене единого pub-workspace валит `dart pub get` целиком (проверено диагностически: с полными per-package pubspec по шаблону §4.2 `dart pub get` падает; без `custom_lint`/`axioma_lints` — резолвится). Решение: `custom_lint`/`axioma_lints` dev-dep НЕ добавлены ни в один из 21 pubspec — это не самовольный компромисс по GATE-0 (P1.6 по-прежнему сам решает путь classic/native/blocked), а буквальное соответствие Scope Excluded этого item'а («custom-lint реализация (P1.6)»); P1.6 подключает custom_lint/axioma_lints вместе с решением по ГЕЙТ-0. Найденный конфликт — новый факт для P1.6 (Required Reads/резолв-проба P1.6 обязана учесть и его, не только analyzer-конфликт). Также out-of-scope правки: `tools/axioma_lints`, `tools/dep_graph_check`, `examples/*` НЕ созданы (вне Files этого item'а — Files ограничен `contracts/*`+`packages/*`; `tools/axioma_lints`/`tools/dep_graph_check` — Files P1.6). Validation (на дереве item-коммита `6d923ee`, диагностически — с workspace, временно урезанным до `packages/*`+`contracts/*`, т.к. `tools/axioma_lints`/`examples/*` ещё не существуют, что ожидаемо per Files-границы P1.2/P1.3/P1.6): `dart pub get` резолвит 21+3rd-party без конфликтов (`Got dependencies!`); `melos exec -- dart analyze --fatal-infos .` — SUCCESS на всех 21 (`No issues found!`, после подгонки: word-wrap баррел-докстрок ≤80 симв., алфавитная сортировка deps, `axioma_cli/bin/axioma.dart` — `stdout.writeln`+`exitCode=64` вместо `print`+`ignore`); `melos exec -- dart format --set-exit-if-changed .` — SUCCESS (0 файлов изменено); `melos exec --dir-exists=test -- dart test --exclude-tags=...` — SUCCESS, `All tests passed!` на всех 21. `dart run tools/dep_graph_check` — НЕ прогнан (инструмент не существует, Files P1.6). Полная резолюция корневого `dart pub get` (с реальным `pubspec.yaml`, включающим `tools/axioma_lints`) по-прежнему красная — `No workspace packages matching tools/axioma_lints` (ожидаемо, P1.6). Task-контракт `implementation/medium` — `pre_mutation: allow · pre_final: allow`.
write-site: pre_mutation: allow · pre_final: allow.

## 79

P1.6 обязан resolve-пробой учесть ОБА конфликта: (а) канонический `custom_lint`(analyzer^8)×`drift_dev`(analyzer^13) (D11/D21); (б) НОВЫЙ `custom_lint 0.8.1`(`cli_util ^0.4.2`)×`melos ^7.8.2`(`cli_util ^0.5.0`), найденный этим item'ом — при выборе classic custom_lint-пути (б) может потребовать доп. решения (даунгрейд melos-пина / апгрейд custom_lint / выделение melos в отдельный от workspace контекст), которое исполнителю P1.3 запрещено принимать самостоятельно (та же логика, что D21 «самостоятельный выбор компромисса запрещён»). Полная резолюция корневого `dart pub get` (25 членов) — после P1.6 создаст `tools/axioma_lints`/`tools/dep_graph_check` (`examples/*` пока без владельца-item'а — открытый пробел вне этого item'а).

## 80

Процессное отклонение: Validation прогнана на диагностически-урезанном workspace (`packages/*`+`contracts/*`, без `tools/`+`examples/` — временная неcommit-нутая правка root `pubspec.yaml` только для локального прогона `dart pub get`/`melos`, немедленно откачена, `git diff -- pubspec.yaml` после отката — пусто), а не на коммитнутом дереве целиком — коммитнутый корневой `pubspec.yaml` (P1.2) продолжает ссылаться на ещё не созданные `tools/axioma_lints`/`tools/dep_graph_check`/`examples/*`, поэтому дерево item-коммита `6d923ee` само по себе не даёт зелёный корневой `dart pub get` до закрытия P1.6 (и открытого пробела по `examples/*`). Материальное отклонение (status-rule): Validation "dart pub get в корне резолвит полный workspace" осталась красной на закоммиченном дереве — не чинится в рамках Scope этого item'а (Files ограничен `contracts/*`+`packages/*`), поэтому `🟠 Done with deviations`, а не `🟢`.

## 81

no

## 82

🟢 Done

## 83

Написать `CLAUDE.md` и `AGENTS.md` в корне репо для AI-исполнителей: инварианты I1–I12 (из `01 §9.1`), запретные зоны, правило «налоговые параметры не бывают кодом» (P1/D25), карта 21 пакета + критпуть, порядок чтения канона `plans/erp/`.

## 84

IT-2+ исполняются дешёвыми моделями по этим файлам; без явных инвариантов/запретов в репо исполнитель нарушит append-only/ULID/raw-SQL-запреты. Это operationalizes §8 п.0.4.

## 85

`CLAUDE.md` (инварианты I1–I12 таблицей; запреты: raw SQL вне data, double-деньги, autoincrement, UPDATE на темпоральных, налог-константы; карта пакетов+слои §3.1; критпуть; порядок чтения); `AGENTS.md` (тот же контент или указатель — по конвенции репо).

## 86

enforcement (это lint P1.6); ADR-файлы (P1.9/P1.10).

## 87

инварианты — `01 §9.1` (I1–I12 дословно); запреты/линты — `02 §3.2`; карта+критпуть — `02 §3.1` + `00 §4`; «параметры не кодом» — `00 D25` + `01 P1`.

## 88

`CLAUDE.md · AGENTS.md`

## 89

1) `plans/erp/01_Data_Model_and_Tax_Engine.md §9.1` (инварианты I1–I12 — перенести таблицей) 2) `plans/erp/02_Codebase_Architecture.md §3.2` (линты/запреты) 3) `plans/erp/02_Codebase_Architecture.md §3.1` (граф/слои — карта пакетов) 4) `plans/erp/00_MASTER_PLAN_V3.md §1 п.5` (не-пересматриваемые инварианты)

## 90

I1–I12 переносить дословно из `01 §9.1` (не пересказывать своими словами — это несущие инварианты); карта пакетов = §3.1-таблица; явно: «канон дизайна — `plans/erp/`, конфликт → эскалация, не править»; язык — как в vault (ru); файлы — мастер один, второй указывает (по образцу CLAUDE.md vault §10 IDE-адаптеров).

## 91

НЕ добавлять инвариантов от себя (ровно I1–I12 + именованные запреты §3.2); формулировка «налоговый параметр как enum/const запрещён» — из §3.2 `axioma_no_tax_literals`; порядок чтения: `00_MASTER_PLAN_V3 §9` → входы IT → нужный §. Держать ≤ разумного (это навигатор, не копия канона — указывать §-якорями, не копировать доки).

## 92

оба файла существуют; ручная сверка: все 12 инвариантов присутствуют (`grep -c 'I1\b\|I2\b...'` или визуально I1..I12); карта перечисляет 21 пакет; критпуть `utils → events → core → data → tax → finance` присутствует дословно.

## 93

`CLAUDE.md` + `AGENTS.md` с инвариантами/запретами/картой.

## 94

`CLAUDE.md` (мастер) переписан целиком — существующий файл нёс v1-контент (13 модулей, критпуть без `tax`, ссылки на устаревшие `docs/03_Dev/modules/*` — D14 их дисквалифицировал) и был приведён к v3-канону: §3 — I1–I12 дословно из `01_Data_Model_and_Tax_Engine.md §9.1`; §4 — 9 архитектурных инвариантов верхнего уровня (7 исходных + INV-AZ/PDP + запрет налог-констант D25); §5 — 10 именованных линтов из `02_Codebase_Architecture.md §3.2`; §6 — карта 21 пакета (16+5) + критпуть `utils → events → core → data → tax → finance` дословно; §7 — порядок чтения канона. `AGENTS.md` (указатель) обновлён точечно: счётчик модулей 13→21, критпуть, ссылка на `plans/erp/`+`plans/ERP-IMPL/`. Validation (на дереве item-коммита `1873488`): все 12 инвариантов присутствуют (`grep '| I<n> |' CLAUDE.md` — 12/12); критпуть-фраза присутствует дословно (1 вхождение); карта §6 перечисляет 21 пакет (`grep -c '^| \`(contracts|packages)/axioma_'` = 21). Task-контракт `implementation/medium` — `pre_mutation: allow · pre_final: allow`.
write-site: pre_mutation: allow · pre_final: allow.

## 95

—

## 96

—

## 97

no

## 98

🟠 Done with deviations

## 99

Создать `.github/workflows/` (§2.1): `ci.yaml` (lint→test unit→test SQLite→test PG matrix), `golden_tax.yaml` (golden-tax lane — заглушка no-op с TODO, наполнится IT-4), `compat.yaml` (compat-матрица «SDK × продуктовый слой» D30 — заглушка), `api_diff.yaml`, `export_contracts.yaml`, `release.yaml` — всё до publish на каждый PR, selective по `melos --diff`.

## 100

CI-зелёный — DoD Фазы 0; golden-tax lane (детерминизм SQLite↔PG бит-в-бит) — блокирующий гейт последующих tax-итераций; ранняя PG-матрица ловит диалект-дрейф с первого модуля.

## 101

6 workflow-файлов; PG-сервис в CI (docker postgres); стадии как no-op-заглушки где нет кода (golden/compat — TODO); selective-запуск через `melos --diff`.

## 102

реальные golden/compat-прогоны (нет кода — IT-1+); publish-шаги (боевые ключи — позже); custom-lint реализация (P1.6, но `ci.yaml` её ВЫЗЫВАЕТ).

## 103

стадии CI — `02 §6.1`; лейны golden-tax/compat — `00 §8 (0.5)`; экспорт контрактов — `02 §6.2`.

## 104

`.github/workflows/{ci,golden_tax,compat,api_diff,export_contracts,release}.yaml`

## 105

1) `plans/erp/02_Codebase_Architecture.md §6.1` (стадии CI, selective melos --diff) 2) `§6.2` (релиз/экспорт контрактов) 3) `plans/erp/00_MASTER_PLAN_V3.md §8 Фаза 0 (0.5)` (golden-tax lane, compat-матрица)

## 106

тест-матрица ОБЯЗАНА гонять SQLite И PG (drift_postgres) — не только SQLite (иначе диалект-дрейф не ловится, R-3); **PG-лейн блокирующий: `continue-on-error`/условный skip в CI запрещены** (skip легален ТОЛЬКО локально и только с явным сообщением — митигация M-5 `research/01-premortem.md`: отключённый PG в CI даёт зелёную волну с накопленным диалект-дрейфом, который вскроется на AiFina Cloud); golden/compat как no-op с явным `# TODO IT-1/IT-4` (не удалять лейн — DoD требует его существования); PG-версия из Stack Lockfile. Лейн `analyze` обязан включать guard-«канарейку» линтов из P1.6 (M-2) — при незагрузившемся плагине джоба падает, а не зеленеет; до закрытия P1.6 — заглушка с `# TODO P1.6 canary`.

## 107

заглушка-лейн = job, который `echo "TODO: golden-tax lane, наполняется IT-4" && exit 0` (зелёный, но видимый); `melos --diff` — selective на изменённые пакеты; секреты publish — НЕ хардкодить (заглушка); анти-самообман: no-op-лейн честно помечен TODO, НЕ выдаётся за работающий гейт (Code-Guidance-паттерн §2 анти-самообман).

## 108

`ci.yaml` синтаксически валиден (actionlint или push в ветку); на пустых пакетах CI зелёный (lint+unit проходят, golden/compat no-op зелёные); PG-job поднимает postgres и коннектится.

## 109

6 CI-workflow (рабочие lint/test, no-op golden/compat/publish с TODO).

## 110

6 файлов созданы по `BP-P1-ci-workflows.md` §4–§7 (транскрипция канона §6.1/§6.2), с одной адаптацией: setup (Flutter action + `flutter pub get` + `melos bootstrap`) инлайнен в каждый job вместо отдельного composite `.github/actions/setup-workspace/action.yaml` — тот файл не входит в Files этого item'а (Files ограничен ровно 6 `.github/workflows/*.yaml`), а `tools/`/`examples/` composite-экшены заводить вне Files запрещено (тот же урок, что в P1.3). `ci.yaml`: 6 jobs (`lint`, `test:unit`, `test:sqlite`, `test:pg`, `contract:plugin`, `schema:export`); `custom_lint`/`dep_graph_check` шаги lint-джобы обёрнуты `if [ -f tools/.../pubspec.yaml ]` guard'ом (честный TODO-skip, не тихий noop) — оба инструмента ещё не существуют (P1.6). `golden_tax.yaml`/`compat.yaml`/`api_diff.yaml`/`export_contracts.yaml`/`release.yaml` — честные no-op заглушки (`echo TODO && exit 0`) по канону §6.1/§6.2. Validation (на дереве item-коммита `a7bccec`): YAML-синтаксис всех 6 файлов валиден (`python3 -c "import yaml; yaml.safe_load(open(f))"` — 0 исключений на всех 6; `actionlint` в окружении отсутствует — не установлен, зафиксировано как ограничение среды); postgres-сервис `test:pg` (image `postgres:17-alpine`, `pg_isready`-healthcheck) проверен ЛОКАЛЬНО докером (`docker run postgres:17-alpine` + `pg_isready -U postgres -d axioma_test` → `accepting connections`) — конфигурация сервиса валидна; диагностический контейнер `axioma-ci-pg-check` остановлен (`docker stop`), не удалён (`docker rm` попадает под deny-hard хук — при желании владелец удаляет вручную). **Материальный остаток**: полный «CI зелёный сквозным прогоном» НЕ достижим ни локально, ни реальным push сейчас — корневой `pubspec.yaml` (P1.2, уже закрыт) перечисляет `tools/axioma_lints`/`tools/dep_graph_check` как члены workspace, которых физически нет (P1.6); `flutter pub get`/`dart run melos bootstrap` проваливаются на КАЖДОМ job'е ДО первого содержательного шага (воспроизведено: `dart test -t property` из любого пакета уже падает с `No workspace packages matching tools/axioma_lints`, exit 65) — это НЕ дефект workflow-файлов, а тот же корневой разрыв, что найден в P1.3 (custom_lint/tools зависят от P1.6). Task-контракт `implementation/medium` — `pre_mutation: allow · pre_final: allow`.
write-site: pre_mutation: allow · pre_final: allow.

## 111

Сквозная зелёная CI (Validation «на пустых пакетах CI зелёный», «PG-job поднимает postgres и коннектится» — сервис-конфиг подтверждён локально, но джоба недостижима до резолюции workspace) — блокируется закрытием P1.6 (`tools/axioma_lints`, `tools/dep_graph_check`); после P1.6 достаточно снять guard-условие в `lint`-джобе (уже написан, сработает автоматически) и прогнать реальный push/PR. `actionlint`-проверка синтаксиса — не прогнана (инструмент недоступен в среде), заменена ручной YAML-валидацией.

## 112

Material-отклонение (status-rule): Validation «CI зелёный» осталась красной по причине, унаследованной от закрытого P1.2 (root pubspec ссылается на несуществующие `tools/`), а не из-за содержимого этого item'а — не чинится в рамках Files (только `.github/workflows/*.yaml`), поэтому `🟠`, а не `🟢`. Composite-экшен `setup-workspace` из блюпринта заменён инлайном в каждом job'е (тот же класс адаптации, что custom_lint-исключение в P1.3) — не меняет поведение, только организацию файлов, вне Files не создан.

## 113

no

## 114

⬜ Not started

## 115

Вынести вердикт ⛔ ГЕЙТ-0 резолв-пробой, учитывающей ОБА конфликта (D31), и по выбранному пути создать **автономный контур линтов вне workspace** — `tools/axioma_lints` с базовым набором (объём 0.6): `axioma_no_double_money`, `axioma_no_raw_sql`, `axioma_no_autoincrement`, `axioma_no_temporal_update`, `axioma_no_src_import` + фикстурные пакеты `tools/axioma_lints_fixtures`/`tools/axioma_fixture_dep` + guard-«канарейка»; плюс `tools/dep_graph_check` (валидатор pubspec-deps ⊆ §3.1 + счётчик пакетов) — единственный из них член workspace. Подключить выбранный механизм линтования через корневой `analysis_options.yaml` (`very_good_analysis` там уже включён P1.2).

## 116

Эти 4 запрета (double-деньги / raw SQL / autoincrement / UPDATE-на-темпоральных) — несущие инварианты (I7/ADR-006/D29/§3.8); ловить их с первого кода, до наполнения модулей. **Полная батарея линтов — ПОСЛЕ SP-9 (IT-1)**; здесь только базовый объём 0.6 (рассинхрон последовательности зафиксирован PF-1 — IT-0 не считается проваленным по недостающим SP-9-линтам). **Item несёт открытое design-решение и владеет его исходом (D21):** ⛔ ГЕЙТ-0 — конфликтов ДВА и вердикт по ним ОДИН: (а) `custom_lint 0.8.1 (analyzer ^8)` × `drift_dev 2.34.5 (analyzer ^13)` (`RAG:✅ 2026-07-27`, `findings/RAG-P8-stack-recheck.md`); (б) `custom_lint 0.8.1 (cli_util ^0.4.2)` × `melos 7.8.2 (cli_util ^0.5.0)` — найден замером P1.3, пины подтверждены первоисточником (`RAG:✅ 2026-07-28`, `findings/RAG-P1.6-workspace-contour.md §1`; апгрейд melos не лечит — 8.2.2 тоже `cli_util ^0.5.0`). Native-путь заявлен КАНДИДАТОМ, не вердиктом. Пять произведённых здесь линтов — условие пяти Validation в P4.1/P4.2/P4.3/P5.1/P6.1 («при закрытом P1.6 — …»): закрыть item `🟠` и пойти дальше = тихо вычеркнуть машинные запреты на ВСЕЙ волне при формально зелёных фазах. Поэтому маршрут — `frontier/high · manual · full`, вне батча B1.

## 117

резолв-проба ГЕЙТ-0 на временном члене-пробнике + запись её вывода ДОСЛОВНО в Completion Notes; `tools/axioma_lints` (5 линтов выше по выбранному пути) + фикстурные пакеты `tools/axioma_lints_fixtures` и `tools/axioma_fixture_dep` (`BP-P1-lints.md §1–§2`) с позитивной И негативной фикстурой на каждое правило; **guard-тест исполнимости плагина** (негативная фикстура, которая ОБЯЗАНА дать диагностик; её зелёный прогон = провал джобы — митигация M-2 `research/01-premortem.md`); `tools/dep_graph_check` (сверка deps с матрицей §3.1 + сверка ЧИСЛА пакетов с зафиксированным счётчиком 16/17) и возврат строки `tools/dep_graph_check` в `workspace:` корневого `pubspec.yaml`; подключение выбранного механизма в корневом `analysis_options.yaml` (замена легаси-секции `analyzer: plugins: [custom_lint]`, оставленной P1.2 как placeholder).

## 118

остальные линты §3.2 (`no_tax_literals`, `no_dynamic_public`, `contracts_isolated`, `no_flutter_in_domain`, `dep_matrix`-IDE) — это полная батарея после SP-9/IT-1; их можно оставить заглушками/TODO. **`examples/*` и `workspace:`-список в остальной части — НЕ этот item** (владелец — P1.11, исполняется раньше). **Аннотация `@Temporal` в продуктовых пакетах — НЕ этот item** (владелец — P5.3, `phases/P5.md`): здесь используется только фикстурный носитель.

## 119

перечень линтов и правила — `02 §3.2` (таблица); базовый объём — `00 §8 (0.6)` + `02 §2.6 шаг 4`; матрица deps — `02 §3.1`; **⛔ ГЕЙТ-0 — ДВА конфликта, один вердикт (D11/D21 + D31):** (а) custom_lint 0.8.1 (analyzer ^8) × drift_dev 2.34.5 (analyzer ^13); (б) custom_lint 0.8.1 (cli_util ^0.4.2) × melos 7.8.2 (cli_util ^0.5.0) — `findings/RAG-P1.6-workspace-contour.md`; форма пробы, карта членства workspace и критерий засчёта исхода — `research/33-P1.6-lint-contour.md`; native analyzer plugins (Dart ≥3.10, `analysis_server_plugin` 0.3.20) как основной кандидат — `findings/RAG-P1-custom-lint.md §2.6`; готовый код 5 правил — `findings/BP-P1-lints.md`.

## 120

`tools/axioma_lints/** · tools/axioma_lints_fixtures/** · tools/axioma_fixture_dep/** · tools/dep_graph_check/** · analysis_options.yaml (правка) · pubspec.yaml (одна строка: возврат `tools/dep_graph_check` в `workspace:`) · .github/workflows/ci.yaml (джоба `lint`: шаги линта и «канарейки» под выбранный путь — заглушки-guard'ы P1.5 написаны под классический `dart run custom_lint` и при native-пути НИКОГДА не сработают, оставив лейн зелёным на пустом месте)`

## 121

1) **`plans/ERP-IMPL/research/33-P1.6-lint-contour.md`** (норматив контура: карта членства §1, форма пробы §3, критерий засчёта исхода, владелец `@Temporal` §4) 2) **`plans/ERP-IMPL/findings/RAG-P1.6-workspace-contour.md`** (оба конфликта с пинами + замеры З-1/З-2 автономного контура) 3) **`plans/ERP-IMPL/findings/RAG-P1-custom-lint.md`** (API обоих путей, §2.6 native-скелет, §2.7 подводные камни, §4 `[UNVERIFIED]`-остатки) 4) **`plans/ERP-IMPL/findings/BP-P1-lints.md`** (готовый код правил + фикстуры + dep_graph_check) 5) `plans/erp/02_Codebase_Architecture.md §3.2` (правила дословно) 6) `§3.1` (матрица deps) 7) `plans/erp/00_MASTER_PLAN_V3.md §8 (0.6)`

## 122

**Предусловие: P1.11 закрыт** (корневой `dart pub get` зелёный) — иначе ни одна Validation этого item'а неисполнима; при красном корне СТОП и возврат к P1.11, «чинить корень по дороге» запрещено (чужой Scope). **ШАГ 0 — ГЕЙТ-0, три пробы на ВРЕМЕННОМ члене-пробнике** (`research/33 §3`; форма из `BP-P1-lints.md §0` буквально неисполнима — `drift_dev` в дереве появится только на P5.2/IT-3). Завести `tools/_gate0_probe` (`resolution: workspace`, строка в `workspace:` корня), прогнать `dart pub get` в корне ТРИ раза и сохранить вывод каждой ДОСЛОВНО: **P-1** dev-deps `custom_lint: ^0.8.1` → изолирует конфликт (б) cli_util×melos; **P-2** dev-deps `drift_dev: ^2.34.5` → контроль (обязан пройти: сам по себе drift_dev с корнем совместим); **P-3** оба сразу → итоговый факт по (а)+(б). Затем откат: каталог пробника удалён, строка из `workspace:` снята, корневой `dart pub get` снова зелёный, `git status` чист — пробник в коммит НЕ попадает. **Вердикт ровно один из ТРЁХ (D21), в Completion Notes с командами и их выводом:** **(1)** P-3 прошла → классический `custom_lint`-путь, код правил из `BP-P1-lints.md §1–§6` как есть, `custom_lint` — dev-dep потребителей; **(2)** P-3 упала (ожидаемо по D11/D31) → native `analysis_server_plugin` (Dart ≥3.10; локальный Dart 3.12.2 — замер `RAG-P1.6-workspace-contour.md §1`), правила адаптируются по `RAG-P1-custom-lint.md §2.6`, детект-логика НЕ переизобретается. **Исход (2) засчитывается ТОЛЬКО по наблюдаемому диагностику из CLI `dart analyze`** на фикстуре-нарушении (не «плагин объявлен»/«IDE подсвечивает») — иначе это исход (3); **(3) оба пути провалились** → item закрывается `🔴 Blocked`, а НЕ `🟠 Done with deviations`: строка в `open-questions.md` + эскалация владельцу за новым D# (варианты, которые исполнитель НЕ выбирает сам: понизить drift_dev, отказаться от машинных линтов и заменить их обязательным ревью-чеклистом, отложить волну). Закрытие `🟠` при исходе (3) прямо запрещено — от него зависят пять Validation P4–P6. **Контур обязателен в ЛЮБОМ исходе (D31):** `tools/axioma_lints`, `tools/axioma_lints_fixtures`, `tools/axioma_fixture_dep` — НЕ члены `workspace:` (тянут `analyzer`, несовместимый с `drift_dev`/`melos`), резолвятся собственным `dart pub get --directory=…`; в `workspace:` возвращается ТОЛЬКО `tools/dep_graph_check` (чистый Dart). **Запрещённые обходы:** `dependency_overrides` на `cli_util`/`analyzer` (`RAG-P1-custom-lint.md §2.7.4`), понижение `drift_dev` ради custom_lint (§2.0), понижение/апгрейд `melos` ради cli_util (не лечит — 8.2.2 тоже `^0.5.0`, а пин 7.8 канонический), внесение линт-пакетов в `workspace:` «чтобы IDE видела». **Эскалация при исходе (3) (`Escalation Needed: yes`):** СТОП, статус `🔴 Blocked`, строка в `open-questions.md`, эскалация владельцу за новым D#; вопрос сформулирован заранее — **OQ-7** (готов ли принять волну без машинных линт-гейтов и чем их заменить: понизить `drift_dev` ценой фич drift 2.34, заменить линты ревью-чеклистом, отложить волну). Самостоятельный выбор компромисса исполнителю запрещён — цена решения выходит далеко за границы item'а. Далее — правила линтов — из §3.2 дословно (`no_raw_sql` = `customStatement/customSelect/customUpdate` вне `packages/axioma_data/lib/src/`; `no_temporal_update` = `update()/delete()` на `@Temporal`-таблицах; `no_autoincrement` = `autoIncrement()`; `no_double_money` = `double` в money/rate-контексте; `no_src_import` = импорт `package:axioma_x/src/`); каждый линт — с позитивной И негативной фикстурой (тест ловит нарушение и НЕ ложно-срабатывает).

## 123

код правил брать из `BP-P1-lints.md` (написан под analyzer-8 API: `reporter.atNode`, `declaredFragment?.element`, TypeChecker) — при native-пути адаптировать по гайду из RAG-файла, НЕ переизобретать детект-логику; эвристика `no_double_money` — тип-based (Money/rate-контекст), не только имя переменной; каждый линт под тестом на фикстуре из `test/fixtures/` (нарушающий сниппет → ожидаемый диагностик); `dep_graph_check` — читает pubspec'ы, сверяет с захардкоженной матрицей §3.1, падает при лишней зависимости **и при расхождении ЧИСЛА пакетов с зафиксированным счётчиком** (16 либо 17 после решения OQ-2 в P1.10 — митигация M-4: иначе 17-й пакет `axioma_expr` войдёт в граф незамеченным). Анти-подгонка: фикстура-тест проходит общим путём линта, не спец-кейсом (Code-Guidance §1). **Аннотацию `@Temporal` в продуктовых пакетах здесь НЕ заводить** — её канонический владелец P5.3 (`packages/axioma_data/lib/src/temporal/`, `phases/P5.md` P5.3 Scope Included), второй владелец = молчаливый рассинхрон; правило матчит аннотацию по простому имени `Temporal`, носитель для фикстур — `tools/axioma_fixture_dep` (`BP-P1-lints.md §1`). **`no_temporal_update` ловит ДВА случая** (митигация M-3): (а) `update()/delete()` на `@Temporal`-таблице; (б) таблица с колонками `valid_from`/`valid_to`, у которой аннотации НЕТ (иначе новую темпоральную таблицу заведут без маркера, и прямой UPDATE пройдёт молча, ломая I3/I4 — причина 7 pre-mortem'а). **Guard-тест исполнимости (M-2):** отдельная фикстура-«канарейка», нарушающая заведомо простое правило, + тест, который ПАДАЕТ, если диагностик не пришёл. Смысл: native `analysis_server_plugin` — молодой API, при незагрузившемся плагине `melos run analyze` останется зелёным и разница «линт молчит» / «линта нет» станет ненаблюдаемой. Канарейка обязана быть в том же CI-лейне, что и `analyze`. **Проводка в CI — часть этого item'а:** шаги `custom_lint`/`dep_graph_check` джобы `lint` (`.github/workflows/ci.yaml`) написаны P1.5 под классический путь (`melos exec --depends-on=custom_lint -- dart run custom_lint`) и при native-пути не сработают НИКОГДА, оставив лейн зелёным на пустом месте — переписать шаг под выбранный механизм и добавить шаг «канарейка» (фикстур-пакет резолвится своим `dart pub get --directory=tools/axioma_lints_fixtures`, потому что он не член workspace). Анти-самообман: guard-условие `if [ -f … ]` после этого item'а обязано быть снято или инвертировано — «скипнутый шаг» и «пройденный шаг» в логе CI должны различаться.

## 124

(V1) вывод трёх проб ГЕЙТ-0 (P-1/P-2/P-3) приведён в Completion Notes дословно, вердикт назван одним из трёх; (V2) `git status --porcelain` не содержит следов пробника (`tools/_gate0_probe`), корневой `dart pub get` зелёный; (V3) `dart pub get --directory=tools/axioma_lints` и `dart pub get --directory=tools/axioma_lints_fixtures` зелёные (автономный контур резолвится вне workspace); (V4) `dart analyze` (для классического пути — `dart run custom_lint`) на пакете-фикстуре: КАЖДЫЙ из 5 линтов даёт диагностик на `bad.dart` и молчит на `good.dart` — 5 срабатываний и 0 ложных, числа в отчёте; (V5) `dart test --directory=tools/axioma_lints` зелёный, включая guard-тест «канарейки»; (V6) «канарейка» реально guard: при намеренно отключённом плагине (снятая `plugins:`-секция / снятый dev-dep — правка временная, откатывается) тот же прогон КРАСНЫЙ; (V7) `dart run --directory=tools/dep_graph_check bin/dep_graph_check.dart` зелёный на текущем дереве (deps ⊆ §3.1, число пакетов == счётчику 16) и КРАСНЫЙ на намеренно добавленной лишней зависимости (правка временная, откатывается); (V8) `melos run analyze` и `melos run test:unit` зелёные на всём workspace; (V9) `python3 -c "import yaml,sys; yaml.safe_load(open('.github/workflows/ci.yaml'))"` без исключения и шаг линта в джобе `lint` вызывает выбранный механизм без guard-скипа.

## 125

`axioma_lints` (5 базовых линтов + фикстурные пакеты + guard-«канарейка») + `dep_graph_check` (deps + счётчик пакетов) + подключение в `analysis_options.yaml` и в джобе `lint` CI + возврат `tools/dep_graph_check` в `workspace:`; **запись вердикта ГЕЙТ-0 в Completion Notes** — какой из трёх исходов, с командами P-1/P-2/P-3 и их выводом.

## 126

—

## 127

Полная батарея линтов (`no_tax_literals`, `no_dynamic_public`, `contracts_isolated`, `no_flutter_in_domain`) — принимается ПОСЛЕ SP-9 (IT-1/P2.9); здесь заглушки/TODO. **Адресная обязанность P5.3** (D32): канонической аннотации темпоральных таблиц обязано остаться имя `Temporal` — правило `no_temporal_update` ветви (а) матчит его по простому имени; переименование в P5.3 молча выключит половину линта, поэтому при заведении аннотации P5.3 обязан прогнать фикстуры `tools/axioma_lints_fixtures`. **Реальный сквозной прогон CI** (push/PR) — остаток P1.5: после этого item'а лейн `lint` впервые исполняет линт по-настоящему.

## 128

—

## 129

no

## 130

⬜ Not started

## 131

Настроить pre-commit-гейт (format+analyze), SemVer-политику + матрицу совместимости SDK↔продукты (ADR-009), и наполнить `versions.yaml` реестром version lanes D34 как машинно-читаемый источник (если не сделано в P1.2 — финализировать).

## 132

Каждый lane (`sdkVersion/schemaVersion/syncProtocolVersion/pluginManifestVersion/aiToolSchemaVersion/hardwareDriverVersion/installerVersion/contentPackVersion`) — отдельный compatibility-гейт (D34); pre-commit ловит формат/анализ до PR.

## 133

pre-commit hook (`melos run format` + `analyze`); документ SemVer-политики (короткий, в `docs/dev/`); финализация `versions.yaml` (8 lanes D34); branch-правила см. P1.8.

## 134

реальные compat-прогоны (P1.5 CI); полный ADR-009-текст (P1.9 — здесь только политика-файл).

## 135

lanes — `00 D34 (§3.2)`; SemVer/матрица — `00 §8 (0.7)` + ADR-009; версионирование — `02 §6.4`.

## 136

`.pre-commit-config.yaml` (или `tools/hooks/`) · `docs/dev/versioning.md` · `versions.yaml` (финал)

## 137

1) `plans/erp/00_MASTER_PLAN_V3.md §3.2 D34` (8 lanes) 2) `§8 (0.7)` 3) `plans/erp/02_Codebase_Architecture.md §6.4` (версионирование)

## 138

ровно 8 lanes D34 (не добавлять); pre-commit НЕ должен быть тяжёлым (format+analyze, не полный тест); SemVer-политика ссылается на ADR-009 (файл появится P1.9).

## 139

pre-commit через стандартный механизм (`.pre-commit-config.yaml` или git-hook скрипт в `tools/`); `versions.yaml` — плоский `laneName: "0.1.0"`; версионирование по §6.4 (train BoM). НЕ изобретать свою схему версий сверх D34/ADR-009.

## 140

pre-commit срабатывает на грязном формате (падает) и на чистом (проходит); `versions.yaml` содержит 8 lanes, парсится; `docs/dev/versioning.md` существует.

## 141

pre-commit-гейт + SemVer-политика + `versions.yaml` (8 lanes).

## 142

—

## 143

—

## 144

—

## 145

—

## 146

⬜ Not started

## 147

Создать `.github/PULL_REQUEST_TEMPLATE.md` (чек-лист: инварианты не нарушены, тесты, ADR-ссылка, lane-bump) и задокументировать branch-правила (trunk + feature, коммит-конвенция ru Conventional Commits).

## 148

Дисциплина PR-цикла (§9: одна итерация = один PR-цикл); чек-лист в шаблоне напоминает исполнителю про инварианты/lane-bump.

## 149

PR-template с чек-листом; `docs/dev/branching.md` (или в CONTRIBUTING) с branch/commit-правилами.

## 150

GitHub branch-protection (серверная настройка — по решению владельца, репо может быть локальным); CI-required-checks (P1.5).

## 151

`00 §8 (0.8)`; коммит-конвенция — plan-protocol §6 (Conventional Commits ru).

## 152

`.github/PULL_REQUEST_TEMPLATE.md · docs/dev/branching.md`

## 153

1) `plans/erp/00_MASTER_PLAN_V3.md §8 Фаза 0 (0.8)` 2) `plans/erp/02_Codebase_Architecture.md §6.1` (CI-контекст PR)

## 154

чек-лист PR-шаблона включает пункты: (a) инварианты I1–I12 не нарушены; (b) тесты зелёные (unit+SQLite+PG); (c) затронутый lane сбамплен в versions.yaml; (d) ADR-ссылка если решение; (e) нет кода вне scope item'а.

## 155

шаблон — markdown-чек-лист `- [ ]`; branch-правила краткие (trunk-based или GitHub Flow — по §6.1); коммиты ru Conventional Commits (`feat/fix/chore/docs(scope): …`). НЕ усложнять (это дисциплинарный документ).

## 156

оба файла существуют; PR-template содержит ≥5 чек-пунктов включая инварианты и lane-bump.

## 157

PR-template + branch/commit-документ.

## 158

—

## 159

—

## 160

—

## 161

—

## 162

⬜ Not started

## 163

Материализовать `docs/adr/` файлами: **принять** (status accepted) ADR-019 (Tax Scope), ADR-020 (Schema Ownership), ADR-022 (Layering), ADR-023 (ULID PK); занести ADR-013–017 как drafted; создать заголовки ADR-024–031 (§9 02; PF-1: 024–031, ADR-031 не терять).

## 164

ADR-файлы = источник истины реестра (00 §3.3); принятие 019/020/022/023 — предусловие критпути (ADR-019 держит скоуп tax до эпика T; ADR-023 ULID — глобальная PK-политика D29; ADR-020 Drift-owner; ADR-022 слои). DoD Фазы 0 требует ADR-раунд #1 закрытым.

## 165

файлы `docs/adr/ADR-019..023` (accepted, полный текст из черновиков `01 §11`); ADR-013–017 (drafted-заголовки/тела); ADR-024–031 (headers-заглушки, полный текст в P1.10).

## 166

ADR-024..096 приёмка (P1.10); переписывание дизайн-решений (D2 freeze — ADR транскрибируются из канона, не сочиняются).

## 167

черновики ADR — `01 §11` (ADR-014/015/016/017/019/020/022/023 drafted); реестр ADR — `00 §3.3`; заголовки 024–031 — `02 §9`; чек-лист — `02 §2.6 шаг 7`.

## 168

`docs/adr/ADR-013.md … ADR-031.md`

## 169

1) `plans/erp/01_Data_Model_and_Tax_Engine.md §11` (ADR-черновики — тела 019/020/022/023) 2) `plans/erp/00_MASTER_PLAN_V3.md §3.3` (реестр ADR — статусы) 3) `plans/erp/02_Codebase_Architecture.md §9` (заголовки ADR-024–031) 4) `plans/erp/02_Codebase_Architecture.md §2.6 шаг 7` (чек-лист файлов) 5) `plans/erp/00_MASTER_PLAN_V3.md §11.5` (ADR-019 Tax Scope — принять в IT-0)

## 170

ADR — стандартный формат (Context/Decision/Consequences/Status); тела 019/020/022/023 транскрибировать из `01 §11` (не сочинять — D2 freeze); ADR-019 (Tax Scope = «расчёт-для-прогноза», D35) принимается accepted; статусы точно по `00 §3.3`; ADR-024–031 = headers (Decision одной строкой из §9 02), полное тело — P1.10.

## 171

один файл на ADR; `Status: accepted` для 019/020/022/023, `Status: drafted` для 013–017, `Status: proposed` для 024–031-headers; НЕ менять формулировки решений (транскрипция канона); реестр `docs/adr/` = источник истины (00 §3.3) — согласованность номеров критична. Анти-подгонка: если черновик `01 §11` расходится с `00 §3.3`-реестром — это находка, зафиксировать в Completion Notes + эскалация (D2), не «сгладить».

## 172

`ls docs/adr/` содержит ADR-013..031; ADR-019/020/022/023 имеют `Status: accepted`; ручная сверка тел 019/020/022/023 с `01 §11`; реестр 00 §3.3 не противоречит файлам.

## 173

`docs/adr/ADR-013..031` (019/020/022/023 accepted, 013–017 drafted, 024–031 headers).

## 174

—

## 175

—

## 176

—

## 177

—

## 178

⬜ Not started

## 179

Принять ADR-024..096 как файлы (accepted/amended) + внести 4 обязательных амендмента текстом: **ADR-025** (dual-target `host`, event-payload versioning, cross-module dep co-solve — RV-4 b), **ADR-036/030** (kill-switch не нейтрализует код + entitlement-FSM без `security-revoked` — RV-4 c), **ADR-034** (Sigstore keyless → key-based/приватный для air-gapped — RV-4 e); **решить evaluator-placement** (`axioma_expr` #17 vs utils — RV-3 F2) → зафиксировать счётчик пакетов (16 или 17) во ВСЕХ доках; + мелочь ADR-раунда §12.2 (Tier-3 манифест `mcpTool.tier`, rounding major/minor, TZ-семантика дат, ENUM-append carve-out).

## 180

DoD ADR-раунда #2 (§8) — гейт Фазы 0. Evaluator-placement фиксирует, будет ли 17-й пакет `axioma_expr` — до этого evaluator НЕ реализуется дважды (RV-3 F2), и счётчик пакетов влияет на P1.3-scaffold и все доки. Мелочь §12.2 — инлайн-дельты, которые нужно приземлить в код/схему до модулей.

## 181

Несущее решение (routing opus/high D5) — evaluator-placement меняет топологию пакетов; ошибка = переделка scaffold.

## 182

файлы `docs/adr/ADR-024..096` (полные тела accepted/amended, транскрипция из `02 §9` + доков 03–13 per-phase ADR-таблиц); 4 амендмента текстом; **решение evaluator-placement** (ADR + запись в open-questions.md как Resolved→D#); фиксация счётчика пакетов в затронутых доках; мелочь §12.2 (перечень в Inputs).

## 183

реализация решений в коде (это IT-2+); пересмотр самих решений (D2 freeze — принимаем как есть).

## 184

заголовки/основания ADR-024..031 — `02 §9`; ADR-032..096 — per-phase таблицы доков `03..13` (реестр `00 §3.3`); 4 амендмента + evaluator + мелочь — `00 §8 (0.10)` + `00 §12.2` (строки: слот ADR-раунд #2, RV-2 I10 tier-3 манифест, RV-3 F2 evaluator, TZ-семантика дат, rounding major/minor, ENUM-append); evaluator-развилка — `02 §8.5`.

## 185

`docs/adr/ADR-024.md … ADR-096.md` · `plans/ERP-IMPL/open-questions.md` (evaluator resolved) · при +17: правка карты пакетов в `CLAUDE.md`/`00 §4`/`02 §2.1` (счётчик)

## 186

1) `plans/erp/00_MASTER_PLAN_V3.md §8 (0.10)` (DoD ADR-раунда #2, перечень 4 амендментов) 2) `plans/erp/00_MASTER_PLAN_V3.md §12.2` (мелочь: tier-3, evaluator F2, TZ-даты, rounding, ENUM-append) 3) `plans/erp/02_Codebase_Architecture.md §9` (ADR-024–031 основания) 4) `plans/erp/02_Codebase_Architecture.md §8.5` (evaluator-placement развилка) 5) `plans/erp/00_MASTER_PLAN_V3.md §3.3` (реестр ADR — какие фазы дали 032..096)

## 187

ADR транскрибируются из канона (D2 freeze — НЕ сочинять решения); 4 амендмента внести дословно по формулировкам §8 (0.10); **evaluator-placement**: выбрать `axioma_expr` (#17) ЛИБО utils-размещение по аргументам §8.5 — это единственное новое архитектурное решение, требует opus/high + фиксации D# в плане ERP-IMPL и обновления счётчика во всех доках; если решение = #17, добавить пакет-скелет (обновить P1.3-результат) и все счётчики «16»→«17»; TZ-семантика дат (org-TZ для бизнес-дат, UTC для timestamps — дефолт-кандидат §12.2) → амендмент в `01`; rounding ruble/kopek→major/minor; Tier-3 в манифест `mcpTool.tier:0|1|2|3` (06 §11).

## 188

один файл на ADR; `Status: accepted` или `amended` (с блоком «Amendment RV-N: …»); DoD-критерий строгий — **ВСЕ** ADR-024..096 существуют файлами (грепом проверяемо: `ls docs/adr/ | wc -l` покрывает диапазон); evaluator-решение зафиксировать в `open-questions.md` (`Resolved → D#`) + в `plan.md §5` новый D#; счётчик пакетов согласован во всех доках (иначе DoD не выполнен). Анти-самообман (Code-Guidance §2): item НЕ 🟢, пока хоть один ADR-024..096 отсутствует файлом ИЛИ счётчик пакетов расходится между доками — Pending Work с точным списком. If-then (Code-Guidance §3): если транскрипция ADR обнажает противоречие между доками канона — эскалация (D2), не самовольное «сглаживание».

## 189

`ls docs/adr/` покрывает ADR-024..096 (нет дыр в диапазоне — скрипт-проверка непрерывности номеров); 4 амендмента присутствуют (`grep -l "Amendment" docs/adr/ADR-{025,036,030,034}.md`); evaluator-placement решён (D# в plan.md + Resolved в open-questions); счётчик пакетов идентичен в `CLAUDE.md`/`00 §4`/`02 §2.1`; `melos run analyze` зелёный (если +17 — новый пакет-скелет добавлен и резолвится).

## 190

`docs/adr/ADR-024..096` (accepted/amended) + 4 амендмента + evaluator-решение (D# + open-questions) + согласованный счётчик пакетов.

## 191

—

## 192

—

## 193

—

## 194

—

## 195

⬜ Not started

## 196

Сделать корневой `dart pub get` зелёным ВПЕРВЫЕ за волну: создать скелеты `examples/example_plugin` и `examples/playground_app` (канон `02 §2.1`) и привести `workspace:`-список корневого `pubspec.yaml` к фактическому состоянию — снять `tools/axioma_lints` (навсегда, D31: пакет тянет `analyzer`, несовместимый с `drift_dev`/`melos`) и `tools/dep_graph_check` (временно — строку возвращает P1.6 вместе с самим пакетом).

## 197

С P1.2 корневой `pubspec.yaml` перечисляет четыре несуществующих каталога, поэтому `dart pub get` / `melos bootstrap` / `melos run analyze` красные, а каждая CI-джоба падает ДО первого содержательного шага (замер — P1.5 Completion Notes; `RAG:— (repo-grounded: phases/P1.md P1.3/P1.5 Completion Notes; findings/RAG-P1.6-workspace-contour.md §2 З-3)`). `examples/*` не создаёт НИ ОДИН item плана — пробел владения, найденный handoff'ом после P1.5. Пока корень не резолвится, ни одна Validation P1.6 неисполнима, а сам P1.6 — гейт-item с возможным исходом `🔴 Blocked`: держать замыкание workspace внутри него значит поставить работоспособность всего монорепо в зависимость от вердикта, к ней отношения не имеющего (разбор альтернатив — `research/33-P1.6-lint-contour.md §2`, D33).

## 198

`examples/example_plugin` — скелет эталонного плагина (пакет с `resolution: workspace`, зависимость на `axioma_module_api`, баррел + заглушка класса плагина + test-заглушка, README 1 экран); `examples/playground_app` — скелет мини-приложения **чистым Dart, БЕЗ зависимости от Flutter SDK** (баррел/`bin`-заглушка + test-заглушка + README с явным TODO про флаттеризацию); правка `workspace:` корневого `pubspec.yaml` (две строки сняты, комментарий-ссылка на D31/P1.6 оставлен).

## 199

реальная логика плагина и PluginContractTests (IT-1+, CI-джоба `contract:plugin` до тех пор остаётся заглушкой); флаттеризация `playground_app` (OQ-9); создание `tools/axioma_lints`/`tools/dep_graph_check` (P1.6); `tools/assembly`/`api_baselines`/`copybara`/`schema_export` из `02 §2.1` (IT-1+, в `workspace:` не перечислены и не заводятся).

## 200

дерево репо и назначение `examples/*` — `02 §2.1`; шаблон пакета-скелета (pubspec · баррел · README · тест-заглушка) — `findings/BP-P1-repo-skeleton.md §4`; карта членства workspace и обоснование снятия строк — `research/33-P1.6-lint-contour.md §1–§2`; пины и замеры — `findings/RAG-P1.6-workspace-contour.md §1–§2`.

## 201

`examples/example_plugin/** · examples/playground_app/** · pubspec.yaml (секция `workspace:`)`

## 202

1) `plans/ERP-IMPL/research/33-P1.6-lint-contour.md §1–§2` (карта членства + почему item отдельный) 2) `plans/ERP-IMPL/findings/BP-P1-repo-skeleton.md §4` (шаблон пакета-скелета — держаться его дословно) 3) `plans/erp/02_Codebase_Architecture.md §2.1` (дерево репо, назначение `examples/*`) 4) `plans/ERP-IMPL/findings/RAG-P1.6-workspace-contour.md §2` (замеры З-1/З-3 — что именно красное сейчас)

## 203

оба пакета — `publish_to: none`, `resolution: workspace`, `environment: sdk: ^3.12.0`, версия `0.1.0` (как у 21 скелета P1.3). **`playground_app` НЕ получает зависимости от Flutter SDK** — член workspace с flutter-dep потребовал бы `flutter pub get` бандлированным Dart 3.9.2 при корневом `sdk: ^3.12.0` и сделал бы корень красным локально (замер `findings/RAG-P1.6-workspace-contour.md §1`); отступление от формулировки канона «мини-Flutter-приложение» временное и названо в README пакета + OQ-9. `example_plugin` зависит ТОЛЬКО от `axioma_module_api` (матрица §3.1 на examples не распространяется, но лишние зависимости всё равно запрещены — их потом сверяет `dep_graph_check`). Строки `tools/axioma_lints` и `tools/dep_graph_check` снимаются из `workspace:`, на их месте — комментарий с причиной и адресом возврата (`# tools/dep_graph_check возвращает P1.6; tools/axioma_lints — автономный контур, членом не станет (D31)`). Ничего кроме секции `workspace:` в корневом `pubspec.yaml` не трогать (melos-секция, dev-deps, скрипты — чужой Scope, P1.2). Скрипт `deps:check` в melos-секции остаётся ссылаться на ещё не существующий `tools/dep_graph_check` — это НЕ дефект и не чинится здесь (его создаёт P1.6): скрипт вызывается явно, резолюцию workspace не ломает.

## 204

генерировать по образцу уже созданных 21 скелетов (`packages/axioma_utils` как эталон структуры), не изобретая свой layout; баррел — `lib/<имя_пакета>.dart` с докстрокой ≤80 символов на строку (P1.3 ловил это `--fatal-infos`); тест-заглушка — ровно `test('scaffolds', () => expect(true, isTrue));`; README — 1 экран: ответственность, что появится позже, ссылка на канон `02 §2.1`. Порядок работы: (1) два пакета → (2) правка `workspace:` → (3) `dart pub get` в корне → (4) `dart format`/`analyze`/`test:unit` через melos. Анти-самообман: если корневой `dart pub get` не позеленел — это не «почти сделано», а незакрытый item: разобрать вывод солвера и назвать причину в Completion Notes (частая — забытый `resolution: workspace` в новом пакете). If-then: если солвер требует Flutter (значит куда-то просочилась flutter-зависимость) — снять её, а не переключаться на `flutter pub get`; если корень зелёный только при снятых `examples/*` — СТОП и эскалация (`plan-protocol` §10, trigger «rule conflict»), это означало бы конфликт с каноном `02 §2.1`, решать который исполнителю запрещено.

## 205

`dart pub get` в корне репо — `Got dependencies!`/`Changed N dependencies!` без ошибок (23 члена: 16+5+2 examples); `dart run melos bootstrap` проходит; `dart run melos exec -c 4 -- dart analyze --fatal-infos .` — SUCCESS на всех членах; `dart run melos exec -c 4 -- dart format --set-exit-if-changed .` — SUCCESS; `dart run melos exec --dir-exists=test -- dart test --exclude-tags="sqlite,pg,property,golden"` — SUCCESS; `python3 -c "import yaml; print(yaml.safe_load(open('pubspec.yaml'))['workspace'])"` печатает ровно 4 элемента (`packages/*`, `contracts/*`, `examples/example_plugin`, `examples/playground_app`); `git status --porcelain` не содержит незакоммиченного из Scope item'а.

## 206

два скелета `examples/*` + приведённая к факту секция `workspace:`; первый за волну зелёный корневой `dart pub get` (с записью команды и вывода в Completion Notes).

## 207

—

## 208

—

## 209

—

## 210

no

## 211

⬜ Not started

## 212

Доказать в PoC работоспособность `mcp_dart 2.2` для `axioma_mcp`: сервер + регистрация одного Tier-0 tool + argsSchema-валидация + вызов из клиента.

## 213

`axioma_mcp` (MCP1–6) стоит на mcp_dart; ранняя проверка версии/API снимает риск до эпика MCP (IT-6). MCP-сервер — интерфейс всей AI-поверхности.

## 214

PoC `spikes/sp1_mcp_dart/`: MCP-сервер, 1 tool (name+tier+argsSchema), вызов, ответ.

## 215

реальные tools ядра; tier-gate (это AZ/06); аудит.

## 216

описание SP-1 — `plans/erp/legacy/axioma-master-plan.md §7`; целевая раскладка — `02 §2.4` (axioma_mcp: server/tools/schemas).

## 217

`spikes/sp1_mcp_dart/**`

## 218

1) `plans/erp/legacy/axioma-master-plan.md §7` (SP-1, эпик MCP) 2) `plans/erp/02_Codebase_Architecture.md §2.4` (строка `axioma_mcp`)

## 219

версия mcp_dart из Stack Lockfile (`00 §6`); если API 2.2 разошёлся с ожиданием — RAG (context7 `mcp_dart`, Perplexity-гейт), зафиксировать факт; tool обязан нести name+tier+argsSchema (иначе ошибка загрузки — §2.4).

## 220

минимальный сервер, без ядра; argsSchema — JSON Schema; вердикт «подтверждён/скорректирован» в mini-report (версия API, подводные камни). НЕ тащить зависимости ядра в спайк.

## 221

PoC компилируется и запускается; tool вызывается, argsSchema отвергает битый ввод; mini-report с вердиктом в handoff.

## 222

`spikes/sp1_mcp_dart/` PoC + mini-report.

## 223

—

## 224

—

## 225

—

## 226

—

## 227

⬜ Not started

## 228

Доказать namespace/org-изоляцию данных на Drift (SQLite+PG): один процесс, изоляция per-org, паритет диалектов. Несущий (R-3 повышен).

## 229

`axioma_data` D5 `NamespaceIsolator` + I8 (`org_id NOT NULL`, кросс-org невозможен) стоят на этом; R-3 (Drift+PG) повышен → доказать первым.

## 230

PoC `spikes/sp2_namespace/`: изолятор org-scope на SQLite и PG; тест «кросс-org запрос пуст»; паритет.

## 231

RLS-компилятор (SP-12); темпоральность (SP-10); реальные репозитории.

## 232

SP-2 — `plans/erp/legacy/axioma-master-plan.md §7`; org-scope/tenancy — `01 §... (I8)` + `02 §2.4.5` (tenancy/); R-3 — `00 §12.1`.

## 233

`spikes/sp2_namespace/**`

## 234

1) `plans/erp/legacy/axioma-master-plan.md §7` (SP-2, эпик D) 2) `plans/erp/02_Codebase_Architecture.md §2.4.5` (axioma_data: tenancy/, dialect/) 3) `plans/erp/01_Data_Model_and_Tax_Engine.md §9.1 I8`

## 235

прогон на ОБОИХ диалектах (SQLite native + drift_postgres) — иначе R-3 не снят; изоляция через `org_id`-scope + (PG) RLS-хелпер как страховка; if(dialect) только в dialect/-слое (§2.4.5).

## 236

PoC на drift; тест кросс-org возвращает пусто на обоих; вердикт по стабильности drift_postgres 1.3.x (RAG context7 при сомнении); if drift_postgres не держит — contingency тонкий PG-слой (R-3 §12.1), зафиксировать. Анти-подгонка (Code-Guidance §1): расхождение SQLite↔PG = сигнал, разобрать до корня.

## 237

кросс-org тест зелён на SQLite и PG; паритет бит-в-бит на одинаковой последовательности; mini-report с вердиктом по drift_postgres.

## 238

`spikes/sp2_namespace/` + mini-report (вердикт R-3).

## 239

—

## 240

—

## 241

—

## 242

—

## 243

⬜ Not started

## 244

Доказать компиляцию `QueryBuilder`-DSL в Drift-запросы на SQLite+PG с паритетом плана. Несущий (R-3).

## 245

`axioma_data` D3 `QueryBuilder` — фундамент репозиториев; диалект-паритет плана запроса критичен (R-3).

## 246

PoC `spikes/sp3_querybuilder/`: минимальный DSL→Drift, прогон на обоих диалектах, сверка результата.

## 247

семантический слой (SP-17); ext-индексы (SP-10-соседство).

## 248

SP-3 — `plans/erp/legacy/axioma-master-plan.md §7`; `02 §2.4.5` (db/dialect).

## 249

`spikes/sp3_querybuilder/**`

## 250

1) `plans/erp/legacy/axioma-master-plan.md §7` (SP-3) 2) `plans/erp/02_Codebase_Architecture.md §2.4.5`

## 251

оба диалекта обязательны; raw SQL запрещён вне data (линт P1.6) — DSL компилирует в Drift-API, не строки.

## 252

маленький DSL (select/where/join); прогон SQLite+PG; вердикт по паритету и стабильности; расхождение — сигнал (Code-Guidance §1). НЕ строить полный QueryBuilder — только доказать подход.

## 253

DSL→Drift компилируется; результат идентичен SQLite↔PG на тест-наборе; mini-report.

## 254

`spikes/sp3_querybuilder/` + mini-report.

## 255

—

## 256

—

## 257

—

## 258

—

## 259

⬜ Not started

## 260

Прототип Rounding Contract: округление НДС per-line vs per-document, property-тест (Σ per-line vs per-doc расходится ≤ n копеек, идемпотентность). Скоуп вырос в Rounding Contract (T5, IT-4).

## 261

SP-4 расширен до Rounding Contract (`00 §8`): округление денег — источник копеечных расхождений и 54-ФЗ-риска; property-тест `01 §9.2` (Округление) фиксирует контракт до эпика T/F.

## 262

PoC `spikes/sp4_rounding/`: Rounding(unit/mode/scope), Decimal→Money, property-тест §9.2 «Округление».

## 263

резолвер налогов (SP-11); полный tax-движок (IT-4); реальные ставки.

## 264

SP-4 — `plans/erp/legacy/axioma-master-plan.md §7`; Rounding Contract — `00 §8 (эпик T5)` + `02 §2.4.6 (rounding.dart)`; property — `01 §9.2` (Округление).

## 265

`spikes/sp4_rounding/**`

## 266

1) `plans/erp/01_Data_Model_and_Tax_Engine.md §9.2` (свойство «Округление» + идемпотентность) 2) `plans/erp/02_Codebase_Architecture.md §2.4.6` (rounding.dart: unit/mode/scope) 3) `plans/erp/legacy/axioma-master-plan.md §7` (SP-4)

## 267

деньги — int minor units, Decimal только промежуточно (I7/ADR-008, линт no_double_money); scope включает `per_payer_period` (накопительное); идемпотентность округления обязательна.

## 268

Money+Decimal-мост; largest-remainder для распределения (allocate — 07 D45); property-тест fast-check-стиль; результат кормит T5. Анти-подгонка §1: property-тест зелёный общим путём, не подгон под кейс.

## 269

property-тест «Округление» зелён; идемпотентность держится; расхождение per-line/per-doc ≤ decl. scope; mini-report.

## 270

`spikes/sp4_rounding/` + property-тест + mini-report (вход в T5).

## 271

—

## 272

Полная реализация Rounding Contract — эпик T5 (IT-4/P6).

## 273

—

## 274

—

## 275

⬜ Not started

## 276

Доказать сторно-нейтральность (I12): `Reversal.of(entry)` копирует version-грануле (`account_version_id`/`tax_calculation_id`), вклад пары в баланс = 0 (property-тест §9.2 «Сторно на version-грануле»).

## 277

Финансовая неизменяемость (ADR-005, append-only + сторно-only) — несущий инвариант; линковка reversal↔original на version-грануле критична для корректности балансов.

## 278

PoC `spikes/sp5_reversal/`: JournalEntry(const)+Reversal.of()+property-тест нейтральности.

## 279

полный Ledger (IT-5); мультивалюта; период-close.

## 280

SP-5 — `plans/erp/legacy/axioma-master-plan.md §7`; I12 — `01 §9.1`; property — `01 §9.2` (Сторно на version-грануле).

## 281

`spikes/sp5_reversal/**`

## 282

1) `plans/erp/01_Data_Model_and_Tax_Engine.md §9.1 I12` 2) `§9.2` (Сторно на version-грануле) 3) `plans/erp/02_Codebase_Architecture.md §2.4.8` (journal.dart, Reversal.of) 4) `plans/erp/legacy/axioma-master-plan.md §7` (SP-5)

## 283

entry/reversal — const-объекты без сеттеров (ADR-005); reversal копирует version-id оригинала (не «текущие»); вклад в fin_balance_projection по version_id = 0.

## 284

const-модели; property-тест «entry+reversal ⇒ баланс 0»; version-гранула обязательна (I5). Анти-подгонка §1.

## 285

property-тест нейтральности зелён; mini-report.

## 286

`spikes/sp5_reversal/` + property-тест + mini-report.

## 287

—

## 288

—

## 289

—

## 290

—

## 291

⬜ Not started

## 292

Доказать `EventBus` (sync in-process + async fan-out), изоляцию ошибки подписчика, авто-отписку при unload (EV1–EV4).

## 293

`axioma_events` — критпуть #2; горизонтальные связи доменов идут через события (§3.1) — надёжность доставки/отписки несуща для развязки модулей.

## 294

PoC `spikes/sp6_eventbus/`: bus, подписка, sync/async доставка, ошибка подписчика изолирована, unload снимает подписку.

## 295

event journal (P2 §1.5); webhooks; реестр типов.

## 296

SP-6 — `plans/erp/legacy/axioma-master-plan.md §7`; `02 §2.4.2` (bus/envelope).

## 297

`spikes/sp6_eventbus/**`

## 298

1) `plans/erp/legacy/axioma-master-plan.md §7` (SP-6, эпик EV) 2) `plans/erp/02_Codebase_Architecture.md §2.4.2`

## 299

ошибка одного подписчика НЕ роняет fan-out; unload снимает подписки детерминированно.

## 300

in-process bus; тест изоляции ошибки + авто-отписки; RecordingEventBus для проверки. Минимум зависимостей.

## 301

тесты доставки/изоляции/отписки зелёные; mini-report.

## 302

`spikes/sp6_eventbus/` + mini-report.

## 303

—

## 304

—

## 305

—

## 306

—

## 307

⬜ Not started

## 308

Доказать Riverpod 3 scope-изоляцию per org/module в `axioma_core` (C1 `AxiomaLocator`): контейнеры не текут между scope.

## 309

DI Riverpod 3 — единственный механизм (§7.4, get_it не используется); per-org/per-session scope-изоляция несуща для multi-tenant.

## 310

PoC `spikes/sp7_riverpod_scope/`: ProviderContainer per-org, изоляция состояния, bootstrap-container без Flutter.

## 311

полный lifecycle FSM; command-bus; реальные сервисы.

## 312

SP-7 — `plans/erp/legacy/axioma-master-plan.md §7`; `02 §2.4.3` (di/, context_scope) + `§7.4` (Riverpod 3).

## 313

`spikes/sp7_riverpod_scope/**`

## 314

1) `plans/erp/legacy/axioma-master-plan.md §7` (SP-7, эпик C) 2) `plans/erp/02_Codebase_Architecture.md §2.4.3` 3) `§7.4`

## 315

Riverpod 3 API (версия из Stack Lockfile; RAG context7 при API-сомнении); bootstrap_container без Flutter (серверные процессы).

## 316

два org-scope, проверка неутечки; `bootstrap_container.dart`-паттерн. НЕ get_it.

## 317

тест изоляции scope зелён; серверный контейнер работает без Flutter; mini-report.

## 318

`spikes/sp7_riverpod_scope/` + mini-report.

## 319

—

## 320

—

## 321

—

## 322

—

## 323

⬜ Not started

## 324

Доказать `LLMProvider`-адаптер для GigaChat и YandexGPT (нормализация ответов) в контрактах `axioma_assistant`. Внешние API — Perplexity-гейт.

## 325

AI via MCP + российские LLM (ADR-004/012); LLM = инжектируемая capability (не ядро цикла — офлайн-выживание, 09); адаптер снимает риск интеграции провайдеров.

## 326

PoC `spikes/sp8_llm_provider/`: интерфейс `LLMProvider`, 2 адаптера (GigaChat, YandexGPT), нормализация в единый формат.

## 327

оркестрация (SP-19); tier-enforcement; voice.

## 328

SP-8 — `plans/erp/legacy/axioma-master-plan.md §7`; `02 §2.4.14` (assistant providers/); ADR-004/012.

## 329

`spikes/sp8_llm_provider/**`

## 330

1) `plans/erp/legacy/axioma-master-plan.md §7` (SP-8, эпик AS) 2) `plans/erp/02_Codebase_Architecture.md §2.4` (axioma_assistant: providers/)

## 331

актуальность API GigaChat/YandexGPT — RAG (perplexity-web, Perplexity-гейт RUNBOOK: недоступен → стоп, не из памяти); LLM за интерфейсом (замена провайдера не трогает ядро); секреты API — не хардкодить (env).

## 332

единый `LLMProvider`-контракт, 2 impl; нормализация текст/ошибки; вердикт по актуальности API в mini-report с датой RAG. If-then §3: если API провайдера изменился против ожиданий — зафиксировать, не подгонять.

## 333

оба адаптера собираются; нормализация даёт единый формат (mock или живой вызов при доступе); mini-report с RAG-датой.

## 334

`spikes/sp8_llm_provider/` + mini-report.

## 335

—

## 336

—

## 337

—

## 338

—

## 339

⬜ Not started

## 340

Доукомплектовать `tools/axioma_lints` полной батареей §3.2 сверх базового набора P1.6: `axioma_no_tax_literals`, `axioma_no_dynamic_public`, `axioma_contracts_isolated`, `axioma_no_flutter_in_domain`, `axioma_dep_matrix` (+ фикстуры).

## 341

Базовый lint принят в P1.6 (IT-0); полная батарея — по IT-1 (рассинхрон последовательности PF-1). `no_tax_literals` (P1/D25) — несущий запрет «налоговых параметров как кода», нужен ДО эпика T.

## 342

5 линтов выше + позитивные/негативные фикстуры каждого; обновление `analysis_options.yaml`.

## 343

базовые 5 (готовы P1.6); review-запреты (dart:mirrors и пр. — ревью, не линт).

## 344

перечень/правила — `02 §3.2` (полная таблица); `no_tax_literals`-эвристика — §3.2 (числовые const `*rate*/*vat*/*threshold*` + enum `VatRate/TaxSystem` по имени).

## 345

`tools/axioma_lints/** (дополнение) · analysis_options.yaml`

## 346

1) `plans/erp/02_Codebase_Architecture.md §3.2` (все линты) 2) `plans/erp/legacy/axioma-master-plan.md §7` (SP-9) 3) `plans/erp/00_MASTER_PLAN_V3.md D25` (параметры не кодом)

## 347

правила дословно из §3.2; `no_tax_literals` scoped к `axioma_tax/finance/fiscal`; каждый линт под фикстурой (ловит нарушение + не ложно-срабатывает).

## 348

custom_lint API; `contracts_isolated` = contracts не импортируют packages/; `no_flutter_in_domain` = flutter в src/domain/; фикстуры в `test/fixtures/`. Анти-подгонка §1: фикстура-тест общим путём линта.

## 349

`melos run analyze` использует все линты §3.2; фикстуры ловят нарушения; `dart test tools/axioma_lints` зелёный; mini-report.

## 350

полная батарея линтов §3.2 + фикстуры (снимает Pending Work P1.6).

## 351

—

## 352

—

## 353

—

## 354

—

## 355

⬜ Not started

## 356

Доказать лёгкую битемпоральность на Drift (SQLite+PG): `supersede()` в одной транзакции (BEGIN IMMEDIATE / advisory lock), property-тест non-overlap зелён на обоих, generated-column индекс по `ext`, частичный индекс «текущий срез», бит-в-бит паритет + (страховка) PG EXCLUDE/WITHOUT OVERLAPS.

## 357

`TemporalRepository` (эпик D7) + эпик T опираются на эту механику; I3 (non-overlap) / I4 (монотонность/ацикличность) — несущие инварианты. Ошибка = переделка ядра данных. Несущий (opus/high + review xhigh).

## 358

PoC `spikes/sp10_temporal/` (per brief): supersede-транзакция, non-overlap property, ext generated-индекс, partial-индекс, паритет, PG EXCLUDE-страховка.

## 359

резолвер-латентность (SP-11), trace/расчёт (эпик T), i18n-поля (SP-16), продуктовый код, схемы модулей, custom-lint (SP-9). API `TemporalRepository §3.8` — фиксирована.

## 360

**brief `plans/erp/briefs/SP-10-temporal.md`** (self-contained ТЗ); канон — `01 §3.2/§3.8/§3.9/§8/§9`.

## 361

`spikes/sp10_temporal/**`

## 362

1) **`plans/erp/briefs/SP-10-temporal.md`** (полное ТЗ спайка) 2) `plans/erp/01_Data_Model_and_Tax_Engine.md §3.8` (supersede/asOf, non-overlap) 3) `§3.2` (темпоральные конвенции) 4) `§9.1 I3/I4` + `§9.2` (non-overlap property)

## 363

по brief §1 DoD; оба диалекта обязательны; supersede в ОДНОЙ транзакции; non-overlap зелён на SQLite И PG (блокирующий IT-1); raw-вставка пересечения мимо репозитория падает на PG-constraint; API-сигнатура §3.8 не менять; инварианты I2/I3/I4 не пересматривать (brief §0).

## 364

следовать brief буквально; property-тест включает конкурентные supersede (никогда не создают пересечения); generated `daterange` STORED + EXCLUDE USING gist (PG<18) / WITHOUT OVERLAPS (PG18). Анти-подгонка §1: расхождение SQLite↔PG = сигнал до корня, молча не сглаживать. If-then §3: если non-overlap недостижим на диалекте без изменения §3.8 — эскалация (меняет D-основание), не импровизация.

## 365

non-overlap property зелён на SQLite и PG (блокирующий критерий IT-1); паритет бит-в-бит; планировщик использует generated/partial-индексы (оба диалекта); raw-пересечение падает на constraint; mini-report «подтверждён/скорректирован».

## 366

`spikes/sp10_temporal/` PoC + property-тесты + mini-report.

## 367

—

## 368

—

## 369

—

## 370

—

## 371

⬜ Not started

## 372

Замерить латентность `TaxRuleResolver` на строку чека: p99 < 10 мс с кэшем ruleset per (org, date). Несущий (perf-фундамент фискализации AiResto).

## 373

Чек AiResto и проводка AiFina считаются одним движком (D25/54-ФЗ); резолвер в write-path POS — p99<10мс NFR (`01 §9.4`). Медленный резолвер = торможение кассы.

## 374

PoC `spikes/sp11_resolver_latency/`: минимальный резолвер (каскад юрисдикций + specificity) + ruleset-кэш + бенч p99 на строку.

## 375

полный движок calculate (эпик T); trace; реальный контент.

## 376

NFR — `01 §9.4`; резолвер — `01 §3.4` (каскад/specificity); кэш — `02 §2.4.6` (ruleset_cache); SP-11 — `00 §8`.

## 377

`spikes/sp11_resolver_latency/**`

## 378

1) `plans/erp/01_Data_Model_and_Tax_Engine.md §9.4` (NFR p99<10мс) 2) `§3.4` (резолвер: каскад, specificity, tie-break) 3) `plans/erp/02_Codebase_Architecture.md §2.4.6` (ruleset_cache) 4) `plans/erp/00_MASTER_PLAN_V3.md §8` (SP-11)

## 379

кэш per (org, date), инвалидация пакетом; резолвер детерминирован (ровно один победитель, tie → ошибка, не молчаливый выбор — §3.4/property §9.2); замер на репрезентативном наборе правил (использовать volume-model из SP-14/SP-17 если готов).

## 380

бенч через `package:benchmark_harness` или ручной таймер N-прогонов, p99-перцентиль; прогрев кэша; вердикт по достижимости p99<10мс. If-then §3: если p99 недостижим — это находка (влияет на архитектуру кэша), эскалация, не ослабление порога.

## 381

p99<10мс на строку чека замерен и задокументирован; резолвер детерминирован; mini-report с методикой замера.

## 382

`spikes/sp11_resolver_latency/` + бенч + mini-report.

## 383

—

## 384

—

## 385

—

## 386

—

## 387

⬜ Not started

## 388

Доказать компилятор policy→PG `CREATE POLICY`: property-тест эквивалентности PDP↔RLS на PG, ручная политика ломает CI-diff. Несущий (PDP — единый источник прав).

## 389

Единый PDP `axioma_authz` (D42) генерирует RLS из политик (запрет дублирования логики прав — боль 1С); эквивалентность PDP↔RLS на PG — блокирующий критерий IT-1 (INV-AZ). Несущий (opus/high + review xhigh).

## 390

PoC `spikes/sp12_rls/` (per brief): компилятор подмножества политик → CREATE POLICY, property PDP↔RLS, CI-diff-гейт на ручную политику.

## 391

PDP-латентность (SP-13); полный PDP-алгоритм (эпик AZ); read-audit.

## 392

**brief `plans/erp/briefs/SP-12-13-PDP.md`**; канон — `06 §10.2` (SP-authz-1), `§5.2` (алгоритм PDP), `§2.2` (authz_*).

## 393

`spikes/sp12_rls/**`

## 394

1) **`plans/erp/briefs/SP-12-13-PDP.md`** (полное ТЗ SP-12/13) 2) `plans/erp/06_Roles_and_Access.md §10.2` (SP-authz-1, эквивалентность) 3) `§5.2` (алгоритм) 4) `§2.2` (схема authz_*)

## 395

по brief; property-тест: для выборки (subject, resource) решение PDP == видимость под сгенерированной RLS на PG; ручная правка политики → CI-diff падает (как RLS-компилятор); deny-by-default.

## 396

следовать brief; компилятор — подмножество ABAC-предикатов → SQL USING/WITH CHECK; CI-diff гейт как у токен-codegen. Анти-подгонка §1: расхождение PDP↔RLS = сигнал до корня. If-then §3: если эквивалентность недостижима на подмножестве — эскалация (меняет D42-основание).

## 397

property PDP↔RLS зелёная на PG (блокирующий IT-1); ручная политика ломает CI-diff; mini-report.

## 398

`spikes/sp12_rls/` + property-тест + mini-report.

## 399

—

## 400

—

## 401

—

## 402

—

## 403

⬜ Not started

## 404

Замерить `can()` p99<1мс по прогретому снапшоту (50 ролей × 500 политик), `canBatch` 200 пар <10мс. Несущий.

## 405

PDP — в write-path (command-bus гейт) и composition-gate; латентность p99<1мс (SP-authz-2) — иначе тормозит каждое действие. Гранулярность инвалидации кэша (RV-2 I2) подтверждается здесь.

## 406

PoC `spikes/sp13_pdp_latency/` (per brief): снапшот-кэш ролей/политик, бенч can()/canBatch, гранулярность инвалидации (per-subject+org).

## 407

RLS (SP-12); полный алгоритм; delegation/SoD.

## 408

**brief `plans/erp/briefs/SP-12-13-PDP.md`**; `06 §10.2` (SP-authz-2), `§5.2`; RV-2 I2 — `00 §12.2`.

## 409

`spikes/sp13_pdp_latency/**`

## 410

1) **`plans/erp/briefs/SP-12-13-PDP.md`** 2) `plans/erp/06_Roles_and_Access.md §10.2` (SP-authz-2 латентность) 3) `§5.2` (снапшот-кэш) 4) `plans/erp/00_MASTER_PLAN_V3.md §12.2` (RV-2 I2 гранулярность)

## 411

нагрузка 50 ролей × 500 политик; прогретый снапшот (`authz_rules_version`); адресная инвалидация per-subject + org для глобальных policy (RV-2 I2); замер p99.

## 412

бенч can() N-прогонов + canBatch 200 пар; вердикт по p99<1мс и стоимости инвалидации на busy-тенанте. If-then §3: p99 недостижим → находка (архитектура кэша), эскалация.

## 413

p99<1мс can() замерен; canBatch 200 пар <10мс; вердикт по гранулярности инвалидации; mini-report.

## 414

`spikes/sp13_pdp_latency/` + бенч + mini-report.

## 415

—

## 416

—

## 417

—

## 418

—

## 419

⬜ Not started

## 420

Калибровать SfDataGrid на Linux (100k строк журнала, 60fps скролл, keyboard-nav) + density-значения + бюджеты композиции на прототипах «журнал/POS-сетка»; паритет fallback `trina_grid`; +RV-6 dark data-viz + golden text-scale (SC 1.4.4). **Вывести volume-model** (микро/малый/средний × AiFina/AiResto) как вход SP-11/SP-17.

## 421

UI-kit решение (D41 Syncfusion за адаптером) держит перф-риск тяжёлых виджетов; density/бюджеты (UV-3) нормируются на прототипах; volume-model (§12.2) — обоснование объёмов перф-спайков.

## 422

PoC `spikes/sp14_grid/`: SfDataGrid 100k строк Linux (fps/keyboard), density-калибровка, бюджеты композиции, trina_grid-паритет, dark data-viz, text-scale golden, **volume-model одностраничник**.

## 423

token-codegen (SP-15); полный каталог виджетов (эпик UI).

## 424

`05 §12` (SP-14 скоуп); RV-6 dark/text-scale — `00 §2.3 (05)`; volume-model — `00 §12.2`; density/бюджеты — `04 §5.3` + `05 §6.3`.

## 425

`spikes/sp14_grid/** · plans/ERP-IMPL/findings/P2-volume-model.md`

## 426

1) `plans/erp/05_Design_System.md §12` (SP-14) 2) `plans/erp/00_MASTER_PLAN_V3.md §12.2` (volume-model, UV-3, RV-6 c/d) 3) `plans/erp/04_UI_Shell_and_Interface.md §5.3` (бюджеты композиции)

## 427

Linux desktop first-class (не web); лицензия Syncfusion Commercial `[UNVERIFIED]` — стоп-правило 05 §2.3 (при блоке → OSS-адаптер trina_grid/fl_chart); volume-model — ВХОД для SP-11/SP-17 (микро/малый/средний сегменты); dark data-viz различимость не-цветом.

## 428

прототип grid на 100k строк, замер fps/keyboard-nav; density-значения калибруются визуально; volume-model — таблица «сегмент × сущность × строк/год» в findings; вердикт по Syncfusion-перфу и fallback-паритету. If-then §3: если Syncfusion-лицензия блокирует — переключение на OSS-адаптер (стоп-правило 05 §2.3), не игнорировать.

## 429

SfDataGrid 100k @ ~60fps на Linux замерен; trina_grid-паритет по contract-тестам; volume-model-файл создан; text-scale golden при textScaleFactor; mini-report.

## 430

`spikes/sp14_grid/` + `findings/P2-volume-model.md` + mini-report.

## 431

—

## 432

—

## 433

—

## 434

—

## 435

⬜ Not started

## 436

PoC DTCG-JSON+resolver → `AxTokens`/ColorScheme; смена mode/density рантаймом без пересборки; contrast-lint падает на подсаженном нарушении; +RV-6 явный контраст-реестр пар + фикс muted/sunken. Предусловие эпика UI.

## 437

Design-tokens-as-data (D43): source of truth значений — DTCG-JSON, codegen ColorScheme (CI-diff гейт); смена темы/бренда без пересборки — фундамент white-label; contrast-lint (WCAG AA) — блокирующий гейт.

## 438

PoC `spikes/sp15_tokens/`: DTCG-JSON (3 слоя) → codegen, resolver mode×density, contrast-lint на токен-JSON, контраст-реестр пар.

## 439

grid-перф (SP-14); полный каталог; motion.

## 440

`05 §12` (SP-15); токен-пайплайн — `05 §3` + D43; контраст-реестр/muted-sunken — `00 §2.3 (05 RV-6)`.

## 441

`spikes/sp15_tokens/**`

## 442

1) `plans/erp/05_Design_System.md §12` (SP-15) 2) `§3` (3-слойная токен-архитектура, resolver-оси) 3) `plans/erp/00_MASTER_PLAN_V3.md D43` (пайплайн)

## 443

DTCG-совместимый JSON (primitive→semantic→component); codegen детерминирован (CI-diff гейт — ручная правка generated/ ломает); contrast-lint по токен-JSON (WCAG AA); контраст-пары — явный реестр, не эвристика (RV-6).

## 444

DTCG-JSON + build-скрипт → ColorScheme/AxTokens; смена mode/density через resolver рантаймом; тест: подсаженное нарушение контраста → lint падает. Анти-подгонка §1: contrast-lint ловит нарушение общим путём.

## 445

codegen из DTCG-JSON даёт ColorScheme; смена темы рантаймом работает; contrast-lint падает на нарушении (блокирующий критерий IT-1); mini-report.

## 446

`spikes/sp15_tokens/` + mini-report.

## 447

—

## 448

—

## 449

—

## 450

—

## 451

⬜ Not started

## 452

Доказать JSONB/JSON1 locale-map (`*_i18n`) на Drift: expression/generated-индексы, сорт/поиск по активному языку, fallback-цепочка, паритет SQLite↔PG (план запроса использует индекс на обоих). **Критерий: план Б (alternate-схема i18n) сформулирован ДО фриза схемы.** Несущий.

## 453

i18n данных (D46) через locale-map — если не держит индексируемость, менять СЕЙЧАС, не после T1 (DoD 07 §10.4: T1→T2 без миграций несущих). Фриз схемы — точка невозврата. Несущий (opus/high).

## 454

PoC `spikes/sp16_i18n/`: locale-map поля, expression/generated-индексы, fallback, паритет диалектов; carve-out DoD §10.4; **план Б документирован до фриза**.

## 455

темпоральность (SP-10); полная схема; UI-строки (ARB — отдельно).

## 456

`07 §9` (SP-16, locale-map на Drift); carve-out — `07 §10.4`; fallback — `07 §4`/D46.

## 457

`spikes/sp16_i18n/** · plans/ERP-IMPL/findings/P2-i18n-plan-b.md`

## 458

1) `plans/erp/07_Internationalization.md §9` (SP-16) 2) `§10.4` (carve-out DoD, append-миграция каталога) 3) `§4` (locale-triple, fallback) 4) `plans/erp/00_MASTER_PLAN_V3.md §9 IT-1` (критерий «план Б до фриза»)

## 459

оба диалекта; план запроса ОБЯЗАН использовать индекс на SQLite И PG (EXPLAIN); fallback-цепочка (uiLanguage→формат→jurisdiction); **если locale-map не держит индексируемость → план Б (alternate-схема) формулируется ДО фриза схемы** (блокирующий критерий); carve-out: индекс под второй язык = append-миграция каталога (07 §10.4).

## 460

JSONB (PG) / JSON1 (SQLite) locale-map; generated-колонка активного языка + индекс; EXPLAIN подтверждает использование индекса; план Б — документ в findings (что менять, если не держит). If-then §3: индексируемость не держится → план Б обязателен ДО фриза, эскалация владельцу (меняет схему до T1).

## 461

locale-map паритет SQLite↔PG; EXPLAIN показывает индекс на обоих; fallback работает; **план Б задокументирован** (findings-файл); mini-report.

## 462

`spikes/sp16_i18n/` + `findings/P2-i18n-plan-b.md` + mini-report.

## 463

—

## 464

—

## 465

—

## 466

—

## 467

⬜ Not started

## 468

Замерить metric-запрос (агрегат + multi-hop джойн + PDP-предикат) P95 на «журнал 100k» (UV-10); `rpt_rollup`-материализация + инвалидация по watermark; план использует индекс на SQLite и PG. **Deliverable: повторяемый perf-harness** (D7), не one-off — скрипт-генератор датасета + прогон-раннер + volume-model.

## 469

Перф семантического слоя экстраполирован, не замерен (UV-10, §12.3); это нагрузочное тестирование БД — фиксируется как повторяемая методика (downstream SP-14/эпик UI/cloud-ускоритель переиспользуют). Несущий (opus/high).

## 470

PoC `spikes/sp17_semantic_perf/`: генератор «журнал 100k» (по volume-model), metric-запрос P95-бенч, rpt_rollup + watermark-инвалидация, паритет плана; **harness как переиспользуемый инструмент** (`tools/perf/` или spike с документированным CLI).

## 471

PDP-инжект-эквивалентность (SP-18); полный семантический слой (эпик D/reporting).

## 472

`08 §9.2` (SP-17, UV-10); volume-model — SP-14 (`findings/P2-volume-model.md`) + `00 §12.2`; rpt_rollup — `08` D53.

## 473

`spikes/sp17_semantic_perf/** · tools/perf/** (harness)`

## 474

1) `plans/erp/08_Reporting_Semantic_Layer.md §9.2` (SP-17/UV-10) 2) `plans/erp/00_MASTER_PLAN_V3.md §12.3 UV-10` + `§12.2 volume-model` 3) `plans/ERP-IMPL/findings/P2-volume-model.md` (из SP-14)

## 475

датасет генерируется по volume-model (обоснованные объёмы, не «100k с потолка»); P95-замер повторяем (фиксированный seed, документированный CLI); harness — переиспользуемый (не выбрасывается после спайка — D7); план запроса использует индекс на SQLite И PG; fallback rpt_rollup при недостаточном перфе.

## 476

генератор-скрипт (seed-детерминизм) + раннер P95; harness с README (как запустить на новых данных); rpt_rollup-материализация + watermark-инвалидация PoC; вердикт P95 + нужен ли rollup по умолчанию. Анти-подгонка §1: замер честный (не подогнанный датасет). If-then §3: P95 неприемлем даже с rollup → находка (архитектура), эскалация.

## 477

P95 metric-запроса на «журнал 100k» замерен (UV-10 закрыт); harness повторно запускается на новом seed (D7); план использует индекс SQLite+PG; mini-report + методика.

## 478

`spikes/sp17_semantic_perf/` + повторяемый harness (`tools/perf/`) + mini-report (UV-10 методика).

## 479

—

## 480

—

## 481

—

## 482

—

## 483

⬜ Not started

## 484

Доказать: предикат Authz-грани в WHERE metric-SQL даёт идентичный результат для human-drill и MCP под одним subject; deny-by-default при отсутствии предиката; паритет SQLite↔PG.

## 485

Единый контракт `SemanticQuery` (INV-DRILL-1): human-drill и AI-metric-tool ходят одним путём (08 §4); права AI ⊆ прав инициатора инжектятся на compile-time — INV-SEM-2. Несущий.

## 486

PoC `spikes/sp18_pdp_inject/`: инжект PDP-предиката в metric-SQL, тест идентичности human/MCP, deny-by-default, паритет.

## 487

перф (SP-17); полный PDP (эпик AZ); полный semantic layer.

## 488

`08 §9.2` (SP-18); `08 §4` (SemanticQuery, PDP-инжект compile-time); INV-SEM-2.

## 489

`spikes/sp18_pdp_inject/**`

## 490

1) `plans/erp/08_Reporting_Semantic_Layer.md §9.2` (SP-18) 2) `§4` (SemanticQuery, PDP-предикат в WHERE) 3) `plans/erp/06_Roles_and_Access.md §5.1` (грань Authz)

## 491

предикат инжектится в metric-SQL (compile-time), одинаков для human-drill и MCP под тем же subject; отсутствие предиката → deny (не silent-filter, не пустой результат-как-успех — 08 RV-9); оба диалекта.

## 492

minimal metric + PDP-предикат в WHERE; тест: human-drill result == MCP result под subject; deny-by-default тест; вердикт. Анти-подгонка §1.

## 493

идентичность human/MCP под subject зелёная; deny-by-default при отсутствии предиката; паритет SQLite↔PG; mini-report.

## 494

`spikes/sp18_pdp_inject/` + mini-report.

## 495

—

## 496

—

## 497

—

## 498

—

## 499

⬜ Not started

## 500

Доказать planner→executor над N tools: p95 turn-latency; verifier stop-conditions гасят unbounded-ReAct; idempotency key (повтор при обрыве не двоит write); consistency router-tiers (local/cloud/deterministic); L2-degrade-путь без cloud.

## 501

Оркестрация `axioma_assistant` (сублой orchestration/, 09) — write только через command-bus под PDP инициатора; idempotency + stop-conditions несущи против двойных проводок и зацикливания. Несущий.

## 502

PoC `spikes/sp19_orchestration/`: planner/executor/verifier над mock-tools, idempotency-key, stop-conditions, L2-degrade, p95-замер.

## 503

explanation/injection (SP-20); реальные LLM (mock); полный ассистент.

## 504

`09 §10.2` (SP-19); оркестрация — `09 §4–8`; command-bus — `03 §7.1`.

## 505

`spikes/sp19_orchestration/**`

## 506

1) `plans/erp/09_AI_Orchestration_UX.md §10.2` (SP-19) 2) `§4–8` (planner/router/executor/verifier, degrade L0/L2) 3) `plans/erp/02_Codebase_Architecture.md §2.4` (assistant orchestration/)

## 507

idempotency key — повтор при обрыве НЕ двоит write (блокирующий критерий IT-1); verifier stop-conditions обязательны (unbounded-ReAct гасится); write только через command-bus; L2-degrade без cloud работает.

## 508

mock-tools; planner→executor цикл с verifier; idempotency-тест (повтор = один write); p95 turn-latency замер; вердикт. If-then §3: если детерминизм/idempotency недостижим — находка, эскалация.

## 509

idempotency-повтор не двоит write (блокирующий); stop-conditions гасят цикл; L2-degrade без cloud; p95 замерен; mini-report.

## 510

`spikes/sp19_orchestration/` + mini-report.

## 511

—

## 512

—

## 513

—

## 514

—

## 515

⬜ Not started

## 516

Доказать: объяснение собирается из `SemanticQuery.explanation` ⊕ `calculate()`-trace ⊕ `authz.explain()` и рендерится в диалоге; property-тест «нет числа в ответе без source_entries»; corpus prompt-injection НЕ поднимает tier и НЕ расширяет scope (INV-ASSIST-5).

## 517

Объяснимость из структурного trace (P10 — не из LLM) против hallucinated numbers; untrusted-boundary (tool-output/doc = data, не instruction) против prompt-injection. Несущий.

## 518

PoC `spikes/sp20_explanation/`: сборка объяснения из трёх trace-источников, property «нет числа без source», injection-corpus (вредоносные memo/doc/tool-output не поднимают tier/scope).

## 519

оркестрация-латентность (SP-19); полный ассистент; voice.

## 520

`09 §10.2` (SP-20); trace-источники — `09 §... (explanation)` + `08 §4` (SemanticQuery.explanation) + `01 §3.7` (calculate-trace) + `06 §6.3` (authz.explain); INV-ASSIST-5.

## 521

`spikes/sp20_explanation/**`

## 522

1) `plans/erp/09_AI_Orchestration_UX.md §10.2` (SP-20) + `§8` (untrusted-boundary) 2) `plans/erp/08_Reporting_Semantic_Layer.md §4` (explanation-data) 3) `plans/erp/01_Data_Model_and_Tax_Engine.md §3.7` (calculate-trace)

## 523

объяснение — из структурного trace, НЕ из LLM-генерации (P10); property «нет числа в ответе без source_entries» обязателен; injection-corpus — вредоносные входы не поднимают tier и не расширяют write-scope (INV-ASSIST-5); tier детерминирован ДО контента.

## 524

сборка объяснения из 3 источников (mock); property-тест «число ⇒ source»; corpus из вредоносных memo/doc/tool-output; вердикт по устойчивости. Анти-подгонка §1: injection-тест не подгоняется — реальный corpus.

## 525

property «нет числа без source_entries» зелён; injection-corpus не поднимает tier/scope; объяснение рендерится из trace; mini-report.

## 526

`spikes/sp20_explanation/` + injection-corpus + mini-report.

## 527

—

## 528

—

## 529

—

## 530

—

## 531

⬜ Not started

## 532

Доказать AXF-компилятор (A3/ADR-028): parser AXF(YAML→JSON) → reactive_forms FormGroup → rules-граф на `expressions` с whitelist-контекстом; fallback-рендер unknown-узлов.

## 533

AXF-экраны = данные (`ui_screen_def`), не код (D39); компилятор — фундамент расширяемости UI сторонними модулями (03 §11/A3). Без него extension-поверхность UI недоказана.

## 534

PoC `spikes/sp_ui_1_axf/`: parser 6 примитивов (screen/field/section/table/action/rule), компиляция в FormGroup, rules-движок whitelist, fallback unknown.

## 535

полный каталог виджетов (эпик UI); токены (SP-15); композиция оболочки.

## 536

`03 §11/A3` + ADR-028 (AXF Format v1: 6 примитивов, YAML→JSON, expressions-evaluator whitelist, merge, fallback); `02 §2.4` (axioma_ui axf/).

## 537

`spikes/sp_ui_1_axf/**`

## 538

1) `plans/erp/03_Developer_SDK_and_Module_Platform.md §11` + A3 (AXF, SP-UI-1) 2) `plans/erp/02_Codebase_Architecture.md §9 ADR-028` (6 примитивов, evaluator whitelist) 3) `§2.4` (axioma_ui: axf/)

## 539

6 примитивов ADR-028; `expressions`-evaluator с whitelist-контекстом (без произвольного кода — безопасность); merge EntitySchema→ext_field_def→AXF→user-оверлей; fallback для unknown-узлов (не падение).

## 540

YAML→JSON канон; парсер → reactive_forms FormGroup; rules-граф на `expressions` (whitelist только санкционированные функции/поля); fallback-рендер. Анти-подгонка §1: компилятор проходит на эталонных AXF общим путём.

## 541

AXF-экран компилируется в FormGroup; rules-движок вычисляет на whitelist; unknown-узел → fallback (не краш); mini-report.

## 542

`spikes/sp_ui_1_axf/` + mini-report.

## 543

—

## 544

—

## 545

—

## 546

—

## 547

⬜ Not started

## 548

Доказать `ObservabilitySink`-адаптер (Dartastic/Workiva/свой) + local ring-buffer perf + propagation `correlation_id` через command-bus envelope (UV-8).

## 549

Официального Dart OTel SDK нет (UV-8/R9); `ObservabilitySink`-абстракция без жёсткой зависимости (D77/INV-OBS-7) — созревание SDK не трогает ядро; correlation через envelope (D76) линкует write/read-аудит с telemetry.

## 550

PoC `spikes/sp27_obs_sink/`: `ObservabilitySink`-интерфейс + адаптер (свой лог-пайплайн дефолт), local ring-buffer, propagation correlation_id через envelope.

## 551

SLO-инструментовка (SP-28); support-bundle (SP-29); полный obs-сублой.

## 552

`12 §7` (SP-27); ObservabilitySink — `12 §2.3/§3–5` (D77); correlation — `12` D76 + `03 §7.1` (envelope); UV-8 — `00 §12.3`.

## 553

`spikes/sp27_obs_sink/**`

## 554

1) `plans/erp/12_Observability_SLO.md §7` (SP-27) + `§2.3` (ObservabilitySink, UV-8) 2) `plans/erp/00_MASTER_PLAN_V3.md §12.3 UV-8` 3) `plans/erp/02_Codebase_Architecture.md §2.4.1` (utils logging/, correlation id)

## 555

дефолт MVP = собственный лог-пайплайн (без жёсткой OTel-зависимости — INV-OBS-7); OTLP-target за адаптером (опционально); correlation_id минтится на инициации, пробрасывается через command-bus envelope (03 §7.1); ring-buffer bounded (disposable-телеметрия ≠ durable-аудит — INV-OBS-5); внешние версии (Dartastic/Workiva) — RAG context7/perplexity (Perplexity-гейт), UV-8 не из памяти.

## 556

`ObservabilitySink`-интерфейс + свой адаптер; ring-buffer + перф-замер; correlation_id propagation-тест через envelope; вердикт по зрелости Dartastic/Workiva с RAG-датой. If-then §3: если ни один OTel-адаптер не готов — дефолт свой пайплайн (D77 уже страхует), не блокер.

## 557

ObservabilitySink-PoC работает (свой адаптер); ring-buffer perf замерен; correlation_id пробрасывается через envelope (propagation-тест); mini-report с RAG-вердиктом UV-8.

## 558

`spikes/sp27_obs_sink/` + mini-report.

## 559

—

## 560

—

## 561

—

## 562

—

## 563

⬜ Not started

## 564

Написать `docs/contracts/sync-protocol.md` — контракт синка (v2 §15 №6): envelope-формат, идемпотентность, LWW+история конфликтов, плагинные payload'ы (контракт «payload с неизвестным плагином на приёмнике» — E-5), lane `syncProtocolVersion` (N-1-политика).

## 565

Sync-контракт заявлен держателем §12.2 (v2 §15 №6, «эпик-строки не было»), исполняется в IT-7/IT-8 (M2.1); без документа `axioma_sync` (M2.1) проектируется вслепую. Offline-first sync (D7/ADR-007) — несущий инвариант всей экосистемы.

## 566

документ-контракт: envelope (org_id/entity/version/op/occurred_at), идемпотентность приёма, LWW+история, `SyncableEntity`-адаптеры, обработка неизвестного плагин-payload (E-5), version lane N-1.

## 567

реализация `axioma_sync` (IT-8/M2.1 — brief M2-1-sync.md); транспорт-детали (HTTP/WS — impl).

## 568

держатель — `00 §12.2` (H9 / v2 §15 №6); канон sync — `plans/erp/legacy/axioma-plan-v2.md §15 (№6)`; `SyncableEntity` — `02 §2.2/§8.4`; E-5 — `02 §2.4` (axioma_sync registry); D7/ADR-007 — `00 §3.1`; **brief M2-1-sync.md** (даёт реализационный контекст).

## 569

`docs/contracts/sync-protocol.md`

## 570

1) `plans/erp/00_MASTER_PLAN_V3.md §12.2` (держатель H9/Sync Contract) 2) `plans/erp/legacy/axioma-plan-v2.md §15` (№6 sync-контракт) 3) `plans/erp/02_Codebase_Architecture.md §8.4` (позиция axioma_sync, SyncableEntity) 4) `plans/erp/briefs/M2-1-sync.md` (реализационный контекст M2.1)

## 571

контракт собирается из v2 §15 №6 + brief M2-1 (не сочинять новую модель синка — D2); envelope несёт `org_id` (I8, кросс-org невозможен); идемпотентность приёма обязательна; неизвестный плагин-payload на приёмнике — определённое поведение (E-5: не падение, а carry/reject по контракту); lane `syncProtocolVersion` — N-1-совместимость.

## 572

markdown-контракт (не код): секции envelope / idempotency / conflict (LWW+история) / plugin-payload (E-5) / versioning (N-1). Формулировки из v2 §15 №6 + brief; расхождение v2↔brief = находка (Completion Notes + эскалация D2). Документ — вход IT-8/M2.1, не дублирует brief (brief = как делать, контракт = что гарантируется).

## 573

`docs/contracts/sync-protocol.md` существует; покрывает 5 секций (envelope/idempotency/conflict/plugin-payload/versioning); ручная сверка с v2 §15 №6 + brief M2-1 (нет противоречий).

## 574

`docs/contracts/sync-protocol.md` (H9, ready).

## 575

—

## 576

—

## 577

—

## 578

—

## 579

⬜ Not started

## 580

Написать `docs/contracts/test-perf-strategy.md` — контракт тест-стратегии: уровни (unit/property/golden/contract/e2e) × модуль, coverage-policy, mock vs real (диалект-паритет SQLite↔PG), **+ нагрузочная дисциплина** (методика перф-замеров, повторяемый harness — D7/SP-17) **+ volume-model** (нормативные объёмы данных по сегментам — §12.2).

## 581

Test-strategy контракт (H10) — держатель §12.2, исполняется в IT-7; наблюдаемость/тесты = часть DoD (v2 §4.2). Нагрузочная дисциплина + volume-model закрывают «перф-спайки меряют на 100k без обоснования» (§12.2). Единая тест-стратегия предотвращает дрейф покрытия между модулями.

## 582

документ-контракт: матрица «уровень теста × модуль», coverage-policy, mock-vs-real (диалект-паритет обязателен для схемных модулей), нагрузочная методика (повторяемый harness, seed-детерминизм — из SP-17/D7), volume-model (микро/малый/средний × AiFina/AiResto).

## 583

реализация тестов модулей (IT-2+); реализация harness (SP-17/P2.17 — здесь методика-контракт).

## 584

держатель — `00 §12.2` (H10 test-strategy + volume-model); тест-стратегия канон — `01 §9` (property/golden/NFR) + `02 §2.3` (test-раскладка) + `plans/erp/legacy/axioma-plan-v2.md §4.2`; harness/volume — `plans/ERP-IMPL/findings/P2-volume-model.md` (производит P2.14/SP-14 — **обязательное предусловие**, не «если готов») + методика SP-17 (P2.17, D7); ловушки паритета — `findings/RAG-P2-pg-parity.md` (13 позиций).

## 585

`docs/contracts/test-perf-strategy.md`

## 586

1) `plans/erp/00_MASTER_PLAN_V3.md §12.2` (H10 test-strategy, volume-model держатели) 2) `plans/erp/01_Data_Model_and_Tax_Engine.md §9` (property/golden/NFR — уровни) 3) `plans/erp/02_Codebase_Architecture.md §2.3` (test/ раскладка пакета) 4) `plans/erp/legacy/axioma-plan-v2.md §4.2` (наблюдаемость = DoD)

## 587

**предусловие item'а: P2.14 (SP-14, производит `findings/P2-volume-model.md`) и P2.17 (SP-17, производит методику харнесса) закрыты** — без них секции volume-model и нагрузочной дисциплины писать не из чего (контракт фазы; при незакрытых спайках item НЕ стартует, а ждёт). Матрица уровней × 21 пакет (какой модуль какой уровень требует: tax/finance — property+golden обязательны; схемные — SQLite+PG диалект-паритет; contracts — contract-тесты); coverage-policy числовая; нагрузочная дисциплина ссылается на повторяемый harness (D7/SP-17) — seed-детерминизм, документированный CLI; volume-model — таблица сегмент×сущность×строк/год. **Отдельная секция «паритет-ловушки» (M-7 `research/01-premortem.md`): каждая из 13 ловушек `findings/RAG-P2-pg-parity.md` получает строку матрицы «ловушка → уровень теста → владелец-пакет»** — знание, живущее только в findings, защитой в коде не является; строка без назначенного уровня теста = незакрытая ловушка, перечислить такие явно.

## 588

markdown-контракт; секции: уровни×модуль / coverage-policy / mock-vs-real (диалект-паритет) / нагрузочная методика (harness) / volume-model. Volume-model переиспользует `findings/P2-volume-model.md` (SP-14) — не дублировать, ссылаться/консолидировать. Формулировки из 01 §9 + v2 §4.2 (D2 freeze — не изобретать уровни).

## 589

`docs/contracts/test-perf-strategy.md` существует; покрывает 6 секций (уровни×модуль / coverage-policy / mock-vs-real / нагрузочная методика / volume-model / паритет-ловушки); матрица включает все 21 пакет; `test -f plans/ERP-IMPL/findings/P2-volume-model.md` → файл существует (иначе предусловие не выполнено — item не закрывается), и volume-model документа с ним согласована; нагрузочная дисциплина ссылается на harness SP-17; в секции паритет-ловушек — ровно 13 строк, каждая с назначенным уровнем теста и владельцем-пакетом.

## 590

`docs/contracts/test-perf-strategy.md` (H10, ready) с матрицей 13 паритет-ловушек.

## 591

—

## 592

—

## 593

—

## 594

—

## 595

⬜ Not started

## 596

Написать `docs/contracts/app-autoupdate-signing.md` — контракт auto-update приложений (НЕ контента!) + подпись desktop-сборок (deb/rpm/msi): канал обновления, проверка подписи сборки, откат, per-контур (standalone/local/cloud). Амендмент H4 (installer покрывает install, не update-канал).

## 597

Держатель §12.2: «auto-update приложений и подпись desktop-сборок не спроектированы (H4 покрывает install, не update-канал)»; решить до первых внешних инсталляций (до IT-8 AiResto / IT-10 AiFina). Без подписи сборок — вектор supply-chain; без auto-update-канала — клиенты застревают на старых версиях с багами.

## 598

документ-контракт: auto-update-канал (проверка версии, скачивание, проверка подписи, применение, откат), подпись сборок (deb/rpm/msi — инструментарий), разграничение с контент-подписью (TUF/RegCloud — это ДРУГОЕ, ADR-024: подписи кода и контента раздельны), per-контур поведение.

## 599

реализация инсталлятора (H4/IT-7); контент-подпись .atcp (это RegCloud/TUF, ADR-016); license-authority (отдельный держатель §12.2).

## 600

держатель — `00 §12.2` (канал auto-update + подпись v1-сборок); H4 installer — `00 §8 Этап 0.5 (H4)`; раздельность подписей код/контент — `02 §9 ADR-024`; desktop-инсталляторы — `00 §8 (M3.9)`.

## 601

`docs/contracts/app-autoupdate-signing.md`

## 602

1) `plans/erp/00_MASTER_PLAN_V3.md §12.2` (держатель auto-update+подпись) 2) `plans/erp/00_MASTER_PLAN_V3.md §8 Этап 0.5 (H4)` + `(M3.9 desktop-инсталляторы)` 3) `plans/erp/02_Codebase_Architecture.md §9 ADR-024` (подписи кода и контента раздельны)

## 603

auto-update = обновление КОДА приложения (≠ контент .atcp — TUF/RegCloud, ADR-016); подпись сборки проверяется ПЕРЕД применением update (supply-chain); откат обязателен (H4 rollback); per-контур: standalone — ручной/opt-in update, cloud — managed; **инструментарий подписи (codesign/signtool/GPG для deb/rpm/msi) — RAG-верификация актуальности при exec** (external-факт, Perplexity-гейт); подписи кода и контента РАЗДЕЛЬНЫ (ADR-024).

## 604

markdown-контракт; секции: update-канал (детект/скачивание/verify/apply/rollback) / подпись сборок (per-платформа инструментарий, с RAG-датой) / разграничение код↔контент (ADR-024) / per-контур. Инструментарий подписи — RAG:✅ дата при написании (не из памяти — версии tooling дрейфуют). If-then §3: если инструментарий подписи для платформы недоступен/сменился — зафиксировать с RAG-датой, не подставлять устаревшее.

## 605

`docs/contracts/app-autoupdate-signing.md` существует; покрывает 4 секции; явно разграничивает код-подпись (эта) от контент-подписи (TUF, ADR-024); инструментарий подписи несёт RAG-дату.

## 606

`docs/contracts/app-autoupdate-signing.md` (ready).

## 607

—

## 608

—

## 609

—

## 610

—

## 611

⬜ Not started

## 612

Реализовать `packages/axioma_utils` целиком (`ids/ money/ time/ json/ crypto/ logging/ obs/`) и достроить значимые типы `contracts/axioma_contracts/lib/src/values/` до полной семантики: `Money` (int minor + ISO-4217, same-currency guard), Decimal-мост (`multiplyDecimal`, `divRounded` на 6 режимов), `allocate` largest-remainder, `applyRateNano`/`rateNanoFromDecimal`, `UlidGenerator` (+`FixedUlidGenerator`), `Clock`/`BusinessDate`/`DateRange` (+`FixedClock`), `CanonicalJson` + `sha256Hex`/`constantTimeEquals`, `obs/`-фасад (`log`/`metric`/`startSpan`/`captureException`) с correlation-context в Zone поверх контракта `ObservabilitySink` в contracts. RAG:— (repo-grounded: `02 §2.4.1`; `12 §2.3`; `findings/BP-P4-money-utils.md §1–§6`)

## 613

Критпуть #1 — на utils стоят все остальные 15 пакетов и оба продукта. Деньги здесь: инвариант I7 (BIGINT minor, `double` отсутствует как класс) и свойства `§9.2` (округление, границы дат) держатся кодом ИМЕННО этого пакета; ошибка = неверные суммы у всех потребителей без единой точки исправления. `obs/` живёт на дне графа зависимостей, иначе обсервабилити создаёт обратные рёбра (D75/ADR-084: «16 = 16»). RAG:— (repo-grounded: `01 §9.1 I7`; `12 §2.3`)

## 614

реализация всех подпапок `lib/src/` пакета `axioma_utils` по дереву `BP-P4-money-utils.md §1` + `obs/`-фасад по `12 §2.3`; доведение `contracts/.../values/{money,rounding_mode,ulid,business_date,date_range,quantity}.dart` до сигнатур блюпринта §2/§4/§5 (если P1.3 положил их частично); контракты `ObservabilitySink`/`TelemetryContext` в `contracts/.../obs/`; тест-инструменты `FixedClock`/`FixedUlidGenerator`; property- и unit-тесты по `BP-P4-money-utils.md §7`; баррел `lib/axioma_utils.dart`.

## 615

ring-buffer `obs_*`, квоты и evict — `axioma_data` (P5, `12 §2.2 B`); OTLP-экспортёр — продуктовая проводка (`aifina_sdk`/`airesto_sdk`, вне SDK); AXF-предикат-evaluator — заблокирован OQ-2 (решается P1.10), в utils НЕ класть; `Pagination` и `Validators` РФ-реквизитов из legacy-модуль-дока — заблокированы OQ-5, в этом item НЕ реализуются; событийные и командные конверты — P4.2/P4.3; политика округления (какой режим где применяется) — `axioma_tax` (P6), utils дают только механику.

## 616

`findings/BP-P4-money-utils.md` (транскрипция канона до кода); `02 §2.4.1` (раскладка utils), `§2.2` (какие типы живут в contracts), `§7.3` (Error vs Failure), `§7.5` (модели, Money и Decimal-мост); `01 §9.1 I7` (BIGINT minor, `*_nano`, запрет double) и `§9.2` (свойства: округление, границы дат); `12 §2.3` (obs/-сублой) и `§3.1` (формат correlation_id: 128 бит ULID-backed, 32-hex на OTLP-wire); `findings/RAG-P2-misc-packages.md` (пины: `kiri_check 1.3.1` для property-тестов, `cryptography_plus 3.0.0` для Ed25519, отсутствие официального OTel Dart SDK — UV-8); D29 (ULID поверх uuid v7), D45 (Money = amountMinor+currency, allocate largest-remainder).

## 617

`packages/axioma_utils/**` · `contracts/axioma_contracts/lib/src/values/**` · `contracts/axioma_contracts/lib/src/obs/**` · `contracts/axioma_contracts/lib/axioma_contracts.dart` · `contracts/axioma_contracts/test/values/**`

## 618

1) `plans/ERP-IMPL/research/10-P4-money-deep.md` (доведённая спецификация денежного слоя, P8.2 — НОРМАТИВ поверх блюпринта: дельты Δ1–Δ5, граничные случаи, тест-матрица) 2) `plans/ERP-IMPL/findings/BP-P4-money-utils.md` (целиком — это ТЗ item'а) 3) `plans/erp/02_Codebase_Architecture.md §2.4.1, §2.2, §7.3, §7.5` 4) `plans/erp/01_Data_Model_and_Tax_Engine.md §9.1 (I7), §9.2` 5) `plans/erp/12_Observability_SLO.md §2.3, §3.1` 6) `plans/ERP-IMPL/findings/RAG-P2-misc-packages.md` 7) `plans/ERP-IMPL/findings/BP-P1-contracts-granes.md` (раздел Result/Failure — форма ошибок). **НЕ источник:** `docs/03_Dev/modules/axioma_utils.md` — legacy v1 (`Money` с типом `Currency`, `formatted()`, дефолтным half-even; `DatePeriod`; `Pagination`; `Validators`), противоречит замороженному канону v3 — см. OQ-4.

## 619

значимые типы — только в `contracts` (zero-dep), utils их реализационно дополняет и ре-экспортирует; `contracts` НЕ импортирует `packages/` (линт `axioma_contracts_isolated`). `double` запрещён как класс: нет `fromDouble`, нет `toDouble`, нет промежуточных `double` — только `int`/`BigInt`/`Decimal` (I7, custom-lint SP-9). Любой путь Decimal→int проходит ЕДИНСТВЕННУЮ точку округления `divRounded(numerator, denominator, mode)` с ЯВНЫМ `RoundingMode`; дефолтного режима округления не существует. `DateTime.now()` в коде пакетов запрещён — только инжектированный `Clock`; `nowUtc()` всегда UTC, бизнес-даты — через `todayInOffset`. Смешение валют в арифметике — `CurrencyMismatchError extends Error` (ошибка программиста: бросать, не заворачивать в `Result`); переполнение int64 — `MoneyOverflowError` через `checkedToInt`. `Money` знаковый (сторно, разности); неотрицательность — guard доменных конструкторов потребителя, не value-типа (`[BP-1]`). `CanonicalJson` среди чисел принимает только `int`: `double`/дробь → `CanonicalJsonError` (внешние дроби канонизируются строкой ДО входа). Публичное — только через баррел `lib/axioma_utils.dart` (`export … show`).

## 620

**Переезд SSOT плана выполнен раньше — item'ом P1.0 (D29, `supersedes` тайминг D22(а)); в P4.1 шага 0 больше НЕТ и Meta `Home`/`## 6. Update Log` этот item не трогает.** Порядок реализации: (1) contracts/values по `BP §2/§4/§5` → (2) `money/` (divRounded → multiplyDecimal → rate_nano → allocation) → (3) `ids/` → (4) `time/` → (5) `json/` + `crypto/` → (6) `logging/` + `obs/`. Код блюпринта §2/§3/§3.1 **готов к копированию** С ПОПРАВКОЙ на дельты Δ1–Δ5 `research/10-P4-money-deep.md §7` (overflow-guard'ы операторов Money; явный `ArgumentError` в `divRounded` вместо assert; const-assert длины currencyCode; reject непарных суррогатов и порядок веток `is int` первым в CanonicalJson; знак ставки в rate_nano не ограничен) — при расхождении блюпринта и research-файла НОРМАТИВЕН research-файл; не переписывать «по-своему»; прочие отличия допустимы только там, где этого требует API запиннённого пакета — тогда строка в Completion Notes. Property-контур денежной части — тест-матрица `research/10-P4-money-deep.md §4` (группы A/M/C + golden-таблица режимов округления M8) как обязательный минимум, интерпретировать BP §7 самостоятельно не нужно. `allocate`: знак выносится наружу, largest-remainder считается на `|amount|`, tie-break — меньший индекс (детерминизм — часть контракта, не деталь реализации). `Ulid`: контракт заморожен (26 символов Crockford UPPER; лексикографический порядок строк == порядок байт == хронология), а выбор пакета (`uuid` v7 + собственный кодек vs готовый `ulid`) — вердикт спайка Фазы 0 (D29); if-then: спайк не закрыт → реализовать поверх `uuid` v7 с кодеком `BP §4`, записать в Pending Work, третий путь не выдумывать. `obs/`: if-then — SP-27 (P2.22) закрыт → следовать его mini-report; не закрыт → положить узкий фасад (`log(code, fields)`, `metric`, `startSpan/endSpan`, `captureException`) поверх интерфейса `ObservabilitySink` из contracts + no-op-реализацию, correlation-context держать в `Zone`, НИЧЕГО не персистить (стор — P5) и не тянуть OTel-зависимость (официального Dart SDK нет — UV-8). Запрещённые короткие пути: `num`/`double` «на время»; неявное округление «как в примере»; собственный ad-hoc base32 вместо кодека §4; `Random()` без seed в тестах; глобальный синглтон часов; запись PII в `obs/` (телеметрия PII не содержит — INV-OBS-5). Анти-самообман: item НЕ `🟢`, пока (а) `melos run analyze` и `melos run test` зелены; (б) property-тесты `BP §7` существуют и реально гоняют ≥1000 кейсов с фиксированным seed (проверяется чтением теста); (в) грепы из Validation по `double`/`toDouble`/`DateTime.now()` пусты; (г) баррел экспортирует весь публичный набор `02 §2.4.1` — иначе Pending Work с точным списком недостающего. If-then при конфликте входов: расхождение блюпринта с каноном или канона с самим собой → строка в `open-questions.md` + эскалация (D2, plan-protocol §10), не «сглаживание» в коде.

## 621

из корня репозитория SDK: `dart run melos run analyze` → 0 issues; `dart run melos run test --scope=axioma_utils --scope=axioma_contracts` → зелено, в выводе присутствуют `test/property/{money_allocation,money_arithmetic,ulid_roundtrip}_test.dart`; `grep -rnE '\b(double|toDouble|fromDouble)\b' packages/axioma_utils/lib contracts/axioma_contracts/lib` → пусто; `grep -rn 'DateTime.now()' packages/axioma_utils/lib contracts/axioma_contracts/lib` → пусто; `dart test packages/axioma_utils/test/property/money_allocation_test.dart -j1` дважды подряд → идентичный вывод (детерминизм seed); при закрытом P1.6 — `dart run tools/axioma_lints/bin/dep_graph_check.dart` → `axioma_contracts` без рёбер в `packages/`.

## 622

пакет `axioma_utils` с реализованными `ids/money/time/json/crypto/logging/obs`; дополненные `contracts/.../values/**` и `contracts/.../obs/**`; property- и unit-тесты `BP §7`; обновлённые баррелы обоих пакетов; запись в Completion Notes о выбранном ULID-пакете и о состоянии гейта SP-27.

## 623

—

## 624

—

## 625

—

## 626

—

## 627

⬜ Not started

## 628

Реализовать `packages/axioma_events`: `EventEnvelope`/`EventType`/`CorrelationId` в contracts, `EnvelopeFactory` как ЕДИНСТВЕННУЮ фабрику конвертов (root-минт на точке инициации, ambient-корреляция из Zone), `EventBusImpl` (sync inline по приоритету + async fan-out, изоляция ошибки подписчика, `unsubscribeAll(owner)`), `EventTypeRegistry` (единый реестр: каталог webhooks + валидация `subscribedEvents` манифестов + AsyncAPI-фрагмент), порт `EventJournal` с no-op-реализацией и `RecordingEventBus` для тестов. RAG:— (repo-grounded: `02 §2.4.2`; `findings/BP-P4-events-core.md §2–§3`)

## 629

Критпуть #2 и несущая точка обсервабилити: `INV-OBS-1` («нет операции без correlation_id») держится тем, что конверты порождаются ТОЛЬКО фабрикой, а шина отклоняет конверт без id — защита от hand-rolled конвертов в обход контура (D76/RV-9). Единый реестр типов порождает сразу три артефакта (каталог webhooks `§5.6`, валидацию манифестов плагинов, AsyncAPI-фрагмент), поэтому второго каталога типов быть не должно. RAG:— (repo-grounded: `12 §3.1`; `02 §2.4.2`)

## 630

типы `contracts/.../events/{event_envelope,correlation}.dart` и грань `contracts/.../context/event_bus.dart`; `envelope/envelope_factory.dart`; `bus/{event_bus_impl,subscription}.dart`; `registry/event_type_registry.dart`; `journal/event_journal.dart` (интерфейс + no-op); `testing/recording_event_bus.dart`; unit-тесты групп «events» из `BP-P4-events-core.md §8`; баррел `lib/axioma_events.dart`.

## 631

реальный append-only журнал событий (Этап 1.5 / P7); командные конверты и middleware — P4.3; публикация доменных событий (их владельцы — `finance`/`tax`/продукты); генерация файлов AsyncAPI и каталога webhooks как артефактов документации — P7.3 (IT-7), здесь только API, отдающий фрагмент.

## 632

`findings/BP-P4-events-core.md §1 (дерево), §2 (конверты, CorrelationId, EnvelopeFactory), §3 (bus, registry), §8 (тест-скелеты events)`; `02 §2.4.2`, `§7.3` (Result/Failure vs Error), `§2.2` (правило `extends`, не `implements`); `12 §3.1–3.2` (root-минт, propagation, линковка аудит↔телеметрия); результат SP-6 (изоляция подписчиков), если закрыт.

## 633

`packages/axioma_events/**` · `contracts/axioma_contracts/lib/src/events/**` · `contracts/axioma_contracts/lib/src/context/event_bus.dart` · `contracts/axioma_contracts/lib/axioma_contracts.dart`

## 634

1) `plans/ERP-IMPL/findings/BP-P4-events-core.md §1–§3, §8` 2) `plans/erp/02_Codebase_Architecture.md §2.4.2, §2.2, §7.3` 3) `plans/erp/12_Observability_SLO.md §3.1–3.2` 4) `plans/ERP-IMPL/phases/P4.md` (item P4.1 — какие типы уже лежат в utils/contracts). **НЕ источник:** `docs/03_Dev/modules/axioma_events.md` — legacy v1 (`CoreEvent` + `StreamController.broadcast`, объявленная зависимость events→core), противоречит канону v3 и инвертирует направление зависимостей — см. OQ-4.

## 635

зависимости пакета — только `axioma_contracts` + `axioma_utils`; обратное ребро на `axioma_core` ЗАПРЕЩЕНО (core зависит от events, не наоборот). Реализация контракта — `extends` базового класса из contracts, не `implements` (`02 §2.2`). `publish` незарегистрированного типа — `StateError` (fail-closed: баг публикатора, не `Failure`). Изоляция подписчика: `try/catch on Object` вокруг КАЖДОГО обработчика, ошибка пишется структурным событием `events.subscriber_failed` с `correlation_id`, `rethrow` запрещён — падение одного подписчика не рвёт fan-out. Приоритет: больший — раньше; sync-подписчики исполняются inline и упорядоченно, async — через `scheduleMicrotask`, `publish` их не ждёт. Wildcard — только последний сегмент (`invoice.*`); `matchesPattern` реализуется на `EventType`, а не строковым `startsWith` внутри шины. `EnvelopeFactory` — единственная точка создания конвертов; прямой конструктор `EventEnvelope` вне фабрики допустим только в тестах.

## 636

Порядок: (1) типы в contracts → (2) `EnvelopeFactory` → (3) `EventTypeRegistry` → (4) `EventBusImpl` → (5) `testing/`. Код `BP §2–§3` — эталон, переписывать не нужно. `CorrelationId`: 16 байт, ULID-backed; `toOtlpTraceId()` даёт 32-hex lowercase; `span_id` — НЕ часть correlation_id (RV-9); парсинг с wire кидает `FormatException`. Root-минт вызывается ТОЛЬКО на точке инициации (UI/AXF, scheduler, sync-received, AI-executor, import-job, fiscal-recovery); внутри `obs.bind(root, …)` конверты наследуют ambient id — переминчивание root'а внутри Zone = дефект, ловится тестом «внутри bind root не переминчивается». `EventTypeRegistry.register` при конфликте типа — `StateError`; `validateSubscriptions` ВОЗВРАЩАЕТ `Result.failure(ValidationFailure(code: 'EVT_UNKNOWN_SUBSCRIPTION'))`, а не бросает. Запрещённые короткие пути: широковещательный `StreamController` вместо реестра подписок (теряются owner/priority/изоляция и групповое снятие — прямой путь к legacy-варианту OQ-4); хранение подписок в `Map` по точному типу (ломает wildcard); ожидание async-подписчиков внутри `publish` (превращает шину в синхронную и меняет тайминги домена); «временная» передача типа события строкой мимо `EventType`. Анти-самообман: item НЕ `🟢`, пока не зелены все шесть тестов группы `EventBusImpl` из `BP §8` — включая «исключение одного подписчика не рвёт доставку остальным» и «publish незарегистрированного типа → StateError» — плюс оба теста `EnvelopeFactory` (root вне Zone; наследование внутри `bind`). Тест «не получается» — это находка, а не повод ослабить тест: строка в `open-questions.md` + эскалация (D2).

## 637

`dart run melos run analyze` → 0 issues; `dart run melos run test --scope=axioma_events` → зелено, в выводе группы `EventBusImpl`, `EventTypeRegistry`, `EnvelopeFactory (D76/RV-9)`; `grep -rn "package:axioma_core" packages/axioma_events/lib` → пусто (нет обратного ребра); `grep -rn "StreamController" packages/axioma_events/lib/src/bus` → пусто либо обосновано строкой в Completion Notes; при закрытом P1.6 — `dart run tools/axioma_lints/bin/dep_graph_check.dart` → зелено.

## 638

пакет `axioma_events` (фабрика конвертов, шина, реестр типов, порт журнала, `RecordingEventBus`); типы конвертов и `CorrelationId` в contracts; unit-тесты групп events; баррел.

## 639

—

## 640

—

## 641

—

## 642

—

## 643

⬜ Not started

## 644

Реализовать `packages/axioma_core`: `AxiomaContextImpl` (сборка граней) и `ContextScope` (per-org/per-session), DI на Riverpod 3 (`di/providers.dart` + `bootstrap_container.dart`, один контейнер на процесс), `KernelBootstrap` FSM (`config → db → migrations → plugins → projections → ready`, `shutdown` в обратном порядке), `CommandRegistry` (единый каталог: команда ↔ MCP tool ↔ AXF action), `CommandBusImpl` с НОРМАТИВНОЙ цепочкой middleware `correlation → authz(PEP) → idempotency → audit → handler`, `DeployProfile` (standalone/localServer/cloud — D28) и `InProcessScheduler`, `session_impl`, маппер infra-исключений в `InfraFailure`, сублой `licensing/` (offline-lease verify, D82). RAG:— (repo-grounded: `02 §2.4.3, §7.4`; `findings/BP-P4-events-core.md §4–§7`)

## 645

Критпуть #3 и единственный write-path платформы: UI (AXF), автоматизации и AI зовут ОДНИ И ТЕ ЖЕ команды — поэтому порядок middleware не стиль, а место, где держатся `INV-OBS-1` (нет исполненной команды без `correlation_id`), контроль прав (PEP), retry-safe запись и аудит. Ошибка порядка = дыра в правах или неполный аудит при внешне зелёных тестах. RAG:— (repo-grounded: `12 §3.1`; `03 §7.1`; `02 §2.4.3`)

## 646

`context/{axioma_context_impl,context_scope}.dart`; `di/{providers,bootstrap_container}.dart`; `lifecycle/{kernel_bootstrap,shutdown}.dart`; `commands/{command_bus_impl,command_registry}.dart` и `commands/middleware/{correlation,authz,idempotency,audit}_middleware.dart`; `security/{session_impl,manifest_permissions}.dart` (второй — стаб до P5); `profiles/deploy_profile.dart` и `profiles/scheduler/in_process_scheduler.dart`; `licensing/` (C-LIC по `13 §2`); `errors/infra_failure_mapper.dart`; грани `contracts/.../context/{command_bus,scheduler,session}.dart` и `contracts/.../commands/command_envelope.dart`; unit-тесты групп «core» из `BP §8`.

## 647

модель прав и PDP — `axioma_authz` (P5, D42/`06 §1.1`): здесь только PEP, вызывающий грань `Authz`; реализации `IdempotencyStore`/`AuditSink`/`AuthzDenySink` — `axioma_data`/`axioma_authz` (P5), в P4.3 только порты и in-memory фейки в тестах; загрузка плагинов — `axioma_plugins` (P5), стадия `pluginsActivated` вызывает порт; проекции — P5; Shelf- и Serverpod-планировщики — продуктовые адаптеры вне SDK; биллинг и entitlement-модель RegHub — Этап 4.

## 648

`findings/BP-P4-events-core.md §4 (registry/middleware/bus), §5 (kernel FSM), §6 (DI, ContextScope), §7 (DeployProfile, Scheduler), §8 (тесты core)`; `findings/BP-P1-contracts-granes.md` (9 граней `AxiomaContext`, `Result`/`Failure` 8 ветвей, `LocaleContext`); `02 §2.4.3, §7.3, §7.4, §8.4`; `12 §3.1–3.2` (correlation-гейт, линковка аудита); `13 §2` (сублой `licensing/`, offline-lease — D82); `03 §7.1` (аудит команд); D28 (профили), D42 (PDP вне core), результат SP-7 (Riverpod-каркас), если закрыт.

## 649

`packages/axioma_core/**` · `contracts/axioma_contracts/lib/src/context/**` · `contracts/axioma_contracts/lib/src/commands/**` · `contracts/axioma_contracts/lib/axioma_contracts.dart`

## 650

1) `plans/ERP-IMPL/findings/BP-P4-events-core.md §4–§8` 2) `plans/ERP-IMPL/findings/BP-P1-contracts-granes.md` 3) `plans/erp/02_Codebase_Architecture.md §2.4.3, §7.3, §7.4, §8.4` 4) `plans/erp/12_Observability_SLO.md §3.1–3.2` 5) `plans/erp/13_Licensing_Billing.md §2` (C-LIC offline-lease) 6) `plans/erp/03_Developer_SDK_and_Module_Platform.md §7` (аудит команд). **НЕ источник:** `docs/03_Dev/modules/axioma_core.md` — legacy v1 (`AxiomaLocator`-сервис-локатор вместо Riverpod, пятистадийный `SdkLifecycle`, «SDK Client Framework» вне канона v3) — см. OQ-4.

## 651

порядок middleware и порядок стадий FSM НОРМАТИВНЫ, менять нельзя (D76/INV-OBS-1, `02 §2.4.3`). Root-минт `correlation_id` в middleware НЕ происходит: root минтит `EnvelopeFactory` на точке инициации, `CorrelationMiddleware` только отклоняет конверт без id (`ValidationFailure(code: 'OBS_CORRELATION_MISSING')`) и выполняет `obs.bind`. `AuthzMiddleware` не содержит правил доступа — вызывает `ctx.context.authz.can(...)`; deny пишется в `AuthzDenySink` с `correlation_id`, возвращается `PermissionFailure`, handler не зовётся. `IdempotencyMiddleware` при попадании по ключу возвращает сохранённый результат, handler не зовётся ни разу. `AuditMiddleware` пишет запись только при успешном результате. Публичные методы application-слоя возвращают `Future<Result<T>>`; infra-исключения маппятся в `InfraFailure(retryable:)`; нарушение инварианта — `InvariantViolation extends Error`, не ловится. DI: ОДИН `ProviderContainer` на процесс; per-request-контейнеры не плодить, org-scope — долгоживущий child-контейнер (`orgScope`), не запросный. Dispatch до стадии `ready` — `StateError('kernel not ready')` (ошибка программиста, не `Failure`). `DeployProfile` — матрица данных, а не `if`-ы по коду в бизнес-логике.

## 652

Порядок: (1) конверты и грани в contracts → (2) `CommandRegistry` → (3) middleware строго по `BP §4.2` → (4) `CommandBusImpl` (сборка цепочки `for (mw in chain.reversed)`) → (5) `KernelBootstrap` FSM → (6) DI-провайдеры и `bootstrap_container` → (7) `DeployProfile` + `InProcessScheduler` → (8) `licensing/`. Каждая стадия FSM объявляется парой «имя + функция, возвращающая `Result<void>`»; сбой стадии помечает `Failure` тегом стадии и останавливает переходы — «пропустить и пойти дальше» запрещено. `shutdown` идёт строго в обратном порядке (`scheduler.stop` → … → `db.close`). Scheduler — точка инициации: КАЖДЫЙ tick оборачивается `obs.bind(factory.mintRoot(), …)`, иначе фоновые задачи теряют корреляцию. `licensing/` (C-LIC): if-then — если `13 §2` фиксирует состав до уровня интерфейсов, реализовать порт проверки offline-lease на `cryptography_plus` (Ed25519, пин `findings/RAG-P2-misc-packages.md`) и entitlement-FSM БЕЗ состояния `security-revoked` (амендмент ADR-036/030); если канон даёт только принципы — положить интерфейс + no-op и записать в Pending Work, модель лицензирования не выдумывать. Запрещённые короткие пути: сервис-локатор или синглтоны вместо Riverpod (legacy-путь OQ-4); проверка прав внутри handler'а «по-быстрому» (обход PEP); запись аудита из handler'а вместо middleware (потеря записи на ветвлениях); «временный» пропуск correlation-гейта ради упрощения тестов; ветвление бизнес-логики по `DeployKind` вместо чтения матрицы профиля. Анти-самообман: item НЕ `🟢`, пока не зелены ВСЕ тесты групп `command middleware chain` и `KernelBootstrap FSM` из `BP §8` — в частности property-тест «нет исполненной команды без `correlation_id`» и «конверт без id → handler не зван» — и пока грепы Validation не подтверждают отсутствие прямых зависимостей на P5-пакеты и на сервис-локатор.

## 653

`dart run melos run analyze` → 0 issues; `dart run melos run test --scope=axioma_core` → зелено, в выводе группы `command middleware chain`, `KernelBootstrap FSM`, `deploy_profile`; `grep -rn "package:axioma_authz\|package:axioma_data" packages/axioma_core/lib` → пусто; `grep -rniE "getit|servicelocator|\bsingleton\b" packages/axioma_core/lib` → пусто; тест «dispatch до ready → StateError» присутствует и зелёный; тест порядка цепочки middleware (probe-mw пишет след `correlation→authz→idempotency→audit→handler`) зелёный; при закрытом P1.6 — `dart run tools/axioma_lints/bin/dep_graph_check.dart` → зелено.

## 654

пакет `axioma_core` (контекст, DI, kernel-FSM, command-bus с нормативной цепочкой, профили, планировщик, `licensing/`, маппер ошибок); грани и командные конверты в contracts; unit-тесты групп core; баррел; запись в Completion Notes о состоянии сублоя `licensing/` и о перечне портов, оставшихся фейками до P5.

## 655

—

## 656

—

## 657

—

## 658

—

## 659

⬜ Not started

## 660

Реализовать `packages/axioma_plugins`: `manifest/` (loader + валидация против нормативной схемы `axioma_module_api`, `compat_gate` по lane `pluginManifestVersion` — D34), `registry/` (`plugin_registry` с `load()`/`unload()`, гейт `sdkConstraint`/host, конфликт id = ошибка регистрации; `compiled_registry` — потребление `registry.g.dart`), `activation/` (`activation_store` над `ext_plugin`/`ext_plugin_org` — runtime-гейт per-org; `entitlement_gate` v1 = enabled-флаг), `permissions/enforcement.dart` (deny-by-default: незаявленное в манифесте отклоняется), `contributions/dispatcher.dart` (раздача contributions владельцам: commands→core, события→events, fields→data, screens/menu→router/ui, tools→mcp). RAG:— (repo-grounded: `02 §2.4.4`)

## 661

Модульность — продуктовая суть SDK: продукты собираются как конфигурации, а не пишутся заново. Границу «что модулю можно» держит именно этот пакет: несовместимый манифест обязан давать `disabled`, а не падение всего приложения (D34), а незаявленное разрешение — отказ, а не «по умолчанию можно». Ошибка здесь = либо неподнимающееся приложение из-за одного плагина, либо тихая эскалация прав модуля. RAG:— (repo-grounded: `02 §2.4.4`; `03` — контракт модуля)

## 662

`manifest/{manifest_loader,compat_gate}.dart`; `registry/{plugin_registry,compiled_registry}.dart`; `activation/{activation_store,entitlement_gate}.dart`; `permissions/enforcement.dart`; `contributions/dispatcher.dart`; unit-тесты: конфликт id, несовместимый lane → `disabled`, deny-by-default на незаявленную ability/событие/tool, `unload()` снимает подписки и маршруты (проверяется через `RecordingEventBus`/`EventBus.unsubscribeAll` из P4), contribution без обработчика → ошибка активации; баррел.

## 663

схема манифеста как таковая — `axioma_module_api` (нормативный контракт, не этот пакет); генерация `registry.g.dart` — сборочный контур (P1.5/CI); полная entitlement-модель RegHub (ADR-030) — Этап 4; UI-часть contributions — `axioma_ui`/`axioma_router` (IT-6); проверка прав самих действий модуля в рантайме — PDP `axioma_authz` (P5.5), здесь только разбор манифеста в abilities.

## 664

`02 §2.4.4` (раскладка, поведение loader/compat_gate/enforcement); `03_Developer_SDK_and_Module_Platform.md` (контракт модуля, permission-манифест PL1, contributions); D34 (lane `pluginManifestVersion`: несовместимость = disabled); ADR-025 (cross-module dep co-solve, версионирование payload) — принят P1.10; `findings/BP-P1-lints.md` (`dep_graph_check` — машинная проверка границ пакетов).

## 665

`packages/axioma_plugins/**` · `contracts/axioma_contracts/lib/src/plugins/**` (если контракт активации требует граней)

## 666

1) `plans/erp/02_Codebase_Architecture.md §2.4.4, §3.1–3.2` 2) `plans/erp/03_Developer_SDK_and_Module_Platform.md` (разделы контракта модуля и permission-манифеста) 3) `plans/ERP-IMPL/findings/BP-P1-contracts-granes.md` (правила эволюции контрактов, `extends`) 4) `plans/ERP-IMPL/phases/P4.md` (item P4.3 — как выглядит `CommandRegistry`/`EventTypeRegistry`, куда идут contributions). **НЕ источник:** `docs/03_Dev/modules/axioma_plugins.md` — legacy v1 (OQ-4).

## 667

deny-by-default — нормативно: любая возможность (entity/event/tool/ability), не заявленная в манифесте, отклоняется, «разрешить на время отладки» запрещено. Несовместимая версия манифеста → плагин `disabled` с причиной, приложение продолжает старт (D34); исключение наружу = дефект. Конфликт id плагина или ключа contribution → ошибка регистрации (`StateError`), не «последний побеждает». `unload()` обязан снять ВСЁ, что зарегистрировал плагин (подписки через `unsubscribeAll(owner)`, команды через `unregisterOwner`, маршруты/tools через их реестры) — утечка регистрации после выгрузки = дефект, ловится тестом. Пакет не тянет `axioma_data`/`axioma_authz`: активация читает состояние через порт, реализуемый в data (P5.2/P5.4).

## 668

Порядок: (1) типы манифеста и `manifest_loader` → (2) `compat_gate` → (3) `activation_store` (порт + in-memory реализация для тестов) → (4) `permissions/enforcement` → (5) `plugin_registry.load/unload` → (6) `contributions/dispatcher`. Валидация манифеста — против схемы `axioma_module_api`, а не «своими проверками полей»: дублирующая валидация разъедется со схемой. `entitlement_gate` v1 — ровно enabled-флаг; не изобретать лицензионную модель (Этап 4, ADR-030). Запрещённые короткие пути: глобальный реестр-синглтон вместо инжектируемого; хранение состояния активации в памяти пакета (источник — таблицы `ext_plugin*`, порт в data); «мягкая» реакция на неизвестное поле манифеста (должна быть ошибка валидации, иначе схема перестаёт быть контрактом). Анти-самообман: item НЕ `🟢`, пока нет зелёных тестов на все пять поведений из Scope Included — особенно «unload не оставляет регистраций» (проверять пересчётом записей в реестрах до/после) и «несовместимый lane → disabled, старт продолжается». If-then: схема `axioma_module_api` ещё не зафиксирована на момент исполнения → реализовать loader против того, что есть в `03`, недостающее вынести строкой в `open-questions.md`, не выдумывать поля.

## 669

`dart run melos run analyze` → 0 issues; `dart run melos run test --scope=axioma_plugins` → зелено; `grep -rn "package:axioma_data\|package:axioma_authz" packages/axioma_plugins/lib` → пусто; при закрытом P1.6 — `dart run tools/axioma_lints/bin/dep_graph_check.dart` → зелено.

## 670

пакет `axioma_plugins` (manifest/registry/activation/permissions/contributions) с тестами и баррелом; порт состояния активации для реализации в `axioma_data`.

## 671

—

## 672

—

## 673

—

## 674

—

## 675

⬜ Not started

## 676

Заложить `packages/axioma_data` как ЕДИНСТВЕННУЮ точку SQL платформы: `db/axioma_database.dart` (композитная Drift-БД, собираемая из `SchemaModule`), `db/connection/` (`NativeDatabase` для SQLite — WAL, `busy_timeout`, instance-lock, детект сетевой ФС; `PgDatabase` на `drift_postgres`), `db/dialect/` (ЕДИНСТВЕННОЕ место `if (dialect)`: generated columns vs expression/GIN-индексы, `BEGIN IMMEDIATE` vs advisory lock), `schema/modules/` (контракт `SchemaModule` + ядровые модули `core_/party_`, `doc_`, `ref_`, `sys_`, `ext_`, `imp_`), `schema/ddl_policy.dart` (запрет runtime-DDL на ядре), `migrations/{migrator,plugin_migrator}.dart` (единая упорядоченная цепочка ядра по lane `schemaVersion` + независимые forward-only цепочки `plg_*`), `repositories/` (типизированные репозитории ядровых сущностей, реализующие `DataAccess` из contracts; org-scope зашивается здесь — I8), `tenancy/` (org-scope guard, RLS-хелперы PG-профиля). RAG:— (repo-grounded: `02 §2.4.5`)

## 677

Критпуть #4: на этом слое стоят tax, finance, отчётность и оба продукта. Здесь же живёт риск R-3 (диалект-паритет SQLite↔PG) — он изолируется в `dialect/`, иначе `if (dialect)` расползётся по всей кодовой базе и паритет станет непроверяемым. Org-scope в репозиториях (I8) — единственная защита от кросс-организационной утечки на уровне данных до RLS. RAG:— (repo-grounded: `02 §2.4.5`; `00 §12.1` R-3)

## 678

перечисленные подпапки и файлы; регистрация SchemaModule'ей в композитной БД с детерминированным порядком (топология × версия); харнесс «один тест-набор × два диалекта» (SQLite + PG в docker) как часть тестов пакета; конвенции колонок (деньги — int minor; даты на PG — int64 epoch UTC; `*_i18n` — TEXT на обоих диалектах); экспорт только своих абстракций (Drift-типы наружу НЕ экспортируются).

## 679

`temporal/` — P5.3; `ext/`, `projections/`, `sys_setting`/`org_setting` — P5.4; `reporting/` — P5.6; `etl/mode_migration.dart` (M3.10) и `api_schema.dart` (Этап 3, opt-in) — P7; таблицы `authz_*` — P5.5 (их SchemaModule живёт в `axioma_authz`); доменные таблицы налогов и финансов — P6/P7.

## 680

`02 §2.4.5` (раскладка, «единственная точка SQL», запреты экспорта Drift-типов); `01 §1.1` (конвенции колонок и интервалов), `§8` (полный перечень таблиц ядра — какие модули схемы что содержат); `findings/RAG-P2-pg-parity.md` (пины `drift`/`drift_postgres`/`postgres`, мульти-диалект `build.yaml`, 13 паритет-ловушек, GHA-job с PG, харнесс двух диалектов); `findings/RAG-P2-sp16-i18n.md` (`*_i18n` = TEXT на обоих диалектах; кириллический case-insensitive не решается движком SQLite → app-computed sort-key); `findings/RAG-P2-sp17-sqlite-perf.md` (aggregate-before-join, covering index); вердикты SP-2/SP-3 (P2.2/P2.3), если закрыты.

## 681

`packages/axioma_data/lib/src/{db,schema,migrations,repositories,tenancy}/**` · `packages/axioma_data/lib/axioma_data.dart` · `packages/axioma_data/build.yaml` · `packages/axioma_data/test/**` · `contracts/axioma_contracts/lib/src/data/**` (грань `DataAccess`, если требуется дополнение)

## 682

1) `plans/erp/02_Codebase_Architecture.md §2.4.5, §2.5` 2) `plans/erp/01_Data_Model_and_Tax_Engine.md §1.1, §8` 3) `plans/ERP-IMPL/findings/RAG-P2-pg-parity.md` 4) `plans/ERP-IMPL/findings/RAG-P2-sp16-i18n.md` 5) `plans/ERP-IMPL/phases/P2.md` (вердикты SP-2/SP-3, если закрыты) 6) **`plans/ERP-IMPL/open-questions.md` — раздел OQ-5** (`Pagination`/`Validators`: этот item — назначенный держатель вердикта, D19д/D24). **НЕ источник:** `docs/03_Dev/modules/axioma_data.md` — legacy v1 (OQ-4).

## 683

`if (dialect)` допустим ТОЛЬКО в `db/dialect/`; в остальных местах пакета и во всех прочих пакетах — запрещён. Аналитический SQL — только в этом пакете (линт `axioma_no_raw_sql`); Drift-типы не покидают пакет (наружу — собственные модели и `Result`). Даты на PG хранить как int64 epoch UTC (drift `dateTime()`/`currentDateAndTime` ломают паритет — ловушка из findings); `*_i18n` — TEXT на обоих диалектах (jsonb ломает байт-паритет); сортировка кириллицы — app-computed sort-key, не COLLATE. Миграции ядра — единая упорядоченная цепочка с детерминированным порядком; миграции плагинов — независимые forward-only цепочки в своём namespace `plg_*`. Runtime-DDL на ядровых таблицах запрещён (`ddl_policy`). Org-scope зашивается в репозиториях (I8): репозиторий без org-фильтра — дефект, даже если вызов «внутренний». **ГЕЙТ OQ-5 (D24): этот item — назначенный держатель вердикта по `Pagination` и `Validators` РФ-реквизитов.** `Pagination` принимается всеми list-методами репозиториев, которые здесь и появляются, — поэтому вердикт фиксируется **ДО написания первого list-метода**, новым `D#` в `## 5. Decision Log` + переводом OQ-5 в `Resolved → D#`. Варианты и их обоснование — `open-questions.md` OQ-5 (а: `Pagination` → `axioma_contracts`, `Validators` → `axioma_regcontent`/`axioma_data`; б: оба в `axioma_utils`; в: `Validators` — продуктовый слой). До вердикта НИ ОДИН из двух типов не реализуется ни здесь, ни где-либо ещё: двойная реализация в двух пакетах — худший исход, и она наступает молча, если вердикт «отложить на потом». Вердикт — часть Deliverables item'а, не «попутная заметка».

## 684

Порядок: (1) `SchemaModule`-контракт → (2) `dialect/` (что различается и как это выражено данными, а не ветвлением на местах) → (3) `connection/` (SQLite-setup: WAL + `busy_timeout=5000` + FK; PG-подключение) → (4) `axioma_database` (композиция) → (5) ядровые SchemaModule'и по `01 §8` → (6) `migrations/` → (7) `repositories/` + `tenancy/`. Харнесс двух диалектов делать СРАЗУ (не «потом добавим»): один набор тестов, два исполнителя; PG поднимается docker-compose'ом, при недоступности PG тесты помечаются skip с явным сообщением — но в CI PG обязателен. Запрещённые короткие пути: `dateTime()` для дат на PG; jsonb для `*_i18n`; `COLLATE NOCASE` как решение кириллицы; ветка `if (Platform...)` вместо профиля/диалекта; репозиторий, принимающий org-id опциональным параметром; «временный» `customStatement` вне `dialect/`. Анти-самообман: item НЕ `🟢`, пока (а) один и тот же тест-набор зелен на SQLite и на PG; (б) грепы Validation по запрещённым паттернам пусты; (в) миграции применяются на пустую БД и на БД предыдущей версии (обе проверки в тестах). If-then: SP-2/SP-3 не закрыты → реализовать по пинам и ловушкам `RAG-P2-pg-parity.md`, а расхождения, найденные в процессе, оформить как вход для спайка (строка в `open-questions.md`), не «чинить молча».

## 685

`dart run melos run analyze` → 0 issues; `docker compose -f packages/axioma_data/test/docker-compose.yaml up -d` затем `dart run melos run test --scope=axioma_data` → зелено на обоих диалектах (в выводе видны обе ветки харнесса); `grep -rn "if (dialect\|dialect ==" packages/axioma_data/lib --include=*.dart | grep -v "/dialect/"` → пусто; `grep -rn "dateTime()" packages/axioma_data/lib/src/schema` → пусто либо обосновано в Completion Notes (SQLite-only таблицы); `grep -rn "package:drift" packages/*/lib --include=*.dart | grep -v axioma_data` → пусто (Drift не течёт наружу).

## 686

пакет `axioma_data` с композитной БД, диалект-слоем, ядровыми SchemaModule'ями, миграциями, репозиториями и tenancy; двухдиалектный тест-харнесс; баррел без Drift-типов; **вердикт по OQ-5** — новый `D#` в `## 5. Decision Log` плана (владелец `Pagination` и `Validators`) + перевод OQ-5 в `Resolved → D#` в `open-questions.md`; без этой записи item НЕ закрывается (D24).

## 687

—

## 688

—

## 689

—

## 690

—

## 691

⬜ Not started

## 692

Поднять в `packages/axioma_data/lib/src/temporal/` результат SP-10: `TemporalRow`-контракт, mixin темпоральных колонок (`id` ULID, `valid_from`/`valid_to` как ISO-строки `[from,to)`, `recorded_at` в µs UTC, `superseded_by_id`, `superseded_at`), аннотацию `@Temporal` (контракт для линта `no_temporal_update`), интерфейс `TemporalRepository` из `01 §3.8` ДОСЛОВНО (`supersede(newVersion, {supersedes})`, `asOf(validAt, {knowledgeAt})`) и его Drift-реализацию на обоих диалектах, sealed-ошибки записи, индексы (`*_key_valid`, частичный `*_current` — НЕ UNIQUE) и PG-страховку неперекрытия (`btree_gist` + generated `daterange` + частичный `EXCLUDE`). RAG:— (repo-grounded: `01 §3.2, §3.8, §9.1 I3/I4`; `findings/BP-P2-temporal.md §0–§5`)

## 693

Темпоральность — фундамент налогового движка и всей ретро-корректности: «правило, действовавшее на дату события, известное на дату расчёта». `TemporalRepository.supersede()` — ЕДИНСТВЕННЫЙ write-path темпоральных таблиц (`01 §3.8`), поэтому обход его через прямой UPDATE ломает I3/I4 молча. Модель канона допускает НЕСКОЛЬКО активных версий с непересекающимися интервалами — отсюда запрет на глобальный UNIQUE и выбор частичного EXCLUDE (`BP §0 Р-5/Р-8`). RAG:— (repo-grounded: `01 §3.2`; `findings/BP-P2-temporal.md §0`)

## 694

`temporal/{temporal_row,temporal_columns,temporal_repository,drift_temporal_repository,temporal_errors}.dart` + аннотация `@Temporal`; клиентский FNV-1a hash для advisory-lock-ключа на PG; миграции-страховки: SQLite — индексы; PG — `btree_gist` + generated `daterange` + частичный `EXCLUDE`; тесты, поднятые из SP-10: property non-overlap, конкурентный supersede, as-of-свойства (валидность/знание), инварианты цепочки (монотонность `recorded_at`, ацикличность `superseded_by_id`), паритет-дамп sha256 SQLite↔PG, EXPLAIN-проверка использования индексов.

## 695

сами доменные темпоральные таблицы (`tax_rule` и прочие) — P6/P7; линт `no_temporal_update` как код — P1.6/SP-9 (здесь только аннотация-контракт); `WITHOUT OVERLAPS` как базовый механизм (PG18-only и не бывает частичным — вердикт `BP §0 Р-8`); ретро-пересчёт накопителей — P6.3.

## 696

`findings/BP-P2-temporal.md` (целиком: развязки Р-1..Р-8, дерево, mixin, интерфейс, реализация, тест-скелеты О-1..О-9); `briefs/SP-10-temporal.md` (ловушки Л-1..Л-12, оракулы); `01 §3.2` (конвенции колонок, несколько активных версий), `§3.8` (API — заморожен), `§9.1 I3/I4`, `§9.2` (property non-overlap); `findings/RAG-P2-sp10-drift-temporal.md` (пины: `drift ^2.34.2` — нативный `BEGIN IMMEDIATE`, сверено P8.1 `^2.34.1`→`^2.34.2`; `sqlite3 ^3.5.0` — фикс wedged connection, сверено P8.1 `^3.4.0`→`^3.5.0`; `kiri_check ^1.3.1`); результат P2.10 (SP-10 mini-report), если закрыт.

## 697

`packages/axioma_data/lib/src/temporal/**` · `packages/axioma_data/lib/src/db/dialect/**` (дополнение: advisory-lock и generated-колонки) · `packages/axioma_data/migrations/**` · `packages/axioma_data/test/temporal/**`

## 698

1) `plans/ERP-IMPL/research/22-P5-temporal-deep.md` (норматив P8.3: вердикт Р-6, Δ1–Δ7, свойства S1–S11, ловушки Т-1..Т-14 — читать ПЕРВЫМ) 2) `plans/ERP-IMPL/findings/BP-P2-temporal.md` (целиком — эталон сигнатур) 3) `plans/erp/01_Data_Model_and_Tax_Engine.md §3.2, §3.8, §9.1, §9.2` 4) `plans/erp/briefs/SP-10-temporal.md` 5) `plans/ERP-IMPL/findings/RAG-P2-sp10-drift-temporal.md` 6) `plans/ERP-IMPL/phases/P2.md` (item P2.10 — вердикт спайка, если закрыт).

## 699

API `TemporalRepository` заморожен `01 §3.8` — сигнатуры не расширять; `currentSlice` отдельным методом НЕ вводить (`BP §0 Р-4`: «текущий срез» = `asOf` без `knowledgeAt` + частичный индекс). `supersede()` выполняется в ОДНОЙ транзакции: перечитать активные версии ключа → проверить non-overlap → проставить `superseded_by_id`/`superseded_at` замещаемым → вставить новую строку с `recorded_at = clock.now()`. Транзакция на SQLite — штатный `transaction()` из drift ≥2.34 (он уже `BEGIN IMMEDIATE`); `customStatement('BEGIN IMMEDIATE')` не писать (`BP §0 Р-1`). Даты `valid_from`/`valid_to` — ISO-строки `YYYY-MM-DD` (лексикографика == хронология), sentinel `9999-12-31` запрещён (`01 §10.6`), `NULL` = открытый конец. `recorded_at` — микросекунды UTC целым числом (drift-`DateTime` хранит секунды и ломает I4). Частичный индекс «текущих» — НЕ UNIQUE. Нарушение non-overlap — типизированная ошибка из sealed-иерархии, silent-фикс запрещён. Прямые `update`/`delete` по темпоральным таблицам вне реализации `supersede()` запрещены (аннотация `@Temporal` + линт). **Имя аннотации — ровно `Temporal`** (D32): линт `no_temporal_update` ветви (а), произведённый P1.6, матчит аннотацию по простому имени, и переименование здесь молча выключит половину правила; после заведения аннотации прогнать фикстуры `dart pub get --directory=tools/axioma_lints_fixtures` + прогон линта на них (обе ветви M-3 должны остаться красными на `bad.dart`).

## 700

Порядок: (1) `temporal_row`/`temporal_columns`/`@Temporal` → (2) интерфейс + sealed-ошибки → (3) реализация `supersede` (сначала SQLite, затем PG-ветка) → (4) `asOf` (+ внутренний `asOfKey` для резолвера — НЕ часть публичного API) → (5) миграции-страховки → (6) тесты О-1..О-9. Advisory-lock на PG: 2-int ключ generic-формы `(fnv1a32(tableName), fnv1a32(keyParts.join('\x1F')))` (Δ2 research-файла — обобщение Р-3), hash КЛИЕНТСКИЙ (серверный `hashtext()` невоспроизводим в Dart); коллизии дают лишь более грубую сериализацию. `[UNVERIFIED]` Р-6 из блюпринта РАЗРЕШЁН P8.3 (research §0, проверка исходников drift/drift_postgres/postgres): конвертации `?`→`$n` НЕТ — PG-ветка raw-SQL пишет `$1, $2` нормативно; смоук О-2 сохраняется как страховка пина. Дельты Δ1–Δ7 research-файла (ArgumentError-валидация до транзакции, ORDER BY asOf, маппинг 23P01 → `OverlapViolation`, атомарная пара закрытия во внешней транзакции, инвариант `superseded_at == recorded_at` заместителя) — норматив реализации; тест-контур — свойства S1–S11 + golden-векторы. Запрещённые короткие пути: UNIQUE-индекс на «текущую» версию (ломает модель нескольких активных версий и golden V-BOUNDARY); «поправить» пересекающийся интервал вместо ошибки; хранение дат числом дней/сентинелом; `DateTime.now()` вместо инжектированного `Clock` (ломает тесты цепочки). Анти-самообман: item НЕ `🟢`, пока не зелены property non-overlap (О-1) и конкурентный supersede (О-2) на ОБОИХ диалектах и пока паритет-дамп sha256 не совпал бит-в-бит; расхождение дампов — находка, а не повод «нормализовать вывод под тест».

## 701

`dart run melos run test --scope=axioma_data --dart-define=TEMPORAL=1` (либо путь к тестам темпоральности) → зелено на SQLite и PG; property-тест non-overlap гоняет ≥500 последовательностей с фиксированным seed; `dart test packages/axioma_data/test/temporal/parity_dump_test.dart` → sha256 SQLite == sha256 PG; `psql -c "\d+ <темпоральная таблица>"` показывает частичный `EXCLUDE` и НЕ показывает UNIQUE на «текущие»; `grep -rn "BEGIN IMMEDIATE" packages/axioma_data/lib` → пусто; `grep -rn "9999-12-31" packages/axioma_data/lib` → пусто.

## 702

темпоральный слой `axioma_data` (контракт, mixin, репозиторий на двух диалектах, ошибки, индексы и PG-страховка) + поднятые из SP-10 тесты; запись в Completion Notes о результате смоука О-2 (подтверждает ли пин уже вынесенный P8.3 вердикт «конвертации `?`→`$n` нет, PG-ветка пишет `$1,$2` нормативно» — расхождение со смоуком = находка, не повод переписать вердикт) и о состоянии линта `no_temporal_update` (обе ветви M-3: UPDATE на `@Temporal` **и** темпоральная таблица без аннотации).

## 703

—

## 704

—

## 705

—

## 706

—

## 707

⬜ Not started

## 708

Реализовать расширяемость схемы и параметры: `ext/ext_field_registry.dart` (реестр деклараций `ext_field_def`; изменение реестра → пересборка `aiToolSchemaVersion`), `ext/index_generator.dart` (`indexed: true` → generated column на SQLite / expression-индекс на PG), таблицы и репозитории `sys_setting`/`org_setting` (D10) с типизацией и валидацией значений, `projections/projection_builder.dart` (каркас disposable-проекций: watermark, rebuild, инвалидация). RAG:— (repo-grounded: `02 §2.4.5`; `01 §5.1, §8`)

## 709

Custom fields — обязательное условие модульности (плагин расширяет сущность, не форкая ядро), а indexed-поля без генерации индексов дают тихую деградацию отчётов на объёме. Настройки (`sys_setting`/`org_setting`) — вход для резолва `subject.org.*` в PDP (AZ8, P5.5): без них политики не могут ссылаться на org-атрибуты. Проекции — disposable по определению: они обязаны перестраиваться из журнала, иначе становятся вторым источником истины. RAG:— (repo-grounded: `01 §5.1`; `06 §4.2` — словарь атрибутов)

## 710

`ext/{ext_field_registry,index_generator}.dart`; SchemaModule `ext_` в части `field_def` (сами таблицы `ext_plugin*` заведены P5.2); `sys_setting`/`org_setting` (таблицы, репозитории, типизация значения, дефолты, валидация); `projections/projection_builder.dart` (watermark, rebuild, инвалидация); тесты: декларация ext-поля → колонка/индекс на обоих диалектах, запись/чтение значения ext-поля, приоритет `org_setting` над `sys_setting`, rebuild проекции даёт тот же результат, что инкрементальное построение.

## 711

пользовательский UI настроек — `axioma_ui` (IT-6); резолв `subject.org.*` в политиках — P5.5 (здесь только хранилище и чтение); конкретные проекции доменов — P6/P7; миграции значений настроек при эволюции модуля сверх базового механизма версий — фиксируется в Pending Work, если канон не даёт правила.

## 712

`01 §5.1` (custom fields: JSON-колонка + реестр деклараций), `§5.2` (plugin namespace и миграции плагинов), `§8` (`sys_setting`/`org_setting` в перечне таблиц); `02 §2.4.5` (раскладка `ext/`, `projections/`); `findings/RAG-P2-pg-parity.md` (generated columns vs expression-индексы — механика различия); `06 §4.2` (какие org-атрибуты понадобятся PDP — чтобы хранилище их выражало).

## 713

`packages/axioma_data/lib/src/ext/**` · `packages/axioma_data/lib/src/schema/modules/{ext_schema,sys_schema}.dart` (дополнение) · `packages/axioma_data/lib/src/projections/**` · `packages/axioma_data/test/{ext,settings,projections}/**`

## 714

1) `plans/erp/01_Data_Model_and_Tax_Engine.md §5.1, §5.2, §8` 2) `plans/erp/02_Codebase_Architecture.md §2.4.5` 3) `plans/ERP-IMPL/findings/RAG-P2-pg-parity.md` (индексы по JSON на двух диалектах) 4) `plans/erp/06_Roles_and_Access.md §4.2` (словарь атрибутов — потребитель настроек) 5) `plans/ERP-IMPL/phases/P5.md` (item P5.2 — как устроены SchemaModule и dialect-слой).

## 715

custom fields хранятся в JSON-колонке с реестром деклараций; произвольные колонки под каждое поле НЕ создаются (runtime-DDL на ядре запрещён — `ddl_policy`). `indexed: true` обязан приводить к реальному индексу на ОБОИХ диалектах (generated column на SQLite, expression-индекс на PG) — «индексируем позже» не бывает. Значение настройки типизировано и валидируется на записи; неизвестный ключ настройки — ошибка, а не молчаливое сохранение. Приоритет разрешения: `org_setting` перекрывает `sys_setting`; отсутствие — дефолт декларации. Проекции — disposable: любой их результат обязан воспроизводиться полным rebuild'ом; проекция, которую нельзя перестроить, — дефект дизайна, а не оптимизация.

## 716

Порядок: (1) `ext_field_registry` (декларации, версия схемы AI-инструментов) → (2) `index_generator` (диалект-специфика — через `dialect/`, не ветвлением здесь) → (3) `sys_setting`/`org_setting` → (4) `projection_builder`. Изменение реестра ext-полей обязано двигать `aiToolSchemaVersion` — это контракт с MCP-слоем (IT-6): забыть его = тихо разошедшиеся схемы инструментов. Watermark проекции хранить рядом с проекцией и проверять при старте (стадия `projectionsReady` kernel-FSM из P4.3 вызывает именно этот каркас). Запрещённые короткие пути: `ALTER TABLE` под custom field; индексирование «только на PG»; настройка как строка без типа; проекция, пишущая в бизнес-таблицы; rebuild, который «дополняет» вместо полного пересчёта. Анти-самообман: item НЕ `🟢`, пока тест «rebuild == инкрементальное построение» зелёный на обоих диалектах и пока индекс по ext-полю реально используется планировщиком (проверка EXPLAIN — как в P5.3). If-then: канон не описывает миграцию значений настроек при смене декларации → положить механизм версии декларации + строка в `open-questions.md`, не изобретать политику миграции значений.

## 717

`dart run melos run test --scope=axioma_data` → зелено (группы `ext`, `settings`, `projections`) на обоих диалектах; EXPLAIN-тест по ext-индексу показывает использование индекса на обоих диалектах; `grep -rn "ALTER TABLE" packages/axioma_data/lib` → пусто (кроме миграций); тест приоритета `org_setting` > `sys_setting` зелёный.

## 718

`ext/`-подсистема с генерацией индексов, слой настроек `sys_setting`/`org_setting`, каркас проекций с watermark/rebuild; тесты на обоих диалектах.

## 719

—

## 720

—

## 721

—

## 722

—

## 723

⬜ Not started

## 724

Реализовать `packages/axioma_authz`: AZ1 — SchemaModule `authz_*` (роли, каталог abilities, role_ability, user_role, policy, delegation, resource_grant, SoD, review, read_audit, approval, rules_version); AZ2 — PDP `can()`/`canBatch()`/`explain()`/`effectiveAbilities()` по нормативному алгоритму шагов 0–7 с компилируемым снапшот-кэшем и адресной инвалидацией; AZ3 — AXF-evaluator политик (сериализуемый AST, размещение — по OQ-2/P1.10, НЕ дублировать с `axioma_ui`); AZ4 — builtin-роли, SoD-линтер, delegation с обязательным `expires_at`; AZ5 — PEP-мосты (command-bus из P4.3, composition-gate, MCP tier-gate); AZ6 — компилятор политик в PG RLS (`ENABLE`/`FORCE`, tenant-политика строго RESTRICTIVE, GUC `axioma.org_id`/`axioma.user_id`) + CI-diff-гейт; AZ7 — property- и golden-тесты `06 §10.1–10.2`; AZ8 — резолв `subject.org.*` из `org_setting`. RAG:— (repo-grounded: `06 §2.2, §4.2–4.4, §5.1–5.5, §6.1–6.6, §10`; `findings/BP-P5-authz-pdp.md`)

## 725

Это периметр безопасности всей платформы: единый PDP (D42) — единственное место, где решается «можно ли»; любая проверка прав вне его (INV-AZ-3) создаёт вторую, расходящуюся модель доступа. RLS-компилятор нужен потому, что рукописный `CREATE POLICY` неизбежно разъедется с политиками приложения (INV-AZ-6), а тихое расхождение = кросс-организационная утечка на уровне БД. Ошибки здесь не проявляются в тестах фич — только в инциденте. RAG:— (repo-grounded: `06 §1.3, §6.4`; `findings/RAG-P2-sp12-rls.md`)

## 726

дерево `lib/src/{pdp,policy,roles,rls,audit,schema}/` по `BP-P5-authz-pdp.md §0`; грань `Authz` + `Decision`/`Obligation`/`DecisionTrace` в `contracts` (дословно `06 §5.1`); подъём типов и тестов из спайков SP-12/SP-13 как есть (переписывание запрещено); исполнение obligation `auditRead` на repo-слое (`authz_read_audit`); CI-diff-гейт RLS (`exit 1` при расхождении эталонного дампа и скомпилированного); property-тесты P1–P9 и golden G1–G18.

## 727

UI согласований и палитра подтверждений (`confirm`-obligation исполняет UI — IT-6); write-deny аудит команд (пишется в `sys_audit_record` командным middleware из P4.3); модель прав в MCP-слое (tier-gate вызывает PDP, но живёт в `axioma_mcp` — IT-6); deny-политики, иерархии ролей и полный ReBAC — их НЕТ by design (`06 §1.3`), реализовывать запрещено.

## 728

`findings/BP-P5-authz-pdp.md` (целиком: таблицы, грань, алгоритм шагов 0–7, снапшот-кэш, RLS-компилятор, PEP-мосты, property PDP↔RLS); `06_Roles_and_Access.md` целиком (нормативный канон, включая словарь атрибутов `§4.2`, GUC-имена `§6.4`, инварианты и тесты `§10`); `briefs/SP-12-13-PDP.md`; `findings/RAG-P2-sp12-rls.md` (`set_config(..., is_local: true)` внутри явной транзакции, FORCE RLS, двухролевой харнесс, отсутствие готового ABAC→POLICY-компилятора); результаты P2.12/P2.13, если закрыты; OQ-2 (размещение evaluator'а).

## 729

`packages/axioma_authz/**` · `contracts/axioma_contracts/lib/src/context/authz.dart` · `packages/axioma_data/lib/src/repositories/**` (точка вызова obligation `auditRead`, минимальная правка) · `packages/axioma_authz/test/**`

## 730

1) `plans/ERP-IMPL/research/24-P5-authz-deep.md` (норматив P8.4: перечень ветвей deny, Δ1–Δ11, матрица инвалидации §3.3, контракт RLS-компилятора §4, свойства P1–P9 и мутационная матрица §9 — читать ПЕРВЫМ) 2) `plans/ERP-IMPL/findings/BP-P5-authz-pdp.md` (целиком — эталон дерева и сигнатур) 3) `plans/erp/06_Roles_and_Access.md` (целиком) 4) `plans/erp/briefs/SP-12-13-PDP.md` 5) `plans/ERP-IMPL/findings/RAG-P2-sp12-rls.md` 6) `plans/ERP-IMPL/open-questions.md` (OQ-2 — размещение AXF-evaluator'а) 7) `plans/ERP-IMPL/phases/P4.md` (item P4.3 — PEP-точка в command-bus). **НЕ источник:** `docs/03_Dev/modules/axioma_authz.md`, если расходится с `06` (OQ-4).

## 731

алгоритм `can()` — нормативная последовательность шагов 0–7; порядок не менять. Шаг 0 (кросс-org) пропускается для глобальных ресурсов (`resource.orgId == null`: `tax.rule`, `ref_*`, `regc.package`) — писать `resource.orgId ?? '' != subject.orgId` ЗАПРЕЩЕНО (молча отклонит все справочники). Deny-политик нет: эффект — только `allow` либо отсутствие источника/условия. Неизвестный атрибут в предикате = `false` + warning, а не исключение (тотальность, fail-closed). Каждое `allow` несёт непустой trace (INV-AZ-9), trace детерминирован (два вызова → одинаковый хэш), строки сортируются по `(priority, id)`. `canBatch` делает ОДИН резолв снапшота на вызов. Инвалидация адресная: изменение роли → bump носителей; делегирование → bump делегата И делеганта; org-wide policy → bump org-счётчика; bump выполняется в той же транзакции, что мутация (нет TTL-окна привилегий). `expires_at` делегирования сравнивается с монотонным анкером, не с системными часами (INV-AZ-5). RLS: `ENABLE` + `FORCE` обязательны, tenant-политика строго `RESTRICTIVE` (PERMISSIVE в PG объединяются через OR и откроют кросс-org), GUC — `axioma.org_id`/`axioma.user_id`, `set_config(..., is_local: true)` внутри явной транзакции. Рукописный `CREATE POLICY` вне компилятора запрещён (INV-AZ-6).

## 732

Порядок: (1) грань `Authz` и типы в contracts → (2) `authz_schema` (SchemaModule) → (3) AXF-AST и evaluator (по вердикту OQ-2: свой пакет либо utils — НЕ две копии) → (4) словарь атрибутов + валидатор политик (INV-AZ-7: неизвестный путь атрибута отвергается при СОХРАНЕНИИ политики) → (5) снапшот-кэш и `RulesVersionIndex` → (6) `pdp.can/canBatch/explain/effectiveAbilities` → (7) роли/SoD/delegation → (8) RLS-компилятор + CI-diff → (9) PEP-мосты и `auditRead` → (10) property/golden-тесты. Дельты Δ1–Δ11 `research/24-P5-authz-deep.md §10` — норматив реализации (obligation-предикат с warning прикрепляет obligation Δ1; GUC/имена политик `axioma.*`/`axg_*` Δ2; без `::uuid`-каста Δ3; включения вместо setEquals Δ4; trace-hash = SHA-256 поверх CanonicalJson Δ5; транзитивный bump по delegation-рёбрам Δ6; `subject.org.*` в снапшоте Δ7; ArgumentError-конструкция/тотальный `can()` Δ8; запрет транзитивности через рецек Δ9; optimistic `effectiveAbilities` Δ10; TraceStore/`ExplanationNotFound` Δ11); матрица инвалидации — research §3.3 (закрытая: новая authz-мутация без строки = дефект ревью). Горячий путь `can()` — без лишних аллокаций и без I/O (org-атрибуты — из снапшота, Δ7); trace собирается лениво (GC-паузы бьют p99, бюджет `p99 < 1 мс` на 50 ролей × 500 политик, batch 200 пар < 10 мс; методика замера — research §6, критерий по AOT). Запрещённые короткие пути: проверка прав «на месте» в репозитории или handler'е вместо PDP; кэш с TTL вместо версионной инвалидации; deny-правило «чтобы быстро закрыть дырку»; PERMISSIVE tenant-политика; сравнение `expires_at` с `DateTime.now()` (монотонный анкер — research §3.6); собственный парсер строковых предикатов (AXF — сериализуемый AST, парсер — скоуп SP-UI-1). Анти-самообман: item НЕ `🟢`, пока не зелены (а) все property-тесты P1–P9 и golden G1–G18; (б) property-эквивалентность PDP↔RLS в форме направленных включений E1–E5 (research §5) на PG-харнессе с двумя ролями; (в) мутационная матрица M1–M12 (research §9): каждая намеренная поломка (снятие FORCE, PERMISSIVE tenant, TTL-кэш, org-wide bump, ручная политика…) даёт КРАСНЫЙ указанный тест — зелёный suite под мутацией = дефект suite. Расхождение PDP↔RLS — блокер item'а, а не «известное поведение».

## 733

`dart run melos run analyze` → 0 issues; `dart run melos run test --scope=axioma_authz` → зелено (группы property P1–P9, golden G1–G18); PG-харнесс: `dart run packages/axioma_authz/bin/rls_ci_diff.dart` → exit 0 на согласованном состоянии и exit 1 после намеренного изменения политики (обе проверки в тестах); `psql -c "SELECT relrowsecurity, relforcerowsecurity FROM pg_class WHERE relname='<tenant-таблица>'"` → `t, t`; `psql -c "\d <tenant-таблица>"` показывает tenant-политику как RESTRICTIVE; `grep -rn "CREATE POLICY" packages --include=*.dart | grep -v "/rls/"` → пусто; бенч PDP печатает p99 и он ≤ бюджета `06 §5.5` (иначе — Known Deviations с числом).

## 734

пакет `axioma_authz` (схема, PDP со снапшот-кэшем, evaluator, роли/SoD/delegation, RLS-компилятор с CI-diff, PEP-мосты, read-audit); грань `Authz` в contracts; property/golden-тесты; отчёт p99 в Completion Notes.

## 735

—

## 736

—

## 737

—

## 738

—

## 739

⬜ Not started

## 740

Реализовать `packages/axioma_data/lib/src/reporting/`: `metric_registry.dart` (контент-определения `rpt_semantic_model`/`rpt_metric`/`rpt_dimension`), `query_compiler.dart` (`SemanticRequest` → SQL с обязательным внедрением PDP-предиката в `WHERE` — INV-SEM-2), `semantic_query.dart` (ЕДИНЫЙ контракт `SemanticQuery {describe · validate · run}` для human-drill и MCP-tool — INV-DRILL-1), `rollup_builder.dart` (`rpt_rollup` — материализованные hot-агрегаты, disposable). RAG:— (repo-grounded: `02 §2.4.5`; `08 §2.1–2.2, §3–§5`)

## 741

Один контракт для человека и для AI — то, что делает отчётность объяснимой: MCP-инструмент и drill-down пользователя обязаны давать одинаковый результат из одного определения, иначе AI начнёт «своей» аналитикой расходиться с отчётом. Внедрение PDP-предиката в компиляцию запроса — единственное место, где отчёты не могут показать чужие данные (INV-SEM-2): фильтрация «после выборки» и была бы утечкой. RAG:— (repo-grounded: `08 §2.2, §4.1`)

## 742

реестр семантических определений (метрики, измерения, атрибуты governance); компилятор `SemanticRequest`→SQL на обоих диалектах с PDP-предикатом; контракт `SemanticQuery` (`describe`/`validate`/`run`) + explanation-data (данные для объяснения результата); `rollup_builder` с watermark и rebuild (переиспользует каркас проекций P5.4); тесты: одинаковый результат через drill-путь и через MCP-путь, отказ компиляции при неизвестной метрике, невозможность получить строки чужой организации (PG-харнесс с двумя ролями), rollup == прямой расчёт.

## 743

statutory-отчёты и country-pack-контент (ADR-065 — контент, не код; Этап X); UI отчётов и конструктор — `axioma_ui` (IT-6); MCP-tool как таковой — `axioma_mcp` (IT-6), здесь только контракт, который он вызывает; хранение снапшотов отчётов сверх `rpt_*`-схемы, описанной `08 §5.3`.

## 744

`08_Reporting_Semantic_Layer.md §2.1–2.2` (почему сублой, а не модуль; экспортируемый контракт), `§3` (модель определений, типы метрик), `§4` (единый Semantic Query Contract, обязательства `§4.1`, два клиента одного контракта `§4.2`), `§5` (схема `rpt_*`, снапшот и кэш); `02 §2.4.5` (раскладка reporting/); `findings/RAG-P2-sp17-sqlite-perf.md` (aggregate-before-join + covering index, rollup watermark + ON CONFLICT); `findings/BP-P2-perf-harness.md` (методика замера, D7-решение владельца о повторяемом харнессе); результаты SP-17/SP-18, если закрыты.

## 745

`packages/axioma_data/lib/src/reporting/**` · `packages/axioma_data/lib/src/schema/modules/rpt_schema.dart` · `packages/axioma_data/test/reporting/**`

## 746

1) `plans/erp/08_Reporting_Semantic_Layer.md §2–§5` 2) `plans/erp/02_Codebase_Architecture.md §2.4.5` 3) `plans/ERP-IMPL/findings/RAG-P2-sp17-sqlite-perf.md` 4) `plans/ERP-IMPL/findings/BP-P2-perf-harness.md` 5) `plans/ERP-IMPL/phases/P5.md` (items P5.2/P5.5 — dialect-слой и грань `Authz`).

## 747

PDP-предикат внедряется в компилируемый SQL (в `WHERE`), а не применяется к результату — постфильтрация запрещена (INV-SEM-2). `SemanticQuery` — единственный контракт для обоих клиентов (человек и MCP): второго пути к данным отчётности не создавать (INV-DRILL-1). Метрики — first-class определения контента, а не table-calc внутри запроса (`08 §3.2`); DSL определений — контент, не код (`08 §3.4`). Rollup — disposable: результат обязан совпадать с прямым расчётом, rebuild по watermark; расхождение — ошибка, а не «дрейф агрегатов». Весь SQL остаётся внутри `axioma_data` (линт `axioma_no_raw_sql`).

## 748

Порядок: (1) `rpt_schema` → (2) `metric_registry` → (3) `semantic_query`-контракт → (4) `query_compiler` (сначала SQLite, затем PG; агрегация до join'а, covering-индексы — рекомендации из findings) → (5) `rollup_builder` → (6) тесты, включая двухролевой PG-тест изоляции. Explanation-data собирается в том же вызове, что результат (пересчёт «для объяснения» вторым запросом даст расхождение при конкурентной записи). Запрещённые короткие пути: фильтрация прав в Dart после `run()`; отдельный «быстрый» путь для MCP; метрика, вычисляемая в UI; rollup, который нельзя перестроить; сырой SQL в других пакетах. Анти-самообман: item НЕ `🟢`, пока не зелены тест «drill == MCP-путь» и PG-тест «роль другой организации не видит строк», и пока `rollup == прямой расчёт` на сгенерированном датасете; при отсутствии закрытого SP-17 — прогнать хотя бы минимальный replay perf-харнесса и записать числа с указанием, что базовая линия предварительная.

## 749

`dart run melos run test --scope=axioma_data` → зелено (группа `reporting`) на обоих диалектах; тест изоляции на PG (две роли) зелёный; `grep -rn "SELECT " packages/*/lib --include=*.dart | grep -v axioma_data` → пусто; тест «drill == MCP» сравнивает байты сериализованного результата; при наличии perf-харнесса — `dart run tools/perf/bin/run.dart --suite=reporting` печатает P95 и он не хуже зафиксированного в `BP-P2-perf-harness.md` порога (иначе — Known Deviations с числом и якорем).

## 750

семантический слой отчётности (`rpt_*`-схема, реестр определений, компилятор с PDP-предикатом, `SemanticQuery`, rollup) с тестами на двух диалектах и замером P95.

## 751

—

## 752

—

## 753

—

## 754

—

## 755

⬜ Not started

## 756

Реализовать доменные модели и инфраструктуру правил: `domain/model/{tax_rule,rate_schedule,applicability,formula,jurisdiction,activity_set,ruleset}.dart` (в т.ч. `sealed RateSchedule` с `MarginalSchedule`/`SwitchSchedule`/`SplitBaseSchedule` и `Bracket`, `sealed FormulaStep`, typed-`Applicability` без Тьюринг-полноты), SchemaModule'и `infrastructure/schema/{tax_schema,ref_tax_schema}.dart` (`tax_*` поверх `TemporalRepository` из P5.3; `ref_jurisdiction`, `ref_activity_set(+item)`, `ref_index_coefficient`, `ref_legal_source`, `ref_production_calendar`), репозитории чтения и `application/{tax_rule_resolver,ruleset_cache}.dart` — резолв по нормативным шагам 1–6 со `specificityScore`, tie-детектом и материализацией граничных параметров. RAG:— (repo-grounded: `01 §3.3–3.4`; `02 §2.4.6`; `findings/BP-P6-tax-domain.md §1–§2, §6–§7`)

## 757

Резолвер отвечает на главный вопрос налоговой корректности — «какая версия правила действует», причём по ДВУМ осям времени: valid time (дата события по `date_basis` правила) и knowledge time (что мы знали на дату расчёта). Ошибка выбора версии даёт правильную арифметику по неправильному правилу — это не ловится тестами формул и всплывает при проверке. Здесь же единственная защита от неоднозначности контента: равные score и priority у неэквивалентных кандидатов обязаны быть ОШИБКОЙ, а не молчаливым выбором (RV-1 I-6). RAG:— (repo-grounded: `01 §3.4`; `findings/BP-P6-tax-domain.md §6 шаг 5`)

## 758

доменные модели и их валидаторы (`validateSchedule`: непрерывность брекетов, открытый последний, монотонность); `Applicability.evaluate` (конъюнкция typed-полей) и `filledFieldCount`; SchemaModule'и `tax_*`/`ref_*` (поля строго по `01 §3.3/§3.7`); темпоральные репозитории поверх `TemporalRepository`; `TaxRuleResolver.resolve` (шаги 1–6), `specificityScore`, `TaxResolveTieError`, материализация `lowerParamRef` → `fromMinor` из `ref_index_coefficient` as-of year; `LruRulesetCache` + инвалидация пакетом контента; unit-тесты каскада юрисдикций, as-of двух времён, tie-детекта, материализации границ.

## 759

`calculate()` и вычисление шкал — P6.2; округление и накопители — P6.3; property/golden-lane — P6.4; налоговый контент (реальные ставки/пороги/юрисдикции РФ) — Этап X (`.atcp`), в фазе только dev-seed (P6.4); `applicability.predicate` (CEL-подобный) — в v1 ЗАПРЕЩЁН; календарь обязательств (`obligation_generator`) — вне фазы.

## 760

`findings/BP-P6-tax-domain.md §0 (дерево), §1 (шкалы), §2 (TaxRule/Applicability/Formula), §6 (резолвер, шаги 1–6, specificityScore), §7 (кэш)`; `01 §3.3` (таблицы `tax_rule`, `tax_rate_schedule`/`tax_bracket`, `ref_jurisdiction`, `tax_payer_state`), `§3.4` (применимость и резолюция), `§3.7` (поля trace-шага — влияют на схему), `§8` (перечень таблиц); `02 §2.4.6` (раскладка пакета); `briefs/epic-T-golden-tax.md`; ADR-019 (принят P1.9); результат SP-11/P2.11 (латентность), если закрыт; `phases/P5.md` items P5.2/P5.3.

## 761

`packages/axioma_tax/lib/src/domain/model/**` · `packages/axioma_tax/lib/src/application/{tax_rule_resolver,ruleset_cache}.dart` · `packages/axioma_tax/lib/src/infrastructure/**` · `packages/axioma_tax/lib/axioma_tax.dart` · `packages/axioma_tax/test/unit/**`

## 762

1) `plans/ERP-IMPL/findings/BP-P6-tax-domain.md` (целиком — ТЗ фазы) 2) `plans/erp/01_Data_Model_and_Tax_Engine.md §3.3, §3.4, §3.7, §8` 3) `plans/erp/briefs/epic-T-golden-tax.md` 4) `plans/erp/02_Codebase_Architecture.md §2.4.6` 5) `plans/ERP-IMPL/phases/P5.md` (items P5.2, P5.3). **НЕ источник:** `docs/03_Dev/modules/axioma_tax.md`, если расходится с `01`/`02` (OQ-4).

## 763

ни один налоговый параметр не может быть `enum`/`const` в Dart (D25, линт `no_tax_literals`): ставки, пороги и коэффициенты приходят только из контента. `legal_source_id` — NOT NULL (I10): правило без ссылки на норму не создаётся. `applicability.predicate` в v1 не реализуется (поле зарезервировано; включение — только через ADR). Внутри `domain/` запрещены БД, часы и любой IO. Версия правила выбирается по ЕГО `date_basis` (`accrual`/`cash`/`paymentDue`/`registration`), а не по одной общей дате документа. Интервалы валидности — `[from, to)`. При `knowledgeAt != null` (replay) кэш ОБХОДИТСЯ. Равные `specificityScore` и `priority` у неэквивалентных кандидатов → `TaxResolveTieError` наружу; `id`-tie-break допустим только для побайтно эквивалентных дублей. `clock` живёт в резолвере (фиксация `knowledgeAt` при сборке ruleset), но НЕ в `calculate`.

## 764

Порядок: (1) модели + `validateSchedule` → (2) `Applicability.evaluate`/`filledFieldCount` → (3) SchemaModule'и `tax_*`/`ref_*` → (4) репозитории поверх `TemporalRepository` → (5) `resolve` шаги 1–6 → (6) `LruRulesetCache` + инвалидация пакетом → (7) unit-тесты. Код блюпринта §1/§2/§6 — эталон сигнатур; имена полей менять запрещено (они 1:1 с таблицами канона). Каскад юрисдикций: `path` вида `ru/73/73701000` разворачивается в цепочку префиксов (нас. пункт → МО → субъект → РФ); правило хранится один раз на максимально высоком уровне и наследуется вниз, пока не переопределено. `specificityScore = depth × 100 + filledFieldCount`: полей селектора ≤ 11, поэтому младший разряд не переполняется — при добавлении полей формулу пересчитать осознанно, иначе глубина перестанет доминировать. Материализация `lowerParamRef` происходит при сборке `TaxRuleset` (as-of year), а не в момент вычисления — иначе шкала станет зависеть от контекста расчёта. Запрещённые короткие пути: «взять последнюю версию правила» вместо as-of двух времён; копировать юрисдикцию на каждый уровень; выбирать первого кандидата при ничьей; кэшировать результат `calculate` вместо кандидатов резолва; `DateTime.now()` в домене. Анти-самообман: item НЕ `🟢`, пока не зелены тесты: (а) НДС по отгрузке 31.12 и УСН по оплате 05.01 дают версии РАЗНЫХ лет; (б) replay с `knowledgeAt` в прошлом возвращает старую версию; (в) ничья кандидатов бросает `TaxResolveTieError`; (г) `validateSchedule` отвергает шкалу с дырой и шкалу с закрытым последним брекетом.

## 765

`dart run melos run analyze` → 0 issues; `dart run melos run test --scope=axioma_tax` → зелено (группы `resolver`, `schedule_validation`, `applicability`); `grep -rnE "60_000_000|0\.06|13\s*%" packages/axioma_tax/lib --include=*.dart` → пусто вне комментариев (налоговых констант в коде нет); при закрытом P1.6 — линт `no_tax_literals` включён и зелёный; `dart run packages/axioma_tax/bin/bench_resolver.dart` печатает p99 < 10 мс на строку чека (иначе — Known Deviations с числом и якорем).

## 766

доменные модели налогового движка, схемы `tax_*`/`ref_*`, темпоральные репозитории, `TaxRuleResolver` с кэшем и tie-детектом; unit-тесты; замер p99 резолвера в Completion Notes.

## 767

—

## 768

—

## 769

—

## 770

—

## 771

⬜ Not started

## 772

Реализовать `domain/calculate.dart` (чистая функция `calculate({ruleset, facts}) → TaxResult` по нормативным шагам 0–5), `domain/schedule_eval.dart` (единственная точка вычисления шкал: marginal / switch / split-base), `domain/facts.dart` (`TaxFacts`, `FactDates.byBasis`, `LineFacts`, `AccumulatorFact`), `domain/trace.dart` (`TraceStep` 1:1 с `tax_calc_step`, `EvaluationTrace`, детерминированный `traceHash`, `canonicalFactsHash`, `factsSnapshot`) и персистенцию расчёта (`tax_calculation` + шаги). RAG:— (repo-grounded: `01 §3.5–3.7, §3.9`; `findings/BP-P6-tax-domain.md §3–§5`)

## 773

`calculate()` — место, где обещание «объяснимого налога» либо выполняется, либо нет: детерминированный trace со ссылкой на норму (`legal_source_id`) и facts-hash делает расчёт воспроизводимым спустя годы (replay читает снапшот, а не реконструирует проекции). Чистота функции (никаких БД/часов/random) — условие бит-в-бит паритета SQLite↔PG и golden-lane. Freshness-гейт: устаревший накопитель обязан ОТКАЗАТЬ в расчёте, иначе на кассе тихо посчитается неверный налог. RAG:— (repo-grounded: `01 §3.6`; `findings/BP-P6-tax-domain.md §4 шаг 0`)

## 774

`calculate()` со всеми шагами (0 — freshness gate `StaleAccumulatorError`; 1 — применимость; 2 — база с учётом `rounding.scope`; 3 — ставка/шкала/формула; 4 — округление через контракт правила; 5 — trace-шаг); `evalSchedule` для трёх типов шкал с клампами `min/max` и `fixedMinor`; линейный прогон `FormulaStep` (percent, fixed-per-unit, bracket, deduction, min/max cap, multiply param, compound); `TaxResult` (суммы per налог, множество применённых версий правил, trace, warnings); канонизация фактов и `traceHash`; запись `tax_calculation`/`tax_calc_step` через инфраструктурный слой.

## 775

сам контракт округления (`Rounding.apply`) — P6.3 (здесь только его ВЫЗОВ); накопители и их пересчёт — P6.3; property/golden-lane — P6.4; MCP-tool `explain_tax` — IT-6 (`axioma_mcp`), здесь только данные для объяснения; календарь обязательств — вне фазы.

## 776

`findings/BP-P6-tax-domain.md §3 (TaxFacts), §4 (calculate), §5 (trace, traceHash, factsSnapshot)`; `01 §3.5` (три слоя формул), `§3.6` (чистая функция), `§3.7` (trace и его персистенция), `§3.9` (replay); `phases/P4.md` item P4.1 (`Money`, `divRounded`, `CanonicalJson`, `sha256Hex`); `phases/P6.md` item P6.1 (`TaxRuleset`, модели).

## 777

`packages/axioma_tax/lib/src/domain/{calculate,schedule_eval,facts,trace}.dart` · `packages/axioma_tax/lib/src/infrastructure/repositories/**` · `packages/axioma_tax/test/unit/**`

## 778

1) `plans/ERP-IMPL/research/31-P6-tax-deep.md` (норматив P8.5 — читать ПЕРВЫМ) 2) `plans/ERP-IMPL/findings/BP-P6-tax-domain.md §3–§5` 3) `plans/erp/01_Data_Model_and_Tax_Engine.md §3.5, §3.6, §3.7, §3.9` 4) `plans/ERP-IMPL/findings/BP-P4-money-utils.md §3, §6` 5) `plans/erp/briefs/epic-T-golden-tax.md`.

## 779

`calculate` — чистая: никаких `DateTime.now()`, `Random`, обращений к БД или кэшу; всё нужное приходит в `ruleset`/`facts`. Накопители — ВХОД, а не побочный эффект: `calculate` их не пересчитывает и не пишет. Устаревший накопитель (`sourceWatermark < requiredWatermark`) → `StaleAccumulatorError`, а не «посчитаем по тому, что есть». Промежуточные вычисления — `Decimal`, выход — `Money` (int minor), `double` отсутствует. Округление вызывается ТОЛЬКО через `rule.rounding`; глобального округления не существует. Порядок правил в `ruleset` стабилен (`ruleKey asc`) — от него зависит воспроизводимость trace. `traceHash` считается по канонической сериализации (сортированные ключи, только int/string, `Money` как int minor, даты — ISO-8601 UTC): попадание в хэш нестабильного значения (порядок map, локальное время, float) = дефект.

## 780

Порядок: (1) `facts.dart` → (2) `schedule_eval.dart` + клампы → (3) прогон формул → (4) `calculate` шаги 0–5 → (5) `trace.dart` (+ `canonicalFactsHash`, `factsSnapshot`) → (6) персистенция. Семантика шкал различается принципиально: marginal — ставка к превышению (НДФЛ); switch — ВСЯ база по ставке ступени, в которую попала (УСН-НДС); split-base — математика marginal, но база — накопитель КОНКРЕТНОГО сотрудника, а агрегация по сотрудникам делается в `calculate`, не в шкале. Ошибка «switch посчитан как marginal» даёт правдоподобные, но неверные суммы — поэтому у обоих типов обязателен свой тест на границе. `TraceStep.legalSourceId` денормализован осознанно (отчёт «почему» самодостаточен) — не заменять джойном. Запрещённые короткие пути: считать в `double` «для скорости»; сортировать шаги trace на выходе (порядок задаётся правилами); хранить в trace `rule_key` вместо `rule.id` (версия!); писать накопители из `calculate`; глотать `StaleAccumulatorError`. **Норматив P8.5 (`research/31-P6-tax-deep.md`):** эмиссия шкал — инкремент `F(y+a) − F(y)` по накопителю (Δ1), `LineFacts.partyId`/`TaxFacts.minorPerMajor`/составной ключ накопителей (Δ2–Δ4), `MissingAccumulatorError` fail-closed (Δ5), `validateSchedule` усилен (Δ7), закрытый словарь `stepKind` + форматы `note` + полный порядок эмиссии + правило хэширования (Δ8), таксономия ошибок §1.2 (Δ10); property-минимум — свойства N1–N6/N10–N12 файла. Анти-самообман: item НЕ `🟢`, пока не зелены тесты: (а) два вызова с одинаковыми `(ruleset, facts)` дают идентичный `traceHash`; (б) marginal и switch расходятся на границе ровно как в `research/31 §2.2–2.3` (включая ретро-компонент switch); (в) устаревший накопитель приводит к отказу расчёта; (г) грепом подтверждено отсутствие обращений к внешнему миру внутри `domain/`.

## 781

`dart run melos run test --scope=axioma_tax` → зелено (группы `calculate`, `schedule_eval`, `trace`); `grep -rnE "DateTime\.now\(\)|Random\(|package:drift" packages/axioma_tax/lib/src/domain` → пусто; тест детерминизма `traceHash` гоняет ≥200 наборов с фиксированным seed и сравнивает хэши двух вызовов; `dart test packages/axioma_tax/test/unit/trace_test.dart` дважды подряд → идентичный вывод.

## 782

чистое доменное ядро расчёта (calculate, шкалы, формулы, факты, trace с детерминированным хэшем) и запись расчёта в `tax_calculation`/`tax_calc_step`; unit-тесты.

## 783

—

## 784

—

## 785

—

## 786

—

## 787

⬜ Not started

## 788

Реализовать `domain/rounding.dart` (`RoundingUnit{major,minor}` × `RoundingMode{halfUp,halfEven}` × `RoundingScope{perDocument,perLine,perPayerPeriod}`, `apply(Decimal) → Money` поверх `divRounded` из utils, накопительный `applyCumulative` для `perPayerPeriod`) и `application/payer_state.dart` (накопители `tax_payer_state`: инкрементальное обновление по постингам + идемпотентный полный `rebuild` из журнала, watermark, метрики `income_ytd.*`, `employee_base_ytd`, `<tax>.raw_ytd`, `<tax>.emitted_ytd`). RAG:— (repo-grounded: `01 §3.3, §3.5`; `findings/BP-P6-tax-domain.md §8`)

## 789

Округление — не деталь: `perPayerPeriod` обеспечивает, что сумма выданных за период значений равна округлению суммы сырых (иначе годовая декларация не сходится с помесячными расчётами на копейки). Накопители — источник базы для шкал и порогов; rebuild-инвариант («пересчёт с нуля даёт то же, что инкремент») — единственная защита от накопленного расхождения, которое невозможно заметить в моменте. RAG:— (repo-grounded: `findings/BP-P6-tax-domain.md §8`; `01 §3.3`)

## 790

`Rounding` со всеми комбинациями unit×mode×scope; идемпотентность `apply`; `applyCumulative(raw, rawYtdPrev, emittedYtdPrev)` с гарантией `Σ emitted == apply(Σ raw)`; `payer_state`: инкрементальное применение постингов (идемпотентность по идентификатору события), полный rebuild по журналу, watermark и его согласование с `requiredWatermark` фактов, поведение при ретро-правках (as-of-knowledge из P6.1); тесты идемпотентности, «инкремент == rebuild», накопительного округления на длинной серии.

## 791

политика «какой режим округления для какого налога» — это КОНТЕНТ (`tax_rule.rounding`), не код; механика `divRounded` — `axioma_utils` (P4.1), здесь только вызов; property-lane целиком — P6.4; проекции общего назначения — `axioma_data` (P5.4).

## 792

`findings/BP-P6-tax-domain.md §8`; `01 §3.3` (`tax_payer_state`), `§3.5` (место округления в цепочке), `§9.2` (свойства округления и накопителей); `findings/BP-P4-money-utils.md §3` (`divRounded`, `allocate`); `phases/P5.md` item P5.4 (watermark/rebuild-каркас); `phases/P6.md` item P6.2 (точка вызова округления).

## 793

`packages/axioma_tax/lib/src/domain/rounding.dart` · `packages/axioma_tax/lib/src/application/payer_state.dart` · `packages/axioma_tax/lib/src/infrastructure/repositories/**` · `packages/axioma_tax/test/{unit,property}/**`

## 794

1) `plans/ERP-IMPL/research/31-P6-tax-deep.md §4–§5, §7–§8` (норматив P8.5 — читать ПЕРВЫМ) 2) `plans/ERP-IMPL/findings/BP-P6-tax-domain.md §8` 3) `plans/erp/01_Data_Model_and_Tax_Engine.md §3.3, §3.5, §9.2` 4) `plans/ERP-IMPL/findings/BP-P4-money-utils.md §3` 5) `plans/ERP-IMPL/phases/P5.md` (item P5.4).

## 795

округление выполняется ТОЛЬКО через `Rounding` правила; ни одного «быстрого» `round()` в коде движка. `apply` идемпотентен: `apply(apply(x).toDecimal()) == apply(x)` — это property, а не пожелание. `applyCumulative` считает `out = apply(rawYtdPrev + raw) − emittedYtdPrev`; пара накопителей (`raw_ytd`, `emitted_ytd`) обновляется атомарно с выдачей результата. Накопитель обновляется идемпотентно по идентификатору исходного события. Полный `rebuild` обязан давать бит-в-бит тот же результат, что инкрементальная последовательность; расхождение — ошибка, а не «дрейф». Ретро-правка (постинг задним числом) обязана поднимать watermark и инвалидировать зависящие расчёты, а не молча менять накопитель.

## 796

Порядок: (1) `Rounding` (unit×mode×scope, `apply`) → (2) `applyCumulative` → (3) модель накопителя и хранение → (4) инкрементальное применение → (5) rebuild → (6) тесты. `RoundingUnit` юрисдикционно-нейтрален: `major`/`minor` (для РФ — рубль/копейка), «рубли» в именах не писать. Для `perLine` округление применяется к каждой строке до суммирования, для `perDocument` — к сумме: разница между ними и есть характерный источник копеечных расхождений, поэтому оба режима обязаны иметь тест на ОДНОМ наборе строк с разным исходом. Запрещённые короткие пути: округлять `double`; вычислять `emitted_ytd` «на лету» без хранения (теряется гарантия суммы); применять постинг без ключа идемпотентности; rebuild «с последнего снимка» вместо нуля. **Норматив P8.5 (`research/31-P6-tax-deep.md` §4–§5):** `minorPerMajor` — параметр `apply`/`applyCumulative` из facts (Δ3), НЕ хардкод 100; `applyCumulative` самостабилизирующийся — «страховочную» проверку синхронности пары НЕ вводить (Δ6, ловушка Т-11: она ломает штатный догон ретро-дельты); каждая метрика, включая `*.emitted_ytd`, — чистый fold по журналу с идемпотентностью по журнальной позиции; property-минимум — свойства N7–N9 файла + мутационный тест Т-15 (порча снимка → rebuild её стирает). Анти-самообман: item НЕ `🟢`, пока не зелены property-тесты: (а) идемпотентность `apply`; (б) `Σ emitted == apply(Σ raw)` на серии ≥500 операций, включая ретро-вставки (`research/31 §4.4`); (в) `rebuild == инкремент` на случайной последовательности с ретро-вставками; (г) повторное применение одного постинга не меняет накопитель.

## 797

`dart run melos run test --scope=axioma_tax` → зелено (группы `rounding`, `payer_state`); property-тесты гоняют ≥500 кейсов с фиксированным seed; `grep -rnE "\.round\(\)|toDouble\(" packages/axioma_tax/lib` → пусто; тест ретро-вставки показывает поднятие watermark и отказ устаревшего расчёта (стык с шагом 0 `calculate`).

## 798

контракт округления per-rule с накопительным режимом и подсистема накопителей с rebuild-инвариантом; property- и unit-тесты.

## 799

—

## 800

—

## 801

—

## 802

—

## 803

⬜ Not started

## 804

Довести тестовый контур эпика T: реализовать ВЕСЬ набор property-тестов `01 §9.2` (карта свойств — `findings/BP-P6-tax-domain.md §9`) на `kiri_check` с seeded-генераторами; поднять golden-lane (эталонные наборы расчётов, бит-в-бит совпадение SQLite↔PG, отдельный блокирующий CI-джоб `golden_tax`); собрать `dev_seed/` — минимальный набор правил УСН/НДС/НДФЛ ИСКЛЮЧИТЕЛЬНО для тестов и демо, с явной пометкой «не является налоговым контентом». RAG:— (repo-grounded: `01 §9.2`; `findings/BP-P1-ci-workflows.md` — джоб `golden_tax`)

## 805

DoD фазы сформулирован через тесты: движок без property-lane нельзя считать сданным, потому что налоговые ошибки живут в редких комбинациях (границы шкал, ретро-правки, ничьи правил), а не в happy-path. Golden-lane на двух диалектах — единственная проверка обещания «одинаковый налог на кассе и в облаке». Dev-seed отделён от боевого контента, чтобы демо-ставки физически не могли попасть в продуктив. RAG:— (repo-grounded: `01 §9.2`; `findings/BP-P6-tax-domain.md §0`)

## 806

реализация всех свойств `§9.2` (в т.ч. непрерывность и монотонность marginal-шкалы, однократный скачок switch-шкалы, идемпотентность округления, детерминизм trace-hash, дата-семантика по `date_basis`, ничья правил → ошибка, freshness-гейт накопителей, `rebuild == инкремент`); `test/property/support/gen.dart` (детерминированные генераторы, seed фиксирован в CI); golden-наборы (входы + ожидаемые суммы + `traceHash`), раннер на обоих диалектах; CI-джоб `golden_tax` (блокирующий); `dev_seed/` с пометкой и загрузчиком для тестов.

## 807

боевой налоговый контент и пакеты `.atcp` — Этап X (`axioma_regcontent`); perf-харнесс отчётности — P5.6/`tools/perf`; бенч резолвера — P6.1 (может переиспользоваться, заново не создаётся).

## 808

`01 §9.2` (полный список свойств — норматив), `§9.4` (NFR p99); `findings/BP-P6-tax-domain.md §9` (карта свойств → тесты); `findings/RAG-P2-misc-packages.md` (`kiri_check ^1.3.1`, shrinking и stateful-режим; `glados` заморожен — не использовать); `findings/BP-P1-ci-workflows.md` (готовый YAML джоба `golden_tax`); `briefs/epic-T-golden-tax.md`.

## 809

`packages/axioma_tax/test/property/**` · `packages/axioma_tax/test/golden/**` · `packages/axioma_tax/lib/src/dev_seed/**` · `.github/workflows/golden_tax.yml`

## 810

1) `plans/erp/01_Data_Model_and_Tax_Engine.md §9.2, §9.4` 2) `plans/ERP-IMPL/findings/BP-P6-tax-domain.md §9` 3) `plans/ERP-IMPL/findings/RAG-P2-misc-packages.md` 4) `plans/ERP-IMPL/findings/BP-P1-ci-workflows.md` 5) `plans/erp/briefs/epic-T-golden-tax.md`.

## 811

каждое свойство `§9.2` реализуется ОТДЕЛЬНЫМ тестом со ссылкой на пункт канона в названии — «покрыли по смыслу» не считается. Seed фиксируется в CI (воспроизводимость падений); найденный контрпример добавляется в golden-набор как регрессия. Golden-наборы хранят и суммы, и `traceHash`: совпадение сумм при разошедшемся trace — тоже расхождение. Dev-seed физически отделён от контента: пометка в каждом файле, отдельная директория, загрузка только из тестов/демо-профиля; попадание dev-seed в production-сборку — блокер. Джоб `golden_tax` блокирующий: красный golden не мержится.

## 812

Порядок: (1) генераторы → (2) property-тесты по списку `§9.2` (сначала шкалы и округление, затем даты/резолв, затем накопители) → (3) golden-раннер на двух диалектах → (4) CI-джоб → (5) dev-seed. Генераторы обязаны поддерживать shrinking (`kiri_check`), иначе контрпример будет нечитаемым; для stateful-свойств (последовательности постингов и ретро-правок) использовать stateful-режим, а не ручные циклы. Запрещённые короткие пути: объединять несколько свойств в один тест; ослаблять формулировку свойства ради прохождения (изменение свойства = изменение канона → эскалация D2); принимать golden-эталоны, сгенерированные текущим кодом, без ручной сверки хотя бы одного контрольного примера с расчётом по норме; использовать `glados`. Анти-самообман: item НЕ `🟢`, пока (а) число реализованных свойств равно числу свойств `§9.2` (сверять списком, не «на глаз»); (б) golden-раннер зелен на обоих диалектах и КРАСНЕЕТ при намеренной порче эталона (проверить фактически); (в) `dev_seed` не импортируется ни из одного файла `lib/src/{domain,application,infrastructure}`.

## 813

`dart run melos run test --scope=axioma_tax` → зелено; сверка «число property-тестов == число свойств `01 §9.2`» (скрипт по именам тестов) → совпало; `dart test packages/axioma_tax/test/golden --dart-define=DIALECT=sqlite` и `--dart-define=DIALECT=postgres` → одинаковые суммы и `traceHash`; намеренная порча одного эталона → golden-джоб красный; `grep -rn "dev_seed" packages/axioma_tax/lib/src/domain packages/axioma_tax/lib/src/application packages/axioma_tax/lib/src/infrastructure` → пусто.

## 814

полный property-lane по `§9.2`, golden-lane на двух диалектах с блокирующим CI-джобом, dev-seed мини-контента с пометкой; отчёт о покрытии свойств в Completion Notes.

## 815

—

## 816

—

## 817

—

## 818

—

## 819

⬜ Not started

## 820

Эпик F: F2 multi-leg (header+lines, postSimple D32), F5 VatCalculator-фасад над резолвером, F6 FxRevaluation-заглушка, F8 fin_period_close; + RC-контракты (axioma_regcontent RC1–RC3).

## 821

—

## 822

—

## 823

—

## 824

v1 §7 эпик F; `01 §2.4–2.6/§6/§10.4`; D32; инварианты I1/I2/I5/I6/I9/I12; контракт фактов tax — `research/31-P6-tax-deep.md §11` (Δ3/Δ4: `minorPerMajor` + составные ключи накопителей — поставляет сборщик фактов finance, D19). НЕ переделывать Database_Schema (AiFina) в vault — только пометить в handoff.

## 825

`packages/axioma_finance/** · packages/axioma_regcontent/**`

## 826

1) `plans/erp/01_Data_Model_and_Tax_Engine.md §2.4–2.6, §6, §10.4` 2) `plans/erp/02_Codebase_Architecture.md §2.4.8` (finance) + `§2.4.7` (regcontent) 3) `plans/erp/legacy/axioma-master-plan.md §7` (эпик F)

## 827

—

## 828

—

## 829

—

## 830

—

## 831

—

## 832

—

## 833

—

## 834

—

## 835

⬜ Not started

## 836

Эпики R (router), UI (ui+design-система: theme/tokens, каталог, адаптеры table/chart/export, contrast-lint), MCP (+explain_tax MCP7, +metric-tool MCP8), AS (сублой orchestration/).

## 837

—

## 838

—

## 839

—

## 840

v1 §7; `04` ЦЕЛИКОМ (composition engine); `05 §7 + ADR-053`; `08 §4`; `09 §4–8, §10`; `06 §6.3`; результаты SP-14/15/UI-1/19/20.

## 841

`packages/axioma_{router,ui,mcp,assistant}/**`

## 842

1) `plans/erp/04_UI_Shell_and_Interface.md` (целиком) 2) `plans/erp/05_Design_System.md §7 + ADR-053` 3) `plans/erp/09_AI_Orchestration_UX.md §4–8, §10` 4) `plans/erp/08_Reporting_Semantic_Layer.md §4`

## 843

—

## 844

—

## 845

—

## 846

—

## 847

—

## 848

—

## 849

—

## 850

—

## 851

⬜ Not started

## 852

Документы-контракты Этапа 0.5 (H1–H10) + 1.5 (P1–P7). H9 Sync + H10 Test-Perf уже спроектированы в P3 (ERP-IMPL) — IT-7 их реализует/финализирует; + Mode Migration Contract, Temporal Repository Contract, Retroactive Change Playbook, RegContent Ops Design.

## 853

—

## 854

—

## 855

—

## 856

v2 §4–13; `01 §3.9` (P7 Retroactive); `12 §2–7` (детальный дизайн H7/H8 — писать ИЗ него); контракты P3 (H9/H10 уже готовы).

## 857

`docs/contracts/**`

## 858

1) `plans/erp/legacy/axioma-plan-v2.md §4–13, §15` 2) `plans/erp/12_Observability_SLO.md §2–7` 3) `plans/ERP-IMPL/phases/P3.md` (готовые H9/H10) 4) `plans/erp/01_Data_Model_and_Tax_Engine.md §3.9`

## 859

—

## 860

—

## 861

—

## 862

—

## 863

—

## 864

—

## 865

—

## 866

—

## 867

⬜ Not started

## 868

Этап 2: M2.1 axioma_sync, M2.2 receipt, M2.3 fiscal (⚠ критпуть, СНО/ставка через резолвер), M2.4 assistant-реализ., M2.5 AiResto app, Payment_Queue_Contract; + телеметрия local-контура (12).

## 869

—

## 870

—

## 871

—

## 872

v1 §6.3/§7 Этап 2; v2 §5–6, §9.1–9.2; контракты IT-7; `12` ЦЕЛИКОМ (телеметрия local); briefs M2-1-sync.md (M2.1) + M2-3-fiscal-54fz.md (M2.3); контракт фактов tax — `research/31-P6-tax-deep.md §11` (Δ3/Δ4 — факты чека для резолвера/расчёта несут `minorPerMajor` и составные ключи накопителей, D19).

## 873

`packages/axioma_{sync,receipt,fiscal,assistant}/** · airesto_*`

## 874

1) `plans/erp/briefs/M2-1-sync.md` (M2.1) 2) `plans/erp/briefs/M2-3-fiscal-54fz.md` (M2.3, 54-ФЗ) 3) `plans/erp/12_Observability_SLO.md` (телеметрия local D78) 4) `plans/erp/legacy/axioma-master-plan.md §7` (Этап 2)

## 875

—

## 876

—

## 877

—

## 878

—

## 879

—

## 880

—

## 881

—

## 882

—

## 883

⬜ Not started

## 884

Этап X: X1 контент-сервис (TUF), X2 Law Watch (Stages 0–6), X3 review-UI, X4 key ceremony, X5 baseline (тайм-гейт!), X6 golden/eval, X7 биллинг, X8 ops; + спайки SP-21..23 (клиентская TUF, F1-экстракция, source-адаптеры), SP-31 (сплит-песочница).

## 885

—

## 886

—

## 887

—

## 888

`01 §4`; `research/R5_law_monitoring.md §1, §3–5`; ADR-016; `10` ЦЕЛИКОМ (X1–X8: D60–D67, INV-REGC-1..9). Стартует после IT-4; X5 закрывается до IT-10/M3.8.

## 889

`(publisher-репо axioma_regcloud, вне 16 модулей)`

## 890

1) `plans/erp/10_Regulatory_Cloud.md` (целиком) 2) `plans/erp/01_Data_Model_and_Tax_Engine.md §4` (.atcp) 3) `plans/erp/research/R5_law_monitoring.md §1, §3–5`

## 891

—

## 892

—

## 893

—

## 894

—

## 895

—

## 896

—

## 897

—

## 898

—

## 899

⬜ Not started

## 900

Этап 3: M3.1–M3.12 (multi-tenant, Serverpod-адаптер, банк-импорт+1С-миграция, AiFina app, on-prem, regcontent-реализ., налог-календарь, standalone-инсталлятор, mode-migration ETL, ToS, cloud-биллинг); + спайки SP-24..26 (1С-парсер/AI-маппинг/reconciliation), SP-30 (offline-lease). **Продуктовая часть делегирована** плану `05-Projects/01-Products/AiFina/plans/2026.07.27-AIFINA` (D16): этот item остаётся гейтом «ядро готово к Этапу 3» и держателем SDK-частей (M3.7 `axioma_regcontent`, M3.10 ETL). RAG:— (repo-grounded: `00 §9` строки M3.1–M3.12)

## 901

Этап 3 — первый продукт на облачном контуре ядра: он проверяет multi-tenant-изоляцию, Serverpod-адаптер и налоговый календарь на реальной нагрузке. Делегирование продуктовой части отдельному плану обязательно: вехи M3.3/M3.4/M3.5/M3.6/M3.11/M3.12 живут в репозитории продукта (`~/projects/aifina`), их нельзя закрывать коммитами в SDK-репо (коммит-гейт §6 требует диффа в Files item'а). RAG:— (repo-grounded: `00 §9`; plan-protocol §11 — cross-plan gate)

## 902

карта вех Этапа 3 как вход делегата — M3.1 multi-tenant data (`TenantIsolator`, RLS per `org_id`) · M3.2 Serverpod 3 за адаптером (+`enableMigrations: false`, D31) · M3.3 банк-импорт CSV/1С + контракт `StatementDedup` (расширен 1С-migration-пайплайном EnterpriseData/ОСВ, staging-first, идемпотентность по внешнему ключу) · M3.4 AiFina app (dashboard P&L/CashFlow, бюджеты, консолидация AiResto, AI-сводки T0/T1, OCR; MVP-домены: счета+recurring, дебиторка базовая, зарплата-импорт, ОС-заглушка, печатная форма счёта через `AxExportAdapter`; onboarding-визард и empty-states INV-EMPTY-1) · M3.5 хостинг 152-ФЗ · M3.6 on-premise local server (docker compose, offline Ed25519-lease ADR-018) · **M3.7 `axioma_regcontent` полная реализация** (verify TUF → dry-run → транзакционное применение → golden-прогон → реестр; баннер staleness) · M3.8 налоговый календарь в прогнозе (`tax_obligation` → F-FCST, MCP `explain_tax`; предусловие — веха X5 из P7.5) · M3.9 standalone-инсталлятор (instance-lock, детект сетевой ФС, шифрование at-rest — OQ-3, `VACUUM INTO`-backup, restore-smoke) · **M3.10 Mode Migration ETL** (standalone→local→cloud, сверка Σд=Σк + hash) · M3.11 ToS/юр-каркас (дисклеймер «не налоговая консультация», cap ответственности, Accuracy-Guarantee) · M3.12 cloud-биллинг (рекуррент карт + СБП, чек 54-ФЗ per operation, entitlement-мост как capability, а не `if (оплачено)`).

## 903

продуктовая реализация M3.1–M3.6/M3.8/M3.9/M3.11/M3.12 — план `2026.07.27-AIFINA` (репо `~/projects/aifina`); в ERP-IMPL остаются SDK-держатели M3.7 и M3.10 плюс гейт готовности ядра. Скоуп MVP-миграции — НСИ + остатки, НЕ история (D68).

## 904

v1 §6.2/§7 Этап 3; `00 §5/§7`; v2 §7, §9.3; ADR-015/018/020; `11` ЦЕЛИКОМ (import/onboarding); `13 §2` (offline-lease, SP-30) + `§3–4` (M3.12 cloud-биллинг); контракт фактов tax — `research/31-P6-tax-deep.md §11` (Δ3/Δ4 — вход делегата 2026.07.27-AIFINA: сборщик фактов продукта, D19). DoD = полный гейт INV-MIG-3.

## 905

`aifina_* · packages/axioma_regcontent/** (M3.7)`

## 906

1) `plans/erp/11_Onboarding_1C_Migration.md` (целиком) 2) `plans/erp/13_Licensing_Billing.md §2–4` 3) `plans/erp/legacy/axioma-master-plan.md §7` (Этап 3)

## 907

—

## 908

—

## 909

—

## 910

—

## 911

—

## 912

—

## 913

—

## 914

—

## 915

⬜ Not started

## 916

Productionization Этапов 2.5 (R1–R5) + 3.5 (F1–F5); + спайки SP-28 (SLO-инструментовка + RPO/RTO), SP-29 (support-bundle 2-проходная редакция).

## 917

—

## 918

—

## 919

—

## 920

v2 §13 (R-серия, F-серия); `12 §7` (SP-28/SP-29).

## 921

`(productionization по вехам)`

## 922

1) `plans/erp/legacy/axioma-plan-v2.md §13` 2) `plans/erp/12_Observability_SLO.md §7` (SP-28/29)

## 923

—

## 924

—

## 925

—

## 926

—

## 927

—

## 928

—

## 929

—

## 930

—

## 931

⬜ Not started

## 932

Этап 4: маркетплейс плагинов, plugin isolation, TTS/оркестратор, white-label, RegHub-дистрибуция, publisher billing-backend (agent-сплит), эпики developer-платформы (axioma_cli/dev-host/contract-kit/docs-портал), plugin_salary/inventory/edo, ФНС/ЕНС, вертикаль №3.

## 933

—

## 934

—

## 935

—

## 936

v1 §7 Этап 4; `03_Developer_SDK_and_Module_Platform.md` ЦЕЛИКОМ + ADR-032..038; ADR-013/021; `13 §4–5` (billing-backend).

## 937

`(RegHub/publisher/developer-платформа репо)`

## 938

1) `plans/erp/03_Developer_SDK_and_Module_Platform.md` (целиком) 2) `plans/erp/13_Licensing_Billing.md §4–5` 3) `plans/erp/legacy/axioma-master-plan.md §7` (Этап 4)

## 939

—

## 940

—

## 941

—

## 942

—

## 943

—

## 944

—

## 945

—

## 946

—

## 947

🟢 Done

## 948

Пересверить внешнюю фактуру волны на дату исполнения и записать результат в `findings/RAG-P8-stack-recheck.md`: пины `drift`/`drift_postgres`/`sqlite3`/`postgres`, `kiri_check`, `mcp_dart`, `cryptography_plus`, `riverpod`, `melos`, `very_good_analysis`; статус конфликта `custom_lint` × `drift_dev` (гейт P1.6) и путь нативных analyzer-плагинов; условия Community-лицензии Syncfusion; актуальность вердикта по шифрованию standalone (OQ-3); наличие официального OTel Dart SDK (UV-8). Расхождения с пинами в items P1.2/P4–P6 — точечные правки + запись в Update Log. [UNVERIFIED] — все перечисленные факты до выполнения этого item'а: их источник датирован 2026-07-12

## 949

Вся внешняя фактура волны собрана в одном окне 2026-07-12 (`findings/RAG-*`); экосистема Dart двигается быстро, а часть вердиктов уже была опровергнута между заходами (история OQ-1: `mcp_dart` 0.6.1 → 2.2.2). Exec по устаревшему пину даёт нерезолвимый workspace на первом же item'е, а по устаревшей лицензии — юридический риск. RAG:— (repo-grounded: `findings/INDEX.md` — дата верификации всех файлов; D9/D10/D11)

## 950

проверка каждого пина детерминированным источником (pub.dev API / changelog пакета / первоисточник вендора), а не синтезом поисковика; фиксация даты и способа проверки; таблица «было → стало → следствие»; правка пинов в items, где они названы; строка в Update Log; при обнаружении несовместимости — запись в `open-questions.md`.

## 951

новые технологические решения (выбор другого пакета взамен запиннённого — это ADR, D2); пересмотр архитектурных вердиктов канона; проверка фактов, не влияющих на items волны.

## 952

`findings/INDEX.md` (список файлов и дат верификации); `findings/RAG-P1-stack-melos.md`, `RAG-P1-custom-lint.md`, `RAG-P2-misc-packages.md`, `RAG-P2-sp10-drift-temporal.md`, `RAG-P2-sp14-15-ui-stack.md`; `open-questions.md` (OQ-3); `plans/erp/00_MASTER_PLAN_V3.md §6` (Stack Lockfile).

## 953

`findings/RAG-P8-stack-recheck.md` · `plan.md` (§6 Update Log) · `open-questions.md` (при находках) · `phases/P1.md`, `phases/P4.md`, `phases/P5.md`, `phases/P6.md` (правка названных пинов)

## 954

1) `plans/ERP-IMPL/findings/INDEX.md` 2) `plans/ERP-IMPL/findings/RAG-P1-stack-melos.md` 3) `plans/ERP-IMPL/findings/RAG-P1-custom-lint.md` 4) `plans/ERP-IMPL/findings/RAG-P2-misc-packages.md` 5) `plans/ERP-IMPL/open-questions.md`

## 955

версии и полярности API берутся ТОЛЬКО из детерминированного первоисточника (pub.dev API, changelog, дока вендора); синтез поисковика — наводка, не вердикт (правило волны, D11). Каждый факт в отчёте несёт: значение, источник, дату проверки, следствие для items. Отсутствие доступа к сети — СТОП с записью «пересверка не выполнена», а не «оставим как есть» (RUNBOOK-гейт). Канон `plans/erp` не правится: расхождение канона с фактом → `open-questions.md` + эскалация (D2).

## 956

Порядок: (1) собрать список проверяемых фактов из findings (он конечен — таблица в INDEX) → (2) прогнать по источникам → (3) отчёт «было → стало → следствие» → (4) точечные правки пинов в items → (5) Update Log. Отдельно проверить два самых рискованных: гейт P1.6 (резолвятся ли `custom_lint` и `drift_dev` в одном workspace на текущих версиях) и лицензионные условия Syncfusion (порог выручки/численности). Запрещённые короткие пути: «версия наверняка не менялась»; массовое обновление пинов до latest без проверки совместимости; правка канона под новый факт. Анти-самообман: item НЕ `🟢`, пока в отчёте нет ВСЕХ фактов из списка с датой и источником, либо явной строки «проверить не удалось — почему».

## 957

файл `findings/RAG-P8-stack-recheck.md` существует и содержит таблицу фактов с колонками «факт · было · стало · источник · дата · следствие»; каждый пин, названный в items P1.2/P4/P5/P6, присутствует в таблице; `grep -c "2026-07-12" findings/RAG-P8-stack-recheck.md` — старые даты только в колонке «было»; `plan-lint` без новых ошибок.

## 958

отчёт пересверки, обновлённые пины в items, записи в Update Log и (при находках) в `open-questions.md`.

## 959

`findings/RAG-P8-stack-recheck.md` создан — 16 фактов, все через детерминированный WebFetch первоисточника (pub.dev/drift-doc/syncfusion.com/postgresql.org/opentelemetry.io), 0 через синтез поисковика. 3 дельты найдены и внесены точечно: `phases/P5.md` item P5.3 (`drift ^2.34.1`→`^2.34.2`, `sqlite3 ^3.4.0`→`^3.5.0`), `phases/P1.md` item P1.2 (`riverpod 3.3.x`→`3.4.x`, non-breaking по changelog) и item P1.6 (версийные упоминания `drift_dev 2.34.3`→`2.34.5`, `analysis_server_plugin 0.3.19`→`0.3.20` — вердикт гейта P1.6 БЕЗ ИЗМЕНЕНИЙ, конфликт custom_lint×drift_dev сохраняется). `phases/P4.md`/`P6.md` сверены — дельт нет, правок не вносилось. Находок для `open-questions.md` нет (OQ-3/UV-1/UV-8 переподтверждены дословно). Оба вызова `task_contract.build/evaluate` (pre-mutation п.2, pre-final п.7) — `actual_route=implementation/high`, на дереве item-коммита `a912fa4`:
write-site: pre_mutation: allow · pre_final: allow.

## 960

—

## 961

item-коммит `a912fa4` (`git add phases/P1.md phases/P5.md plan.md` целиком, не `git add -p`) нёс, помимо дельты P8.1, весь ранее ненакоммиченный бэклог того же дня (D13 P1.1→erp-sdk, D15 ренумерация P5 3→6, D17/D18 §3 Routing/фаза P8) — эти файлы отдельными hunk'ами от моей правки НЕ разделяются (P5.md/plan.md переписаны целиком в тех же прогонах), а `plans/<PLAN-ID>/**` — carve-out (не «posторонний дифф» по plan-protocol §6 коммит-гигиены), так что это разрешено протоколом; называю явно для прозрачности аудита. Routing: сессия `sonnet/high` == предписанному `implementation/high` (P8.1 §3) — точное совпадение, перебора нет, отдельной записи по Routing-adherence не требуется.

## 962

no

## 963

🟢 Done

## 964

Довести спецификацию денежного слоя до состояния «по ней пишут код без вопросов»: полные сигнатуры `Money`, Decimal-моста (`multiplyDecimal`, `divRounded` на шести режимах), `allocate` largest-remainder, `applyRateNano`/`rateNanoFromDecimal`, `CanonicalJson`; формальные формулировки property-свойств; раздел «ловушки реализации»; результат — `research/10-P4-money-deep.md` + уточнение Code Guidance item'а P4.1. RAG:— (repo-grounded: `findings/BP-P4-money-utils.md`; `01 §9.1 I7`, `§9.2`)

## 965

Деньги — необратимая часть: ошибка округления или потеря копейки в аллокации всплывает у клиента на сверке и требует пересчёта истории. Договорённость владельца: несущие срезы доводит фронтир отдельным проходом, а не сессия, которая транскрибировала блюпринт. RAG:— (repo-grounded: brief-уточнение владельца 2026-07-27)

## 966

финальные сигнатуры и типы ошибок; реальный Dart в местах, где алгоритм и есть решение (≤40 строк на блок); граничные случаи (отрицательные суммы, переполнение int64, деление на ноль, кратность минорной единицы валюты); формальные property-свойства с генераторами; «ловушки реализации» — что исполнитель сделает не так и чем это ловится; разрешение спорных мест либо перевод их в `open-questions.md`.

## 967

написание кода в репозитории (это exec P4.1); пересмотр решений канона (D45/I7 — заморожены); темпоральность, права и налоги — свои items фазы.

## 968

`findings/BP-P4-money-utils.md` (целиком); `01 §9.1 I7`, `§9.2`; `02 §7.3`, `§7.5`; результат P8.1 (актуальные пины `decimal`, `kiri_check`); `phases/P4.md` item P4.1.

## 969

`research/10-P4-money-deep.md` · `phases/P4.md` (item P4.1: Code Guidance / Required Reads) · `open-questions.md` (при находках)

## 970

1) `plans/ERP-IMPL/findings/BP-P4-money-utils.md` 2) `plans/erp/01_Data_Model_and_Tax_Engine.md §9.1, §9.2` 3) `plans/ERP-IMPL/phases/P4.md` (item P4.1) 4) `plans/ERP-IMPL/findings/RAG-P8-stack-recheck.md` (результат P8.1)

## 971

дизайн заморожен (D2) — доводится УРОВЕНЬ СПЕЦИФИКАЦИИ, не решения. `double` не появляется ни в одном примере. Каждое свойство формулируется формально («для всех x: …») с указанием генератора. Спорное между блюпринтом и каноном не решается силой — `open-questions.md`. Item P4.1 после прохода обязан ссылаться на `research/10-P4-money-deep.md` первым в Required Reads.

## 972

Работать поверх блюпринта, а не с нуля: блюпринт — эталон сигнатур, проход добавляет строгость (полные Failure-ветви, инварианты, защищённые типом, а не договорённостью; ловушки). Обязательно закрыть: поведение при переполнении промежуточного произведения, знак и tie-break в `allocate`, различие режимов округления на `.5`-границе, детерминизм `CanonicalJson` (порядок ключей, нормализация `-0`, запрет дробей). Запрещено: расширять публичный API сверх канона; вводить новые режимы округления; «упростить» аллокацию до пропорционального деления. Анти-самообман: item НЕ `🟢`, пока каждое свойство из `BP §7` не имеет формальной формулировки и генератора, а раздел «ловушки» не содержит ≥5 конкретных ошибок с механизмом отлова.

## 973

файл `research/10-P4-money-deep.md` существует и содержит разделы «Публичный API», «Инварианты», «Тест-матрица (формально)», «Ловушки реализации»; `grep -n "для всех" research/10-P4-money-deep.md` — свойства формализованы; `grep -rn "double" research/10-P4-money-deep.md` — только в контексте запрета; item P4.1 в `phases/P4.md` ссылается на новый research-файл; `plan-lint` без новых ошибок.

## 974

доведённая спецификация денежного слоя + обновлённый item P4.1.

## 975

`research/10-P4-money-deep.md` создан (item-коммит `916eb0a`): разделы «Публичный API» / «Инварианты» (MI-1..MI-7) / «Тест-матрица (формально)» (22 свойства A1–A6/M1–M9/C1–C7 + U1–U4, каждое с генератором kiri_check; вхождений «для всех» — 18 (на `916eb0a`, `grep -c "для всех" research/10-P4-money-deep.md`)) / «Ловушки реализации» (Т1–Т10, каждая с механизмом отлова). Дельты к блюпринту конечным списком Δ1–Δ5 (§7): overflow-guard'ы операторов Money; `ArgumentError` вместо assert в `divRounded`; const-assert длины currencyCode; reject непарных суррогатов + норматив байтовой сортировки ключей CanonicalJson (расхождение с RFC 8785 задокументировано сознательным); знак ставки rate_nano не ограничен. Граничные случаи закрыты: отрицательные суммы, int64-переполнение, деление на ноль, кратность минорной единицы (вне знания слоя — норматив §3), запрет dart2js. `phases/P4.md` item P4.1: research-файл поставлен ПЕРВЫМ в Required Reads (нумерация 1–7), Code Guidance ссылается на Δ1–Δ5 и тест-матрицу §4 (ссылок на файл в P4.md — 2 (на `916eb0a`, `grep -c`)). Спорные места разрешены в §6 файла, `open-questions.md` не тронут (новых OQ нет; [UNVERIFIED] пин `decimal` — держатель P1.2). Validation item'а: все 5 проверок passed (разделы/«для всех»/`double` только в контексте запрета/ссылка из P4.1/plan-lint — см. Lint отчёта). Оба вызова `task_contract.build/evaluate` (pre-mutation п.2, pre-final п.7) — `actual_route=frontier/high (fable, self-attested)`:
write-site: pre_mutation: allow · pre_final: allow.

## 976

—

## 977

—

## 978

no

## 979

🟢 Done

## 980

Довести спецификацию `TemporalRepository` (P5.3): полный контракт `supersede`/`asOf`, пошаговый алгоритм на обоих диалектах, конкурентность (BEGIN IMMEDIATE, retry, BUSY_SNAPSHOT), страховка неперекрытия (частичный EXCLUDE на PG, индексы на SQLite), stateful property-свойства последовательностей; результат — `research/22-P5-temporal-deep.md` + уточнение item'а P5.3. RAG:— (repo-grounded: `findings/BP-P2-temporal.md`; `01 §3.2, §3.8, §9.1 I3/I4`)

## 981

Темпоральность — фундамент налоговой ретро-корректности и единственный write-path версионируемых данных: ошибка здесь тихо ломает «правило, действовавшее на дату события», и обнаруживается при проверке, а не в тестах. RAG:— (repo-grounded: `01 §3.8`)

## 982

финальные сигнатуры и sealed-ошибки; алгоритм supersede по шагам с точками отказа; поведение при конкуренции; вердикт по `[UNVERIFIED]` из блюпринта (конвертация плейсхолдеров `?`→`$n` на `drift_postgres`) — либо проверкой, либо явной инструкцией «проверить смоуком первым делом»; формальные свойства (нет дыр, нет перекрытий, детерминизм `asOf`, монотонность `recorded_at`, ацикличность цепочки); ловушки.

## 983

код в репозитории (exec P5.3); доменные темпоральные таблицы (P6); модель канона `§3.2` — заморожена.

## 984

`findings/BP-P2-temporal.md` (целиком), `briefs/SP-10-temporal.md`, `findings/RAG-P2-sp10-drift-temporal.md`, `01 §3.2/§3.8/§9.1/§9.2`; результат P8.1 (пины drift/sqlite3); `phases/P5.md` item P5.3.

## 985

`research/22-P5-temporal-deep.md` · `phases/P5.md` (item P5.3) · `open-questions.md` (при находках)

## 986

1) `plans/ERP-IMPL/findings/BP-P2-temporal.md` 2) `plans/erp/briefs/SP-10-temporal.md` 3) `plans/erp/01_Data_Model_and_Tax_Engine.md §3.2, §3.8, §9.2` 4) `plans/ERP-IMPL/phases/P5.md` (item P5.3)

## 987

API `§3.8` заморожен — не расширять; `currentSlice` не вводить; частичный индекс «текущих» не делать UNIQUE (модель допускает несколько активных версий). Все даты — ISO-строки, `recorded_at` — микросекунды UTC. Каждое расхождение блюпринта и канона фиксируется, а не сглаживается.

## 988

Довести до уровня, на котором исполнителю не нужно принимать решений: точный порядок операций внутри транзакции, что делать при коллизии advisory-lock, как выглядит ошибка неперекрытия и почему она не «чинится» автоматически. Обязательно описать различие диалектов в ОДНОМ месте (что именно расходится и как это изолируется в `dialect/`). Запрещено: вводить третий метод API; заменять EXCLUDE на UNIQUE; «нормализовать» дампы под совпадение паритет-теста. Анти-самообман: item НЕ `🟢`, пока свойства non-overlap и конкурентного supersede не сформулированы формально и не описаны как stateful-сценарии.

## 989

`research/22-P5-temporal-deep.md` существует, содержит алгоритм supersede по шагам для обоих диалектов и раздел «ловушки»; вердикт по плейсхолдерам PG зафиксирован явной строкой; item P5.3 ссылается на файл первым в Required Reads; `plan-lint` без новых ошибок.

## 990

доведённая спецификация темпорального слоя + обновлённый item P5.3.

## 991

`research/22-P5-temporal-deep.md` создан (item-коммит `e0c4353`): §0 — вердикт Р-6 РАЗРЕШЁН явной строкой (конвертации `?`→`$n` НЕТ, PG-ветка raw-SQL пишет `$1, $2`; доказательство — исходники: drift core передаёт custom-строку executor'у дословно (`custom_select.dart` `_executeRaw`, `connection_user.dart` `_customWrite`), drift_postgres исполняет через `Sql(statement, types:)` без `Sql.indexed`, postgres `Sql()` — «without any modification»; WebFetch первоисточников 2026-07-27; смоук О-2 сохранён как страховка пина). §1 — финальные сигнатуры + двухэтажная классификация ошибок (`ArgumentError` до транзакции / sealed `TemporalWriteError`); §2 — алгоритм supersede шагами 0–8 таблицей SQLite|PG|точка отказа + норматив атомарной пары закрытия (Δ6); §3 — конкурентность (BEGIN IMMEDIATE, advisory xact-lock generic-ключом Δ2, retry-контракт BUSY(5)/BUSY_SNAPSHOT(517), deadlock-free по построению); §5 — страховка non-overlap (частичный EXCLUDE, НЕ UNIQUE/`WITHOUT OVERLAPS`); §6 — карта диалект-различий в одном месте (`TemporalDialectHooks`); §7 — stateful-свойства S1–S11 (+S6'/S7') с генераторами kiri_check, вхождений «для всех» — 12 (на `e0c4353`, `grep -c "для всех" research/22-P5-temporal-deep.md`); §9 — ловушки Т-1..Т-14 с механизмом отлова каждая — 14 (на `e0c4353`, `grep -c '^| Т-'`); §8 — дельты Δ1–Δ7 конечным списком; расхождений блюпринта с каноном `01 §3.2/§3.8` не найдено. `phases/P5.md` item P5.3: research-файл ПЕРВЫМ в Required Reads (нумерация 1–6), Code Guidance несёт разрешённый Р-6 и Δ1–Δ7 (ссылок на файл в P5.md — 1 (на `e0c4353`, `grep -c 22-P5-temporal-deep phases/P5.md`)). `open-questions.md` не тронут (новых OQ нет; остатки — research §10 с держателями: kiri_check-API → exec P5.3/P2.10, вариант 6b → mini-report SP-10, lock_timeout → метрики эксплуатации). Validation item'а: все 4 проверки passed (разделы/вердикт-строка/первая ссылка/plan-lint — см. Lint отчёта). Оба вызова `task_contract.build/evaluate` (pre-mutation п.2, pre-final п.7) — `actual_route=frontier/high (fable, self-attested)`:
write-site: pre_mutation: allow · pre_final: allow.

## 992

—

## 993

—

## 994

no

## 995

🟢 Done

## 996

Довести спецификацию `axioma_authz` (P5.5): алгоритм `can()` по шагам 0–7 с точными типами и граничными случаями, снапшот-кэш и адресная инвалидация, RLS-компилятор (RESTRICTIVE tenant, FORCE, GUC-имена), четыре PEP-моста, формальное свойство эквивалентности «решение PDP == видимость строк через RLS»; результат — `research/24-P5-authz-deep.md` + уточнение item'а P5.5. RAG:— (repo-grounded: `findings/BP-P5-authz-pdp.md`; `06 §5.1–5.5, §6.4`)

## 997

Это периметр безопасности платформы: расхождение PDP и RLS — кросс-организационная утечка, которая не проявляется в функциональных тестах. Пропуск шага 0 для глобальных ресурсов и полярность `is_local` уже были источниками ошибок в источниках — цена невнимательности доказана. RAG:— (repo-grounded: `findings/RAG-P2-sp12-rls.md` §Adversarial)

## 998

финальный контракт грани `Authz` и типов решения/обязательств; алгоритм по шагам с явными «что происходит, если…»; модель инвалидации (кого бампаем при каком изменении, включая рекурсию делегирования); контракт компилятора и его CI-diff-гейта; формулировка property PDP↔RLS; бюджеты p99 и как они измеряются; ловушки.

## 999

код (exec P5.5); модель ролей канона `06` — заморожена; deny-политики и полный ReBAC — отсутствуют by design.

## 1000

`findings/BP-P5-authz-pdp.md` (целиком), `briefs/SP-12-13-PDP.md`, `06_Roles_and_Access.md` (§5, §6, §10), `findings/RAG-P2-sp12-rls.md`; OQ-2 (размещение evaluator'а); `phases/P5.md` item P5.5.

## 1001

`research/24-P5-authz-deep.md` · `phases/P5.md` (item P5.5) · `open-questions.md` (при находках)

## 1002

1) `plans/ERP-IMPL/findings/BP-P5-authz-pdp.md` 2) `plans/erp/06_Roles_and_Access.md §5, §6, §10` 3) `plans/ERP-IMPL/findings/RAG-P2-sp12-rls.md` 4) `plans/ERP-IMPL/phases/P5.md` (item P5.5)

## 1003

порядок шагов `can()` — норматив; шаг 0 пропускается для глобальных ресурсов (иначе отклоняются все справочники); неизвестный атрибут = `false` + warning, не исключение; каждое `allow` несёт непустой детерминированный trace; tenant-политика строго RESTRICTIVE; GUC-имена из канона не менять. Размещение AXF-evaluator'а — по OQ-2; до решения не проектировать две копии.

## 1004

Довести до «нечего додумывать»: перечислить все ветви deny с их кодами, описать, что попадает в trace и как считается его хэш, зафиксировать точный момент бампа версии правил (в той же транзакции, что мутация). Явно описать, как тест доказывает эквивалентность PDP↔RLS (генерация субъектов и ресурсов, сравнение множеств). Запрещено: вводить deny-политики; кэш с TTL; ослаблять property до «в основном совпадает». Анти-самообман: item НЕ `🟢`, пока не описан способ проверки, при котором намеренная поломка (снятие FORCE, PERMISSIVE tenant) делает тесты красными.

## 1005

`research/24-P5-authz-deep.md` существует и содержит перечень ветвей deny, модель инвалидации и формальное property PDP↔RLS; item P5.5 ссылается на файл первым; OQ-2 отражён (решение либо явная зависимость); `plan-lint` без новых ошибок.

## 1006

доведённая спецификация прав + обновлённый item P5.5.

## 1007

`research/24-P5-authz-deep.md` создан (item-коммит `53211da`): §1 — финальный контракт грани `Authz` и типов (двухэтажные ошибки Δ8: `ArgumentError` конструкции / тотальный `can()`; sealed `Obligation` c равенством по kind — идемпотентность типом; **закрытый перечень ветвей deny — ровно 4** (`deny.cross_org`/`deny.no_such_ability`/`deny.no_ability`/`deny.condition`) с границами перечня (PEP-fail и недоступность PDP — не коды PDP); контракт trace-hash Δ5 = SHA-256 поверх `CanonicalJson` (переиспользование норматива P8.2) закрытого hashInput без `ref`/wall-clock; `explain()`/TraceStore Δ11; семантика `effectiveAbilities` Δ10). §2 — алгоритм `can()` шагами 0–7 контрактной таблицей «что происходит, если…» (org-less ресурсы, мёртвые delegation-рёбра — `deny.no_ability`, а не `condition`; Δ9 — рецек делеганта не принимает чужое делегирование; Δ1 — obligation-предикат с warning ПРИКРЕПЛЯЕТ obligation: fail-closed в сторону строгости, закрытие неопределённого каноном случая на уровне спеки). §3 — **модель адресной инвалидации закрытой матрицей** (9 классов мутаций → кого bump; SoD/approval/audit — никого) + рекурсия делегирования Δ6 (транзитивное замыкание bump по активным рёбрам, visited-set, в транзакции мутации) + org-атрибуты в снапшоте Δ7 (ноль I/O в hot-path) + монотонный анкер часов + конкурентность кэша. §4 — контракт RLS-компилятора: свёртка scope, канонический вывод (GUC `axioma.*`, имена `axg_*`, сторож — Δ2; без `::uuid`/`NULLIF` — ULID=text, Δ3), двухролевой контур, CI-diff-гейт с exit-контрактом (двухшаговая сверка `pg_policies`-дампов, двусторонний). §5 — **формальное property PDP↔RLS направленными включениями E1–E5** (Δ4: НЕ setEquals — суперсет штатен, R8), корпус + 6 направленных фикстур. §6 — бюджеты p99 таблицей + норматив замера (индивидуальные сэмплы, JIT+AOT, критерий по AOT, `results.json`). §7 — свойства P1–P9 формально («для всех» — 10 (на `53211da`, `grep -c "для всех"`)). §8 — ловушки Т-1..Т-20 с механизмом отлова — 20 (на `53211da`, `grep -c '^| Т-'`). §9 — **мутационная матрица M1–M12** (анти-самообман: снятие FORCE, PERMISSIVE tenant, TTL-кэш, org-wide bump и др. → какой тест обязан покраснеть) — 12 (на `53211da`, `grep -c '^| M[0-9]'`). §10 — дельты Δ1–Δ11 конечным списком — 11 (на `53211da`, `grep -c '^| Δ[0-9]'`). §0/§11 — OQ-2 отражён явной зависимостью (placement-нейтральный контракт evaluator'а, решает P1.10; двух копий не проектируется). `phases/P5.md` item P5.5: research-файл ПЕРВЫМ в Required Reads (нумерация 1–7), Code Guidance несёт Δ1–Δ11 и мутационную матрицу M1–M12 (ссылок на файл в P5.md — 2 (на `53211da`, `grep -c 24-P5-authz-deep phases/P5.md`)). `open-questions.md` не тронут (новых OQ нет: Δ1 — доопределение на уровне спеки, не пересмотр канона; OQ-2 не решён — держатель P1.10). Validation item'а: все 4 проверки passed (перечень ветвей deny/модель инвалидации/property PDP↔RLS — grep по заголовкам §1.3/§3.3/§5; первая ссылка P5.5; OQ-2 — 6 вхождений; plan-lint — см. Lint отчёта). Оба вызова `task_contract.build/evaluate` (pre-mutation п.2, pre-final п.7) — `actual_route=frontier/high (fable, self-attested)`:
write-site: pre_mutation: allow · pre_final: allow.

## 1008

—

## 1009

—

## 1010

no

## 1011

🟢 Done

## 1012

Довести спецификацию налогового ядра (P6.2, P6.3): `calculate()` по шагам 0–5 с точными типами, три семантики шкал с граничным поведением, детерминизм trace-hash и канонизация фактов, Rounding Contract (включая накопительный режим) и rebuild-инвариант накопителей; результат — `research/31-P6-tax-deep.md` + уточнение items P6.2/P6.3. RAG:— (repo-grounded: `findings/BP-P6-tax-domain.md`; `01 §3.5–3.7, §9.2`)

## 1013

Налоги — вторая необратимая область после денег: неверная семантика шкалы или неверный момент округления дают правдоподобные, но неверные суммы, которые проходят функциональные тесты и всплывают при проверке контролирующим органом. RAG:— (repo-grounded: `01 §9.2`)

## 1014

финальные сигнатуры и ошибки; поведение шкал на границах (marginal vs switch vs split-base) с числовыми примерами БЕЗ реальных ставок; состав trace-шага и правило хэширования; контракт округления по областям применения (строка/документ/период) и доказательство свойства `Σ emitted == apply(Σ raw)`; rebuild-инвариант накопителей и обработка ретро-вставок; ловушки.

## 1015

код (exec P6); налоговый контент (ставки/пороги — Этап X); резолвер (детализирован в P6.1, доводке не подлежит, если проход не выявит дефекта).

## 1016

`findings/BP-P6-tax-domain.md` (целиком), `01 §3.5–3.7`, `§9.2`, `briefs/epic-T-golden-tax.md`; результат P8.2 (денежный слой — база арифметики); `phases/P6.md` items P6.2/P6.3.

## 1017

`research/31-P6-tax-deep.md` · `phases/P6.md` (items P6.2, P6.3) · `open-questions.md` (при находках)

## 1018

1) `plans/ERP-IMPL/findings/BP-P6-tax-domain.md` 2) `plans/erp/01_Data_Model_and_Tax_Engine.md §3.5, §3.6, §3.7, §9.2` 3) `plans/ERP-IMPL/research/10-P4-money-deep.md` (результат P8.2) 4) `plans/ERP-IMPL/phases/P6.md`

## 1019

ни одной налоговой константы в примерах (только абстрактные значения); `calculate` остаётся чистой функцией; накопители — вход, не побочный эффект; округление только через контракт правила. Числовые примеры оформляются как «шкала X с параметрами A/B», без привязки к реальным ставкам РФ.

## 1020

Довести до однозначности самое опасное: разницу marginal/switch на границе (показать на числах), момент применения округления в цепочке, поведение при устаревшем накопителе, порядок шагов trace и что именно входит в хэш. Формализовать все свойства `§9.2`, относящиеся к расчёту и округлению. Запрещено: вводить новые типы шкал; смешивать области применения округления; «сгладить» расхождение накопительного округления с помесячным. Анти-самообман: item НЕ `🟢`, пока для каждой из трёх шкал не приведён граничный пример с ожидаемым результатом и пока свойство накопительного округления не записано формально.

## 1021

`research/31-P6-tax-deep.md` существует и содержит граничные примеры по трём типам шкал, правило хэширования trace и формальные свойства округления/накопителей; `grep -rnE "[0-9]+(\.|,)[0-9]+ ?%" research/31-P6-tax-deep.md` — реальных ставок нет; items P6.2/P6.3 ссылаются на файл; `plan-lint` без новых ошибок.

## 1022

доведённая спецификация налогового ядра + обновлённые items P6.2/P6.3.

## 1023

`research/31-P6-tax-deep.md` создан (item-коммит `8563ef6`): §1 — финальные сигнатуры `calculate`/`TaxResult` + двухэтажная таксономия ошибок (Δ10: Exception-класс `StaleAccumulatorError`/`MissingAccumulatorError` — операционные, ловятся; Error-класс — дефекты; границы с `ContentError`/`RulesetBuildError` названы) + контрактная таблица шагов 0–5 «что происходит, если…» + formula-fold с закрытым разрешением ссылок (`SubtractDeduction` клампится в 0, Δ6). §2 — **единая инкрементальная модель эмиссии шкал `out_raw = F(y+a) − F(y)` (Δ1 — главная закрытая дыра BP: блюпринт давал только примитив `evalSchedule`)** с телескопичностью; граничные примеры всех трёх шкал на иллюстративной шкале без единой реальной ставки (Validation-grep пуст): marginal непрерывен (инкремент через границу двумя trace-частями), switch — скачок + ретро-компонент (дооблажение прежней базы периода в момент пересечения; «со следующего месяца» — контент, не движок), split-base per-party против «котла»; граничные нормы: `[from,to)`, `brackets.first.fromMinor == 0` (Δ7 — тотальность `_evalSwitch`), `minMinor` reject в marginal/split-base, область `y ≥ 0 ∧ y+a ≥ 0`. §3 — состав `TraceStep`, закрытый словарь `stepKind`, закрытые форматы `note`, полный порядок эмиссии `seq`, правило `traceHash` (только шаги, полный набор ключей с null, CanonicalJson P8.2) и закрытый состав `factsSnapshot` с канонической записью Decimal (Δ8). §4 — Rounding Contract по областям: `minorPerMajor` из facts (Δ3 — `unit=major` был невычислим), пример perLine vs perDocument на одном наборе строк, `applyCumulative` самостабилизирующийся (Δ6, БЕЗ проверки синхронности пары) + **формальное доказательство `Σ emitted == apply(Σ raw)` восстановлением инварианта после каждой эмиссии, включая ретро-вставки** (§4.4). §5 — накопители: единый чистый fold по журналу для ВСЕХ метрик включая `*.emitted_ytd`, идемпотентность по журнальной позиции, `rebuild == инкремент` бит-в-бит, ретро-вставка → freshness-гейт + догон cum-пары + ретро-нейтральность документов. §6 — инварианты TX-1..TX-8. §7 — тест-матрица N1–N12 формально, «для всех» — 19 (на `8563ef6`, `grep -c "для всех" research/31-P6-tax-deep.md`), генераторы kiri_check. §8 — ловушки Т-1..Т-16 с механизмом отлова — 16 (на `8563ef6`, `grep -c '^| Т-'`). §10 — дельты Δ1–Δ10 конечным списком — 10 (на `8563ef6`, `grep -c '^| Δ[0-9]'`). Items P6.2/P6.3: research-файл ПЕРВЫМ в Required Reads обоих (нумерация 1–5), Code Guidance несёт Δ-ссылки и property-минимум (N1–N6/N10–N12 у P6.2; N7–N9 + мутационный Т-15 у P6.3); ссылок на файл в P6.md — 4 (на `8563ef6`, `grep -c 31-P6-tax-deep phases/P6.md`). Резолвер P6.1 НЕ доводился: дефектов резолвера не выявлено, стыки Δ2–Δ4 закрыты на стороне facts/rounding без правок P6.1 (граница item'а соблюдена). `open-questions.md` не тронут (новых OQ нет). Validation item'а: все 4 проверки passed (граничные примеры трёх шкал — §2.2–2.4; правило хэширования — §3.3; формальные свойства округления/накопителей — §4.4/§7; реальных ставок нет — `grep -rnE "[0-9]+(\.|,)[0-9]+ ?%"` пуст; ссылки P6.2/P6.3 — 4; plan-lint — см. Lint отчёта). Оба вызова `task_contract.build/evaluate` (pre-mutation п.2, pre-final п.7) — `actual_route=frontier/high (fable, self-attested)`:
write-site: pre_mutation: allow · pre_final: allow.

## 1024

стыки Δ3/Δ4 у потребителей (сборщики фактов продуктов обязаны поставлять `minorPerMajor` и составные ключи накопителей) — проверить при reconcile контрактов фаз в P8.6 (research §11); правок items сейчас не требуется.

## 1025

—

## 1026

no

## 1027

🟢 Done

## 1028

Прогон 3/3: сверить контракты фаз (Потребляет/Производит/Границы) P1→P7 между собой после доводки, свести §3 Routing к per-item по всем детализированным фазам, проверить держателей OQ-2..OQ-5, собрать `roadmap.md` (порядок исполнения, батчи, гейты владельца, launch-блоки) и обновить Design Passes до 3/3. RAG:— (repo-grounded: plan-protocol §8 — roadmap; §5 — reconcile при детализации)

## 1029

Доводка меняет контракты стыков (что именно фаза отдаёт следующей); без сведения расхождения обнаружатся во время exec, когда цена правки максимальна. `roadmap.md` — то, что позволяет владельцу запускать items по порядку, не перечитывая план целиком. RAG:— (repo-grounded: plan-protocol §8)

## 1030

reconcile контрактов всех фаз; per-item Routing; проверка, что каждый открытый вопрос имеет держателя-item; `roadmap.md` по канону (`Item | Batch | Запуск | Model/Thinking | Гейт владельца | Примечание`); Design Passes 3/3; финальный `plan-lint`.

## 1031

детализация P7 по items (делается при подходе каждой итерации); реопен закрытых решений; exec.

## 1032

результаты P8.1–P8.5; `plan.md` (§3, §4, §5); `phases/P1.md`–`P7.md`; `open-questions.md`; plan-protocol §8 (структура roadmap).

## 1033

`roadmap.md` · `plan.md` (§0 Meta, §3 Routing, §6 Update Log) · `handoff.md` · `phases/*.md` (правки контрактов при расхождении)

## 1034

1) `plans/ERP-IMPL/plan.md` 2) `plans/ERP-IMPL/phases/P4.md`, `P5.md`, `P6.md`, `P7.md` 3) `plans/ERP-IMPL/open-questions.md`

## 1035

roadmap не переопределяет Routing — только группирует запуски; для solo-items обязательно обоснование «почему не батчится»; расхождение контрактов фаз оформляется новым D# («supersedes», если меняет прежнее решение), а не молчаливой правкой.

## 1036

Порядок: (1) сверка контрактов попарно по цепочке P4→P5→P6→P7 → (2) правки + D# при расхождении → (3) per-item Routing → (4) держатели OQ → (5) roadmap → (6) Update Log и handoff. Батчить только однородные по риску items; несущее (деньги/права/налоги) в батчи не сводить. Анти-самообман: item НЕ `🟢`, пока roadmap не покрывает ВСЕ items детализированных фаз и пока `plan-lint` не зелен.

## 1037

`roadmap.md` существует и содержит строки для всех items P1–P6 (P7 — по фазам-заголовкам); `plan-lint` → 0 ошибок; Design Passes в Meta = `3/3`; handoff указывает следующим шагом `audit-design`.

## 1038

сведённые контракты фаз, per-item Routing, `roadmap.md`, обновлённые Meta и handoff.

## 1039

Reconcile попарно P4→P5→P6→P7 (item-коммит `6ce20c7`) — три недоназванных стыка контракт-блоков закрыты D19: (а) P4 Производит + `CanonicalJson`/`sha256Hex` — база trace-hash потребителей (Δ5 research/24, Δ8 research/31), зеркально в Потребляет P5; (б) P5 Производит + каркас watermark/rebuild и настройки (P5.4), зеркально в Потребляет P6 (вход `payer_state` P6.3); (в) стыки Δ3/Δ4 P8.5 (research/31 §11) закрыты контрактом фактов: граница в Производит P6 + обязанность сборщиков фактов в Потребляет P7 + указатели в Inputs P7.1/P7.4/P7.6 (в т.ч. как вход делегата 2026.07.27-AIFINA). Расхождений, требующих supersede закрытых решений, не найдено — D19 аддитивен. Per-item Routing: §3 покрывает все 62 items (диапазоны однородны по риску/маршруту, per-item там, где однородности нет — P5, P6, P8); правок маршрутов не потребовалось; добавлены Batch-ids B1 (P1.1–P1.8), W1 (P2.1, P2.4–P2.9, P2.21–P2.22), B2 (P2.14–P2.15), B3 (P3.1–P3.3) — carrier группировки для roadmap (D19г). Держатели OQ: OQ-2→P1.10 ✓, OQ-3→P7.6/M3.9 ✓, OQ-4→владелец (кандидат P7.3, не блокирует) ✓, OQ-5 — держатель ПРОТУХ («вердикт при детализации P5.2» — детализация прогона 2 прошла без вердикта) → перенесён на exec P5.2 (D19д, правка open-questions.md). `roadmap.md` создан: 48 строк items P1–P6 (на `6ce20c7`, `awk '/Карта исполнения/,/Готовые/' roadmap.md | grep -c '^| P[1-6]\.'`; по фазам 10/22/3/3/6/4) + строка P7.1–P7.8 по фазам-заголовкам; Примечание заполнено у всех solo-строк — 0 пустых (на `6ce20c7`, awk-фильтр solo с пустым 7-м полем); 4 launch-block'а групп (B1/W1/B2/B3) + типовой solo manual; пред-гейты волны (audit-design, D-запись D12, переезд SSOT D13, авторинг W1-скрипта) и сводная таблица гейтов владельца. Meta: Design Passes → 3/3, счётчик items исправлен 59→62 (D15 ренумерация P5 3→6 не была отражена). Наблюдение (не правилось): Phase Context P2 прозой относит SP-14/15 к sonnet/medium — §3 (D18) даёт implementation/high; SSOT маршрута = §3, проза прогона 1 не контракт-блок. Validation item'а: все 4 проверки passed (roadmap покрывает 48/48 items P1–P6 + P7 фазой; plan-lint — см. Lint отчёта; Design Passes = 3/3 — grep 1 вхождение; handoff → audit-design — см. перезапись). Session: fable/high (== §3 frontier/high, точное совпадение). Оба вызова `task_contract.build/evaluate` (pre-mutation п.2, pre-final п.7) — `actual_route=frontier/high (fable, self-attested)`:
write-site: pre_mutation: allow · pre_final: allow.

## 1040

—

## 1041

правки вне секций, перечисленных в Files item'а: `plan.md §5` (запись D19) и `open-questions.md` (перенос держателя OQ-5) — предписаны Implementation Rules item'а («расхождение контрактов = новый D#») и Scope Included («проверка держателя»); пути внутри `plans/ERP-IMPL/**` (carve-out §6), material-отклонения нет. Phase Handoff P8 заполнен этим item'ом (последний item фазы; отдельный `plan-close P8` маршрутом не предусмотрен — Next = audit-design) — process-примечание. Bookkeeping-коммит `d8e2cb8` захватил посторонний ЗАСТЕЙДЖЕННЫЙ до сессии дифф (2 файла `CoreX/plans/COREX-CORE/` — findings/research P2.24): `git add` шёл по явным путям ERP-IMPL, но файлы уже сидели в индексе — изъяты чинящим коммитом (`git rm --cached`, контент на диске не тронут, возвращены в staged-состояние владельцу); process-отклонение, названо явно.

## 1042

no

## 1043

Home=brain — программный план: репо `axioma_erp_sdk` не существует, создаёт item P1.1; deliverables span SDK-репо + publisher-контур. При exec-старте IT-2 SSOT переезжает в репо (`brain sync`, plan-protocol §12)

## 1044

На старте репо нет → исполняемая копия здесь; далее «код там, где deliverables»

## 1045

Дизайн-программа `05-Projects/03-Packages/AxiomaErpSdk/plans/erp/` заморожена: D1–D89 + ADR-001..096 + I1–I12/INV-* неприкосновенны. Конфликт → `open-questions.md` (Decision pending) + эскалация; новое решение = новый D# «supersedes», старый не редактируется

## 1046

GATE-2 GREEN + RV-1..RV-9 закрыты; переоткрытие дизайна на этапе кода = регресс (plan-protocol §3)

## 1047

Constitution/reuse-gate удовлетворён дизайн-программой — этот план стек НЕ пересматривает. Reuse-вердикты уже в каноне: Material3+Syncfusion-за-адаптером (D41/RV-6), `axioma_authz` pure-Dart vs сетевые OpenFGA/SpiceDB (D42), Drift-owner-схемы (D31), Serverpod-за-адаптером (D3), ObservabilitySink vs жёсткий OTel (D77)

## 1048

plan-protocol constitution-гейт: axioma-doctrine→ecosystem-reuse-gate уже прогнаны фазами 02–13 + GATE-2. RAG:✅ каждый вердикт нёс Perplexity LIVE в своей фазе

## 1049

Phase→IT маппинг: P1=IT-0, P2=IT-1, P3=ранние design-контракты (§12.2), P4=IT-2, P5=IT-3, P6=IT-4, P7=IT-5..IT-12. P3 — параллельный design-трек (документы-контракты, не код), исполним после P1, не блокирует P4–P7

## 1050

Скоуп сессии (владелец): P1/P2 детально, P3+ скелеты + 3 явных design-item'а на дыры

## 1051

Routing per-risk среза (§3): несущие (temporal/PDP/tax/Money/freeze) — opus/high impl + opus/xhigh review; scaffold/механика — sonnet/medium; docs/status — haiku/low

## 1052

Директива владельца; отклонение от SSOT exec=sonnet зафиксировано в §3

## 1053

5 готовых briefs `05-Projects/03-Packages/AxiomaErpSdk/plans/erp/briefs/*` вшиты как Required Reads соответствующих items: SP-10-temporal→P2.10, SP-12-13-PDP→P2.12/P2.13, epic-T-golden-tax→P6, M2-1-sync→P7(IT-8), M2-3-fiscal-54fz→P7(IT-8)

## 1054

Briefs самодостаточны (implementation-brief, ready-for-impl) — не переписывать, ссылаться

## 1055

Perf-baseline UV-10 (SP-17, P2.17) — не one-off: методика «журнал 100k» P95 фиксируется как **повторяемый harness** (скрипт-генератор датасета + прогон-раннер в репо `tools/perf/` или `spikes/sp17_semantic_perf/`) + volume-model одностраничником в mini-report

## 1056

Владелец: нагрузочное тестирование БД повторяемо; downstream (SP-14/эпик UI/cloud-ускоритель) переиспользует

## 1057

ACTIVE перехвачен у FLEX-2 (paused 2026-07-12). FLEX-2 остановлен владельцем в безопасной точке (P2 закрыта), ERP-IMPL становится Active

## 1058

Fable-окно: корневая очередь ставит ERP-IMPL в исполнение; перехват не молчаливый (Paused By в FLEX-2)

## 1059

Stack Lockfile (00 §6) сверен RAG на дату bootstrap (`findings/P1-stack-lockfile-rag.md`, perplexity-web LIVE): в основном актуален (Flutter 3.44 / drift 1.3.x / melos 7.x подтверждены), но **🔴 mcp_dart 2.2.0 (Lockfile) ↔ 0.6.1 (RAG stable)** — несущее расхождение → OQ-1, разрешается P1.2 сверкой `dart pub info` (не из памяти). riverpod→3.3.2, drift→2.34.1 — minor-дельты к пиннингу. RAG:✅ 2026-07-12

## 1060

Lockfile датирован ~5 недель назад; версии дрейфуют, P1.2 пиннит их — верификация load-bearing (verify-claims: library/stack currency)

## 1061

**OQ-1 закрыт: канон 00 §6 был прав** — `mcp_dart` пиннить `^2.2.2` (pub.dev детерминированно, adversarial ✅); «0.6.1» из раннего RAG = путаница с официальным-но-экспериментальным `dart_mcp` 0.5.2 (labs.dart.dev) — не пиннить, радар миграции. 🔴 с D9 снят; `P1-stack-lockfile-rag.md` помечен устаревшим, канон версий = `findings/RAG-P1-stack-melos.md`. RAG:✅ 2026-07-12 wf_807a2df5. **Consequences:** supersedes вердикт D9 по `mcp_dart` — платим тем, что `P1-stack-lockfile-rag.md` перестаёт быть источником версий целиком (не только по одной строке) и остаётся в `findings/` лишь как история; любая ссылка на него как на канон пинов = дефект (проверено: `findings/INDEX.md` помечает его «версии отсюда НЕ брать»). Дельта 2.2.0→2.2.2 patch — P1.2 пиннит `^2.2.2`

## 1062

Детерминированный источник (pub.dev API) бьёт perplexity-синтез; ранний вердикт держался на PPLX-стейле

## 1063

RAG-жатва Perplexity-окна выполнена (wf_807a2df5: 32 агента, 2.3M ткн, 27 мин; 10 кластеров + adversarial verify во всех + 11 блюпринтов + INDEX). Несущие вердикты: **UV-1 Syncfusion Community License — solo-dev ПРОХОДИТ** (официальные критерии дословно); **PBT = kiri_check 1.3.1** (glados заморожен 2 года); **Ed25519 = cryptography_plus 3.0.0** (форк, оригинал с паузами); **PG18 WITHOUT OVERLAPS confirmed**; **⛔ P1.6-гейт: custom_lint 0.8.1 (analyzer ^8) × drift_dev 2.34.3 (analyzer ^13) НЕ резолвятся вместе** → native analyzer plugins (Dart ≥3.10, `analysis_server_plugin` 0.3.19) как основной путь, ГЕЙТ-0 резолв-проба в `BP-P1-lints.md`; **SQLCipher-путь канона устарел → OQ-3** (sqlite3mc build hooks, держатель P7.6/M3.9). Все findings → `findings/INDEX.md`. RAG:✅ 2026-07-12

## 1064

Окно Perplexity истекало; завтра исполнители работают по выжимкам без живого веб-поиска

## 1065

ERP-IMPL — фоновая полоса, design-only; exec-старт кодовой волны — только по явной D-записи владельца (WIP-limit программы, D2 оркестра 2026.07.17-AXIOMA-ORCHESTRA). Протухший Paused By (2026.07.15-PLANS-HOMES, закрыт) снят. RAG:— (repo-grounded: plans/2026.07.17-AXIOMA-ORCHESTRA/plan.md §5 D2). **Consequences:** снятие `Paused By` отменяет прежнее состояние «план на паузе по вине конкретного плана» — платим тем, что причина остановки больше не именована паузодателем, и единственный носитель запрета на exec теперь эта D-запись; если её не прочитать, план выглядит готовым к запуску (митигация — пред-гейт 2 `roadmap.md` + строка Open risks handoff)

## 1066

Протухшая пауза лгала о состоянии программы; без явной WIP-записи исполнитель ERP из холодной сессии не увидит ограничения полосы

## 1067

**Репо волны = существующий `~/projects/packages/erp-sdk`** (`github.com/axiomasoft/erp-sdk`, приватный), а НЕ создаваемый с нуля `axioma_erp_sdk` (уточняет D1: предпосылка «репо не существует» отпала). Репо уже держит `docs/` + `plans/` в двустороннем синке с vault (`brain sync`, frontmatter `repo:`). Следствия: P1.1 сводится к каркасу монорепо ВНУТРИ существующего репо (`git init` не нужен, remote есть); имя Dart-workspace остаётся `axioma_erp_sdk` (ADR-002 — имя пакета ≠ имя репо); Home=brain сохраняется до exec-старта (D12 — полоса design-only). RAG:— (repo-grounded: `git -C ~/projects/packages/erp-sdk remote -v`; `.projects.json`; `brain status`). **Consequences:** уточняет D1 — платим тем, что все формулировки «создать репо / `git init`» становятся ЛОЖНЫМИ и обязаны быть догнаны в каждом носителе; догнано в Meta `Repository`, §1 Context, P1.1 (Intent/Scope/Files/Rules), `BP-P1-repo-skeleton.md`; **пропущенные при D13 `phases/P1.md` Phase Context и строка Phase Status P1.1 исправлены `finish` 2026-07-27 (D22)**. Второй расход: репо уже несёт `docs/`+`plans/` под `brain sync` — P1.1 обязан их не трогать, иначе синк ломается

## 1068

Репо создано владельцем 2026-07-27 и подключено к синку; создавать второе монорепо = раздвоение дома кода и потеря уже синканого канона `docs/`

## 1069

**`docs/03_Dev/modules/*.md` не являются источником для кодовой волны** — только `plans/erp` (D2). Модуль-доки vault'а (2026-06-11, эпоха v1) материально расходятся с каноном v3: сервис-локатор вместо Riverpod, `StreamController.broadcast` вместо реестра подписок, инвертированное ребро events→core, `Money` с `formatted()`/дефолтным half-even. Items P4.1–P4.3 несут явную строку «НЕ источник» с перечнем расхождений; судьба самих доков — OQ-4 (владелец). RAG:— (repo-grounded: `docs/03_Dev/modules/{axioma_utils,axioma_events,axioma_core}.md` vs `plans/erp/02 §2.4.1–2.4.3, §7.4`)

## 1070

Скелеты P4–P7 держали эти доки в Required Reads: исполнитель реализовал бы v1-архитектуру и прошёл собственные тесты — «зелёный, но не тот продукт»

## 1071

**Ренумерация P5: 3 items → 6** (P5.1 plugins · P5.2 data-ядро · P5.3 temporal · P5.4 ext+settings+проекции · P5.5 authz · P5.6 reporting). Исходный P5.2 «эпик D» покрывал D1–D10 целиком (композитная БД + диалект-слой + схемы + миграции + temporal + ext + reporting + settings + проекции) — не исполним одной сессией и не ревьюируем как единый дифф; ренумерация безопасна (фаза 0/3, ни один item не исполнен). `etl/mode_migration` (M3.10) и `api_schema` (Этап 3) вынесены из P5 в P7. RAG:— (repo-grounded: `02 §2.4.5` — состав пакета; Status Board P5 = 0/3 на момент решения). **Alternatives:** (а) оставить один item и дробить его на подзадачи внутри exec-сессии — отвергнуто: коммит-гейт §6 требует диффа по путям `Files` item'а, дробление внутри сессии его не восстанавливает; (б) вынести temporal и authz в отдельную фазу P5′ — отвергнуто: фазы закрываются последовательно, лишняя фаза удлиняет критпуть без выигрыша в ревью. **Consequences:** старые id P5.1–P5.3 больше не означают то, что означали, — платим тем, что КАЖДАЯ ссылка на «P5.2 эпик D» вне этого плана протухла и обязана быть догнана; догнано в §3 Routing (6 строк), Status Board (0/6), контракт-блоках P5/P6/P7, `roadmap.md`, `open-questions.md` OQ-5 (держатель = новый P5.2). Счётчик items плана 59→62

## 1072

Item, который нельзя закрыть одним диффом с зелёным `validate.sh`, ломает коммит-гейт §6 и делает review бесполезным

## 1073

**Продуктовая часть Этапа 3 (AiFina) делегирована отдельному плану** `05-Projects/01-Products/AiFina/plans/2026.07.27-AIFINA` (репо `~/projects/aifina`). В ERP-IMPL P7.6 остаётся: карта вех M3.1–M3.12 как вход делегата, SDK-держатели M3.7 (`axioma_regcontent`) и M3.10 (mode-migration ETL) и гейт «ядро готово к Этапу 3». Связь оформляется как cross-plan gate (plan-protocol §11): делегат читает Status Board ERP-IMPL, донор о нём не знает и не редактируется. RAG:— (repo-grounded: `00 §9` строки M3.1–M3.12; plan-protocol §11)

## 1074

Вехи M3.3–M3.6/M3.8/M3.9/M3.11/M3.12 дают дифф в репозитории продукта, а коммит-гейт §6 требует диффа по путям `Files` item'а: закрыть их из SDK-плана физически невозможно

## 1075

**Заведена фаза P8 «дизайн-доводка + RAG-пересверка», исполняется ПЕРВОЙ (до exec).** Причины: (а) прогон 2 детализировал P4–P6 транскрипцией блюпринтов одной сессией, тогда как договорённость владельца — несущие срезы (деньги, темпоральность, права, налоги) доводит фронтир отдельным проходом; (б) вся внешняя фактура волны верифицирована 2026-07-12 и к exec устареет — пересверка вынесена в P8.1 отдельным item'ом, а не «по ходу». P8 — design-трек (аналог P3): не на критпути кода, но гейт первого `plan-exec`. RAG:— (repo-grounded: `findings/INDEX.md` — даты верификации; §3 Routing)

## 1076

Несущее, доведённое не тем классом модели, и пины 15-дневной давности — два тихих источника переделки ядра; оба закрываются до первой строки кода

## 1077

**§3 Routing мигрирован к канонической схеме** (колонки `Batch` · `Items` · `Model class/effort` · `Exec` · `Review` · `Почему`; `Items` — только id/диапазон, маршрут — ровно `<класс>/<effort>` без разметки). Старая форма (`Model/effort И/ИЛИ Tool`, всё в одной ячейке с `**жирным**` и прозой) не парсилась `task_contract.build` → падал pre-mutation-гейт КАЖДОГО item'а плана (обнаружено при первом `plan-run ERP-IMPL P8.1`). Заодно прописаны per-item ставки для P2 (раньше — прозой по списку SP-номеров) и P7 (frontier/high до детализации). Сквозные правила инструментов (RAG-гейт, docs-sync) вынесены из таблицы в текст под ней — они не маршрут item'а. Проверено: `task_contract.build/evaluate` даёт `allow` для P1.1/P2.10/P4.1/P5.3/P8.1/P8.2 и `block:ROUTE_UNDERSHOOT` при попытке исполнить P8.2 недобором класса или effort. RAG:— (repo-grounded: `packages/task/lib/task/task_contract.py` `_ROUTING_HEADER_CANDIDATES`, `_find_routing_row`, `_ROUTING_RANGE_RE`)

## 1078

Плановая таблица, которую не читает компилятор контракта, оставляет весь план без машинного routing-гейта: недобор модели на несущем срезе прошёл бы молча

## 1079

**Reconcile контрактов фаз (P8.6, прогон 3/3):** (а) P4 экспортирует `CanonicalJson`/`sha256Hex` как нормативную базу trace-hash потребителей (PDP Δ5 research/24 → P5.5; tax Δ8 research/31 → P6.2); (б) P5 производит каркас watermark/rebuild + настройки (P5.4) — вход накопителей P6.3 и rollup'ов P5.6; (в) **контракт фактов налогового ядра**: сборщики фактов потребителей `axioma_tax` (finance P7.1, fiscal P7.4, продукты P7.6/2026.07.27-AIFINA) обязаны поставлять `minorPerMajor` (Δ3) и составные ключи накопителей (Δ4) — research/31 §11; (г) §3 Routing получил Batch-ids B1/W1/B2/B3 (группировка запусков, carrier для roadmap.md); (д) держатель OQ-5 перенесён на exec P5.2 (детализация P5.2 прошла без вердикта — держатель протух). RAG:— (repo-grounded: phases/P4.md–P7.md контракт-блоки; research/31-P6-tax-deep.md §11; open-questions.md OQ-5). **Consequences:** подпункт (д) отменяет прежнего держателя OQ-5 (детализация P5.2) — платим тем, что вердикт по `Pagination`/`Validators` теперь выносится ПОЗЖЕ, уже на exec, и обязан быть вынесен ДО первого list-метода репозитория, иначе двойная реализация в двух пакетах наступит раньше решения; обязанность доведена до тела item'а P5.2 `finish`'ем (D24). Подпункт (в) наложил обязанность на план в ДРУГОМ корне `plans/` — расход закрыт `## 7. Contracts` + уведомлением делегата (D23)

## 1080

Стыки, названные только в research-файлах, теряются к детализации P7/продуктов; несогласованный контракт фактов = `MissingAccumulatorError`/неверный minor-масштаб у каждого потребителя в проде

## 1081

**Слой 0 заведён реконструкцией, а не дословным входом** (`brief/00-brief.md` + `01-refinements.md`, провенанс построчный). Исходные сообщения владельца сессий 2026-07-12/15/17/27 недоступны; в бриф попали ТОЛЬКО тезисы с прямой атрибуцией владельцу в носителях (D4/D5/D7/D8/D12/D13/D17, Update Log, handoff). Трассировка «мысль → носитель» — `research/00-user-intent.md` (17 строк, дыр нет). Три невосстановимых пробела названы явно (`brief/00-brief.md §5`) и разведены: дословная формулировка — принята как невосстановимая; приоритет «скорость vs полнота» → OQ-6; аппетит к риску по ГЕЙТ-0 → OQ-7. RAG:— (repo-grounded: `plan.md §5 D4/D5/D7/D8/D12/D13/D17`; `## 6. Update Log`; git-история каталога плана)

## 1082

Без слоя 0 пункт 1 design-ревью («каждая мысль брифа покрыта») физически неисполним, а скоуп-дрейф не детектируем; реконструкция с честным провенансом восстанавливает проверяемость, не выдумывая вход

## 1083

**⛔ ГЕЙТ-0 получает владельца исхода: P1.6 выведен из батча B1** — маршрут `frontier/high · manual · full` (у item'а ОТКРЫТОЕ design-решение — §9 Tier policy). Item обязан вынести вердикт по ТРЁМ исходам: (1) `custom_lint` резолвится → классический путь; (2) native `analysis_server_plugin` → адаптация правил; (3) **оба пути провалились** → item закрывается `🔴 Blocked` + эскалация D# владельцу, НЕ `🟠` «идём дальше». Добавлен guard-тест исполнимости: негативная фикстура ОБЯЗАНА дать диагностик, её зелёный прогон = провал CI-джобы (митигация M-1/M-2 `research/01-premortem.md`). RAG:— (repo-grounded: `findings/RAG-P8-stack-recheck.md §ГЕЙТ-0` — конфликт переподтверждён 2026-07-27; `phases/P4.md`–`P6.md` — 5 условных Validation «при закрытом P1.6»)

## 1084

Пять Validation в P4–P6 условны по P1.6; закрытие его `🟠` тихо вычёркивает машинные запреты `double`-денег, raw SQL, autoincrement и UPDATE-на-темпоральных на ВСЕЙ волне при формально зелёных фазах

## 1085

**Два пред-условия exec-старта повешены на item, а не только на пред-гейты roadmap:** (а) переезд SSOT плана в `erp-sdk/plans/ERP-IMPL/` (D13/Meta Home) — шаг 0 item'а P4.1 (первый код IT-2); (б) **гейт свежести фактуры**: если между датой последней RAG-пересверки (P8.1, 2026-07-27) и фактическим exec-стартом прошло > 30 дней — пересверка повторяется ДО P1.2, иначе пины считаются непроверенными (`[UNVERIFIED]`). Заодно догнаны формулировки D13 в `phases/P1.md` (Phase Context + строка Phase Status P1.1: «создаёт с нуля»/«git init» → каркас в существующем репо). RAG:— (repo-grounded: `roadmap.md` пред-гейты 3–4; `plan.md` Meta `Home`; `findings/RAG-P8-stack-recheck.md` дата верификации)

## 1086

Пред-гейт, адресованный владельцу, исполнитель из холодной сессии не выполнит; D12 не фиксирует дату exec-старта, поэтому «свежая» пересверка может оказаться полугодовой

## 1087

**Заведена `## 7. Contracts`; контракт фактов налогового ядра (Δ3/Δ4) доведён до делегата** `2026.07.27-AIFINA`. **Исполнено (проверяемо сейчас):** строка `Consumed` в `## 7. Contracts` делегата (`2026.07.27-AIFINA/plan.md:138`) + строка в его Update Log. **Отложено (обязательство на будущее, исполнителя ещё не существует):** внесение `research/31-P6-tax-deep.md §11` в Required Reads item'а сбора фактов делегата — веха M3.8 вне скоупа его MVP v1.0, item появится его прогоном 2/3; сама строка `Consumed` несёт эту обязанность текстом. Донор ссылается на потребителей человекочитаемой колонкой. Граница названа честно: делегат — в ДРУГОМ корне `plans/`, `plan-lint` эту связь не сверяет (§11), поэтому дублирующий носитель — строка Open risks handoff'а донора. RAG:— (repo-grounded: `plan-protocol` §11 «Cross-plan notification»; `research/31-P6-tax-deep.md §11`; `2026.07.27-AIFINA/plan.md`). **Consequences:** правка чужого плана-делегата — отступление от «донор о потребителе не знает» (§11 cross-plan gate), допущенное сознательно: §11 запрещает ПОТРЕБИТЕЛЮ править донора, обратный вектор уведомления каноном предписан. Платим тем, что делегат получает строку, которую его собственный дизайн-прогон обязан подхватить; если он её перепишет — обязательство снова повиснет

## 1088

Обязанность, живущая только в скелет-item'е P7.6 нераскрытой фазы, до делегата не доходит: у него `Design Passes 1/3` и интерфейсы сбора фактов замораживаются ближайшими прогонами

## 1089

**OQ-5 (`Pagination`/`Validators`) вписан в тело item'а P5.2** — Implementation Rules (вердикт D# фиксируется ДО первого list-метода), Deliverables (запись вердикта) и Required Reads (`open-questions.md`). До вердикта ни один item их не реализует. RAG:— (repo-grounded: `open-questions.md` OQ-5; `phases/P5.md` item P5.2)

## 1090

Исполнитель читает ТЗ item'а, а не `open-questions.md` (§2 Execution Rules: «входы читать полностью, остальное — нет»); обязанность без адресата = заметка самому себе (§11)

## 1091

**P7 остаётся скелет-индексом легально: `Exec = plan-design`** в §3 Routing (вместо `manual`). Значение enum'а означает «item не исполняется: СТОП, ре-дизайн» — ровно то, что декларируют контракт-блок P7 («каждый item — ЗАГОЛОВОК будущей фазы») и `roadmap.md`. Детализация P7.1–P7.8 остаётся отложенной до подхода итераций IT-5..IT-12 (contract-first, `plan-protocol` §5): это НЕ недобор дизайн-бюджета, а сознательный just-in-time — вехи Этапов 2–4 зависят от вердиктов P2 и фактов P4–P6, которых ещё нет. RAG:— (repo-grounded: `plan-protocol` §9 enum `Exec`; §5 contract-first; `phases/P7.md` контракт-блок). **Consequences:** supersedes маршрут P7 из D18 (`manual`) — платим тем, что попытка `plan-run ERP-IMPL P7.x` теперь блокируется машиной, и любой заход в Этапы 2–4 обязан начинаться с `plan-design`, даже когда «и так понятно»; взамен закрывается сценарий «исполнить IT-5 по заголовку item'а»

## 1092

`manual` в enum'е означает «исполнять голым промптом»: routing-гейт давал `allow` на item с пустым Code Guidance, а §3 читает машина, тогда как правильное значение стояло только в `roadmap.md`

## 1093

**Самовыданное послабление DoR P2 отменено: ручное item-by-item исполнение группы W1 НЕ легально.** Пункт DoR фазы P2 гласил «до авторинга workflow допустим ручной item-by-item» — прямо противоположное канону (`plan-protocol` §7: «фаза ОБЯЗАНА завести workflow-скрипт, item-by-item НЕ легален, если сработал ЛЮБОЙ из двух сигналов»), при том что фаза сама признавала срабатывание сигнала. Проверка признака подтверждена построчно: W1 = P2.1, P2.5–P2.9, P2.21, P2.22 (8 items) — Inputs ни одного не ссылается на Deliverables другого item'а фазы, у каждого есть команды Validation. Скрипт `workflows/wf-erp-impl-spikes.js` авторится отдельным заходом `task:make-workflow` (frontier/high) ПЕРЕД запуском W1; до этого пункт DoR P2 остаётся `[ ]` честно, и группа W1 к исполнению не допускается. Solo-items фазы (P2.2–P2.4, P2.10–P2.20) под `manual` этим не затронуты. RAG:— (repo-grounded: `plan-protocol` §7 «Критерий „фаза обязана заявить оркестрацию“»; `phases/P2.md` Inputs/Validation items W1). **Consequences:** отменяет разрешающую строку прежнего DoR — платим тем, что P2 больше нельзя начать «просто по одному спайку за сессию»: восемь спайков W1 ждут авторинга скрипта, и пред-гейт 4 `roadmap.md` становится жёстким. Взамен закрывается сценарий «8 ручных сессий с разошедшимися вердиктами SP-6/SP-7/SP-27», которые суть входы P4.1–P4.3

## 1094

Критерий N≥3 независимых items существует ровно затем, чтобы такие группы не гонялись руками; фаза, выдающая себе исключение из гейта, обесценивает гейт для всего флота

## 1095

**Второй короткий свип `finish` — закрытие 8 Minor + 3 Nit аудита захода 2 (бухгалтерия плана, не содержание ТЗ).** Правки: (A1) «Почему» батча B1b в §3 переписано под фактический состав P1.7/P1.8 (pre-commit/SemVer/version lanes + PR-правила) вместо скопированной строки B1a; (A2) `Consequences` D26 приведены к телу той же записи — восемь спайков W1, а не девять; (A3) «D20–D25» → «D20–D26» в Meta, `brief/01-refinements.md`, `research/00-user-intent.md`; (A4) `roadmap.md` заявляет фактическое покрытие — 56 неисполненных items (48 строк P1–P6 + диапазон P7.1–P7.8), P8 исключена намеренно, 56+6=62; (A5) шаг 0 P4.1 (переезд SSOT, D22) внесён в `Scope Included`/`Files` и получил прогоняемую Validation по образцу `test -f` из P3.2; (A6) Phase Context P2 приведён к §3 — добавлен SP-4, снят несуществующий `SP-21`, SP-14/15 = `implementation/high`, перечень объявлен навигационной сводкой при SSOT = §3; (A7) формулировка D23 разведена на исполненное (строка `Consumed` делегата) и отложенное (Required Reads item'а M3.8, которого ещё нет), `open-questions.md` убран из списка дублирующих носителей; (A8) launch-block B2 — `plan-run ERP-IMPL P2.14 P2.15` (пробел, по `commands/plan-run.md`); (n1) пред-гейт 3 roadmap переписан условной формой. **Формулировки D23 и D26 исправлены in-place** — это не пересмотр решений, а устранение фактически ложных утверждений внутри них (сами вердикты не менялись); ретро-строки Update Log оставлены как есть (append-only). RAG:— (repo-grounded: `plan.md` блок `## Audit design — 2026-07-27 (заход 2)`, находки A1–A8/n1–n3)

## 1096

Счётные и скопированные утверждения не заставляют исполнителя сделать не то сегодня, но именно они переживают ре-дизайны: следующий заход, ревизующий тиры по «Почему» или состав W1 по `Consequences`, унаследует ложное основание

## 1097

**Exec-старт кодовой волны авторизован владельцем** — гейт D12 (WIP-limit `2026.07.17-AXIOMA-ORCHESTRA`) снят для ERP-IMPL. Первая команда исполнения — серия B1a (`/task:plan-exec ERP-IMPL P1.1 P1.2 P1.3 P1.4 P1.5`), запрошена владельцем напрямую. Пред-гейт 1 (`plan-audit design`) уже пройден (D20–D27, `ATTENTION` закрыт); пред-гейт 3 (свежесть фактуры, D22) — пины от 2026-07-27, разрыв < 30 дней, повторная RAG-пересверка не требуется. RAG:— (repo-grounded: решение владельца, не внешний факт)

## 1098

Явное разрешение владельца в чате не снимает гейт D12 (см. `roadmap.md` пред-гейт 2) без записи; эта запись — носитель

## 1099

**Переезд SSOT плана в репо перенесён вперёд: с шага 0 item'а P4.1 на новый item P1.0** — `supersedes` ТАЙМИНГ D22(а) (само решение «SSOT переезжает в `erp-sdk/plans/ERP-IMPL/`» из D13/D22 не пересматривается, меняется только момент). Основание: `plan-protocol` §12 предписывает переезд **при exec-старте**, а exec-старт авторизован D28 (2026-07-28); D22(а) выбрал триггером IT-2 (первый код модулей), из-за чего план начал писать код в `erp-sdk`, держа источник истины в Brain. Прямое следствие рассинхрона — write-site-конфликт P1.1: пока дом плана — Brain, никакая проверка дерева `erp-sdk` не может быть честно «публичной», и `pre_final` структурно даёт `block:ACCEPTANCE_NOT_PUBLIC` (разбор — `research/32-P1-writesite-conflict.md §5`). После переезда Validation P1.1/P4.1 становится репо-относительной и гейт закрывается штатно, без правки чужого канона и без «мягких пунктов Validation» (`plan-protocol` §6). Отвергнуты (с причинами — `research/32 §9`): сужение D76-гейта, per-plan исключение, переписывание Validation без переезда, закрытие `🟠` поверх красного линтера. RAG:— (repo-grounded: `plan-protocol` §12; `task_contract.py:424,657-660,772-789`; замеры `research/32 §6` — принимающий дом и `plans/erp/` уже зеркалятся `brain sync` побайтово, `plans/` не в `.gitignore`, `git ls-files plans/` = 0). **Consequences:** отменяя тайминг D22(а), платим четырьмя расходами. (1) Vault-копия перестаёт быть источником истины и становится зеркалом — правки плана в Brain больше не легальны (носитель запрета — Meta `Home` + §2 Execution Rules). (2) ~250 вхождений vault-путей в живых носителях переписываются на репо-относительные; исторические носители (§5/§6/audit-блоки, `brief/`, `research/`, `findings/`) НЕ переписываются, из-за чего в плане сосуществуют две формы пути — цена оплачена правилом отображения в §2. (3) Шаг 0 P4.1 (переезд + его Validation) снимается как исполненный раньше — Scope/Files/Code Guidance/Validation P4.1 правятся, и любой будущий читатель D22 обязан дойти до D29, иначе будет искать переезд в P4.1. (4) Приватный репо `erp-sdk` начинает хранить план волны в git (`plans/` впервые коммитится) — содержимое плана становится частью истории репо; при `visibility: private` это допустимо, но необратимо в смысле git-истории

## 1100

Конфликт closure-гейта — не дефект формулировки P1.1, а счёт за отложенный переезд: чинить формулировку, оставив рассинхрон домов, значит платить тем же счётом на P4.1 и на каждом следующем кросс-репо item'е

## 1101

**Дефект канона вынесен наружу, а не обойдён локально: OQ-8 + строка `Consumed` в `## 7. Contracts`.** `commands/plan-close.md`:103 разрешает closure `🟠` при `allow`/`block:ACCEPTANCE_NOT_PUBLIC`, а `lib/task/plan_lint.py`:402-435 (`_lint_write_site_codes_44`, D91/D76) то же сочетание запрещает ERROR'ом; расхождение живёт и внутри `plan-close.md` (абзац «гейт бинарен» vs строка 103), гейт при этом **не opt-in** (Meta-поле `Closure Protocol` не проверяется, вызов `plan_lint.py`:1831). Владелец дефекта — swissknifeman `packages/task`; ERP-IMPL — потребитель, править чужой SSOT из плана-потребителя запрещено (`plan-protocol` §12 «Skills — same principle», §11). ERP-IMPL резолюции НЕ ждёт: после D29 ни один его item в это сочетание не попадает (замер `research/32 §3`: 52/62 уже `allow`/`allow`, оба исключения чинятся переездом). RAG:— (repo-grounded: `plan_lint.py:402-435,1831`; `commands/plan-close.md:94-103`; `plan-protocol` §13; прогон `task_contract.evaluate` по 62 items, `research/32 §3`)

## 1102

Дефект структурный и переживёт ERP-IMPL: в него упрётся любой кросс-репо план флота, где дом плана ≠ дом deliverables. Молчаливый локальный обход оставил бы следующему плану ту же неделю разбирательств, а «починка под себя» открыла бы дыру «мой item кросс-репо ⇒ гейт выключен»

## 1103

**⛔ ГЕЙТ-0 несёт ДВА конфликта и один вердикт; контур линтов выведен из workspace навсегда.** Второй конфликт: `custom_lint 0.8.1` → `cli_util ^0.4.2` × `melos 7.8.2` → `cli_util ^0.5.0` — диапазоны не пересекаются, а в pub workspace dev-deps всех членов резолвятся вместе с корневым pubspec (где `melos` — dev-dep), поэтому `custom_lint` в ЛЮБОМ члене валит корневой `dart pub get` ещё до появления `drift_dev` (найден замером P1.3; пины — `RAG:✅ 2026-07-28`, `findings/RAG-P1.6-workspace-contour.md §1`; апгрейд melos не лечит — 8.2.2 тоже `^0.5.0`). Следствие: `tools/axioma_lints`/`axioma_lints_fixtures`/`axioma_fixture_dep` НЕ члены workspace ни при одном исходе гейта (требование `BP-P1-lints.md §0`, теперь доказанное), и тогда конфликт (б) исчезает из корневого резолва структурно. Жизнеспособность контура проверена замером на этом дереве: не-член внутри дерева workspace резолвится автономно (`dart pub get --directory=` → analyzer 14.1.0), и корневой `dart pub get` при таком соседе зелёный (`RAG:— (repo-grounded: findings/RAG-P1.6-workspace-contour.md §2, З-1/З-2)`; дока dart.dev ошибается только на «стрее» НА ПУТИ корень→член). Запрещены: `dependency_overrides` на cli_util/analyzer, понижение drift_dev, движение пина melos, внесение линт-пакетов в `workspace:`

## 1104

Вердикт, вынесенный по одному конфликту из двух, ложен по построению: классический путь мог бы «пройти пробу» на дереве без `drift_dev` и упасть на IT-3, когда 5 линтов уже объявлены работающими и пять Validation P4–P6 закрыты по ним

## 1105

**ТЗ P1.6 приведено к фактическому контуру: Files/Scope догнаны, инструкция про `@Temporal` отменена.** (а) В Files добавлены `tools/axioma_lints_fixtures/**` и `tools/axioma_fixture_dep/**` (без них Deliverables «фикстуры + канарейка» физически не собираются — `BP-P1-lints.md §1–§2` кладёт их отдельными пакетами), корневой `pubspec.yaml` (одна строка — возврат `tools/dep_graph_check` в `workspace:`) и `.github/workflows/ci.yaml` (шаги джобы `lint` написаны P1.5 под классический `dart run custom_lint` с `--depends-on=custom_lint` и при native-пути не сработают НИКОГДА, оставив лейн зелёным на пустом месте — M-2 в чистом виде). (б) Прежняя Code Guidance предписывала «ввести аннотацию `@Temporal` здесь пустым маркером» — **отменено**: канонический владелец аннотации — P5.3 (`phases/P5.md` Scope Included), правило матчит её по простому имени, носитель для фикстур — `tools/axioma_fixture_dep`. (в) Форма резолв-пробы переписана: буквальная из `BP-P1-lints.md §0` («в пакете, где есть `drift_dev`») сегодня неисполнима — `drift_dev` появится только на P5.2/IT-3; вместо неё три пробы на временном члене-пробнике (P-1 cli_util, P-2 контроль, P-3 итог) с обязательным откатом. `RAG:— (repo-grounded: findings/BP-P1-lints.md §0–§2; .github/workflows/ci.yaml:41-50; phases/P5.md P5.3)`. **Consequences:** отменяя инструкцию (б), платим тем, что ветвь (а) линта `no_temporal_update` до P5.3 проверяется ТОЛЬКО на фикстуре, а не на продуктовом коде, и корректность связки «имя аннотации ↔ линт» держится на адресной обязанности, вписанной в Implementation Rules P5.3 (переименование там молча выключит половину правила)

## 1106

Item, чьи Deliverables не помещаются в его Files, закрывается либо с выходом за Scope (материальное отклонение), либо урезанием Deliverables «по факту» — оба исхода на гейт-item'е равны отмене машинных запретов всей волны

## 1107

**Заведён item P1.11 «Замыкание pub workspace», исполняется ПЕРВЫМ после B1a (до P1.6).** Корневой `workspace:` с P1.2 перечисляет четыре несуществующих каталога; `examples/example_plugin`/`examples/playground_app` не создаёт ни один item плана (пробел владения, найден handoff'ом после P1.5), поэтому корневой `dart pub get` красный, а с ним `melos bootstrap`, `melos run analyze` и каждая CI-джоба — то есть НИ ОДНА Validation P1.6 неисполнима. Отвергнуты (разбор — `research/33-P1.6-lint-contour.md §2`): (A) расширить Files P1.6 до `examples/**` — гейт-item обрастает скаффолдом, и при исходе (3) `🔴` монорепо остаётся нерезолвимым по причине, к гейту отношения не имеющей; (B) выкинуть `examples/*` из `workspace:` — расходится с каноном `02 §2.1` и блокирующей CI-джобой `contract:plugin` (`02 §6.1`), то есть правка канона (D2). `RAG:— (repo-grounded: pubspec.yaml секция workspace:; phases/P1.md P1.3/P1.5 Completion Notes; plans/erp/02 §2.1, §6.1)`. **Consequences:** (1) порядок исполнения фазы перестаёт совпадать с нумерацией (P1.11 → P1.6 → P1.7…) — закрытые items не перенумеровываются, поэтому носителями порядка становятся `roadmap.md`, §3 Routing и Phase Context, и читатель доски обязан свериться с ними, а не с номерами; (2) `examples/playground_app` заводится чистым Dart-скелетом без Flutter-зависимости — временное отступление от формулировки канона `02 §2.1` («мини-Flutter-приложение»), потому что член workspace с flutter-dep потребует `flutter pub get` бандлированным Dart 3.9.2 при корневом `sdk: ^3.12.0` и сделает корень красным локально (замер `findings/RAG-P1.6-workspace-contour.md §1`); срок и условие снятия — OQ-9 (апгрейд локального Flutter до канонического 3.44)

## 1108

Пробел владения, найденный в handoff'е, живёт ровно до следующей сессии: исполнитель P1.6 упёрся бы в красный корень, «починил» бы его по дороге чужим Scope'ом (материальное отклонение) — либо закрыл бы гейт-item по непрогнанным Validation

## 1109

2026-07-12 | issue-planner/opus | План создан: P1 (IT-0, 10 items) + P2 (IT-1, 22 спайка) детально, P3 (3 design-контракта) детально, P4–P7 скелеты IT-2..IT-12. Active перехвачен у FLEX-2 (D8)

## 1110

2026-07-12 | issue-planner/opus | RAG-сверка Stack Lockfile (D9): найдено 🔴 mcp_dart 2.2.0↔0.6.1 → OQ-1 + findings/P1-stack-lockfile-rag.md; вшито в P1.2 Required Reads

## 1111

2026-07-12 | issue-planner/fable | RAG-жатва wf_807a2df5 (D10/D11): 22 файла findings/ (10 RAG-cookbook + 11 BP-блюпринтов + INDEX.md). OQ-1 Resolved→D10 (mcp_dart ^2.2.2), OQ-3 заведён (SQLCipher→sqlite3mc, M3.9), P1.6-гейт analyzer-конфликта. Детали — findings/INDEX.md

## 1112

2026-07-15 | issue-planner/opus | ACTIVE перехвачен планом `2026.07.15-PLANS-HOMES` (vault-housekeeping: реорганизация `plans/` по two-homes канону) — ERP-IMPL остановлен владельцем в текущей точке, не закрыт (Paused By проставлен)

## 1113

2026-07-17 | plan-exec/sonnet | P0.1 оркестра 2026.07.17-AXIOMA-ORCHESTRA: протухший Paused By снят (паузодатель закрыт), D12 — WIP-limit фоновой полосы (D2 оркестра)

## 1114

2026-07-27 | issue-planner/fable | D13: репо волны = существующий `~/projects/packages/erp-sdk` (создан владельцем, подключён к `brain sync`); Meta Repository/§1 Context/P1.1 приведены к факту, BP-P1-repo-skeleton bootstrap-шаг помечен; Design Passes 2/3 заведён

## 1115

2026-07-27 | issue-planner/opus | D18: §3 Routing приведён к канонической схеме (22 строки, per-item ставки) — pre-mutation-гейт `task_contract` заработал для всех items; проверено build/evaluate + undershoot-блок

## 1116

2026-07-27 | issue-planner/opus | D17: заведена фаза P8 (дизайн-доводка несущего фронтиром + RAG-пересверка стека), исполняется первой; §3 Routing и §2 Execution Rules согласованы; Design Passes уточнён

## 1117

2026-07-27 | issue-planner/fable | P7 приведена к contract-first (скелет-маркер сохранён): контракт фазы, карта вех M3.1–M3.12 в P7.6, делегирование продуктовой части плану 2026.07.27-AIFINA (D16)

## 1118

2026-07-27 | issue-planner/fable | P6 детализирована до code-level (4 items, скелет-маркер снят): резолвер/calculate/округление/тест-контур по `BP-P6-tax-domain.md`; §3 Routing — per-item строки P6.1–P6.4

## 1119

2026-07-27 | issue-planner/fable | P5 детализирована до code-level; эпик D разбит на 4 item'а (D15) — итого 6 items; §3 Routing — per-item строки P5.1–P5.6

## 1120

2026-07-27 | issue-planner/fable | P4 детализирована до code-level (3 items, скелет-маркер снят): Code Guidance/Validation/Files/Required Reads по блюпринтам BP-P4-*; §3 Routing — per-item строки P4.1–P4.3; D14 + OQ-4/OQ-5 (legacy модуль-доки, владелец Pagination/Validators)

## 1121

2026-07-27 | plan-run/sonnet-high | P8.1 закрыт: RAG-пересверка стека, 3 пин-дельты (drift/sqlite3/riverpod) — детали `phases/P8.md` P8.1 Completion Notes

## 1122

2026-07-27 | plan-run/fable-high | P8.2 закрыт: deep-spec денежного слоя `research/10-P4-money-deep.md` + дельты Δ1–Δ5 нормативом в P4.1 — детали см. phases/P8.md P8.2 Completion Notes

## 1123

2026-07-27 | plan-run/fable-high | P8.3 закрыт: deep-spec темпорального слоя `research/22-P5-temporal-deep.md` (вердикт Р-6 `$1,$2`, Δ1–Δ7, S1–S11, Т-1..Т-14) нормативом в P5.3 — детали см. phases/P8.md P8.3 Completion Notes

## 1124

2026-07-27 | plan-run/fable-high | P8.4 закрыт: deep-spec слоя прав `research/24-P5-authz-deep.md` (4 ветви deny, Δ1–Δ11, матрица инвалидации, property PDP↔RLS E1–E5, мутационная матрица M1–M12) нормативом в P5.5 — детали см. phases/P8.md P8.4 Completion Notes

## 1125

2026-07-27 | plan-run/fable-high | P8.5 закрыт: deep-spec налогового ядра `research/31-P6-tax-deep.md` (инкрементальная модель шкал Δ1, границы трёх шкал, trace-hash, `Σ emitted == apply(Σ raw)` с доказательством, rebuild-инвариант; Δ1–Δ10) нормативом в P6.2/P6.3 — детали см. phases/P8.md P8.5 Completion Notes

## 1126

2026-07-27 | plan-run/fable-high | P8.6 закрыт (фаза P8 🟢 6/6): reconcile контрактов P4→P7 (D19), Batch-ids B1/W1/B2/B3, `roadmap.md`, Design Passes 3/3 — детали см. phases/P8.md P8.6 Completion Notes

## 1127

2026-07-27 | plan-audit/opus-xhigh | Аудит дизайна, заход 1 — вердикт **RED**: 10 Major + 7 Minor + 3 Nit; отчёт — блок `## Audit design — 2026-07-27`

## 1128

2026-07-12 | plan-design/opus (ретро-фиксация) | **Design pass 1/3.** Сделано: план + P1/P2/P3 детально, P4–P7 скелеты, RAG-жатва (22 findings). Не дотянулись: DoR только у P1–P3, слоя 0 нет. Фокус: code-level P4–P6

## 1129

2026-07-27 | plan-design/opus (ретро-фиксация) | **Design pass 2/3.** Сделано: code-level P4–P6 (D14/D15), §3 Routing канонизирован (D18), репо волны (D13). Не дотянулись: несущее разложено транскрипцией, не фронтиром; фактура протухала; DoR P4–P6 нет. Фокус: фаза P8 (D17)

## 1130

2026-07-27 | plan-run/fable-high (ретро-фиксация) | **Design pass 3/3.** Сделано: P8 6/6 — RAG-пересверка + 4 норматива research + reconcile и roadmap (D19). Не дотянулись: пропущен `finish` → слой 0, DoR P4–P6, адресаты обязательств (аудит RED). Фокус: `finish`

## 1131

2026-07-27 | plan-design/opus-high | **`finish` (§5)** — все 20 находок аудита закрыты: D20–D26, `brief/`, `research/00`+`01`, `## 7. Contracts`, `index.md`, DoR P1–P6, §3 Routing (P1.6/P2.4 вне батчей, P7 → plan-design), roadmap пересобран — детали см. handoff.md

## 1132

2026-07-27 | plan-audit/opus-xhigh | Аудит дизайна, заход 2 — вердикт **ATTENTION**: 8 Minor + 3 Nit (бухгалтерия плана); отчёт — блок `## Audit design — 2026-07-27 (заход 2)`

## 1133

2026-07-28 | plan-exec/sonnet-medium | P1.1 закрыт (🟢): каркас монорепо `erp-sdk` (`c6a8835`) — Validation репо-относительная зелёная, task-контракт `allow`/`allow` — детали см. phases/P1.md P1.1 Completion Notes

## 1134

2026-07-28 | plan-exec/sonnet-medium | P1.2 закрыт (🟢): root pubspec workspace + melos 7.8 + analysis_options + versions.yaml (`36bd01f`) — полная резолюция workspace отложена на P1.3 (предписано Validation item'а) — детали см. phases/P1.md P1.2 Completion Notes

## 1135

2026-07-28 | plan-exec/sonnet-medium | P1.3 закрыт (🟠): 21 пакет-скелет (`6d923ee`); найден новый конфликт `custom_lint`×`melos` по `cli_util`, передан в Pending Work P1.6 — детали см. phases/P1.md P1.3 Completion Notes

## 1136

2026-07-28 | plan-exec/sonnet-medium | P1.4 закрыт (🟢): CLAUDE.md/AGENTS.md приведены к v3-канону — I1-I12, 10 линтов, карта 21 пакета, критпуть (`1873488`) — детали см. phases/P1.md P1.4 Completion Notes

## 1137

2026-07-28 | plan-exec/sonnet-medium | P1.5 закрыт (🟠): 6 CI-workflow (`a7bccec`), сквозной green блокирован P1.6 — детали phases/P1.md P1.5. Серия B1a завершена

## 1138

2026-07-28 | plan-design/opus-high | **Второй свип `finish` (§5)** — все находки захода 2 закрыты (D27): §3 B1b, D26/Meta/brief/research счётные, roadmap 56 items + форма B2 + пред-гейты 1/3, P4.1 шаг 0 в Scope/Files/Validation, Phase Context P2, D23, порядок OQ — детали см. handoff.md

## 1139

2026-07-28 | plan-exec/sonnet | D28: владелец авторизовал exec-старт кодовой волны, гейт D12 снят; `roadmap.md` пред-гейт 2 → ✅; запускается серия B1a (P1.1–P1.5)

## 1140

2026-07-28 | plan-design/opus-high | Эскалация P1.1 разрешена (D29/D30): переезд SSOT вынесен в новый item P1.0, Validation P1.1/P4.1 — репо-относительная, дефект канона → OQ-8. Замер и разбор — `research/32-P1-writesite-conflict.md`.

## 1141

2026-07-28 | plan-exec/sonnet | P1.1 🔴 ESCALATION: код-дифф выполнен (`c6a8835`), но closure гейт `plan_lint.py` D76 (write-site: оба кода task_contract обязаны быть `allow`) конфликтует с `plan-close.md` строка 103 (та же комбинация кодов разрешает 🟠) — структурно бьёт ВСЕ items P1.1–P4.1, пока Home=brain (SSOT в репо только с шага 0 P4.1). Нужен `plan-design ERP-IMPL P1.1` — детали см. phases/P1.md P1.1 blockquote

## 1142

2026-07-28 | plan-exec/sonnet | P1.0 закрыт (D29): SSOT плана переехал в `repo:~/projects/packages/erp-sdk/plans/ERP-IMPL`, живые носители — репо-относительные пути, `plans/ACTIVE.md`+`plansDirectory` заведены, item-коммит `20efaf8` — детали см. phases/P1.md P1.0 Completion Notes

## 1143

2026-07-28 | plan-design/opus-high | Ре-дизайн ТЗ P1.6 (D31–D33): второй конфликт ГЕЙТ-0, контур линтов вне workspace, Files догнаны; заведён item P1.11 — детали см. phases/P1.md P1.6/P1.11

## 1144


