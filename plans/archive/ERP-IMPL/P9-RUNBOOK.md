# P9 — запуск итоговых проверок из новых сессий

P9 подготовлена, её аудиты и автофиксы ещё не выполнялись. Исторические P1–P8
terminal сохранены; это не новая независимая приёмка реализации.
Whole-plan finish после D77 выполнен 2026-09-28. Следующий шаг — независимый
design audit текущего fingerprint → P9.1 → P9.2 → P9.3.
Evidence finish: `artifacts/finish-P9-2026-09-28/`.
Следующий пункт запускать после успешного предыдущего; RED/unknown binding check
не разрешает перескочить дальше. В каждой сессии начать с AGENTS/CLAUDE/handoff.

## Что проверяли раньше

В archived `artifacts/migration-source-v1/journal.jsonl` два design audit events:
2026-07-27 RED и ATTENTION (в journal оба audit-red), затем finish 2026-07-27/28.
В текущем `journal.jsonl` до P9 пять design GREEN 2026-09-27/28 и пять finish
events. Среди них same-root проверки и узкий admission review P7.6; последние
D72/P8.1 audit проверяют сохранённые hashes и используют неизменённую историю.
Это семь design-аудитов и семь finish-записей, не семь независимых полных
ревью продукта. Item Validation/test/review выполнялись отдельно; количество
terminal events включает миграцию, retry/no-op и не равно количеству аудитов.
Например, D72 прямо говорит: продуктовые тесты заново не запускались и весь
продукт повторно не ревьюился. Historical P8.2–P8.6 результаты действительно
есть в git import 20efaf8 от 2026-07-28, но первичная owner команда не найдена.
P9 сохраняет это ограничение, не придумывает прошлую авторизацию.

## Команды новых сессий

Два первых запуска — техническая актуализация design gate после добавления
фазы, не дополнительные аудиты реализации. Старый GREEN относится к прежнему
fingerprint и не допускает новые P9 items. Следующие три команды — реальная P9.

| Шаг | Результат | Модель | Thinking |
|:--|:--|:--|:--|
| Design finish | свести 9 фаз / 67 items / 52 admissions | GPT-6 Astra | high |
| Design audit | GREEN нового fingerprint | GPT-6 Astra | xhigh |
| P9.1 | первый аудит всего SDK, автофиксы | GPT-6 Sol | high |
| P9.2 | независимый Grok аудит всего SDK; Sol делает автофиксы | GPT-6 Sol + Grok 4.7 | high |
| P9.3 | проверить дельту и закрыть SDK scope | GPT-6 Sol | high |

**Native Codex command — design finish (выполнен; справочная команда):**

```bash
codex -C /home/vostrikov/projects/packages/erp-sdk -m gpt-6-astra -c 'model_reasoning_effort="high"' -a never -s danger-full-access '$ task:plan-design ERP-IMPL finish'
```

**После успешного finish — design audit:**

```bash
codex -C /home/vostrikov/projects/packages/erp-sdk -m gpt-6-astra -c 'model_reasoning_effort="xhigh"' -a never -s danger-full-access '$ task:plan-audit ERP-IMPL design'
```

**Только после GREEN текущего fingerprint — P9.1:**

```bash
codex -C /home/vostrikov/projects/packages/erp-sdk -m gpt-6-sol -c 'model_reasoning_effort="high"' -a never -s danger-full-access '$ task:plan-run ERP-IMPL P9.1'
```

**После P9.1 — P9.2:**

```bash
codex -C /home/vostrikov/projects/packages/erp-sdk -m gpt-6-sol -c 'model_reasoning_effort="high"' -a never -s danger-full-access '$ task:plan-run ERP-IMPL P9.2'
```

**После P9.2 — P9.3:**

```bash
codex -C /home/vostrikov/projects/packages/erp-sdk -m gpt-6-sol -c 'model_reasoning_effort="high"' -a never -s danger-full-access '$ task:plan-run ERP-IMPL P9.3'
```

Пользователь запускает P9.2 одной Codex-командой. Внутри root по контракту
вызывает отдельного reviewer; запускать вручную Grok Task-сессию не требуется.
Для owner-requested новых сессий сохранять штатный post-close checkpoint и
`cold-start-root: owner-requested-new-session`; predecessor run/evidence сверять
до successor admission, не начинать новый run при interrupted predecessor.

## Acceptance команд

Рабочая директория — корень ERP. Выбрать совместимый установленный Dart/Flutter
из принятых constraints, записать `dart --version`, `flutter --version`, paths
и hash конфигурации. Недоступный SDK/PG — конкретная environment limitation и
repair/continuation, не PASS. Локальный тестовый PG и восстановление toolchain
допустимы; production credentials/DB и неподтверждённые major upgrades запрещены.
Не использовать standalone scratch solver как acceptance рабочего Flutter workspace.
Сначала реальный workspace resolve и generation, затем acceptance:

```bash
flutter pub get
dart run melos run generate --no-select
dart run melos run format --no-select
dart run melos run analyze --no-select
dart run melos run deps:check --no-select
dart run melos run test:unit --no-select
dart run melos run test:sqlite --no-select
dart run melos run test:pg --no-select
dart run melos run test:property --no-select
dart run melos run golden:tax --no-select
```

Это обязательный SDK baseline, а не внешняя приёмка. По coverage добавить
конкретные действующие item acceptance/repro команды, если их claims не
покрыты этими lanes: Flutter tests выполнять соответствующим Flutter runner,
CLI/module contracts и local SDK verifiers — действующими командами items.
Проверить, что selector реально выбрал ожидаемые suites; «0 tests» не покрывает
обязательный claim. PG lane нельзя пропустить/переклассифицировать как optional.
Pending external manifests должны сохранять ожидаемый отказ verifier.
Perf baseline/PoC и real hardware/product/publisher receipts не смешивать.
В P9.3 и после поздних fixes rerun затронутые или stale lanes; hash-bound
PASS неизменных inputs/environment можно reuse, без искусственного повтора всех тестов.
Binding acceptance unknown/failed оставляет соответствующий item не GREEN.

Task runtime брать из реально установленного plugin/source projection (0.25.2
на момент подготовки), сначала проверять package/version и companion imports.
Generated views, dry bundles, authority/route/terminal evidence, design gate и
пять D72 исключений проверять штатными инструментами Task. Не заменять их
самописным разрешением/самоподписанным receipt. Все declared validation пункты
переносятся в фактические evidence predicates до terminal transition.

При подготовке P9 исправлен reproduced Task bug: status/finish views требовали
новый design GREEN для чтения уже завершённого P8.1 repeat. Owning source commit
`93db9148`, локально доставлен native plugin Task 0.25.2. Его 1242 tests PASS
(один skipped), conflicts 0, provider projections no-op. Историческое чтение
проверяет оригинальные finish/GREEN до start и consumed owner grant; admission
новых/незавершённых runs по-прежнему требует текущий GREEN. Это инфраструктурная
починка подготовки плана, не выполнение P9 или новые ERP runtime test claims.

## Grok — protocol reviewer внутри P9.2

Локально при подготовке проверены `agent --help` и `agent --list-models`:
есть `--mode ask` (read-only), `--print`, JSON output и `grok-4.7-high`.
Платный вызов/аудит при подготовке не выполнялся; authentication/model proof
проверяет будущий P9.2. Прямой Task Cursor маршрут D38 остаётся ограниченным.

Root сохраняет точный prompt, request argv/version/UTC/input hashes, stdout,
stderr и exit status в artifacts/P9.2. Команда первого reviewer:

```bash
agent --workspace /home/vostrikov/projects/packages/erp-sdk --model grok-4.7-high --mode ask --print --output-format json 'Выполни независимый read-only аудит принятого SDK scope ERP-IMPL P1–P8. Прочитай AGENTS.md, CLAUDE.md, plans/ERP-IMPL/phases/P9/P9.md и раздел «Первый prompt Grok» в plans/ERP-IMPL/P9-RUNBOOK.md. Следуй этому prompt; не меняй файлы и не исполняй Task lifecycle. Верни самостоятельный полный отчёт с coverage и evidence.'
```

Root использует безопасный argv/subprocess capture, не теряет код выхода
из-за pipe/tee и не создаёт fake JSON за provider. Сопоставить выбранную
модель/effort с provider-owned ответом/metadata; argv только доказывает запрос,
не гарантирует выбранную provider модель. Если метаданных нет, получить
provider-owned confirmation или оставить proof gate незакрытым.
Нельзя использовать `--force`, подменять модель auto или давать reviewer права
править продукт. SHA inventory до/после подтверждает отсутствие product writes.
Root может сохранять returned review как raw JSON и отдельно Markdown rendering.

### Первый prompt Grok

Ты — независимый Grok reviewer. Проверь текущие specs и реализацию всех 64
historical items P1–P8 и межпакетные стыки по coverage таблице P9. Сначала
выдай собственный отчёт, не открывай findings/P9.1-sol-audit.md и
artifacts/P9.1/{coverage,fixes,validation}.json до этого отчёта. Не пользуйся
пересказом Sol как доказательством. Изменения P9.1 в коде видимы: проверяй их
самостоятельно. Primary sources — frozen canon, accepted decisions, реальные
item specs, код и тесты; historical GREEN лишь историческое evidence.

Проверь ошибки, негативные случаи и seams: Money/Decimal/rate/allocate,
CanonicalJson, SQL confinement, supersede/asOf/concurrency, tenant/RLS/PDP
equivalence и invalidation, tax rounding/brackets/accumulators/rebuild/trace,
finance RC, SDK sync/security/consent/redaction, module/plugin lifecycle/CLI.
Проверь runtime pins/generation, сохранение D39 и устранение D76; не объявляй
production/hardware/publisher acceptance на основании synthetic fixtures.
P8 research должно согласовываться с кодом. Не восстанавливай отсутствующую
owner команду из reconstructed записи. Не ищи latest вместо проверки принятых
локальных claims; внешние факты при необходимости требуют своих первичных источников.

Верни coverage всех IDs (primary path, claim, проверка, confidence/limitations),
findings с severity, precise location, нарушенным принятым требованием и
repro/статическим обоснованием, а также конкретный fix и recheck для каждого.
Не считай стиль blocker. Не выдавай непрогнанный тест за PASS. Сам не правь
файлы, не закрывай Task, не меняй канон/API, не запускай внешние live действия.
Большой scope можно проверить по участкам с продолжением своего review,
но coverage и стыки итогового отчёта должны охватывать весь P1–P8.

После самостоятельного отчёта root объединяет findings, воспроизводит и
исправляет их; Grok получает конкретные diff/test/input hashes для delta recheck.
Recheck не является третьим полным аудитом. Все raw responses/proof сохраняются.

## Итоговая граница

План закрывается только по P9.3 после доказанной SDK acceptance. Неустранённый
SDK Blocker/Major требует fix или явного принятого owner решения, не нового
самовольного deferred. Внешние D64/D67/D68/D70/D71 outcomes и OQ-3 сохраняют
отдельные owners/backlog; их pending не превращается в SDK defect автоматически.
Minor/Nit можно перечислить без бесконечных свипов. Финальный отчёт отделяет
реально проверенный SDK от истории, synthetic evidence и будущих live gates.
