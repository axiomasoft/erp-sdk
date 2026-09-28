# Roadmap исполнения — ERP-IMPL

<!-- Пересобран `plan-design ERP-IMPL finish` 2026-07-27 (v0.3.0) — последним шагом, на чистом
     плане, после закрытия 10 Major + 7 Minor аудита; точечно доправлен вторым свипом `finish`
     2026-07-28 (v0.3.1, находки A4/A8/n1 захода 2 + пред-гейт 1). Отвечает на «какую команду дальше?» без
     анализа всего плана. Живой документ: закрытие фазы / re-design обновляет таблицу
     (+строка в Update Log плана). Roadmap НЕ переопределяет §3 Routing (модели/effort/Exec) —
     только группирует запуски; Batch-ids B1a/B1b/W1/B2/B3 — carrier в §3 (колонка Batch). -->

**Обновлён:** 2026-07-28 · **Соответствует plan.md:** v0.4.0 (Design Passes 3/3 + `finish` ×2 + ре-дизайн P1.1 → D29/D30)

## Пред-гейты волны (до первой команды исполнения)

1. ✅ **`plan-audit ERP-IMPL design` пройден.** Заход 1 (2026-07-27) — `RED`, находки закрыты
   `finish`'ем 2026-07-27 (D20–D26). Заход 2 (2026-07-27) — **`ATTENTION`** (8 Minor + 3 Nit,
   бухгалтерия плана), закрыты вторым свипом `finish` 2026-07-28 (D27). Гейт удовлетворён:
   требовался вердикт `GREEN`/`ATTENTION`; третий заход не назначается.
2. ✅ **Exec-старт авторизован** — D28 (2026-07-28): владелец снял гейт D12 (WIP-limit оркестра
   `2026.07.17-AXIOMA-ORCHESTRA`), первая команда — серия B1a.
3. **⏱ Гейт свежести фактуры (D22).** Последняя RAG-пересверка стека — **2026-07-27** (P8.1).
   **Если** между этой датой и фактическим exec-стартом прошло **> 30 дней** — пины считаются
   `[UNVERIFIED]`, и пересверка повторяется ДО P1.2 (шаг 0 в Code Guidance P1.2). Проверку делает
   исполнитель, не владелец.
4. **Перед группой W1** (спайки P2) — авторинг `workflows/wf-erp-impl-spikes.js`
   (`task:make-workflow`, frontier/high). **Ручное item-by-item исполнение W1 НЕ легально**
   (D26, DoR P2) — до скрипта запускаются только solo-items P2.
5. Переезд SSOT плана в `erp-sdk/plans/ERP-IMPL/` — **не пред-гейт владельца, а отдельный
   item P1.0, открывающий волну** (D29 `supersedes` тайминг D22(а): канон `plan-protocol` §12
   привязывает переезд к exec-старту, а не к первому коду модулей). Из шага 0 P4.1 переезд снят.
   **P1.0 исполняется ПЕРВЫМ** — до закрытия P1.1: пока дом плана в Brain, closure-гейт
   `pre_final` структурно даёт `block:ACCEPTANCE_NOT_PUBLIC` (`research/32-P1-writesite-conflict.md`).

## Карта исполнения

| Item | Batch | Запуск | Model/Thinking | Гейт владельца | Примечание |
|---|---|---|---|---|---|
| P1.0 | solo | plan-exec | implementation/medium | — | **переезд SSOT плана в репо (D29)** — открывает волну; solo: трогает пути во всех фазах и переключает дом плана, а B1a закрывается уже в новом доме |
| P1.1 | B1a | plan-exec серия | implementation/medium | ✅ D-запись exec-старта (D28) | каркас в существующем репо `erp-sdk` (D13); код-дифф `c6a8835` уже выполнен — остаётся закрытие, строго после P1.0 |
| P1.2 | B1a | ↑ | implementation/medium | — | **шаг 0 — гейт свежести фактуры (D22)**; пины: `RAG-P1-stack-melos.md` + дельты `RAG-P8-stack-recheck.md`; сверка `decimal` |
| P1.3 | B1a | ↑ | implementation/medium | — | 16 пакетов + 5 contracts; счётчик 16/17 добьёт P1.10 |
| P1.4 | B1a | ↑ | implementation/medium | — | CLAUDE.md/AGENTS.md инварианты I1–I12 |
| P1.5 | B1a | ↑ | implementation/medium | — | CI-лейны по `BP-P1-ci-workflows.md`; **PG-лейн блокирующий**, `continue-on-error` запрещён (M-5) |
| **P1.11** | solo | plan-exec | implementation/medium | — | **ИСПОЛНЯЕТСЯ ПЕРВЫМ после B1a** (D33): замыкание корневого `workspace:` — два скелета `examples/*` + список по факту. Solo: пока корень не резолвится, ни одна Validation P1.6 неисполнима; в B1b не сводится — тот идёт после гейт-item'а |
| P1.6 | solo | plan-run (manual) | **frontier/high** | ⚠️ **условный: OQ-7** при исходе (3) | ⛔ ГЕЙТ-0 — выведен из батча (D21): ДВА конфликта, один вердикт (D31) + guard-«канарейка» линтов; исход «оба пути провалились» → `🔴 Blocked` + эскалация, НЕ `🟠`. Предусловие — закрытый P1.11 |
| P1.7 | B1b | plan-exec серия | implementation/medium | — | version lanes D34; идёт ПОСЛЕ P1.6 (порядок 0.1→0.8 жёсткий) |
| P1.8 | B1b | ↑ | implementation/medium | — | PR-template/branch-правила (+ ревью-чеклист, если сработал вариант (б) OQ-7) |
| P1.9 | solo | plan-run (manual) | frontier/high | ✅ приёмка ADR-раунда #1 | не батчится: owner-гейт внутри item'а (ADR accepted — решения владельца) |
| P1.10 | solo | plan-run (manual) | frontier/high | ✅ ADR-раунд #2 + evaluator-placement | не батчится: несущий раунд — закрывает OQ-2, фиксирует счётчик пакетов; держит P5.5, правку результата P1.3 и счётчик в `dep_graph_check` (M-4) |
| P2.1 | W1 | workflow | implementation/medium | — | SP-1 mcp_dart PoC — независимый scope |
| P2.2 | solo | plan-run (manual) | frontier/high | — | SP-2, несущий R-3 — в батчи не сводить |
| P2.3 | solo | plan-run (manual) | frontier/high | — | SP-3, несущий R-3; после P2.2 (QueryBuilder поверх изолятора) |
| P2.4 | solo | plan-run (manual) | **implementation/high** | — | SP-4 НДС-округление → задаёт Rounding Contract T5 (норматив P6.3): **выведен из W1** — фискальная арифметика не батчится под `light` (M8, D6-инвариант §9) |
| P2.5 | W1 | workflow | implementation/medium | — | SP-5 reversal linkage |
| P2.6 | W1 | workflow | implementation/medium | — | SP-6 EventBus — вердикт нужен P4.2 |
| P2.7 | W1 | workflow | implementation/medium | — | SP-7 Riverpod — вердикт нужен P4.3 |
| P2.8 | W1 | workflow | implementation/medium | — | SP-8 LLMProvider |
| P2.9 | W1 | workflow | implementation/medium | — | SP-9 custom-lint батарея (обе ветви `no_temporal_update`, M-3) |
| P2.10 | solo | plan-run (manual) | frontier/high | — | SP-10 temporal, несущий; вход P5.3 (+эксперимент 6b research/22) |
| P2.11 | solo | plan-run (manual) | frontier/high | — | SP-11 латентность резолвера, несущий; вход P6.1 |
| P2.12 | solo | plan-run (manual) | frontier/high | — | SP-12 RLS, несущий; вход P5.5 |
| P2.13 | solo | plan-run (manual) | frontier/high | — | SP-13 PDP-латентность, несущий; бюджеты доказываются на volume-model, не на синтетике (M-12) |
| P2.14 | B2 | plan-run серия | implementation/high | — | SP-14 UI-grid + **`findings/P2-volume-model.md`** — предусловие P3.2; пара однородна (UI-стек) |
| P2.15 | B2 | ↑ | implementation/high | — | SP-15 token codegen |
| P2.16 | solo | plan-run (manual) | frontier/high | — | SP-16 i18n-freeze, несущий: план Б ДО фриза схемы |
| P2.17 | solo | plan-run (manual) | frontier/high | — | SP-17 perf-базлайн UV-10 + повторяемый harness (D7) — предусловие P3.2 |
| P2.18 | solo | plan-run (manual) | frontier/high | — | SP-18 PDP-inject в metric-SQL, несущий; вход P5.6 |
| P2.19 | solo | plan-run (manual) | frontier/high | — | SP-19 оркестрация: латентность+детерминизм |
| P2.20 | solo | plan-run (manual) | frontier/high | — | SP-20 trace-grounded explanation + injection-corpus |
| P2.21 | W1 | workflow | implementation/medium | — | SP-UI-1 AXF-компилятор PoC |
| P2.22 | W1 | workflow | implementation/medium | — | SP-27 ObservabilitySink-PoC — вердикт нужен P4.1 |
| P3.1 | B3 | plan-exec серия | implementation/medium | — | H9 Sync Contract; исполним сразу после P1 |
| P3.2 | solo | plan-exec | implementation/medium | — | H10 Test&Perf Contract — **ждёт P2.14 и P2.17** (потребляет volume-model и методику харнесса, m3/контракт фазы P3); + матрица 13 паритет-ловушек (M-7) |
| P3.3 | B3 | ↑ | implementation/medium | — | auto-update+подпись (RAG на инструментарии при exec); исполним сразу после P1 |
| P4.1 | solo | plan-run (manual) | implementation/high | — | **шаг 0: переезд SSOT плана в репо (D22)**; ДЕНЬГИ — несущее; норматив `research/10`; объём эпика = сессия |
| P4.2 | solo | plan-run (manual) | implementation/high | — | эпик events; не батчится: объём эпика = сессия, сцеплен с P4.1 |
| P4.3 | solo | plan-run (manual) | implementation/high | — | эпик core: PEP-точка + нормативная цепочка middleware; объём эпика = сессия |
| P5.1 | solo | plan-exec | implementation/medium | — | не батчится: соседние items другого маршрута (P4.3/P5.2 — manual) |
| P5.2 | solo | plan-run (manual) | implementation/high | — | единственная точка SQL; **фиксирует D# по OQ-5 ДО первого list-метода** (D24) — без записи item не закрывается |
| P5.3 | solo | plan-run (manual) | frontier/high | — | ТЕМПОРАЛЬНОСТЬ — несущее; норматив `research/22` (Р-6 разрешён P8.3) |
| P5.4 | solo | plan-exec | implementation/medium | — | не батчится: между manual-соседями P5.3/P5.5 |
| P5.5 | solo | plan-run (manual) | frontier/high | — | ПРАВА — несущее; норматив `research/24`; ждёт вердикт OQ-2 (P1.10) |
| P5.6 | solo | plan-run (manual) | implementation/high | — | PDP-inject в отчётность (INV-SEM-2) — периметр изоляции; не батчится |
| P6.1 | solo | plan-run (manual) | frontier/high | — | НАЛОГИ — несущее; резолвер as-of двух времён, tie-детект |
| P6.2 | solo | plan-run (manual) | frontier/high | — | НАЛОГИ — несущее; норматив `research/31` (Δ1 инкрементальная модель шкал) |
| P6.3 | solo | plan-run (manual) | frontier/high | — | НАЛОГИ — несущее; норматив `research/31 §4–§5` (округление/накопители) |
| P6.4 | solo | plan-run (manual) | implementation/high | — | тест-контур = DoD фазы; не батчится: golden-lane двух диалектов — объём сессии |
| P7.1–P7.8 | — | **`plan-design ERP-IMPL P7`** (`Exec = plan-design`, D25) | frontier/high | ✅ OQ-3 (владелец, при P7.6/M3.9) | скелет-индекс IT-5..IT-12: ТЗ не существует, `plan-run` блокируется машиной; каждый item разворачивается в фазу при подходе; P7.5 X5 — тайм-гейт до P7.6/M3.8; P7.6 — cross-plan gate делегата `2026.07.27-AIFINA` (D16), контракт фактов Δ3/Δ4 доведён (D23) |

**Ничего не скрыто:** таблица покрывает все **58 неисполненных items** плана — 50 персональных
строк P1–P6 (включая заведённые 2026-07-28 P1.0 (D29) и P1.11 (D33)) + диапазонная строка
P7.1–P7.8 (8 items). Закрытая фаза P8 (6/6 🟢) в карту не включена намеренно — исполнять нечего;
58 + 6 = 64 items плана (Status Board §4). **Порядок в фазе P1 ≠ нумерация:** после B1a идёт
P1.11, затем P1.6 (D33).

## Готовые launch-block'и групп

### P1.0 — переезд SSOT плана в репо (solo, ПЕРВЫЙ запуск волны)

| Параметр | Значение |
|:--|:--|
| Model class | implementation |
| Effort | medium — открытых design-решений нет: форма правки задана D29 и `research/32 §7` |
| Capabilities | — |
| Context | cold-start — plan-step: plan.md §5 D29 + §2 Execution Rules → phases/P1.md P1.0 → research/32-P1-writesite-conflict.md |
| Суть | Дом плана переезжает в `erp-sdk/plans/ERP-IMPL/`; пути живых носителей — репо-относительные. Предусловие закрытия P1.1 |

```
/task:plan-exec ERP-IMPL P1.0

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
| Context | cold-start: plan.md → roadmap.md → phases/P1.md → findings/INDEX.md |
| Суть | Серия P1.1–P1.5 одной сессией; порядок жёсткий 0.1→0.5; P1.2 начинает с гейта свежести фактуры (D22) |

```
/task:plan-exec ERP-IMPL P1.1 P1.2 P1.3 P1.4 P1.5
```

### P1.11 — замыкание pub workspace (solo, ПЕРВЫМ после B1a)

| Параметр | Значение |
|:--|:--|
| Model class | implementation |
| Effort | medium — открытых решений нет: форма задана `research/33 §1–§2`, Validation детерминированная |
| Capabilities | — |
| Context | same-session — item |
| Суть | Два скелета `examples/*` + `workspace:`-список по факту → первый за волну зелёный корневой `dart pub get`; предусловие P1.6 |

```
/task:plan-exec ERP-IMPL P1.11

РЕЖИМ: исполнение нового item'а P1.11 (заведён ре-дизайном 2026-07-28, D33) — не реопен и не детализация
ВХОД: plans/ERP-IMPL/phases/P1.md → item P1.11 целиком; plans/ERP-IMPL/research/33-P1.6-lint-contour.md §1–§2 (карта членства workspace, почему item отдельный); plans/ERP-IMPL/findings/BP-P1-repo-skeleton.md §4 (шаблон пакета-скелета)
СКОУП: 1) `examples/example_plugin` — скелет по шаблону, зависимость только на `axioma_module_api`; 2) `examples/playground_app` — скелет ЧИСТЫМ Dart, без flutter-зависимости; 3) секция `workspace:` корневого `pubspec.yaml` — снять `tools/axioma_lints` (навсегда, D31) и `tools/dep_graph_check` (вернёт P1.6), оставить комментарий с причиной; 4) прогнать Validation item'а (корневой `dart pub get`, melos analyze/format/test:unit)
НЕ ТРОГАТЬ: `tools/**` (P1.6) · остальные секции корневого `pubspec.yaml` — melos-секция, dev-deps, скрипты (P1.2) · 21 пакет `packages/*`/`contracts/*` (P1.3) · `.github/workflows/**` (P1.5/P1.6) · `plans/erp/**` (D2)
```

### P1.6 — ⛔ ГЕЙТ-0 (solo, после P1.11, перед B1b)

| Параметр | Значение |
|:--|:--|
| Model class | frontier |
| Effort | high — открытое design-решение (выбор пути линтования), цена ошибки распространяется на P4–P6 |
| Capabilities | — |
| Context | cold-start: plan.md §3+§5 D21/D31/D32 → phases/P1.md item P1.6 → research/33-P1.6-lint-contour.md → findings/RAG-P1.6-workspace-contour.md → RAG-P1-custom-lint.md → BP-P1-lints.md |
| Суть | Три пробы ГЕЙТ-0 (оба конфликта), вердикт по трём исходам, автономный контур линтов + guard-«канарейка»; исход (3) → `🔴 Blocked` + OQ-7 владельцу |

```
/model opus
/effort high
/task:plan-run ERP-IMPL P1.6
```

### B1b — bootstrap монорепо, часть 2 (P1.7–P1.8)

| Параметр | Значение |
|:--|:--|
| Model class | implementation |
| Effort | medium — версионные лейны и правила PR по готовому ТЗ |
| Capabilities | — |
| Context | cold-start: plan.md → roadmap.md → phases/P1.md |
| Суть | Пара P1.7–P1.8 одной сессией, после закрытия P1.6 |

```
/task:plan-exec ERP-IMPL P1.7 P1.8
```

### W1 — спайки-механики P2 (P2.1, P2.5–P2.9, P2.21–P2.22)

**Скрипт `workflows/wf-erp-impl-spikes.js` пока НЕ существует** — авторится ПЕРЕД запуском
(`task:make-workflow`, frontier/high; пред-гейт 4). Ручное item-by-item исполнение группы
не легально (D26).

| Параметр | Значение |
|:--|:--|
| Model class | implementation (per-item внутри скрипта — по §3 Routing) |
| Effort | medium |
| Capabilities | `command.subagents`, `command.workflow-carrier` |
| Context | NEW SESSION, cold-start: plan.md → roadmap.md → phases/P2.md → findings/INDEX.md |
| Суть | 8 независимых спайков одним оркестрованным прогоном; вердикты SP-6/SP-7/SP-27 — входы P4.1–P4.3 |

```
Workflow({scriptPath: "plans/ERP-IMPL/workflows/wf-erp-impl-spikes.js"})
```

### B2 — UI-стек (P2.14–P2.15)

| Параметр | Значение |
|:--|:--|
| Model class | implementation |
| Effort | high — вердикт влияет на клиентский слой, решение зафиксировано RAG |
| Capabilities | — |
| Context | cold-start: plan.md → roadmap.md → phases/P2.md |
| Суть | Пара SP-14/SP-15 одной manual-сессией; P2.14 производит `findings/P2-volume-model.md` — предусловие P3.2 |

```
/model sonnet
/effort high
/task:plan-run ERP-IMPL P2.14 P2.15
```

### B3 — design-контракты P3, исполнимые сразу (P3.1, P3.3)

| Параметр | Значение |
|:--|:--|
| Model class | implementation |
| Effort | medium — документы-контракты по прописанным дырам 00 §12.2 |
| Capabilities | — |
| Context | cold-start: plan.md → roadmap.md → phases/P3.md |
| Суть | Пара P3.1/P3.3 одной сессией; параллельный трек, не блокирует P4. **P3.2 в батч не входит** — ждёт P2.14/P2.17 |

```
/task:plan-exec ERP-IMPL P3.1 P3.3
```

### Типовой solo-item (все прочие строки таблицы)

Модель/effort — СТРОГО из §3 Routing строки item'а (roadmap их не переопределяет):

```
/model <fable|opus — frontier · sonnet — implementation>
/effort high
/task:plan-run ERP-IMPL <Pn.m>
```

Для строк с `Exec = plan-exec` (P3.2, P5.1, P5.4) — `/task:plan-exec ERP-IMPL <Pn.m>`.

## Гейты владельца (сводно)

| Где | Что утверждает | Блокирует |
|---|---|---|
| до P1.1 | **D-запись exec-старта волны (D12)** — единственный оставшийся гейт; вердикт `plan-audit ERP-IMPL design` получен (заход 2, `ATTENTION`, находки закрыты) | всё исполнение P1–P7 |
| P1.6 (условно) | **OQ-7** — только при исходе (3) ГЕЙТ-0: волна без машинных линт-гейтов, чем заменяем | P1.7+ и пять условных Validation P4–P6 |
| P1.9 | приёмка ADR-раунда #1 (ADR-019/020/022/023) | P2+ (спайки ссылаются на ADR) |
| P1.10 | ADR-раунд #2: ADR-024..096, 4 амендмента, evaluator-placement (OQ-2), счётчик 16/17 | P5.5 (evaluator), правка результата P1.3, счётчик в `dep_graph_check` |
| P7.6 (M3.9) | OQ-3: sqlite3mc вместо SQLCipher (новый D#) | standalone-инсталлятор M3.9 |
| в любой момент | **OQ-6** — приоритет «скорость до первого кода vs полнота дизайна» | ничего не блокирует; ответ меняет объём остатка дизайна |
| после волны | OQ-4: судьба legacy-модуль-доков (вариант б дёшев) | ничего (не на критпути) |
