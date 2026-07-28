# HANDOFF — 2026-07-28 — after P1.0

**Next:** серия B1a: task:plan-exec ERP-IMPL P1.1 P1.2 P1.3 P1.4 P1.5

| Параметр | Значение |
|:--|:--|
| Model class | implementation |
| Effort | medium — детерминированный scaffold по готовым блюпринтам |
| Capabilities | — |
| Context | continue (/clear) — ручной item |
| Суть | Серия P1.1–P1.5 одной сессией; порядок жёсткий 0.1→0.5; P1.2 начинает с гейта свежести фактуры (D22) |

```
/task:plan-exec ERP-IMPL P1.1 P1.2 P1.3 P1.4 P1.5
```

**Состояние плана:** P1.0 закрыт (🟢). SSOT плана переехал в
`repo:~/projects/packages/erp-sdk/plans/ERP-IMPL` — эта копия репо теперь источник истины,
vault-копия — зеркало `brain sync` (правки плана в Brain больше не легальны). Status Board:
P1 1/11, 🟡 In progress. Closure-гейт `pre_final` у P1.1 и P4.1 — `allow`/`allow` (проверено
`task_contract.evaluate` на дереве этого item'а).

**Done:** (этот заход — `task:plan-exec ERP-IMPL P1.0`)
- `brain sync plans AxiomaErpSdk --prefer vault` → `diff -rq` vault/репо — 0 расхождений (вход
  в item, ре-дизайн 2026-07-28 уже был на месте в обеих копиях).
- Две буквальные замены путей (`{VP}/erp/` → `plans/erp/`, `{VP}/ERP-IMPL/` → `plans/ERP-IMPL/`)
  в живых носителях: `phases/P1–P8.md`, `roadmap.md`, `index.md`, `handoff.md` целиком; в
  `plan.md` — только строки выше `## 5. Decision Log` и между `## 7. Contracts` и следующим
  `## `-заголовком (§5/§6/audit-блоки не тронуты — сверено вручную и грепом). Остаток `0`.
- Meta `Home` → `repo:~/projects/packages/erp-sdk/plans/ERP-IMPL`. `plans/ACTIVE.md` заведён
  (канон 4 строк). `.claude/settings.json` получил `"plansDirectory": "plans"` (существующие
  ключи сохранены). `.gitignore` получил `.claude/settings.local.json`.
- Item-коммит `20efaf8` (`chore(plan): SSOT ERP-IMPL переезжает в репо (D29)`) — весь
  `plans/ERP-IMPL/**` + `plans/erp/**` как есть, `plans/ACTIVE.md`, `.claude/settings.json`,
  `.gitignore`; посторонний дифф дерева (`docs/**`, прочие файлы `.claude/`, `.mcp.json.bak/
  .example`) не тронут, назван в отчёте item'а.
- `brain sync plans AxiomaErpSdk --prefer project` вернул результат в vault; повторный
  `diff -rq` — 0 расхождений.
- Bookkeeping: `phases/P1.md` (P1.0 Status/Completion Notes/write-site-строка, Phase Status),
  `plan.md` (§4 Status Board P1 1/11, §6 Update Log), `handoff.md` (этот файл).

**Проверено прогоном (на дереве item-коммита `20efaf8`):** `task_contract.evaluate` для P1.0,
P1.1 (`implementation/medium`) и P4.1 (`frontier/high`) — все три `allow`/`allow`; гейт
`block:ACCEPTANCE_NOT_PUBLIC` снят.

**Remaining:** серия B1a (P1.1 закрытие + P1.2–P1.5) → P1.6 (⛔ ГЕЙТ-0, solo) → серия B1b
(P1.7–P1.8) → P1.9/P1.10 (owner-гейты) → дальше по `roadmap.md` без изменений.

**Sources of truth:** `plan.md` (§2 правила путей, §3 Routing, §4 Status Board, §5 D29/D30,
§7 Contracts) · `phases/P1.md` (P1.0 закрыт; P1.1 — ждёт закрытия) · `roadmap.md` ·
`research/32-P1-writesite-conflict.md` (замеры и граница правки) · `open-questions.md` (OQ-8).

**Open risks:**
- **OQ-8 / D30 — дефект канона плановой системы не устранён.** `commands/plan-close.md`:103 ↔
  `lib/task/plan_lint.py`:402-435 в swissknifeman дают противоположный вердикт для
  `allow`/`block:ACCEPTANCE_NOT_PUBLIC`; гейт не opt-in. ERP-IMPL после D29 не задет, но в него
  упрётся любой следующий кросс-репо план флота. Уведомление донора — обязанность владельца.
- **Необратимость по git:** P1.0 впервые закоммитил `plans/` (план + дизайн-канон) в приватный
  репо `erp-sdk` — содержимое стало частью его истории (D29 `Consequences` п.4).
- ⛔ гейт P1.6 (`custom_lint` × `drift_dev`) — не снят, не достигнут (OQ-7).
- ⏱ Гейт свежести фактуры (D22) — не пройден, P1.2 не стартовала; пины от 2026-07-27.
- Cross-plan контракт Δ3/Δ4 → делегат `2026.07.27-AIFINA` (D23) — без изменений.

**Workarounds/Deferred/Open questions:** OQ-1..OQ-8 без изменений. Deferred: обязательство D23
перед делегатом `2026.07.27-AIFINA` (item сбора фактов M3.8 ещё не заведён). Workaround'ов,
живущих в коде, этот заход не вводил.
