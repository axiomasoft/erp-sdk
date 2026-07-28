# HANDOFF — 2026-07-28 — after P1

**Next:** exec-items: task:plan-exec ERP-IMPL P1.0

| Параметр | Значение |
|:--|:--|
| Model class | implementation |
| Effort | medium — открытых design-решений нет: форма правки задана D29 и `research/32 §7` |
| Capabilities | — |
| Context | cold-start — plan-step: plan.md §5 D29 + §2 Execution Rules → phases/P1.md P1.0 → research/32-P1-writesite-conflict.md |
| Суть | Переезд SSOT плана в `erp-sdk/plans/ERP-IMPL/` — предусловие закрытия P1.1 и всей волны |

```
/task:plan-exec ERP-IMPL P1.0

РЕЖИМ: исполнение нового item'а P1.0 (заведён ре-дизайном 2026-07-28, D29) — не реопен и не детализация
ВХОД: plans/ERP-IMPL/plan.md → §5 D29 (решение + Consequences) и §2 Execution Rules (граница живого/исторического); plans/ERP-IMPL/research/32-P1-writesite-conflict.md → §6 замеры, §7 граница правки
СКОУП: 1) две механические замены vault-путей на репо-относительные в живых носителях; 2) Meta Home → repo:…; 3) plans/ACTIVE.md; 4) plansDirectory в .claude/settings.json; 5) .claude/settings.local.json в .gitignore; 6) первый коммит plans/ в git репо; 7) бухгалтерия закрытия — уже в репо-копии
НЕ ТРОГАТЬ: исторические носители (plan.md §5/§6 и блоки `## Audit …`, brief/, research/, findings/); vault-копию не удалять; plans/erp/** содержательно не править (D2); чужой канон swissknifeman (OQ-8/D30) — не этим item'ом; код монорепо (P1.1+); .claude/ кроме settings.json
```

**Состояние плана:** эскалация P1.1 от 2026-07-28 **разрешена** ре-дизайном (D29/D30), фаза P1
разблокирована (Status Board: 🟡 In progress, 0/11). Волна ждёт одного механического item'а P1.0;
после него закрывается P1.1 (код уже в репо) и идёт штатная серия B1a.

**Done:** (этот заход — `task:plan-design ERP-IMPL P1.1`)
- **Диагноз с замером** — `research/32-P1-writesite-conflict.md`. Ключевое: заявленный в
  эскалации масштаб («вся волна P1.1–P4.1») не подтвердился. Прогон `task_contract.evaluate`
  по всем items: `block:ACCEPTANCE_NOT_PUBLIC` давали **2 item'а из 62** (P1.1, P4.1); 52 уже
  были `allow`/`allow`, 8 — легальные скелеты P7.
- **D29** — переезд SSOT плана в репо перенесён с шага 0 P4.1 на новый item **P1.0**
  (`supersedes` тайминг D22(а); `Consequences` — 4 расхода названы). Основание: `plan-protocol`
  §12 привязывает переезд к exec-старту, авторизованному D28, — конфликт closure-гейта оказался
  счётом за отсрочку, а не дефектом формулировки P1.1.
- **D30** — дефект канона (`plan-close.md`:103 разрешает closure 🟠 при
  `allow`/`block:ACCEPTANCE_NOT_PUBLIC`, `plan_lint.py` `_lint_write_site_codes_44` её запрещает)
  вынесен наружу: **OQ-8** + строка `Consumed` в `## 7. Contracts`. Локально не «чинился».
- **Новый item P1.0** (16 полей, DoR пройден) + перезапись P1.1: blockquote эскалации заменён
  записью о резолюции, статус 🔴 → 🟡, Validation переведена в репо-относительную форму,
  Known Deviations фиксирует процессное отклонение (код закоммичен до закрытия item'а).
- **P4.1** — шаг 0 снят из Scope Included / Files / Code Guidance / Validation / Deliverables.
- Синхронизированы: `plan.md` (Meta v0.4.0 + `Home`, §2 два новых правила путей и Validation,
  §3 строка P1.0, §4 борд 0/11 🟡, §5 D29/D30, §6, §7), `roadmap.md` (пред-гейт 5, карта,
  launch-block P1.0, покрытие 57+6=63), `brief/01-refinements.md` (вход владельца этого захода),
  `open-questions.md` (OQ-8).

**Проверено прогоном (на рабочем дереве 2026-07-28, после правок):** `task_contract.evaluate`
по всем **63** items — `block:ACCEPTANCE_NOT_PUBLIC` не даёт **ни один**; не-`allow` остались
только 8 скелетов P7 (`TaskContractBuildError` на пустых полях — легально при скелет-маркере).
P1.0, P1.1 и P4.1 дают `allow`/`allow`.

**Remaining:** P1.0 → закрытие P1.1 → серия B1a (P1.2–P1.5) → P1.6 (⛔ ГЕЙТ-0, solo) → далее по
`roadmap.md` без изменений.

**Sources of truth:** `plan.md` (§2 правила путей, §3 Routing, §4 Status Board, §5 D1–D30,
§7 Contracts) · `phases/P1.md` (P1.0 — ТЗ переезда; P1.1 — блок резолюции) · `phases/P4.md`
(P4.1 без шага 0) · `roadmap.md` · `research/32-P1-writesite-conflict.md` (замеры и граница
правки) · `open-questions.md` (OQ-8).

**Open risks:**
- **OQ-8 / D30 — дефект канона плановой системы не устранён.** `commands/plan-close.md`:103 ↔
  `lib/task/plan_lint.py`:402-435 в swissknifeman дают противоположный вердикт для
  `allow`/`block:ACCEPTANCE_NOT_PUBLIC`; гейт не opt-in. ERP-IMPL после D29 не задет, но в него
  упрётся любой следующий кросс-репо план флота. **Уведомление донора — обязанность владельца:**
  `plan-lint` кросс-корневую связь не сверяет (`plan-protocol` §11), автоматического канала нет.
- **Необратимость по git:** P1.0 впервые коммитит `plans/` (план + дизайн-канон) в приватный
  репо `erp-sdk` — содержимое становится частью его истории (D29 `Consequences` п.4).
- **Две живые копии до конца P1.0:** пока item не закрыт, репо-копия и vault-копия существуют
  параллельно; правки плана вести ТОЛЬКО в vault до шага 6 P1.0, дальше — только в репо.
- ⛔ гейт P1.6 (`custom_lint` × `drift_dev`) — не снят, не достигнут (OQ-7).
- ⏱ Гейт свежести фактуры (D22) — не пройден, P1.2 не стартовала; пины от 2026-07-27.
- Cross-plan контракт Δ3/Δ4 → делегат `2026.07.27-AIFINA` (D23) — без изменений.

**Workarounds/Deferred/Open questions:** OQ-1..OQ-7 без изменений; **новый OQ-8** (конфликт
канона closure-гейта, держатель — владелец swissknifeman). Deferred: обязательство D23 перед
делегатом `2026.07.27-AIFINA` (item сбора фактов M3.8 ещё не заведён). Workaround'ов, живущих в
коде, этот заход не вводил.
