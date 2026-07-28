# HANDOFF — 2026-07-28 — after P1.5

**Next:** solo P1.6 — ⛔ ГЕЙТ-0 (`custom_lint`×`drift_dev`/analyzer + новый `custom_lint`×`melos`/`cli_util`, найденный этим заходом), маршрут `frontier/high · manual · full` (§3 Routing) — **ЗАПУСК ВРУЧНУЮ**, не `plan-exec`.

| Параметр | Значение |
|:--|:--|
| Model class | frontier |
| Effort | high — открытое design-решение (выбор пути линтования), владеет исходом (D21) |
| Capabilities | — |
| Context | continue (/clear) — ручной item |
| Суть | Резолв-проба custom_lint×drift_dev(analyzer) И custom_lint×melos(cli_util, новый); вердикт по трём исходам (classic/native/blocked); если резолвится — 5 базовых линтов + dep_graph_check + подключение в 21 pubspec |

```
Читай plans/ERP-IMPL/phases/P1.md item P1.6 целиком (Required Reads → Implementation Rules → Code Guidance → Validation), затем исполни ГОЛЫМ промптом по ТЗ item'а. Учти НОВУЮ находку P1.3 (phases/P1.md P1.3 Completion Notes/Pending Work): custom_lint 0.8.1 требует cli_util ^0.4.2, корневой melos ^7.8.2 требует cli_util ^0.5.0 — конфликт СВЕРХ канонического analyzer^8×analyzer^13 (D11/D21). Резолв-проба обязана учесть оба конфликта одним вердиктом (classic/native/blocked, D21), не только analyzer-пару.
```

**Состояние плана:** Серия B1a (P1.1–P1.5) закрыта полностью. Status Board: P1 4/11 🟢 (+1 🟠) —
P1.0 🟢, P1.1 🟢, P1.2 🟢, P1.3 🟠, P1.4 🟢, P1.5 🟠; P1.6–P1.10 ⬜. Фаза P1 НЕ терминальна.

**Done:** (этот заход — `task:plan-exec ERP-IMPL P1.1 P1.2 P1.3 P1.4 P1.5`, серия B1a)
- **P1.1** 🟢 — закрытие уже закоммиченного каркаса (`c6a8835`, из сессии D28): Validation
  репо-относительная прогнана и зелёная, task-контракт `allow`/`allow`. Bookkeeping `97beb65`+`5491ddd`.
- **P1.2** 🟢 — root `pubspec.yaml` (workspace + melos 7.8 секция) + `analysis_options.yaml` +
  `versions.yaml` (8 lanes D34) по `BP-P1-repo-skeleton.md` §1–§3. Гейт свежести фактуры (D22)
  пройден (разрыв 1 день). Полная резолюция явно отложена на P1.3 (текст самого item'а). Коммиты
  `36bd01f`+`ea4122b`.
- **P1.3** 🟠 — 21 пакет-скелет (5 contracts + 16 core) по `BP-P1-repo-skeleton.md` §4–§5: analyze/
  format/test:unit зелёные (диагностически, на урезанном workspace). **Находка**: `custom_lint
  0.8.1`(`cli_util ^0.4.2`) × `melos ^7.8.2`(`cli_util ^0.5.0`) — НОВЫЙ конфликт резолюции сверх
  D11/D21 analyzer-пары; custom_lint/axioma_lints НЕ подключены в 21 pubspec (буквально по Scope
  Excluded item'а — «custom-lint реализация — P1.6»), передано в Pending Work P1.6. `tools/`,
  `examples/*` НЕ созданы (вне Files P1.3). Коммиты `6d923ee`+`6938acd`.
- **P1.4** 🟢 — `CLAUDE.md` переписан к v3-канону (I1–I12 дословно, 9 инвариантов верхнего уровня,
  10 именованных линтов §3.2, карта 21 пакета+критпуть, порядок чтения); `AGENTS.md`-указатель
  обновлён (13→21, критпуть). Коммиты `1873488`+`1a6afc4`.
- **P1.5** 🟠 — 6 CI-workflow по `BP-P1-ci-workflows.md` §4–§7 (setup инлайнен в job вместо
  отдельного composite-экшена — вне Files item'а). YAML-синтаксис валиден ×6; postgres-сервис
  подтверждён локальным докером. **Материальный остаток**: сквозной зелёный прогон CI недостижим
  до P1.6 — корневой `pubspec.yaml` (P1.2) ссылается на несуществующие `tools/axioma_lints`/
  `tools/dep_graph_check`, поэтому `flutter pub get`/`melos bootstrap` падают на любом job'е ДО
  содержательных шагов (тот же корень, что находка P1.3). Коммиты `a7bccec`+`556fa94`.
- **Диагностический докер-контейнер** `axioma-ci-pg-check` (postgres:17-alpine) — остановлен
  (`docker stop`), не удалён (`docker rm` под deny-hard хуком); владелец может убрать вручную.
- **Процессное отклонение серии (все 5 items):** `handoff.md` перезаписывался ОДИН раз в конце
  серии, а не после каждого item'а — batch B1a исполнялся одной непрерывной сессией, промежуточные
  handoff'ы были бы немедленно устаревшими; зафиксировано здесь текстом (Known Deviations item'ов
  этот пункт не несут — он общий для серии, не отдельного item'а).

**Проверено прогоном:** `task_contract.evaluate` для P1.1–P1.5 (`implementation/medium`) — все
пять `pre_mutation: allow` / `pre_final: allow` на дереве соответствующего item-коммита.

**Remaining:** P1.6 (⛔ ГЕЙТ-0, solo, manual/frontier-high) → серия B1b (P1.7–P1.8, `plan-exec`
доступен) → P1.9/P1.10 (owner-гейты ADR, manual) → P2 (после авторинга workflow W1, D26) →
P3/P4+ по `roadmap.md`.

**Sources of truth:** `plan.md` (§3 Routing, §4 Status Board, §5 D21/D29/D30) · `phases/P1.md`
(P1.1–P1.5 закрыты, P1.6 — следующий) · `roadmap.md` · `findings/RAG-P1-custom-lint.md` +
`RAG-P8-stack-recheck.md §ГЕЙТ-0` (P1.6 Required Reads) · `open-questions.md` (OQ-7, OQ-8).

**Open risks:**
- **⛔ P1.6 ГЕЙТ-0 расширен новой находкой P1.3**: помимо канонического `custom_lint`(analyzer^8)
  ×`drift_dev`(analyzer^13), обнаружен `custom_lint 0.8.1`(cli_util^0.4.2)×`melos ^7.8.2`
  (cli_util^0.5.0) — оба конфликта живут в одном workspace-lockfile, P1.6 обязан вынести ОДИН
  вердикт (classic/native/blocked, D21) с учётом обоих, не только первого.
- **CI не зелёный сквозным прогоном** до закрытия P1.6 (P1.5 Pending Work) — guard-условия в
  `lint`-джобе уже написаны и сработают автоматически после появления `tools/axioma_lints`/
  `tools/dep_graph_check`, но реальный push/PR для подтверждения не выполнялся (вне scope).
  `actionlint` недоступен в среде — синтаксис проверен вручную (`yaml.safe_load`), не тем
  инструментом, что называет Validation item'а буквально.
- **`examples/example_plugin`, `examples/playground_app`** — заявлены в root workspace (P1.2),
  но ни один item P1.1–P1.6 их не создаёт (Files ни одного item'а их не покрывает) — открытый
  пробел, до P1.6 не мешает (P1.6 создаёт только `tools/*`), но полная резолюция workspace
  (`dart pub get` без урезаний) НЕ достижима и после P1.6 — нужен новый item либо расширение
  Files существующего. Не заведено как OQ — это находка ЭТОГО handoff'а, требует решения
  владельца/`plan-design` при подходе к P1.6 или после него.
- OQ-1..OQ-8 (кроме описанного выше) без изменений; ⏱ гейт свежести фактуры (D22) — пройден
  P1.2 (разрыв 1 день), актуален для P1.6/следующих items без повторной сверки, пока < 30 дней
  от 2026-07-27.

**Workarounds/Deferred/Open questions:** custom_lint/axioma_lints dev-dep отложены в 21 pubspec
до P1.6 (не workaround, буквальный Scope Excluded P1.3). `examples/*` — пробел владения (см. Open
risks выше), не заведён как формальный OQ этим заходом — решение за владельцем/`plan-design`.
