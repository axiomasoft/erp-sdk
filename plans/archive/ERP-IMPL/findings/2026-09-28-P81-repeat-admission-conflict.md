# P8.1 — воспроизведённый барьер отдельного повтора

N1 устранён. Dry render PASS; raw lint — ровно пять исторических D72 labels,
новых ошибок нет. Новый finish и независимый design audit GREEN:
`72fc8ca30472319b9712cf6d4765cf86fb81c86884754f7ec38111615b3e6389`.
Это design admission, ещё не execution admission.

## Воспроизведение

`plan_work.prepare(plan_dir, 'P8.1', command='plan-run', actual_route=<provider proof>)`
отказал до durable start: `BATCH_STALE`, внутренний
`TERMINAL_EVIDENCE_REQUIRED: terminal item требует reducer decision`.
Evidence — `artifacts/P8.1-repeat-2026-09-28/prepare-blocked.json`,
маршрут текущего root — `route.json` (GPT-6 Sol/high, provider-thread-state).

`task_contract.admit_batch()` перед новым solo admission вызывает
`_derived_completed_prefix()`. Последний читает исторический terminal import
P8.1 (journal line 7) и требует современный `terminal-evidence/v1`, которого
историческая запись не содержит. Даже современный закрытый solo item попадает
в `BATCH_REQUIRED` при непустом completed prefix. В текущем API `prepare`
нет отдельного owner-bound режима повторного исполнения terminal item.

D73 — авторизация владельца на повтор, но runtime не потребляет её как
отдельный repeat contract. Design audit проверил dry render/recovery readiness,
а не успешный `batch_admission`; GREEN не означает преодоление этого отказа.
История и отчёт 2026-07-27 остаются неизменны.

## Конкретное предлагаемое расширение Task

Owning source: `../swissknifeman/packages/task/`, не installed cache.

1. Ввести ограниченный `repeat-admission/v1`, привязанный к accepted owner
   decision, item, current finished/GREEN design fingerprint, digest текущего
   spec, sha256 исторической terminal journal line и новой attempt/run identity.
   Он требует отдельного owner request и не утверждает старый результат заново.
2. Facade `prepare` и `batch_admission` принимают этот контракт только для
   отдельного solo повторного item. Предыдущее terminal history не становится
   completed prefix нового run. Без контракта нынешний отказ сохраняется.
3. Новый start по-прежнему проходит текущие design/route/authority/input/evidence
   gates; создаёт attempt=2 и provider-bound route-run receipt. Никаких manual
   state resets, переписывания history или exceptions D72.
4. Finalize должен завершать независимый repeat scope, сохраняя историческую
   phase closure; повтор одного item не должен автоматически закрывать заново
   всю terminal phase или требовать перепроверки siblings.
5. Проверки: foreign/stale/reused repeat contract отклоняется; history prefix
   неизменен; попытка без owner contract не допускается; valid repeat получает
   новый run и корректный terminal receipt; ERP-IMPL compatibility — реальный
   prepare/finalize. Соблюсти owning package version/delivery policy, установить
   доставленный runtime и повторно подтвердить route. Consumer wrapper не заменяет
   доставку и не считается доказательством исправленного Task.

Это новый публичный режим Task, а не правка плановых ссылок. Текущая авторизация
ограничена плановыми носителями и исключает продуктовый код; расширение shared
package требует отдельной авторизации. `architect:package-contribution-protocol`
говорит: «Consumer-only convenience or speculative generalization does not
 authorize an unrelated public API expansion».

## Текущее состояние

P8.1 повтор не запускался; внешние факты на 2026-09-28 не пересверены.
Нет новых claimed GREEN/blocked terminal outcomes по item. Исходная цель
владельца остаётся незавершённой. Product code/канон/external acceptance,
старые terminal rows и пять D72 exceptions сохранены. Подготовленные fetch/probe
scripts не выполнялись и не являются source evidence.
