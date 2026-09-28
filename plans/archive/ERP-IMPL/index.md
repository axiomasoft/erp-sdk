---

## Итог SDK 2026-09-28 — P9

[Итоговая приёмка SDK](findings/P9-final-sdk-acceptance.md),
[исполнительный лист](execution-sheet.md), [terminal handoff](handoff.md).
SDK scope GREEN; product/publisher/hardware/production/platform gates pending.
Первичная owner команда исторических P8.2–P8.6 unverified.

type: plan-index
plan: ERP-IMPL
updated: 2026-09-28
---

# INDEX — карта файлов плана ERP-IMPL

Собран `finish` 2026-07-27 (находка аудита n2). Отвечает на два вопроса: **что где лежит**
и **откуда взялся каждый факт** (провенанс слоёв `plan-protocol` §16).

## 1. Порядок чтения из холодной сессии

1. `handoff.md` — что дальше, одной командой.
2. `plan.md` — Meta → §1 Context → §2 Execution Rules → §3 Routing → §4 Status Board.
3. `execution-sheet.md` — полный нумерованный список сессий, команд и моделей; `roadmap.md` — гейты и объяснение групп.
4. `phases/Pn/Pn.md` нужной фазы → `phases/Pn/Pn.m.md` пункта → свежий `bundles/Pn.m.json` и `Pn.m.state.md`.
5. Точечно: `open-questions.md`, `brief/`, нормативы `research/`, сырьё `findings/`.

**Текущий новый scope:** `phases/P9/P9.md`, `P9.1.md`, `P9.2.md`, `P9.3.md` —
два независимых аудита реализации P1–P8 с автофиксами и финальная проверка дельты.
Авторизация/границы — `decisions/D77-final-sdk-audits.md`; новые session commands,
Grok protocol и acceptance — `P9-RUNBOOK.md` (digest привязан в P9 phase).
P9 сейчас Not started; finish выполнен 2026-09-28, независимый design GREEN
нового fingerprint впереди. Evidence finish — `artifacts/finish-P9-2026-09-28/`.
Audit outputs появятся при исполнении,
не являются уже существующими доказательствами приёмки.

## 2. Слои знаний (§16)

| Слой | Каталог | Что внутри | Кем произведён |
|:--|:--|:--|:--|
| 0 — вход владельца | `brief/` | `00-brief.md` (реконструкция входа, провенанс построчный, D20) · `01-refinements.md` (датированные блоки уточнений) | `finish` 2026-07-27 |
| 1 — сырьё извне | `findings/` | RAG-выжимки и блюпринты по реестру `findings/INDEX.md`; датированная пересверка среды — `findings/2026-09-23-readiness-refresh.md` | RAG-жатва 2026-07-12 (wf_807a2df5) + P8.1 + ре-дизайн P1.6 + пересверка 2026-09-23 |
| 2 — авторский синтез | `research/` | нормативы фаз + трассировка входа + pre-mortem (таблица §3) | прогон 3 (P8.2–P8.5) + `finish` |
| 3 — решения | `decisions/` | D1–D38 · `## 7. Contracts` · `open-questions.md` OQ-1..OQ-9 | все прогоны + ре-дизайн P1.6 (2026-07-28) + пересверка 2026-09-23 |

## 3. `research/` — порядок чтения и провенанс

`NN` = порядок чтения (00–01 — общеплановые, 10+ — фазовые; разрывы нумерации сохранены
намеренно: файлы 10/22/24/31 уже прописаны в Required Reads items, переименование протухнет
ссылки — n3 аудита закрыт этой таблицей, а не renames).

| Файл | Тема | Читает | Стоит на (слой 1) |
|:--|:--|:--|:--|
| `00-user-intent.md` | трассировка «мысль владельца → носитель», 17 строк | `plan-design`, `plan-audit` | `brief/00-brief.md`, `01-refinements.md` |
| `01-premortem.md` | pre-mortem Klein: 21 причина → 6 кластеров → 17 митигаций | `plan-design`, владелец | `findings/RAG-P1-custom-lint.md`, `RAG-P2-pg-parity.md`, `RAG-P8-stack-recheck.md`, нормативы 10/22/24/31 |
| `10-P4-money-deep.md` | денежный слой: Δ1–Δ5, тест-матрица A/M/C, golden режимов округления | **P4.1** (норматив поверх блюпринта) | `BP-P4-money-utils.md`, канон `02 §7.5`, `01 §9.1 I7` |
| `22-P5-temporal-deep.md` | темпоральность: вердикт Р-6, Δ1–Δ7, свойства S1–S11, ловушки Т-1..Т-14 | **P5.3** | `BP-P2-temporal.md`, `RAG-P2-sp10-drift-temporal.md`, `briefs/SP-10-temporal.md` |
| `24-P5-authz-deep.md` | права: 4 ветви deny, Δ1–Δ11, матрица инвалидации, property PDP↔RLS E1–E5 | **P5.5** (+ P5.6) | `BP-P5-authz-pdp.md`, `RAG-P2-sp12-rls.md` |
| `31-P6-tax-deep.md` | налоги: Δ1 инкрементальная модель шкал, trace-hash, rebuild-инвариант, **§11 контракт фактов** | **P6.2/P6.3**; §11 — P7.1/P7.4/P7.6 + делегат `2026.07.27-AIFINA` | `BP-P6-tax-domain.md`, канон `01 §3.3–3.7/§9.2` |
| `33-P1.6-lint-contour.md` | контур линтования: карта членства pub workspace, форма пробы ГЕЙТ-0 (P-1/P-2/P-3), критерий засчёта исхода, владелец `@Temporal` | **P1.6**, **P1.11**; основание D31/D32/D33 | `findings/RAG-P1.6-workspace-contour.md`, `BP-P1-lints.md`, `RAG-P1-custom-lint.md` |
| `32-P1-writesite-conflict.md` | write-site-конфликт closure-гейта: механика, замер по 62 items, корневая причина (рассинхрон домов), граница правки путей, отвергнутые варианты | **P1.0** (норматив переезда), `plan-audit`; основание D29/D30 и OQ-8 | код swissknifeman `plan_lint.py`/`task_contract.py`/`commands/plan-close.md` + прогоны `task_contract.evaluate` (repo-grounded, слоя 1 не имеет — внешних источников не использовал) |

## 4. `findings/` → фаза (краткая раскладка)

Полная таблица с верификацией каждого файла — `findings/INDEX.md`. Сводка провенанса:

| Группа | Файлы | Потребители |
|:--|:--|:--|
| Стек и пины | `RAG-P1-stack-melos.md` (база 2026-07-12) · **`RAG-P8-stack-recheck.md` (дельты 2026-07-27 — побеждает при расхождении)** · `P1-stack-lockfile-rag.md` (⚠ УСТАРЕЛ, только история D9) | P1.2, P5.3 |
| Каркас репо и CI | `BP-P1-repo-skeleton.md` · `BP-P1-ci-workflows.md` · `BP-P1-contracts-granes.md` | P1.1–P1.5, P4.3 |
| Линты (⛔ ГЕЙТ-0) | `RAG-P1-custom-lint.md` · `BP-P1-lints.md` · **`RAG-P1.6-workspace-contour.md` (2026-07-28 — второй конфликт cli_util + замеры автономного контура)** | P1.6, P1.11, P2.9 |
| Спайки P2 | `RAG-P2-sp1-mcp.md` · `RAG-P2-pg-parity.md` · `RAG-P2-sp10-drift-temporal.md` · `BP-P2-temporal.md` · `RAG-P2-sp12-rls.md` · `RAG-P2-sp14-15-ui-stack.md` · `RAG-P2-sp16-i18n.md` · `RAG-P2-sp17-sqlite-perf.md` · `BP-P2-perf-harness.md` · `RAG-P2-misc-packages.md` · `BP-P2-axf-compiler.md` | P2.1–P2.22, P3.2 |
| Код эпиков | `BP-P4-money-utils.md` · `BP-P4-events-core.md` · `BP-P5-authz-pdp.md` · `BP-P6-tax-domain.md` | P4, P5, P6 |

## 5. Что где НЕ лежит (частые ошибки навигации)

- **Дизайн-канон волны — НЕ в этом плане**, а в `plans/erp/`
  (14 доков 00–13 + RUNBOOK, заморожен D2). Этот план его исполняет, а не содержит.
- **`docs/03_Dev/modules/*.md` — НЕ источник** для кодовой волны (D14, эпоха v1, материально
  расходятся с каноном v3); судьба доков — OQ-4.
- W1 заменён тремя Codex Task workset (P2.1, B2M, B2UI) по D37; исполнимые команды — `execution-sheet.md`.
- `artifacts/` и `root/` теперь содержат носители миграции Layout v2 и локальный
  read-budget контракт; исполнитель читает их только по ссылке из своего item.
- `bundles/` и `*.state.md` — генерируемые носители; их обновляет `plan-views.py`,
  ручная правка запрещена.

## P7 design (2026-09-27, D56)

- `research/P7-design.md` — implementation dossier и dependencies.
- `research/P7-design-rag.md` — evidence/source map.
- `artifacts/P7-design/examples.md` — worked acceptance cases.
- `artifacts/P7-design-rag/README.md` — no-search provenance.
