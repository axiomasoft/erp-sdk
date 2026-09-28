# Roadmap исполнения — ERP-IMPL

<!-- Пересобран `plan-design ERP-IMPL finish` 2026-07-27 (v0.3.0) — последним шагом, на чистом
     плане, после закрытия 10 Major + 7 Minor аудита; точечно доправлен вторым свипом `finish`
     2026-07-28 (v0.3.1, находки A4/A8/n1 захода 2 + пред-гейт 1). Отвечает на «какую команду дальше?» без
     анализа всего плана. Живой документ: закрытие фазы / re-design обновляет таблицу
     (+строка в Update Log плана). Roadmap НЕ переопределяет §3 Routing (модели/effort/Exec) —
     только группирует запуски; Формальные Batch-ids — только соседние группы из §3; D37: P2.1 solo, B2M/B2UI — формальные Batch; S3 — два вызова в одной сессии. -->

**Обновлён:** 2026-09-28 · **Соответствует plan.md:** Layout v2 + D56/D57/D65/D72/D77, SDK scope D67/D68/D70/D71. P9 добавлена и Not started. Текущая граница и команды — `execution-sheet.md`; native новые сессии — `P9-RUNBOOK.md`; единственный полный реестр admissions — таблица `execution-sheet/v1` ниже. Примеры `$ task:…` являются вызовами внутри уже открытой сессии.

## Текущий хвост — P9

Перед P9: новый `task:plan-design ERP-IMPL finish` и
`task:plan-audit ERP-IMPL design` GREEN текущего fingerprint.
Затем строго три solo launches в новых сессиях: P9.1 Sol весь SDK + fixes →
P9.2 Grok весь SDK с root Sol/fixes/recheck → P9.3 Sol итоговая дельта/acceptance.
Это два аудита реализации и короткая финальная проверка, не деление scope пополам.
Команды и blocking checks: `plans/ERP-IMPL/P9-RUNBOOK.md`.
P1–P8 сохраняют исторические terminal outcomes, внешняя приёмка остаётся pending.

## Исторические пред-гейты волны

P1–P6 и P8 терминально закрыты (P1 — с принятыми deviations); пункты ниже
сохраняют историю. P7 также терминален в принятом SDK scope, внешняя приёмка
отложена. Перед новым Task execution нужен GREEN независимого design audit
для fingerprint finish D72; прежние GREEN исторические. Повтор закрытого item
не запускается автоматически: запрос владельца на P8.1 сохраняется для отдельного
admission после audit и не означает повтор всей P8.

1. **Историческая приёмка до P7-design.** Заход 1 (2026-07-27) — `RED`, находки закрыты
   `finish`'ем 2026-07-27 (D20–D26). Заход 2 (2026-07-27) — **`ATTENTION`** (8 Minor + 3 Nit,
   бухгалтерия плана), закрыты вторым свипом `finish` 2026-07-28 (D27). Это исторический verdict; для нового P7-дизайна требуется finish и GREEN audit текущего fingerprint.
2. ✅ **Exec-старт авторизован** — D28 (2026-07-28): владелец снял гейт D12 (WIP-limit оркестра
   `2026.07.17-AXIOMA-ORCHESTRA`), первая команда — серия B1a.
3. **⏱ Гейт свежести фактуры (D22).** P1.2 уже закрыт; актуальный замер среды и upstream —
   `findings/2026-09-23-readiness-refresh.md`. Перед следующим незакрытым пунктом P1.6
   повторить его решающие пробы (корневой resolver, ГЕЙТ-0 и CLI-диагностика) на текущем
   дереве. Если от датированного замера прошло >30 дней, обновить факты в новом finding
   до кода; доступность новых версий сама по себе не меняет принятые пины.
4. **Оркестрация P2:** D37 заменил недоступный Codex `Workflow` carrier на P2.1 solo, B2M P2.5–P2.9 и B2UI P2.21–P2.22. У каждого спайка собственный Validation и терминальное закрытие; следующий item не запускается при `Blocked`.
5. Переезд SSOT плана в `erp-sdk/plans/ERP-IMPL/` — **не пред-гейт владельца, а отдельный
   item P1.0, открывающий волну** (D29 `supersedes` тайминг D22(а): канон `plan-protocol` §12
   привязывает переезд к exec-старту, а не к первому коду модулей). Из шага 0 P4.1 переезд снят.
   **P1.0 исполняется ПЕРВЫМ** — до закрытия P1.1: пока дом плана в Brain, closure-гейт
   `pre_final` структурно даёт `block:ACCEPTANCE_NOT_PUBLIC` (`research/32-P1-writesite-conflict.md`).
6. **Граница интеграции (D35).** Корневой `workspace:` использует `packages/axioma_*`,
   поэтому локальный `agentools_bridge` под `packages/` не входит в корневую резолюцию.
   P1.6 фиксирует этот glob и корневой lockfile в git, проверяет чистый checkout через
   `dart pub get --enforce-lockfile`. P2.1 создаёт собственный PoC вне workspace,
   фиксирует его lockfile и берёт версию API из него. Мост остаётся отдельной
   интеграцией; его внешний path-dependency и независимую сборку проверять в
   отдельном integration item до включения моста в CI/поставку.

## Карта исполнения

| Item | Контур | Запуск | Model/Thinking | Гейт владельца | Примечание |
|---|---|---|---|---|---|
| P1.0 | solo | plan-exec | implementation/medium | — | **переезд SSOT плана в репо (D29)** — открывает волну; solo: трогает пути во всех фазах и переключает дом плана, а B1a закрывается уже в новом доме |
| P1.1 | B1a | plan-exec серия | implementation/medium | ✅ D-запись exec-старта (D28) | каркас в существующем репо `erp-sdk` (D13); код-дифф `c6a8835` уже выполнен — остаётся закрытие, строго после P1.0 |
| P1.2 | B1a | ↑ | implementation/medium | — | **шаг 0 — гейт свежести фактуры (D22)**; пины: `RAG-P1-stack-melos.md` + дельты `RAG-P8-stack-recheck.md`; сверка `decimal` |
| P1.3 | B1a | ↑ | implementation/medium | — | 16 пакетов + 5 contracts; счётчик 16/17 добьёт P1.10 |
| P1.4 | B1a | ↑ | implementation/medium | — | CLAUDE.md/AGENTS.md инварианты I1–I12 |
| P1.5 | B1a | ↑ | implementation/medium | — | CI-лейны по `BP-P1-ci-workflows.md`; **PG-лейн блокирующий**, `continue-on-error` запрещён (M-5) |
| P1.6 | solo | plan-run (manual) | **frontier/high** | ⚠️ **условный: OQ-7** при исходе (3) | ⛔ ГЕЙТ-0 — выведен из батча (D21): ДВА конфликта, один вердикт (D31) + guard-«канарейка» линтов; исход «оба пути провалились» → `🔴 Blocked` + эскалация, НЕ `🟠`. Перед пробами повторить `dart pub get --dry-run` |
| P1.7 | B1b | plan-exec серия | implementation/medium | — | version lanes дизайн-канона D34; идёт ПОСЛЕ P1.6 (дальше по порядку ID) |
| P1.8 | B1b | ↑ | implementation/medium | — | PR-template/branch-правила (+ ревью-чеклист, если сработал вариант (б) OQ-7) |
| P1.9 | solo | plan-run (manual) | frontier/high | ✅ приёмка ADR-раунда #1 | не батчится: owner-гейт внутри item'а (ADR accepted — решения владельца) |
| P1.10 | solo | plan-run (manual) | frontier/high | ✅ ADR-раунд #2 + evaluator-placement | не батчится: несущий раунд — закрывает OQ-2, фиксирует счётчик пакетов; держит P5.5, правку результата P1.3 и счётчик в `dep_graph_check` (M-4) |
| P1.11 | solo | plan-exec | implementation/medium | — | Два примера SDK и две строки workspace; после P1.10 по D34. Корневой `dart pub get --dry-run` уже зелёный, поэтому P1.11 не блокирует P1.6. |
| P2.1 | solo | plan-exec | implementation/medium | — | SP-1 mcp_dart PoC — независимый scope |
| P2.2 | B2PG | plan-run (manual) | frontier/high | — | SP-2, диалектный изолятор; первый пункт совместного запуска со SP-3, закрывается и проверяется до P2.3 |
| P2.3 | B2PG | plan-run (manual) | frontier/high | — | SP-3, несущий R-3; после P2.2 (QueryBuilder поверх изолятора) |
| P2.4 | solo | plan-run (manual) | **implementation/high** | — | SP-4 НДС-округление → задаёт Rounding Contract T5 (норматив P6.3): **выведен из W1** — фискальная арифметика не батчится под `light` (M8, D6-инвариант §9) |
| P2.5 | B2M | plan-exec Batch | implementation/medium | — | SP-5 reversal linkage |
| P2.6 | B2M | ↑ | implementation/medium | — | SP-6 EventBus — вердикт нужен P4.2 |
| P2.7 | B2M | ↑ | implementation/medium | — | SP-7 Riverpod — вердикт нужен P4.3 |
| P2.8 | B2M | ↑ | implementation/medium | — | SP-8 LLMProvider |
| P2.9 | B2M | ↑ | implementation/medium | — | SP-9 custom-lint батарея (обе ветви `no_temporal_update`, M-3) |
| P2.10 | solo | plan-run (manual) | frontier/high | — | SP-10 temporal, несущий; вход P5.3 (+эксперимент 6b research/22) |
| P2.11 | solo | plan-run (manual) | implementation/high | — | SP-11 латентность резолвера, несущий; вход P6.1 (D38) |
| P2.12 | B2AZ | plan-run (manual) | frontier/high | — | SP-12 RLS, несущий; вход P5.5 |
| P2.13 | B2AZ | plan-run (manual) | frontier/high | — | SP-13 PDP-латентность, несущий; B2AZ запускать после B2/SP-14, чтобы опереться на volume-model (M-12) |
| P2.14 | B2 | plan-run серия | implementation/high | — | SP-14 UI-grid + **`findings/P2-volume-model.md`** — предусловие P3.2; пара однородна (UI-стек) |
| P2.15 | B2 | ↑ | implementation/high | — | SP-15 token codegen |
| P2.16 | solo | plan-run (manual) | frontier/high | — | SP-16 i18n-freeze, несущий: план Б ДО фриза схемы |
| P2.17 | B2RPT | plan-run (manual) | frontier/high | — | SP-17 perf-базлайн UV-10 + повторяемый harness (D7) — предусловие P3.2 |
| P2.18 | B2RPT | plan-run (manual) | frontier/high | — | SP-18 PDP-inject в metric-SQL, несущий; вход P5.6 |
| P2.19 | B2AI | plan-run (manual) | frontier/high | — | SP-19 оркестрация: латентность+детерминизм |
| P2.20 | B2AI | plan-run (manual) | frontier/high | — | SP-20 trace-grounded explanation + injection-corpus |
| P2.21 | B2UI | plan-exec Batch | implementation/medium | — | SP-UI-1 AXF-компилятор PoC |
| P2.22 | B2UI | ↑ | implementation/medium | — | SP-27 ObservabilitySink-PoC — вердикт нужен P4.1 |
| P3.1 | S3 (одна сессия, отдельный вызов) | plan-exec | implementation/medium | — | H9 Sync Contract; исполним сразу после P1 |
| P3.2 | solo | plan-exec | implementation/medium | — | H10 Test&Perf Contract — **ждёт P2.14 и P2.17** (потребляет volume-model и методику харнесса, m3/контракт фазы P3); + матрица 13 паритет-ловушек (M-7) |
| P3.3 | S3 (одна сессия, отдельный вызов) | plan-exec | implementation/medium | — | auto-update+подпись (RAG на инструментарии при exec); исполним сразу после P1 |
| P4.1 | solo | plan-run (manual) | implementation/high | — | SSOT уже перенесён P1.0 (D29); ДЕНЬГИ — несущее; норматив `research/10`; объём эпика = сессия |
| P4.2 | solo | plan-run (manual) | implementation/high | — | эпик events; не батчится: объём эпика = сессия, сцеплен с P4.1 |
| P4.3 | solo | plan-run (manual) | implementation/high | — | эпик core: PEP-точка + нормативная цепочка middleware; объём эпика = сессия |
| P5.1 | solo | plan-exec | implementation/medium | — | не батчится: соседние items другого маршрута (P4.3/P5.2 — manual) |
| P5.2 | solo | plan-run (manual) | implementation/high | — | единственная точка SQL; **фиксирует D# по OQ-5 ДО первого list-метода** (D24) — без записи item не закрывается |
| P5.3 | solo | plan-run (manual) | frontier/high | — | ТЕМПОРАЛЬНОСТЬ — несущее; норматив `research/22` (Р-6 разрешён P8.3) |
| P5.4 | solo | plan-exec | implementation/medium | — | не батчится: между manual-соседями P5.3/P5.5 |
| P5.5 | solo | plan-run (manual) | frontier/high | — | ПРАВА — несущее; норматив `research/24`; ждёт вердикт OQ-2 (P1.10) |
| P5.6 | solo | plan-run (manual) | frontier/high | — | PDP-inject в отчётность (INV-SEM-2) — периметр изоляции; не батчится (D38) |
| P6.1 | solo | plan-run (manual) | frontier/high | — | НАЛОГИ — несущее; резолвер as-of двух времён, tie-детект |
| P6.2 | solo | plan-run (manual) | frontier/high | — | НАЛОГИ — несущее; норматив `research/31` (Δ1 инкрементальная модель шкал) |
| P6.3 | solo | plan-run (manual) | frontier/high | — | НАЛОГИ — несущее; норматив `research/31 §4–§5` (округление/накопители) |
| P6.4 | solo | plan-run (manual) | implementation/high | — | тест-контур = DoD фазы; не батчится: golden-lane двух диалектов — объём сессии |
| P7.1 | solo | plan-run (manual) | implementation/high | входные gates P7 | Финансовая атомарность, SQLite/PG и exact tax journal по dossier; открытые реализации pinned. |
| P7.3 | solo | plan-exec | implementation/medium | входные gates P7 | Документные H/P contracts из замороженного канона; до P7.2. |
| P7.2 | solo | plan-run (manual) | implementation/high | входные gates P7 | Host composition, manifest и UI/MCP/PDP integration; после P7.3. |
| P7.4 | solo | plan-run (manual) | implementation/high | входные gates P7 | Offline queue/fiscal recovery и SDK-product integration; внешние milestones по receipts. |
| P7.5 | solo | plan-run (manual) | implementation/medium | D67 SDK scope | SDK contract/validator/negative corpus; external acceptance deferred вне плана. |
| P7.6 | solo | plan-run (manual) | implementation/high | входные gates P7 | Pinned TUF/apply/ETL contracts; production readiness по X5/product evidence. |
| P7.7 | solo | plan-run (manual) | implementation/high | входные gates P7 | Soak/restore/redaction tests и измеримые R/F gates. |
| P7.8 | solo | plan-run (manual) | implementation/high | входные gates P7 | Developer kit/public compatibility и внешние platform gates. |

**Актуальная граница:** P7.1/P7.2/P7.3 GREEN; P7.4 closed-deviations по D64.
P7.5 закрывается SDK-only по D67; P7.6–P7.8 не исполнены; product/hardware gates сохранены в `phases/P7/P7.md`.
Исторические launch-примеры ниже не являются Next. Refresh D65/D66 сводит дизайн
с явными исключениями проверки из D66. Следующий шаг — `task:plan-audit ERP-IMPL design`; GREEN должен совпасть
с текущим fingerprint до нового execution. P7.5 SDK-only закрыт по D67; новый audit GREEN для изменённого fingerprint не заявляется.

## Исторические launch-block'и закрытых групп

### P1.0 — переезд SSOT плана в репо (solo, ПЕРВЫЙ запуск волны)

| Параметр | Значение |
|:--|:--|
| Model class | implementation |
| Effort | medium — открытых design-решений нет: форма правки задана D29 и `research/32 §7` |
| Capabilities | — |
| Context | cold-start — plan-step: plan.md §5 D29 + §2 Execution Rules → phases/P1/P1.md P1.0 → research/32-P1-writesite-conflict.md |
| Суть | Дом плана переезжает в `erp-sdk/plans/ERP-IMPL/`; пути живых носителей — репо-относительные. Предусловие закрытия P1.1 |

```
$ task:plan-exec ERP-IMPL P1.0

РЕЖИМ: исполнение нового item'а P1.0 (заведён ре-дизайном 2026-07-28, D29) — не реопен и не детализация
ВХОД: plans/ERP-IMPL/plan.md → §5 D29 (решение + Consequences) и §2 Execution Rules (граница живого/исторического); plans/ERP-IMPL/research/32-P1-writesite-conflict.md → §6 замеры, §7 граница правки
СКОУП: 1) две механические замены vault-путей на репо-относительные в живых носителях; 2) Meta Home → repo:…; 3) plans/ACTIVE.md; 4) plansDirectory в .claude/settings.json; 5) .claude/settings.local.json в .gitignore; 6) первый коммит plans/ в git репо; 7) бухгалтерия закрытия — уже в репо-копии
НЕ ТРОГАТЬ: исторические носители (plan.md §5/§6 и блоки `## Audit …`, brief/, research/, findings/); vault-копию не удалять; plans/erp/** содержательно не править (D2); чужой канон swissknifeman (OQ-8/D30) — не этим item'ом; код монорепо (P1.1+); .claude/ кроме settings.json
```

### B1a — bootstrap монорепо, часть 1 (P1.1–P1.5)

| Параметр | Значение |
|:--|:--|
| Model class | implementation |
| Effort | medium — детерминированный scaffold по готовым блюпринтам |
| Capabilities | — |
| Context | cold-start: plan.md → roadmap.md → phases/P1/P1.md → findings/INDEX.md |
| Суть | Серия P1.1–P1.5 одной сессией; порядок жёсткий 0.1→0.5; P1.2 начинает с гейта свежести фактуры (D22) |

```
$ task:plan-exec ERP-IMPL P1.1 P1.2 P1.3 P1.4 P1.5
```

### P1.6 — ⛔ ГЕЙТ-0 (solo, первый после B1a)

| Параметр | Значение |
|:--|:--|
| Model class | frontier |
| Effort | high — открытое design-решение (выбор пути линтования), цена ошибки распространяется на P4–P6 |
| Capabilities | — |
| Context | cold-start: plan.md §3+§5 D21/D31/D32 → phases/P1/P1.md item P1.6 → research/33-P1.6-lint-contour.md → findings/RAG-P1.6-workspace-contour.md → RAG-P1-custom-lint.md → BP-P1-lints.md |
| Суть | Три пробы ГЕЙТ-0 (оба конфликта), вердикт по трём исходам, автономный контур линтов + guard-«канарейка»; исход (3) → `🔴 Blocked` + OQ-7 владельцу |

```
$ task:plan-run ERP-IMPL P1.6
```

### B1b — bootstrap монорепо, часть 2 (P1.7–P1.8)

| Параметр | Значение |
|:--|:--|
| Model class | implementation |
| Effort | medium — версионные лейны и правила PR по готовому ТЗ |
| Capabilities | — |
| Context | cold-start: plan.md → roadmap.md → phases/P1/P1.md |
| Суть | Пара P1.7–P1.8 одной сессией, после закрытия P1.6 |

```
$ task:plan-exec ERP-IMPL P1.7 P1.8
```

### P1.11 — примеры SDK (solo, после P1.10)

| Параметр | Значение |
|:--|:--|
| Model class | implementation |
| Effort | medium |
| Context | `plan.md` → `phases/P1/P1.md` → `phases/P1/P1.11.md` → bundle/state |
| Суть | Создать два примера и добавить их в `workspace:`. Корень уже резолвится; это пункт покрытия канона. |

```text
$ task:plan-exec ERP-IMPL P1.11
```

Перед исполнением сверить `pubspec.yaml` и `findings/2026-09-23-readiness-refresh.md`; не удалять `tools/dep_graph_check`, добавленный P1.6.

### Механические PoC P2 — P2.1, B2M и B2UI (D37)

P2.1 запускается отдельно, P2.5–P2.9 и P2.21–P2.22 — двумя формальными Task Batch. Codex не предоставляет исполняемый `Workflow({scriptPath})` carrier для прежнего W1. Для каждой группы используйте точную native-команду из `execution-sheet.md`; каждый PoC сохраняет собственные Validation, вердикт и гейт закрытия.

### B2 — UI-стек (P2.14–P2.15)

| Параметр | Значение |
|:--|:--|
| Model class | implementation |
| Effort | high — вердикт влияет на клиентский слой, решение зафиксировано RAG |
| Capabilities | — |
| Context | cold-start: plan.md → roadmap.md → phases/P2/P2.md |
| Суть | Пара SP-14/SP-15 одной manual-сессией; P2.14 производит `findings/P2-volume-model.md` — предусловие P3.2 |

```
$ task:plan-run ERP-IMPL P2.14 P2.15
```

### S3 — design-контракты P3, одна сессия и два вызова (P3.1, P3.3)

| Параметр | Значение |
|:--|:--|
| Model class | implementation |
| Effort | medium — документы-контракты по прописанным дырам 00 §12.2 |
| Capabilities | — |
| Context | cold-start: plan.md → roadmap.md → phases/P3/P3.md |
| Суть | P3.1 и P3.3 идут в одной Codex GPT-6 Sol-сессии, но двумя отдельными `plan-exec`: ID не соседние, формальный Batch Task запрещён. **P3.2 позже** — ждёт P2.14/P2.17 |

```text
$ task:plan-exec ERP-IMPL P3.1
# после закрытия P3.1, в этой же сессии:
$ task:plan-exec ERP-IMPL P3.3
```

### Типовой solo-item (все прочие строки таблицы)

Модель/effort — строго из §3 Routing и `execution-sheet.md`; для Codex `implementation = GPT-6 Sol`, `frontier = GPT-6 Astra`. Terra, Composer и Claude не выбирать (D36–D38). Grok 4.7/high — только после исправления Cursor Task selectors и effort-capture, публикации skills в Cursor, проверки route evidence и пилота (D38); 4.6 и GPT-5.6 Sol не подтверждены как выгодная замена.

```
$ task:plan-run ERP-IMPL <Pn.m>
```

Для строк с `Exec = plan-exec` (P3.2, P5.1, P5.4) — `$ task:plan-exec ERP-IMPL <Pn.m>`.

## Гейты владельца (сводно)

| Где | Что утверждает | Блокирует |
|---|---|---|
| до P1.1 | **D-запись exec-старта волны (D28)** уже принята; P1.0–P1.5 закрыты, повторной авторизации старта не требуется | исторический гейт снят |
| P1.6 (условно) | **OQ-7** — только при исходе (3) ГЕЙТ-0: волна без машинных линт-гейтов, чем заменяем | P1.7+ и пять условных Validation P4–P6 |
| P1.9 | приёмка ADR-раунда #1 (ADR-019/020/022/023) | P2+ (спайки ссылаются на ADR) |
| P1.10 | ADR-раунд #2: ADR-024..096, 4 амендмента, evaluator-placement (OQ-2), счётчик 16/17 | P5.5 (evaluator), правка результата P1.3, счётчик в `dep_graph_check` |
| P7.6 (M3.9) | OQ-3: sqlite3mc вместо SQLCipher (новый D#) | standalone-инсталлятор M3.9 |
| в любой момент | **OQ-6** — приоритет «скорость до первого кода vs полнота дизайна» | ничего не блокирует; ответ меняет объём остатка дизайна |
| после волны | OQ-4: судьба legacy-модуль-доков (вариант б дёшев) | ничего (не на критпути) |

## Точный реестр admissions (D57/D65/D72/D77; новый whole-plan finish впереди)

Группы всех закрытых фаз сохранены для истории и проверки Routing: P1–P8,
64 items / 49 admissions. Добавлены три solo P9: текущий реестр 67 items /
52 admissions; execution admission P9 ждёт нового finish/design GREEN.
P7.5–P7.8 остаются solo с разными outcomes и acceptance.
D67/D68/D70/D71 разрешили локальную SDK разработку; реальные SP-21/X5/AiFina,
product/hardware R/F/SP и platform donor receipts остаются deferred/unaccepted
в backlog и acceptance contracts. Эти внешние зависимости не образуют блокирующий
цикл SDK разработки. D64 не подтверждает product build readiness.
Текущий следующий шаг — новый `task:plan-design ERP-IMPL finish` для P9,
затем независимый `task:plan-audit ERP-IMPL design`.

<!-- execution-sheet/v1 -->

| Command | Model class/effort | Review |
|:--|:--|:--|
| `task:plan-exec ERP-IMPL P1.0` | `implementation/medium` | `full` |
| `task:plan-exec ERP-IMPL P1.1 P1.2 P1.3 P1.4 P1.5` | `implementation/medium` | `light` |
| `task:plan-run ERP-IMPL P1.6` | `frontier/high` | `full` |
| `task:plan-exec ERP-IMPL P1.7 P1.8` | `implementation/medium` | `light` |
| `task:plan-run ERP-IMPL P1.9` | `frontier/high` | `full` |
| `task:plan-run ERP-IMPL P1.10` | `frontier/high` | `full` |
| `task:plan-exec ERP-IMPL P1.11` | `implementation/medium` | `light` |
| `task:plan-exec ERP-IMPL P2.1` | `implementation/medium` | `light` |
| `task:plan-run ERP-IMPL P2.2 P2.3` | `frontier/high` | `full` |
| `task:plan-run ERP-IMPL P2.4` | `implementation/high` | `full` |
| `task:plan-exec ERP-IMPL P2.5 P2.6 P2.7 P2.8 P2.9` | `implementation/medium` | `light` |
| `task:plan-run ERP-IMPL P2.10` | `frontier/high` | `full` |
| `task:plan-run ERP-IMPL P2.11` | `implementation/high` | `full` |
| `task:plan-run ERP-IMPL P2.12 P2.13` | `frontier/high` | `full` |
| `task:plan-run ERP-IMPL P2.14 P2.15` | `implementation/high` | `full` |
| `task:plan-run ERP-IMPL P2.16` | `frontier/high` | `full` |
| `task:plan-run ERP-IMPL P2.17 P2.18` | `frontier/high` | `full` |
| `task:plan-run ERP-IMPL P2.19 P2.20` | `frontier/high` | `full` |
| `task:plan-exec ERP-IMPL P2.21 P2.22` | `implementation/medium` | `light` |
| `task:plan-exec ERP-IMPL P3.1` | `implementation/medium` | `light` |
| `task:plan-exec ERP-IMPL P3.2` | `implementation/medium` | `light` |
| `task:plan-exec ERP-IMPL P3.3` | `implementation/medium` | `light` |
| `task:plan-run ERP-IMPL P4.1` | `implementation/high` | `full` |
| `task:plan-run ERP-IMPL P4.2` | `implementation/high` | `full` |
| `task:plan-run ERP-IMPL P4.3` | `implementation/high` | `full` |
| `task:plan-exec ERP-IMPL P5.1` | `implementation/medium` | `light` |
| `task:plan-run ERP-IMPL P5.2` | `implementation/high` | `full` |
| `task:plan-run ERP-IMPL P5.3` | `frontier/high` | `full` |
| `task:plan-exec ERP-IMPL P5.4` | `implementation/medium` | `light` |
| `task:plan-run ERP-IMPL P5.5` | `frontier/high` | `full` |
| `task:plan-run ERP-IMPL P5.6` | `frontier/high` | `full` |
| `task:plan-run ERP-IMPL P6.1` | `frontier/high` | `full` |
| `task:plan-run ERP-IMPL P6.2` | `frontier/high` | `full` |
| `task:plan-run ERP-IMPL P6.3` | `frontier/high` | `full` |
| `task:plan-run ERP-IMPL P6.4` | `implementation/high` | `full` |
| `task:plan-run ERP-IMPL P7.1` | `implementation/high` | `full` |
| `task:plan-exec ERP-IMPL P7.3` | `implementation/medium` | `light` |
| `task:plan-run ERP-IMPL P7.2` | `implementation/high` | `full` |
| `task:plan-run ERP-IMPL P7.4` | `implementation/high` | `full` |
| `task:plan-run ERP-IMPL P7.5` | `implementation/medium` | `light` |
| `task:plan-run ERP-IMPL P7.6` | `implementation/high` | `full` |
| `task:plan-run ERP-IMPL P7.7` | `implementation/high` | `full` |
| `task:plan-run ERP-IMPL P7.8` | `implementation/high` | `full` |
| `task:plan-run ERP-IMPL P8.1` | `implementation/high` | `light` |
| `task:plan-run ERP-IMPL P8.2` | `frontier/high` | `full` |
| `task:plan-run ERP-IMPL P8.3` | `frontier/high` | `full` |
| `task:plan-run ERP-IMPL P8.4` | `frontier/high` | `full` |
| `task:plan-run ERP-IMPL P8.5` | `frontier/high` | `full` |
| `task:plan-run ERP-IMPL P8.6` | `frontier/high` | `full` |
| `task:plan-run ERP-IMPL P9.1` | `implementation/high` | `full` |
| `task:plan-run ERP-IMPL P9.2` | `implementation/high` | `full` |
| `task:plan-run ERP-IMPL P9.3` | `implementation/high` | `full` |
