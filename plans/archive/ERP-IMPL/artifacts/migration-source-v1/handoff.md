# HANDOFF — 2026-07-28 — after P1.5

**Next:** exec-items: task:plan-exec ERP-IMPL P1.11

| Параметр | Значение |
|:--|:--|
| Model class | implementation |
| Effort | medium — открытых решений нет: форма задана `research/33 §1–§2`, Validation детерминированная (`dart pub get`/melos зелёные либо красные) |
| Capabilities | — |
| Context | same-session — item |
| Суть | Замыкание корневого `workspace:`: два скелета `examples/*` + список по факту → первый за волну зелёный корневой `dart pub get`; предусловие исполнения P1.6 |

```
/task:plan-exec ERP-IMPL P1.11

РЕЖИМ: исполнение нового item'а P1.11 (заведён ре-дизайном 2026-07-28, D33) — не реопен и не детализация
ВХОД: plans/ERP-IMPL/phases/P1.md → item P1.11 целиком; plans/ERP-IMPL/research/33-P1.6-lint-contour.md §1–§2 (карта членства workspace, почему item отдельный); plans/ERP-IMPL/findings/BP-P1-repo-skeleton.md §4 (шаблон пакета-скелета)
СКОУП: 1) `examples/example_plugin` — скелет по шаблону, зависимость только на `axioma_module_api`; 2) `examples/playground_app` — скелет ЧИСТЫМ Dart, без flutter-зависимости (D33/OQ-9); 3) секция `workspace:` корневого `pubspec.yaml` — снять `tools/axioma_lints` (навсегда, D31) и `tools/dep_graph_check` (вернёт P1.6), оставить комментарий с причиной; 4) прогнать Validation item'а (корневой `dart pub get`, melos analyze/format/test:unit)
НЕ ТРОГАТЬ: `tools/**` (P1.6) · остальные секции корневого `pubspec.yaml` — melos-секция, dev-deps, скрипты (P1.2) · 21 пакет `packages/*`/`contracts/*` (P1.3) · `.github/workflows/**` (P1.5/P1.6) · `plans/erp/**` (D2, дизайн заморожен)
```

**Состояние плана:** серия B1a (P1.1–P1.5) закрыта. Status Board: P1 **4/12** 🟢 (+2 🟠) — P1.0 🟢,
P1.1 🟢, P1.2 🟢, P1.3 🟠, P1.4 🟢, P1.5 🟠; P1.11 ⬜ (новый, исполняется ПЕРВЫМ), P1.6–P1.10 ⬜.
Фаза P1 не терминальна. Версия плана 0.4.1.

**Done:** (этот заход — `task:plan-design ERP-IMPL P1.6`, opus/high, дизайн; кода не писал)
- **ТЗ P1.6 переписано** под фактический контур: три пробы ГЕЙТ-0 на временном члене-пробнике
  (P-1 cli_util · P-2 контроль · P-3 итог) вместо неисполнимой сегодня формы блюпринта
  (`drift_dev` появится только на P5.2/IT-3); вердикт по-прежнему один из трёх (D21), но исход (2)
  засчитывается ТОЛЬКО по наблюдаемому диагностику из CLI `dart analyze`; Files догнаны
  (фикстурные пакеты, корневой `pubspec.yaml`, `.github/workflows/ci.yaml`); отменена инструкция
  заводить `@Temporal` здесь (владелец — P5.3, туда вписана адресная обязанность по имени).
- **Заведён item P1.11** «Замыкание pub workspace» — `examples/*` + список по факту; исполняется
  ПЕРВЫМ, до P1.6, и чинит корень независимо от исхода гейта.
- **D31/D32/D33** в `## 5. Decision Log`; §3 Routing получил строку P1.11 и обновлённое «Почему»
  P1.6; Status Board P1 4/11 → 4/12; `roadmap.md` — строка + launch-block P1.11, покрытие 58
  неисполненных items (58 + 6 P8 = 64); OQ-9; `index.md`, `brief/01-refinements.md` синхронизированы.
- **Слои знаний:** сырьё — `findings/RAG-P1.6-workspace-contour.md` (пины `RAG:✅ 2026-07-28` по
  первоисточнику pub.dev + два замера на дереве репо); синтез — `research/33-P1.6-lint-contour.md`.

**Проверено прогоном (2026-07-28, на рабочем дереве; все временные правки откачены):**
`custom_lint 0.8.1` → `cli_util ^0.4.2`, `melos 7.8.2` → `cli_util ^0.5.0`, `melos 8.2.2` → тоже
`^0.5.0` (pub.dev API). Замер З-1: `dart pub get --directory=tools/_probe_ws` (не-член внутри
дерева workspace) — 18 зависимостей, analyzer 14.1.0. Замер З-2: корневой `dart pub get` при
таком соседе — `Changed 84 dependencies!`, без ошибки про «стрей». Пробники удалены, корневой
`pubspec.yaml` восстановлен, `git status` по `pubspec.yaml`/`pubspec.lock`/`tools` — чисто.

**Remaining:** P1.11 (замыкание workspace, `plan-exec`) → P1.6 (⛔ ГЕЙТ-0, solo `plan-run`,
frontier/high) → серия B1b (P1.7–P1.8) → P1.9/P1.10 (owner-гейты ADR) → P2 (после авторинга
workflow W1, D26) → P3/P4+ по `roadmap.md`.

**Sources of truth:** `plan.md` (§3 Routing, §4 Status Board, §5 D21/D29/D31/D32/D33) ·
`phases/P1.md` (P1.11 и P1.6 — следующие) · `roadmap.md` · `research/33-P1.6-lint-contour.md` ·
`findings/RAG-P1.6-workspace-contour.md` · `open-questions.md` (OQ-7, OQ-8, OQ-9).

**Open risks:**
- **⛔ ГЕЙТ-0 остаётся открытым решением** — вердикт выносит P1.6; ожидаемый исход (2) native
  `analysis_server_plugin` прогоном не подтверждён: живёт ли native-плагин в CLI `dart analyze`
  (а не только в IDE) — `[UNVERIFIED]`, проверяется самим item'ом; исход (3) → `🔴 Blocked` + OQ-7
  владельцу, закрытие `🟠` запрещено (D21).
- **Порядок в фазе P1 ≠ нумерация** (D33): после B1a идёт P1.11, потом P1.6. Носители порядка —
  `roadmap.md`, §3 Routing, Phase Context P1; доска статусов порядка НЕ несёт.
- **CI не проверен сквозным прогоном** (остаток P1.5): после P1.11 корень станет резолвимым, но
  реальный push/PR не выполнялся; `actionlint` в среде отсутствует.
- **Локальный Flutter 3.35.7 (Dart 3.9.2) < канона 3.44** — OQ-9: до решения владельца ни один
  item не вносит flutter-зависимость в члены workspace; `examples/playground_app` — чистый Dart.
- OQ-1..OQ-8 без изменений; ⏱ гейт свежести фактуры (D22) — пины от 2026-07-27/28, разрыв < 30 дней.

**Workarounds/Deferred/Open questions:** полная батарея линтов §3.2 отложена до SP-9/IT-1 (P2.9,
буквальный Scope Excluded P1.6). Флаттеризация `playground_app` отложена до OQ-9. Ветвь (а) линта
`no_temporal_update` до P5.3 проверяется только на фикстуре — цена отмены прежней инструкции,
названа в `Consequences` D32.
