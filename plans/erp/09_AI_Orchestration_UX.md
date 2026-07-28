---
title: "09 — AI Orchestration UX: диалоговый контур axioma_assistant"
project: Axioma (AxiomaErpSdk / AiFina / AiResto / Regulatory Cloud)
type: design-spec
status: reviewed (RV-9 2026-07-08, правки внесены; F-09 2026-07-08 — создана; research U10 ✅ Perplexity LIVE + adversarial)
created: 2026-07-08
inputs: [00_MASTER_PLAN_V3, 01_Data_Model_and_Tax_Engine, 02_Codebase_Architecture, 04_UI_Shell_and_Interface, 05_Design_System, 06_Roles_and_Access, 07_Internationalization, 08_Reporting_Semantic_Layer, U10_agentic_ux, U3_owner_first_ux]
tags: [axioma, ai-assistant, agentic-ux, orchestration, autonomy-tier, structured-confirmation, explainability, trace-grounded, prompt-injection, offline-degradation, trust-calibration, dialogue-locale]
---

# 09. AI Orchestration UX

> **Назначение.** Самодостаточный канон **диалогового контура `axioma_assistant`**: как
> AI-копилот взаимодействует с владельцем бизнеса и командой. Определяет: **лестницу автономии
> Tier 0–3** (формализация INV-ASK-1 04 §7 + ADR-010 в per-ability org-конфигурируемую модель),
> **structured-confirmation-контракт** (obligation `confirm` реализован), **объяснимость из
> структурного trace** (P10-дисциплина — не из LLM), **anomaly-карточки → команды command-bus**,
> **multi-tool оркестрацию** (planner/router/executor/verifier + progress-state), **офлайн-
> деградацию AI** (04 §2.3, роль `ai` 05 §4.1), инвариант **«права AI ⊆ прав инициатора»**
> (06/ADR-010), границу **prompt-injection** (tool-output/документ = untrusted data, не instruction)
> и **локаль диалога** (07 §4 — uiLanguage). Документ достаточен для генерации ТЗ реализации
> **без чтения переписки**.
>
> **Место в каноне.** Подчиняется `00_MASTER_PLAN_V3.md` (решения, борды, инварианты §3.4) и
> опирается на: `04` §7 (INV-ASK-1, INV-DRILL-1, anomaly-card, ask-AI зона), §2.3 (офлайн AI,
> `ShellRuntimeState.connected`); `06` §4.2/§4.3/§6.3 (PDP-контекст `actor_kind`/`ai_tier`/
> `confirmation_present`, MCP tier-gate, obligation `confirm`, `explain_access` Tier 0, «actor `ai`
> никогда не субъект»); `08` §4 (`SemanticQuery {describe·validate·run}`, explanation-data — вход
> объяснимости и drill); `01` §3.7 (evaluation trace `calculate()`); `05` §4.1 (intent-роль `ai`,
> `fin.draftAi`, anomaly-card визуал); `07` §4 (`LocaleContext` — uiLanguage диалога). Спорные
> развилки — §12; новые ADR — §13; ретро-дельты в 01/02/04/05 — §11 (нормативный канон).
>
> **Research-грунт.** `research/U10_agentic_ux.md` (5 запросов Perplexity LIVE 2026-07-08 + adversarial-
> пасс failure-modes AI-копилотов в бухгалтерии/ERP) + `U3_owner_first_ux`. Внешние факты — из U10 с
> источником; `[UNVERIFIED]` — в реестр 00 §12.3.

---

## 0. TL;DR

1. **Ассистент — подчинённый, не UI.** Человек заявляет намерение, агент готовит/стейджит; авторитет
   на write остаётся у человека («automate the mechanics, never the authority» — U10 §0). Стадии
   `draft → staged → awaiting signoff → executed` не схлопываются в одно непрозрачное действие.
2. **Оркестрация — control-layer, живёт в `axioma_assistant` (сублой `orchestration/`), НЕ новый
   модуль (16 = 16).** Пять концернов: planner / router / executor / verifier / UX-state (U10 §3).
   LLM — инжектируемая capability (DI продуктового SDK, росс. облачная модель D4), НЕ ядро цикла →
   детерминированная часть оркестрации переживает офлайн (D54/ADR-068).
3. **Лестница автономии Tier 0–3 = per-ability org-max-tier через политики PDP, НЕ глобальный
   слайдер** (U10 §4). Tier 0 read/explain/simulate (всегда, на любом tier, помечено «не проведено») ·
   Tier 1 create-draft (без confirmation, заперт в `draft`, 06 §6.3) · Tier 2 write → **structured
   confirmation** · Tier 3 auto-act — RV-9: obligation `confirm` = **standing pre-authorization**
   (org-opt-in + per-ability потолок + post-hoc review-очередь + обратимость, §3.1). **Исполнение
   денег (`payment.execute`/`bank.transfer.*`/`payment.settle`) AI недоступно на ЛЮБОМ tier; draft
   платежа — Tier 1, исполняет человек** (ADR-010, D10) — enforced флагом `ai_forbidden` каталога
   abilities (06 §2.2, RV-9), не значением tier (D55/ADR-069).
4. **Structured confirmation, не «слепой OK» (U10 §1).** Confirmation = ревью конкретных inspectable-
   изменений: diff «before/after», per-scope accept (весь батч ИЛИ выбор позиций), top-level impact,
   action-labeled кнопки. Реализует obligation `confirm` (06 §4.3) — барьер на PDP, не на UI
   (D56/ADR-070).
5. **Объяснимость — из структурного trace, не из LLM (P10-дисциплина, U10 §2/§5).** Explanation =
   `SemanticQuery.explanation` (08 §4) ⊕ `calculate()` evaluation-trace (01 §3.7) ⊕ `authz.explain()`
   (06). Каждое число в ответе несёт drill до первички (INV-DRILL-1). Убивает **hallucinated numbers**
   (U10 §5) by construction (D57/ADR-071).
6. **Граница prompt-injection (U10 §5, adversarial).** Tier и scope действия деривируются ТОЛЬКО из
   аутентифицированной сессии инициатора. Вывод инструмента и **контент документа** (memo/инвойс/
   договор) — untrusted data, НИКОГДА не instruction: не поднимает tier, не расширяет scope
   (D59/ADR-073, амендмент ADR-010).
7. **Офлайн — «сжать обещание, не притворяться» (U10 §3).** Silent fallback запрещён: capability-
   banner всегда отражает `ShellRuntimeState.connected` (04 §2.3). MVP-degrade = детерминированный
   L2 (command-palette/шаблоны/cached/queued); on-device small-model L1 — deferred (UV-5)
   (D58/ADR-072).
8. **Structured trace, не NL-чат.** Каждый turn + tool-call пишется в `ai_action_trace` (tool, args-
   hash, plan-step, verdict, `authz_trace_ref`, `explanation_ref`) — audit + substrate trust-
   calibration (U10 §4/§5). Все `ai_*` — append-only/audit-class, не несущие → DoD-safe (07 §10.4)
   (Δ01-9).

---

## 1. Принципы диалогового контура

| # | Принцип | Основание |
|:--|:--|:--|
| AP1 | **Агент-подчинённый.** Намерение — человека; агент готовит/исполняет механику после подтверждения; авторитет write остаётся у человека. | U10 §0 |
| AP2 | **Права AI ⊆ прав инициатора, всегда.** actor=`ai` никогда не субъект прав сам по себе; решение — PDP инициатора; tier сужает дальше. | 06 §4.2/§6.3; ADR-010 |
| AP3 | **Tier → confirmation-gate.** Уровень автономии определяет наличие барьера: Tier ≥ 2 → obligation `confirm` на PDP. Не UI-вежливость — контракт решения. | 04 INV-ASK-1; 06 §4.3 |
| AP4 | **Объяснимость из trace, не из LLM (P10).** «Почему это число / почему AI не смог» отвечается обходом графа определений и trace, не генерацией. | 06 §6.3; U10 §2; 08 §4 |
| AP5 | **Числа только с data-binding.** Всякое число в ответе трассируемо к source_entries (drill INV-DRILL-1); нет «числа из модели». Против hallucinated numbers. | U10 §5; 08 §4 |
| AP6 | **Untrusted-boundary.** Вывод tool'а и контент документа — данные, не инструкции; tier/scope только из сессии инициатора. Против prompt-injection. | U10 §5 |
| AP7 | **Confirmation — ревью изменений, не согласие «на AI».** diff + per-scope + impact + action-label; минимизировать слепой OK. | U10 §1 |
| AP8 | **Оркестрация — control-layer.** Явные stop-conditions; shallow planner + executors; progress как state-machine, не token-stream. | U10 §3 |
| AP9 | **Офлайн — явная деградация.** Capability-banner отражает runtime-state; degrade сжимает обещание, не притворяется. Silent fallback запрещён. | 04 §2.3; U10 §3 |
| AP10 | **Money-exclusion.** RV-9: исполнение денег (execution-class: `payment.execute`/`bank.transfer.*`/`payment.settle`) недоступно AI на любом tier — флаг `ai_forbidden` каталога abilities (06 §2.2), не значение tier; draft-стадия — Tier 1, исполняет человек. | ADR-010/D10 |
| AP11 | **Диалог ≠ данные ≠ дисплей.** Язык диалога = `uiLanguage`; канонические метки записей/audit/правил — data-language; рендер подтверждаемых значений — display-language. | 07 §4; U10 §6 |
| AP12 | **Всё трассируемо.** Turn + tool-call = structured `ai_action_trace`, не только NL-чат — audit и trust-calibration. | U10 §5; 06 sys_audit_record |

---

## 2. Архитектура: где живёт оркестрация

### 2.1 Решение — сублой `orchestration/` в `axioma_assistant`, НЕ новый модуль

Оркестрация — **сублой внутри `axioma_assistant`** (`packages/axioma_assistant/lib/src/
orchestration/`). **Модуль НЕ новый — 16 пакетов остаются 16** (D54/ADR-068). Обоснование:

- `axioma_assistant` уже владеет AI-диалоговым концерном (модуль AI/AS-слоя, D30; в графе ниже
  `axioma_mcp` — 00 §4.2) → оркестрация ложится в него без нового пакета и без инверсии слоёв.
- LLM — **инжектируемая capability** (DI продуктового SDK, росс. облачная модель D4/D16), НЕ ядро
  цикла. Planner/router/executor/verifier — детерминированный control-layer (U10 §3); LLM зовётся
  как один шаг executor'а → часть поведения переживает офлайн (§7, AP9).
- Tool-поверхность — в `axioma_mcp` (MCP-tools: metric-tool 08 §4, `explain_tax` 01/00, `explain_access`
  06 §6.3). Оркестратор — **клиент** MCP-tools + гранёй `Authz` (06) + `SemanticQuery` (08) +
  `LocaleContext` (07); всё вниз по графу, цикла нет.
- Отклонённая альтернатива «`axioma_orchestrator` = модуль #17» (§12 F-09.1): бамп 16→17 — wide-blast
  без выгоды (Rule of Three не сработал — один диалоговый концерн, `axioma_assistant` уже владеет им).

### 2.2 Пять концернов и швы (U10 §3)

```
                        ┌──── planner   — intent → компактный task-DAG (не hidden CoT)
 axioma_assistant       ├──── router    — local / cloud-LLM / deterministic (latency/privacy/conn)
  └ orchestration/      ├──── executor  — tool-call (typed schema + idempotency key)
     │                  ├──── verifier  — constraint/stop-condition/redundancy (verify|stop)
     │                  └──── ux_state  — каждый шаг = observable product-state (progress §6)
     │
     ├──→ axioma_mcp    (tools: metric-tool 08 §4 · explain_tax · explain_access 06)
     ├──→ Authz-грань   (06): PDP инициатора + ai_tier + obligation confirm (compile: §3/§4)
     ├──→ SemanticQuery (08 §4): explanation-data + drill (объяснимость §5)
     └──→ LocaleContext (07 §4): uiLanguage диалога (§9)
```

- **Никакого нового contract-пакета:** оркестрация экспортирует обычные интерфейсы `axioma_assistant`;
  contracts/ остаётся 5 (RV-8).
- **Router-приоритет (U10 §3 default):** deterministic shell → local small-model (deferred UV-5) →
  cloud frontier (росс. LLM) → human-confirm для high-stakes. Consistency across tiers — SP-19
  (RV-9: скоуп — control-layer: routing-решение, формирование команды, PDP-исход; генеративный
  текст LLM исключён явно).
- **Executor:** каждый tool-call идемпотентен (idempotency key) и типизирован; write-tools ходят
  ТОЛЬКО через command-bus под PDP инициатора (03 §7.1, 06) — второго write-пути нет.

### 2.3 Три контура деплоя (04 §2)

Оркестрация контур-агностична (модуль не видит `DeployProfile` — 04 §2.3). Отличия — через
`ShellRuntimeState`/capabilities, не `if(deployMode)`:

| Контур | AI-контур | Гейт |
|:--|:--|:--|
| **standalone** | облачная LLM по сети; офлайн → детерминированный L2-degrade (§7); Tier 3 обычно off | `connected` (runtime) |
| **local server** | то же + общий контекст команды | `connected` |
| **cloud** | полный L0; Tier 3 доступен при org-opt-in; local small-model — опц. (UV-5) | `connected` + `ai_tier3_enabled` |

`connected` — из `ShellRuntimeState` (04 §2.1, реактивная грань), НЕ deployCap: banner AI
перевычисляется непрерывно (04 §2.3 — «офлайн → явная причина, не молчаливое исчезновение»).

---

## 3. Лестница автономии Tier 0–3 (формализация INV-ASK-1 + ADR-010)

**Центральный дизайн-объект фазы.** 04 INV-ASK-1 и ADR-010 задают принцип (tier → confirmation);
09 доводит до полной per-ability модели (U10 §4 — per-function autonomy, НЕ глобальный слайдер).

### 3.1 Уровни

| Tier | Класс (U10 §1) | Что | Гейт | Обратимость |
|:--|:--|:--|:--|:--|
| **0** | A: read/analysis/sim | read/explain/simulate; ответ помечен «не проведено» | всегда (любой tier — RV-9) | — (без side-effect) |
| **1** | B: low-risk reversible | create-**draft** (документ/операция в `draft`) | без confirmation, **заперт `resource.state==draft`** (06 §6.3) | сторно/удаление draft |
| **2** | C: high-risk write | провести/мутировать финсостояние (кроме денег) | **obligation `confirm`** (structured confirmation §4) | сторно (append-only 01) |
| **3** | C+: auto-act | автодействие без пошагового pre-confirm | RV-9: obligation `confirm` удовлетворяется **standing pre-authorization** = org-opt-in `subject.org.ai_tier3_enabled` + per-ability потолок `ai_max_tier[ability]` (§3.2, синоним «autonomy-cap») + обязательная post-hoc review-очередь (§4.1) + обратимость; всегда audit | сторно + rollback-playbook (P7) — обязательное условие Tier 3 |

- **Money-exclusion (AP10, INV-ASSIST-3) — RV-9, гранулярность execution-class:** abilities
  **исполнения** денег (`payment.execute`/`bank.transfer.*`/`payment.settle`) исключены из
  AI-набора на всех tier; draft-стадия (`payment.create`, заперт `resource.state==draft`) допустима
  на Tier 1 — исполнение только человеком. Носитель — флаг `ai_forbidden` в `authz_ability`
  (06 §2.2): при регистрации каталога SDK автоприкрепляет guard `context.actor_kind != 'ai'` ко
  всем политикам ai_forbidden-abilities (06 §3.4) — НЕ tier-значение. Даже Tier 3 их не достаёт.
- **ai_tier как атрибут PDP:** `context.ai_tier` (0–3; `0` для actor=user, не null — иначе fail-closed
  гасит человека, 06 §4.2/RV-2 I3). Tier-матрица выражена **политиками, не кодом** (06 §6.3):
  Tier 1 → allow при `resource.state==draft`; Tier 2/3 → obligation `confirm`. RV-9 — как obligation
  удовлетворяется: Tier 2 — интерактивный pre-confirm (§4) ДО исполнения; Tier 3 — **standing
  pre-authorization** (org-opt-in `subject.org.ai_tier3_enabled` + потолок `ai_max_tier[ability]` +
  post-hoc review: `ConfirmationPackage` формируется ВСЕГДА, для Tier 3 доставляется как
  reviewable-артефакт ПОСЛЕ действия + обратимость сторно/rollback-playbook); money-exclusion
  сохраняется на Tier 3 (INV-ASSIST-3). Реконсиляция с 06 INV-AZ-10 — амендмент 06 §9 (RV-9).
- **RV-9 — tier не выбирает planner (анти-injection, INV-ASSIST-5):** per-action `context.ai_tier` =
  детерминированная функция {ability-class, org `ai_max_tier[ability]`, `ai_tier3_enabled`},
  вычисляется PEP/executor'ом ДО чтения какого-либо контента; LLM-planner (читающий untrusted-контент)
  может предлагать КАКУЮ ability вызвать, но никогда её tier (§6.1, §8.2).

### 3.2 Per-ability org-max-tier (U10 §4)

Автономия конфигурируется **per ability-класс**, не одним слайдером: org декларирует максимальный
tier, до которого AI допущен для данной ability. Реализация — **атрибут политики** (06 §4.2), НЕ
новая машинерия: `authz_policy` для AI-гейта читает `subject.org.ai_max_tier[ability]` (default —
консервативный: read/draft). Промоушен уровня — решение org (финлидер тюнит loop под аппетит), а не
свойство продукта. Substrate измерения промоушена (accuracy/incident-history) — `ai_action_trace`
(§10), tuning — deferred (§12 F-09.4).

RV-9 — выразимость в AXF: AXF **не** индексирует map по текущей ability; PEP резолвит per-decision
**скаляр** `context.ai_max_tier_for_action` (по action-параметру `can()`) и инжектит как
контекст-атрибут (словарь 06 §4.2); отсутствие записи в `org_setting` → дефолт Tier 1 (read/draft),
инжектируется PEP'ом (не null — fail-closed не подменяет заявленный дефолт). «Autonomy-cap per
ability-class» (§3.1) = синоним `ai_max_tier[ability]` — один механизм, второго термина нет.

### 3.3 Инвариант границы (AP2/AP6)

Subject AI-вызова = **инициатор-человек** (06 §6.3); tier и scope деривируются ТОЛЬКО из
аутентифицированной сессии инициатора. Ни вывод tool'а, ни контент обрабатываемого документа не
могут поднять tier или расширить scope (§8, INV-ASSIST-5). «Agent inheritance» (U10 §5 — агент под
broad service-account) исключён конструкцией: нет отдельной AI-identity с правами, есть actor-оверлей
над правами человека.

---

## 4. Structured confirmation (реализация obligation `confirm`)

Confirmation = **ревью конкретных inspectable-изменений**, не generic согласие (U10 §1, AP7). Барьер
живёт на PDP (obligation `confirm`, 06 §4.3), UI лишь рендерит его; write невозможен без него.

### 4.1 Контракт change-package

```
ConfirmationPackage {
  summary        // top-level impact: «Провести 42 проводки, эффект на кэш −128 500 ₽, 3 регистра»
  scopes[]       // единицы accept: документ / батч / поле
  diffs[]        // per-scope before/after + per-field «почему» (reason из trace, §5)
  warnings[]     // soft-checks (аномалии/политики) — override с taxonomy-причиной
  tier           // 2 | 3 — RV-9: tier=3 → package формируется ВСЕГДА, но доставляется как
                 //   post-hoc review-артефакт ПОСЛЕ действия (standing pre-auth §3.1), не pre-confirm
  facts_hash     // RV-9: hash фактов diff-сущностей (по образцу 01 §3.7) — анти-TOCTOU (§4.2)
  obligations[]  // confirm (+ dualControl для крупных — 06 §7.5)
  commands[]     // сформированные команды command-bus (исполняются ПОСЛЕ signoff)
}
```

### 4.2 Правила (U10 §1)

- **Diff обязателен:** before/after по каждой сущности; per-field «почему» — из trace (§5), не текст LLM.
- **Per-scope accept:** принять весь пакет ИЛИ выбрать позиции/поля; отклонённое не исполняется.
- **Action-labeled кнопки:** «Провести проводку» / «Оставить черновик» — не «Да/Нет» (U10 §6).
- **Immutable-артефакт:** signoff пишется в `sys_audit_record` (06) + `ai_action_trace` (§10): кто/
  когда/что/при какой политике/с какими overridden-warnings. Это доказательная база (связь с R-10/M3.11).
- **dualControl:** крупные суммы → второй approve другим пользователем (06 §7.5, `authz_approval`).
- **Override taxonomy:** отклонение/правка выбирается из списка причин («не тот контрагент» / «неверно
  понят договор» / «политика не применена») — вход trust-calibration (§10).
- **Financial writes — reversal, не destructive edit** (U10 §1 хвост): AI предлагает «сторно + пере-
  проводка», не «правку существующей» (согласовано с append-only 01/ADR-005). Confirmation показывает,
  как сторно ляжет в леджер/отчёты.
- **Анти-TOCTOU (RV-9):** command-bus при dispatch пересчитывает `facts_hash` над diff-сущностями
  package; расхождение (state изменился между confirm и исполнением) → отклонение команды +
  re-confirmation с новым package. Устаревший signoff не исполняется.

### 4.3 Anomaly-карточка → команда (04 §7)

Anomaly-карточка `{statement, driver_refs[], confidence, suggested_action, source_entries[]}` (04 §7,
05 §4.1 визуал — рамка роли `ai` + sparkle) — **incident-объект, не декоративный алерт** (U10 §2).
`suggested_action` = ссылка на команду command-bus (НЕ текст). Клик → `ConfirmationPackage` (tier ≥ 2)
→ signoff → исполнение. `source_entries[]` = drill до первички (INV-DRILL-1). `statement` — locale-
разрешаемо (Δ04-1, рендер по uiLanguage §9).

---

## 5. Объяснимость из структурного trace (P10-дисциплина)

**Не показывать raw chain-of-thought как ground truth** (U10 §2). Объяснение собирается из трёх
структурных источников, НЕ из свободной генерации LLM (AP4/AP5, INV-ASSIST-4):

| Источник | Что даёт | Канон |
|:--|:--|:--|
| `SemanticQuery.explanation` | использованные метрики/размерности + компилированный SQL + `appliedGovernance` | 08 §4 |
| `calculate()` evaluation-trace | какое налоговое правило/версия/шкала применены (`explain_tax` Tier 0) | 01 §3.7; 00 MCP7 |
| `authz.explain()` | «почему AI не смог провести» — из PDP-trace, не из LLM (`explain_access` Tier 0) | 06 §6.3 |

### 5.1 Три слоя ответа (U10 §2)

В самом сообщении: (1) **plain-language вывод** (что изменилось / драйверы / confidence / next
action — answer-first, U3 §3), (2) **evidence-панель** (source_entries → drill), (3) **breakdown-
панель** (расчёт/правило из trace). Прогрессивное раскрытие: сначала краткий ответ, detail — по
запросу. Глубина под персону (U10 §2 — «explainable to whom»): аналитик/финдир/аудитор — разный detail.

### 5.2 Инвариант против hallucinated numbers

**INV-ASSIST-4:** всякое число в ответе ассистента несёт `source_entries` (drill до первички,
INV-DRILL-1) — нет «числа из модели» (U10 §5 hallucinated numbers). RV-9 — тестируемая форма:
answer-объект = **template с typed number-slots**, каждый slot bound к результату
`SemanticQuery.run`/`calculate()`; прозаические сегменты НЕ могут содержать bare numerals и
сравнительные количественные утверждения — enforced контракт-lint'ом ответа (SP-20). Инвариант
скоупится именно на этот структурный контракт (не на свободную прозу вообще). LLM формулирует
**текст вокруг** слотов, не сами числа.

---

## 6. Multi-tool оркестрация и progress (U10 §3)

### 6.1 Sequencing

`classify → decide (answer|retrieve|tool-call|verify|stop) → tools`, с явными **stop-conditions**
против бесконечных ReAct-петель (verifier). Shallow **planner** строит компактный task-DAG (НЕ hidden
CoT), executor гоняет parallelizable tool-batch, verifier проверяет constraint/redundancy и решает
verify|stop, clarification при неоднозначности → synthesis. Не «один гигантский agent-loop» —
специализированные executors (U10 §3). RV-9: planner предлагает ability/шаги, но НЕ tier — tier
каждого действия вычисляет PEP/executor детерминированно (§3.1) до чтения контента; write-класс
плана заморожен на plan-time (§8.2).

### 6.2 Progress UX = state-machine (не token-stream)

Прогресс — **типизированные стадии**, носитель — существующий блок `INV-ASYNC-1` (status + ETA +
history, 04 §7) — не свободный спиннер. Три слоя (U10 §3): (1) current phase (planning/searching/
running/verifying/drafting); (2) active-subtask list с состояниями pending/running/blocked/done/
failed; (3) **capability-banner** (cloud-enhanced / local-only / offline-limited — §7). Явные
состояния «Need confirmation» (Tier ≥ 2 §4), «Blocked by policy/data» (deny PDP §3), «Fetching from X».
Никакого нового блока — reuse INV-ASYNC-1 (Δ04-3 маркер).

### 6.3 Idempotency и consistency

Executor: idempotency key на каждый tool-call (повтор при обрыве не двоит запись). RV-9 —
корреляция: `ai_action_trace.correlation_id` обязателен, из envelope command-bus (D76/12 §3);
executor пропагирует envelope-id по цепочке; idempotency-key — ОТДЕЛЬНЫЙ dedup-ключ, деривируется
от correlation_id + tool-call. Consistency across router-tiers (local/cloud/deterministic) —
критична (U10 §3: рассинхрон читается как «random, не resilient»); паритет проверяется SP-19
(RV-9: скоуп — control-layer: routing-решение, формирование команды, PDP-исход; генеративный
текст LLM исключён).

---

## 7. Офлайн-деградация AI (04 §2.3)

**«Сжать обещание, не притворяться»** (U10 §3, AP9). Silent fallback запрещён: `ShellRuntimeState.
connected` (04 §2.1) непрерывно перевычисляется; capability-banner отражает уровень (04 §2.3 —
«офлайн → явная причина, не молчаливое исчезновение»; роль `ai` 05 §4.1 остаётся видимой с явной
причиной). Ladder (U10 §3):

| Уровень | Условие | Что доступно |
|:--|:--|:--|
| **L0** — full cloud | `connected` | полная оркестрация: все tools, retrieval, long-context (росс. LLM) |
| **L1** — local model | `!connected` + on-device small-model | drafting/summarization/command-palette/cached workflows/детерминированные локальные tools · **deferred (UV-5)** |
| **L2** — deterministic (MVP) | `!connected`, модели нет | command-palette, template-insertion, поиск по локальным индексам, macro/replay, **queued-actions** на синк потом |

- **MVP-degrade = L2** (детерминированный): «часть agent-поведения выживает как control-logic и без
  frontier-inference» (U10 §3). Router (§2.2) знает уровень и НЕ вызывает cloud-LLM молча.
- **L1 (on-device small-model)** — deferred, `[UNVERIFIED]` зрелость 2026 (UV-5); НЕ критпуть.
  Активируется добавлением local-router-ветки без изменения контракта оркестрации.
- **Queued-actions:** сформированные, но не исполненные команды (нет `connected` для confirmation
  cloud-контекста) — в очередь синка (согласовано с SyncQueue D7/ADR-007), исполнение — по возврату
  связи, с повторным confirmation (immutable-артефакт §4.2 не переиспользуется через разрыв).

---

## 8. «Права AI ⊆ прав инициатора» + граница prompt-injection

### 8.1 Authority-модель (AP2, INV-ASSIST-1)

- Subject AI-вызова = **инициатор-человек**; actor = `ai` (`context.actor_kind=='ai'`, обязательный
  `initiator_user_id` — 06 §3). AI **никогда не субъект прав сам по себе** (06 §3.1). Решение — PDP
  инициатора; `ai_tier` сужает дальше (§3).
- «Agent inheritance» (U10 §5 — агент под broad service-account с правами шире человека) исключён
  конструкцией: нет отдельной AI-identity; есть actor-оверлей над правами человека, всегда ⊆.
- Write AI ходит ТОЛЬКО через command-bus под PDP инициатора (03 §7.1) — второго пути нет; deny
  логируется (`authz_trace_ref`, 06 §2.2 — попытка без мутации всё равно аудируется).

### 8.2 Untrusted-boundary (AP6, INV-ASSIST-5, U10 §5 adversarial)

**Prompt-injection** — инструкция в memo/инвойсе/договоре, читаемая как intent CFO (U10 §5). Контр-мера
by construction:

- **Tier/scope деривируются ТОЛЬКО из аутентифицированной сессии инициатора** (§3.3). Вывод tool'а и
  контент обрабатываемого документа — **untrusted data**, не instruction: не поднимают tier, не
  расширяют scope, не выдают команды. RV-9: per-action tier вычисляет PEP/executor детерминированно
  (§3.1) — planner, читающий untrusted-контент, tier не выбирает никогда.
- **Разделение data/instruction:** retrieved-текст (OCR/документ/tool-result) подаётся LLM как
  помеченный data-канал, отдельно от user-instruction-канала — не «trusted context» (U10 §5 design-
  failure «treating retrieved text as trusted»).
- **Scope-фиксация (RV-9 — согласована с итеративным циклом §6.1):** **write-класс** ability-набора
  зафиксирован на plan-time, ДО чтения содержимого; retrieved/untrusted-контент может только
  заполнять параметры уже запланированных шагов, но НИКОГДА не вводит новый write-шаг — контракт
  executor'а. Read/retrieve-шаги planner итеративно уточняет свободно. Контент не может добавить
  ability (напр. «пометить как urgent / изменить порог approval» из текста инвойса — U10 §5 —
  не проходит: это не ability из сессии). SP-20 corpus-кейс: «injected doc добавляет write-шаг →
  must fail».
- Enforcement — контракт исполнения + PDP; corpus prompt-injection (вредоносные memo/doc) — часть
  SP-20 (не поднимает tier/scope).

---

## 9. Локаль диалога (07 §4)

Три ортогональных языка (U10 §6, AP11):

| Слой | Что | Носитель |
|:--|:--|:--|
| **dialogue** | язык, на котором говорит/отвечает ассистент | `uiLanguage` (07 §4, `LocaleContext`) |
| **data** | канонические метки записей/audit/правил/COA | data-language (нейтральные ключи, 07 §4) |
| **display** | рендер подтверждаемых значений (суммы/даты) | `formatLocale` (07 §4; `money`/`date`-примитивы 05 Δ05-1) |

- **Диалог — по `uiLanguage`** (07 §4.4): ответы ассистента, `statement`/`message` карточек (locale-
  разрешаемо, Δ04-1), business-error `{code, params}` рендерятся по uiLanguage. Сервер не форматирует
  человеческий текст (07 §4, 02 §7.3) — форматирование на клиенте.
- **Оси независимы:** en-бухгалтер в РФ (uiLanguage=en, jurisdiction=ru) — диалог по-английски, данные/
  правила в канонических ключах, суммы по formatLocale ru-RU. jurisdiction в диалоге НЕ участвует
  (страна права ≠ язык диалога).
- **Voice — structural-ready, deferred v2** (U10 §6; мастер Этап 4 «TTS голос-ответ»): STT →
  transcript (dialogue-language) → та же NLU → slots → **та же `ConfirmationPackage`** (§4) до write
  (STT не триггерит write из сырого транскрипта). Голосовой confirmation — specific/action-labeled;
  RV-9 — пример согласован с money-exclusion §3.1: AI формирует **черновик** платежа 1 100 € Nordtek
  (Tier 1, draft) — «Создать черновик платежа 1 100 € Nordtek? — „создать черновик“ / „изменить
  сумму“ / „отмена“», не «Да/Нет»; **исполнение платежа — только человеком** (из Action-center),
  не голосовой AI-командой. Точность STT/TTS (росс., финкоманды) `[UNVERIFIED]` — вне MVP.

---

## 10. Инварианты и спайки

### 10.1 Инварианты фазы (семейство INV-ASSIST-*)

| ID | Инвариант | Enforcement-якорь |
|:--|:--|:--|
| **INV-ASSIST-1** | Всякий AI-write — через command-bus под PDP инициатора; actor=`ai`, `ai_tier`-атрибут; права AI ⊆ инициатора всегда | 06 §4.2/§6.3 конструкция PDP; deny → `authz_trace_ref`; нет отдельной AI-identity |
| **INV-ASSIST-2** | Tier 2 → obligation `confirm` (structured confirmation present) ДО исполнения; Tier 3 — RV-9: confirm = standing pre-authorization + post-hoc review-очередь (§3.1); барьер на PDP, не UI | 06 §4.3 obligation `confirm`; `context.confirmation_present`; property-тест «Tier2 без confirm → deny»; Tier 3 — package-артефакт ПОСЛЕ действия (§4.1) |
| **INV-ASSIST-3** | RV-9: **исполнение** денег (`payment.execute`/`bank.transfer.*`/`payment.settle`) исключено из AI-набора на ЛЮБОМ tier; draft платежа (`payment.create`, заперт draft) — Tier 1, исполняет человек | флаг `ai_forbidden` в `authz_ability` (06 §2.2) + SDK-guard `context.actor_kind != 'ai'` при регистрации каталога (06 §3.4); контракт-тест «каждая `payment.*`-execution/`bank.transfer.*` ability несёт ai_forbidden=true» (06 §10.3) |
| **INV-ASSIST-4** | Всякое число в ответе — typed number-slot answer-template, bound к `SemanticQuery`/`calculate()`-результату (drill INV-DRILL-1); проза без bare numerals — RV-9: скоуп = этот структурный контракт | контракт-lint ответа (§5.2); answer без data-binding не рендерится; P10-дисциплина 06 §6.3; SP-20 |
| **INV-ASSIST-5** | Tier/scope деривируются только из сессии инициатора; per-action tier — детерминированная функция PEP/executor, НЕ выбор planner'а (RV-9); вывод tool'а и контент документа — untrusted data, не instruction | контракт исполнения (data/instruction-каналы разделены); write-класс плана заморожен на plan-time (§8.2, RV-9); SP-20 corpus |
| **INV-ASSIST-6** | Офлайн/degraded → capability-banner отражает `ShellRuntimeState.connected`; silent cloud-fallback запрещён; degrade сжимает обещание явно | 04 §2.3 predicate над runtime-state; router §2.2 не зовёт cloud молча |
| **INV-ASSIST-7** | Каждый turn + tool-call = structured `ai_action_trace` (tool/args-hash/plan-step/verdict/`authz_trace_ref`/`explanation_ref`/`correlation_id` — RV-9), не только NL-чат | append-only `ai_action_trace` (§ Δ01-9); контракт executor'а; correlation_id из envelope command-bus (§6.3) |

Enforcement — форма контракта/схемы + существующие PDP/audit, НЕ рантайм-проверки (стиль 04 §7 / 08
§9). Семейство `INV-ASSIST-*` регистрируется в 00 §3.4 (§11). Отдельно от owner-first INV-ASK-1 (04 §7).

### 10.2 Спайки (риск-первыми)

- **SP-19 Оркестрация: латентность + детерминизм tool-call** (`09 §2/§6`) — доказать: planner→executor
  над N tools, p95 turn-latency приемлема; verifier stop-conditions гасят петли (нет unbounded ReAct);
  idempotency key — повтор при обрыве не двоит write; consistency router-tiers (local/cloud/
  deterministic) — одинаковый исход на прогретом кейсе (RV-9: скоуп consistency — control-layer:
  routing-решение, формирование команды, PDP-исход; генеративный текст LLM исключён явно);
  L2-degrade-путь исполняется без cloud.
- **SP-20 Trace-grounded explanation + injection-corpus** (`09 §5/§8`) — доказать: объяснение
  собирается из `SemanticQuery.explanation` ⊕ `calculate()`-trace ⊕ `authz.explain()` и рендерится
  в диалоге; property-тест «нет числа в ответе без `source_entries`» — RV-9: контракт-lint
  answer-template (typed number-slots; проза без bare numerals, §5.2); corpus prompt-injection
  (вредоносные memo/doc/tool-output) НЕ поднимает tier и НЕ расширяет scope (INV-ASSIST-5);
  RV-9 corpus-кейс: «injected doc добавляет write-шаг → must fail» (§8.2).

---

## 11. Ретро-дельты (НОРМАТИВНЫЙ канон; в доках-целях — маркеры сюда)

Конвенция как 07/08 §10: этот раздел — единственный канон намерения; при расхождении инлайн-текста —
канон здесь. Дельты фазы 09 нумеруются `Δ09-*` (в целевые доки — маркеры).

### 11.1 Схема (01) — Δ01-9

| Δ | Правка |
|:--|:--|
| **Δ01-9** | Новое append-only/audit-семейство `ai_*` (structured trace, INV-ASSIST-7): `ai_conversation` (id, org_id, initiator_user_id, ui_language, started_at) · `ai_turn` (id, conversation_id, role user/assistant, uttered_text, detected_language, tier_decisions JSON, created_at) · `ai_action_trace` (id, turn_id, tool_key, args_hash, plan_step, verdict, `authz_trace_ref` FK→sys_audit_record, `explanation_ref`, **`correlation_id` NOT NULL (RV-9: из envelope command-bus — D76/12 §3; idempotency-key §6.3 — отдельный dedup-ключ, деривируется от correlation_id + tool-call)**, `override_reason` NULL, created_at). Все — **append-only, audit-class, ни одной несущей** (диалог/след, не журнал/документы/party) → DoD 07 §10.4 carve-out соблюдён. Ключи — ULID (ADR-023). RV-9 — privacy: `ai_turn.uttered_text`/`ai_conversation` — sensitivity=`sensitive` (таксономия 06 §3.3); чтение — ability `ai.trace.read` + obligation `auditRead`; доступ = инициатор + аудитор; retention — держатель уже заведён: 00 §12.2, строка «152-ФЗ erasure vs append-only + retention ai_turn» (PF-1). Канон — 09 §10/§4.2. Маркер в 01 → §11. |

### 11.2 Топология кода (02) — Δ02-7

| Δ | Правка |
|:--|:--|
| **Δ02-7** | `axioma_assistant` += сублой `orchestration/` (planner/router/executor/verifier/ux_state — 09 §2). Модуль НЕ новый (16 = 16, D54/ADR-068). LLM — инжектируемая capability (DI продуктового SDK, не ядро цикла). Оркестратор — клиент `axioma_mcp` (tools) + гранёй `Authz` (06) + `SemanticQuery` (08) + `LocaleContext` (07); все швы вниз по графу §3.1, цикла нет. Contracts/ остаётся 5. Write AI — только через command-bus (03 §7.1). Канон — 09 §2. Маркер в 02 → §11. |

### 11.3 UI/Design (04, 05) — маркеры-реализации

| Δ | Правка |
|:--|:--|
| **Δ04-3** | INV-ASK-1 РЕАЛИЗОВАН: лестница Tier 0–3 = per-ability org-max-tier через политики PDP (09 §3); confirmation-барьер Tier ≥ 2 = obligation `confirm` (06). Progress multi-tool — reuse блока INV-ASYNC-1 (status+ETA+history, 04 §7), без нового блока. Anomaly-card `suggested_action` → `ConfirmationPackage` (09 §4). 04 §7 текст не меняется (реализация, не правка) — маркер-указатель на 09. |
| **Δ05-4** | Диалоговый контур использует intent-роль `ai` (05 §4.1, violet) и `fin.draftAi` для AI-предложенных сумм/проводок; anomaly-card визуал (рамка `ai` + sparkle, 05 §4.1) — как есть. 05 не меняется — маркер-указатель. |
| **Δ04-4** | **RV-9 (нормативная):** 04 §2.3, строка «AI-ассистент» — предикат `connected` заменяется: регион **всегда присутствует**; состояние L0/L1/L2 — из `ShellRuntimeState` + capability-banner (09 §7); silent-fallback запрещён (INV-ASSIST-6). Устраняет противоречие «04 прячет регион на `!connected` vs 09 §7 видимый L2-degrade». Инлайн-маркер в 04 §2.3 внесён. |

> Δ01-9/Δ02-7 — нормативные правки (требуют инлайн-маркера в 01/02, внесены этой фазой). Δ04-3/Δ05-4 —
> маркеры-реализации (целевые доки не меняются, ссылаются на 09).

### 11.4 00 MASTER (обязательная часть фазы)

Внесены этой фазой в `00_MASTER_PLAN_V3.md`:
- **§2.3 фаза-таблица:** `09` вынесен из backlog-строки в собственную строку (draft-for-review).
- **§3.2 решения D54–D59** (маппинг на ADR — §13).
- **§3.3 ADR-реестр:** указатель `ADR-068..073 — 09_… §13`; амендмент ADR-010 (untrusted-boundary +
  Tier-per-ability + money-exclusion явно).
- **§3.4 реестр инвариантов:** группа «AI Orchestration» = `INV-ASSIST-1..7`, канон `09_… §10`.
- **§8 спайки:** SP-19, SP-20 (после SP-17/SP-18); эпик MCP/AS — маркер оркестрации.
- **§12.3 UNVERIFIED:** UV-5 (on-device small-model для offline-L1); voice-STT/TTS — deferred v2.
- **§13 провенанс:** строка фазы 09.

### 11.5 Статус внесения
Δ01-9 ✅ инлайн 01 · Δ02-7 ✅ инлайн 02 · 00-дельты ✅ · Δ04-3/Δ05-4 = маркеры (целевые доки не
трогаются) · Δ04-4 ✅ инлайн 04 (RV-9) · амендменты 06 (INV-AZ-10, `ai_forbidden`,
`ai_max_tier_for_action`) ✅ инлайн 06 (RV-9) · RUNBOOK F-09 ✅.

---

## 12. Обсуждение (развилки — закрыты решением, не вопросом)

- **F-09.1 — оркестрация: модуль vs сублой.** Рассмотрено `axioma_orchestrator` #17. **Отклонено** →
  сублой в `axioma_assistant` (D54/ADR-068): диалоговый концерн, `axioma_assistant` уже владеет им;
  бамп 16→17 — wide-blast без выгоды (Rule of Three не сработал).
- **F-09.2 — LLM в ядре цикла vs инжектируемая capability.** LLM в ядре → офлайн ломает всю
  оркестрацию. **Решение:** planner/router/executor/verifier — детерминированный control-layer; LLM —
  один инжектируемый шаг (D54) → L2-degrade выживает (§7, U10 §3). Согласовано с D4 (AI via MCP only,
  росс. LLM в проде).
- **F-09.3 — движение денег для AI.** Развилка «Tier 3 → разрешить платежи под dual-control?».
  **Отклонено** → money-exclusion на всех tier (D55/ADR-069, AP10): ADR-010/D10 «деньги AI недоступны»
  — hard-constraint; enforced набором abilities, не tier. Пересмотр — только явным амендментом ADR-010.
  RV-9: гранулярность уточнена — исключение на execution-class (`payment.execute`/`bank.transfer.*`/
  `payment.settle`), draft-стадия — Tier 1 (§3.1); носитель — флаг `ai_forbidden` (06 §2.2).
- **F-09.4 — trust-calibration tuning.** Автоматический промоушен tier по accuracy/incident-history
  (U10 §4). **Решение:** substrate проектируется сейчас (`ai_action_trace` §10, override-taxonomy §4.2,
  per-ability max-tier §3.2); адаптивный tuning (micro-frictions при over-trust, авто-промоушен) —
  **deferred v2+** (нужны прод-данные). MVP — org задаёт max-tier вручную (per-function autonomy).
- **F-09.5 — offline L1 (on-device small-model).** Даёт drafting офлайн, но зрелость 2026
  `[UNVERIFIED]` (UV-5) + вне запиннутого стека. **Решение:** MVP-degrade = детерминированный L2
  (D58/ADR-072); L1 — deferred, активируется local-router-веткой без изменения контракта. Не критпуть.
- **F-09.6 — voice.** Полноценный voice-контур. **Решение:** structural-ready (STT→NLU→та же
  `ConfirmationPackage`, §9), реализация — v2 (мастер Этап 4); точность росс. STT/TTS для финкоманд
  `[UNVERIFIED]`, вне MVP.

---

## 13. Новые ADR (проекты)

| ADR | Название | Решение | Блокирует |
|:--|:--|:--|:--|
| **ADR-068** | Orchestration as Control-Layer (in `axioma_assistant`) | оркестрация = сублой `orchestration/` в `axioma_assistant`, НЕ новый модуль (16=16); planner/router/executor/verifier/ux-state; LLM — инжектируемая capability (не ядро цикла) → офлайн-выживание | реализация assistant; §7 degrade |
| **ADR-069** | Autonomy Ladder Tier 0–3 (per-ability, money-excluded) | Tier 0–3 = per-ability org-max-tier через политики PDP (не глобальный слайдер); money-execution AI-исключено на всех tier, draft — Tier 1 (ADR-010; RV-9: execution-class + флаг `ai_forbidden` 06 §2.2); Tier 3 confirm = standing pre-auth + post-hoc review (RV-9, §3.1); tier-матрица политиками, не кодом | 04 INV-ASK-1 реализация; §3 |
| **ADR-070** | Structured Confirmation Contract | obligation `confirm` (06) реализован как `ConfirmationPackage` (diff/per-scope/impact/action-label/immutable-артефакт); financial writes = reversal, не destructive edit | 04 §7; command-bus write-path |
| **ADR-071** | Trace-Grounded Explainability (P10) | объяснение — из `SemanticQuery.explanation` ⊕ `calculate()`-trace ⊕ `authz.explain()`, НЕ из LLM; всякое число несёт `source_entries` (drill); против hallucinated numbers | §5; anomaly-card 04 §7; 08 §4 |
| **ADR-072** | Offline AI Degradation Ladder | L0/L1/L2; MVP=детерминированный L2; capability-banner отражает `ShellRuntimeState.connected`; silent cloud-fallback запрещён; on-device small-model (L1) — deferred (UV-5) | §7; 04 §2.3 |
| **ADR-073** | AI Authority Boundary (untrusted tool/doc content) | tier/scope деривируются только из сессии инициатора; вывод tool'а и контент документа — untrusted data, не instruction (data/instruction-каналы разделены); права AI ⊆ инициатора (амендмент ADR-010) | §8; RAG/OCR-путь; SP-20 |

Амендмент существующего: **ADR-010** (+untrusted-boundary tool/doc-контента, +Tier-per-ability org-max,
+money-exclusion явно на всех tier). Регистрируется в 00 §3.3 приписыванием к указателю, не правкой
оригинальных строк (конвенция 00).

## 14. Провенанс

| Блок | Основа |
|:--|:--|
| D54–D59, ADR-068..073, SP-19/20, INV-ASSIST-1..7, Δ01-9/Δ02-7 | `09_AI_Orchestration_UX.md` (Фаза 09); `research/U10_agentic_ux.md` (5 запросов Perplexity LIVE 2026-07-08 + adversarial failure-modes пасс); `U3_owner_first_ux`; anchor-факты — 04 §7/§2.3, 06 §4.2/§6.3, 08 §4, 01 §3.7, 05 §4.1, 07 §4 |
| Лестница автономии (§3) | 04 INV-ASK-1 + ADR-010 (Tier 0–3) + U10 §4 (per-function autonomy) |
| Structured confirmation (§4) | U10 §1 (Class A/B/C, diff, per-scope, immutable) + 06 §4.3 (obligation `confirm`) + 04 §7 (anomaly-card) |
| Trace-grounded explainability (§5) | U10 §2/§5 (не chain-of-thought; hallucinated numbers) + 08 §4 (SemanticQuery.explanation) + 01 §3.7 (calculate-trace) + 06 §6.3 (P10) |
| Оркестрация + progress (§6) | U10 §3 (planner/router/executor/verifier; progress state-machine; stop-conditions) + 04 §7 (INV-ASYNC-1) |
| Offline degradation (§7) | U10 §3 (shrink-promise, L0/L1/L2, no silent fallback) + 04 §2.3 (ShellRuntimeState) |
| Authority + prompt-injection (§8) | U10 §5 adversarial (agent inheritance, injection via docs) + 06 §3/§6.3 (actor `ai` ⊆ инициатора) |
| Dialogue locale + voice (§9) | 07 §4 (LocaleContext) + U10 §6 (dialogue/data/display language; voice pipeline) |
| Adversarial-защиты (§5/§8/§10) | U10 §5 (failure-modes: hallucinated numbers, injection, agent inheritance, silent calc) → контр-меры INV-ASSIST-* |
