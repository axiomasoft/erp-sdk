# ERP-IMPL — отдельный design audit после N1/D73

**Вердикт: GREEN.** Новых Blocker/Major/Minor в проверенной дельте нет;
N1 предыдущего D72 audit устранён.
**Fingerprint:** `72fc8ca30472319b9712cf6d4765cf86fb81c86884754f7ec38111615b3e6389`.
**Reviewer:** Codex GPT-6 Astra/xhigh; текущий вызов
`$ task:plan-audit ERP-IMPL design` подтверждён provider-thread-state.
Evidence: `artifacts/design-audit-P81-repeat-2026-09-28/`.

## Предмет и независимость

Основание — явный запрос владельца на отдельный design audit,
`artifacts/P8.1-repeat-2026-09-28/preparation.md` и принятый D73.
Проверен новый finish из `artifacts/finish-P81-repeat-2026-09-28/`:
его единственный journal event и finalize receipt совпадают с текущим fingerprint.
Входной gate — `PLAN_DESIGN_AUDIT_MISSING`; старый GREEN не перенесён.

Review выполнен в этой отдельной сессии frontier/xhigh. Субагенты и внешний
reviewer не использовались. Самостоятельно оценены N1/D73, границы повтора,
все compiler contracts, execution-sheet rows и объявленные зависимости.
Для неизменённой части D72 повторно проверены bytes/hashes и переиспользовано
её evidence. Весь продукт заново не ревьюился; продуктовые тесты и проверка
свежести внешних фактов не выполнялись.

## N1 и точная дельта

Только `phases/P8/P8.1.md` изменился среди 64 specs и compiler content hashes.
Его десять Inputs теперь являются отдельными существующими repo-root paths;
Files указывают на реальные Layout v2 item carriers и новый dated output.
Прежний отчёт включён как Input, новый результат получает отдельный путь
`findings/RAG-P8-stack-recheck-2026-09-28.md` и evidence directory.
Validation явно требует новую дату, первичные evidence hashes, dry bundle
и отсутствие новых lint ошибок при точном baseline D72.

Список проверяемых фактов, запрет массового latest-upgrade, проверка совместимости,
запрет изменения канона и правило эскалации несовместимости сохранены.
Новая дата результата не превращает историческую проверку в текущую.
Допуск не разрешает product/pubspec/lock changes или пересмотр архитектуры.

Независимый byte-level пересчёт текущих authored inputs совпал с runtime
fingerprint. Подстановка только прежних bytes P8.1 из сохранённого before
восстановила точно D72 fingerprint
`127beb1e7fa8d5ab4f4d1dff7b8d43097053082e987829937841a0735b735b11`.
Это подтверждает отсутствие другой authored-дельты. D73 не входит в стандартный
fingerprint и отдельно закреплён SHA-256
`436a0d05ea2e32c6bd3bfcb4e2c9de2dd3f9c775f7bdc84a57bba426819f5e51`.

## Полнота и границы admission

| Проверка | Результат |
|:--|:--|
| Phase/item inventory | 8 фаз / 64 contracts; 63 specs и все phase carriers совпадают с D72 |
| Routing / execution-sheet | 49 прежних logical slots; membership, command, route и Review неизменны |
| Dependencies | Граф producer annotations совпадает с D72; неизвестных producers и циклов нет |
| Supporting artifacts | Strict self-contained-design PASS; dossier/examples/evidence carriers неизменны |
| N1 dry bundle | PASS; 15 entries из Inputs/Required Reads; bundle не материализован |
| P8.1 route | implementation/high, GPT-6 Sol/high, manual/light, solo, continue-root |
| Repeat readiness | Read-only `validate_execution_target` PASS; `validate_request` возвращает START_ITEM |
| History | P8 закрыта; P8.1 сохраняет единственную историческую terminal row attempt=1; phase re-entry не создаётся |

Dry manifest на момент проверки:
`f9066ba4f85758eb2d58f8ad06e00dcdacc59f6897034e62afa3ba3bc5c3cecb`.
Он зависит от live Inputs и отличается от authored design fingerprint;
родитель получает свежий bundle штатным `prepare` перед исполнением.

D73 разрешает отдельный run того же solo slot, а не новую фазу/slot.
Проверенный runtime `plan_recovery.start` вычисляет следующий attempt как
предыдущий + 1: здесь ожидается 2. Собственный run_id и route-run receipt
создаст родитель при `plan-work.py prepare --command plan-run` после GREEN.
Аудит не выдаёт route receipt за будущую implementation-сессию и не запускает item.
P8.2–P8.6 и закрытие P8 остаются историческими terminal outcomes.

## Reuse D72 и пять исключений

Повторно совпали 1288 product/support hashes D72, 1024 protected hashes
подготовки, 20 supplemental digests D72 и восемь digests его audit evidence.
Все пять historical terminal rows прошли journal schema/terminal_policy;
spec digests, 47 validation log hashes, три implementation hashes P7.5,
D67 validation и SDK receipt/acceptance-contract hashes совпали.
Точный D72 wrapper сохранён в новом finish без изменения:
`64824def6cf90c22edeef7073356152f069b3c8fda25adc8d1e035333046f9a4`.

Raw lint содержит **ровно пять прежних missing printed write-site labels**:
P7.1/P7.4/P7.5/P7.7/P7.8. Множество и тексты совпали с D72 и новым finish;
новых ошибок и warnings нет. Это не raw-lint zero-errors. Исключения не
расширялись, Diagnostics не подавлялись в аудите. Исторические allow codes
не реконструировались, отсутствующий Task route P7.8 не утверждается.

D16/D64/D68/D70/D71 и OQ-3 сохранены. Actual product builds, hardware/16h soak,
restore, SP-21/X5/AiFina и platform donors остаются deferred/unaccepted.
SDK receipts P7.7/P7.8 сохраняют external pending/DEFERRED; новый design GREEN
не означает product/release readiness или успешную пересверку P8.1.

## Запись результата и передача

`checks.json` содержит 64 contracts, inventory, routing, dependency graph,
точную дельту, reuse proofs и supplemental hashes. `candidate.json` хранит
runtime design snapshot; `p81-readiness.json` — read-only готовность повтора.
`baseline.json`/`integrity.json` закрепляют 1623 protected files, HEAD/index,
неизменные specs/канон/product/history и прежний journal prefix.
`regeneration.json` сохраняет однократное обновление audit-owned projections
и повторную проверку того же candidate перед записью GREEN.

`phase_candidate_fingerprint`/`phase_close_gate` требуют target `Pn`.
Для `design` phase closure и `audit_finalization(close_admission='allow')`
не заявляются; применим runtime `design_gate`. Новый `audit-green` event
привязан к точному fingerprint; окончательный gate и delivery receipt
сохранены в `design-gate.json` и `delivery.json`.

Начальная проверка локального verifier обнаружила ожидаемые изменения
handoff digest и P8.1 spec digest внутри batch metadata. Сравнение исправлено
на точные неизменные route/membership поля с отдельной проверкой live digests;
исходный baseline сохранён. Writer также отклонил первоначальную journal note
за превышение 300 символов до записи; note сокращена, подробности оставлены
в этом отчёте. Это исправления audit tooling, не дефект плана и не расширение
пяти исключений. Product repair не выполнялся.

**Next:** run-items: task:plan-run ERP-IMPL P8.1.
Исполняет родитель implementation/high по D73. Этот design audit завершён;
P8.1 не запускался. Commits не создавались.
