# ERP-IMPL — независимый design audit после D77

**Вердикт: GREEN.** Blocker/Major/Minor в проверенном дизайне не обнаружены.
**Fingerprint:** `f9e8c6bc49497e1862691310c450e7f49396d71f076d293ac9b62cc4f0dfa0a6`.
**Reviewer:** Codex GPT-6 Astra/xhigh, отдельная сессия
`01a0e8ce-09fb-74d1-88db-6471f3491505`; маршрут подтверждён provider-thread-state.
Evidence: `artifacts/design-audit-P9-2026-09-28/`.

## Наблюдение без блокировки

Raw lint сохраняет пять ранее принятых D72 ошибок missing printed write-site
labels и одно предупреждение `PORTABILITY_EXTERNAL_INPUT` для P9.3. В строке
`phases/P9/P9.3.md:9` обычное перечисление «отчёта/coverage/fix/proof/validation»
распознано линтером как абсолютный путь `/coverage/fix/proof/validation`.
В compiler execution inputs и dry bundle этого пути нет; действительные Inputs
и Required Reads разрешаются. Это диагностическое ложное срабатывание, не
отсутствующий вход и не шестое исключение D72. Предупреждение сохранено в evidence,
не подавлено. При будущей разрешённой правке спецификации перечисление можно
записать словами; отдельный design цикл ради этой стилистической правки не нужен.

## Scope и независимость

Проверен завершённый whole-plan finish после D77: единственный соответствующий
journal event, `finalize-result.json` и текущий handoff receipt согласованы с
fingerprint. Входной gate — `PLAN_DESIGN_AUDIT_MISSING`. Finish выполнен другой
сессией; прежний GREEN не переносился. Использован установленный Task 0.25.2
из owning source `../swissknifeman/packages/task`, mAInd connected.

Самостоятельно проверены D77, P9 phase/items, runbook, границы D39/D76,
порядок и acceptance, изменения plan/roadmap/execution sheet. Историческая
часть переиспользована после проверки hashes прежнего audit evidence и точного
совпадения всех 64 specs, compiler content hashes и восьми phase carriers.
Аудит не запускал продуктовые тесты, Grok или новую пересверку внешних фактов;
это допуск дизайна, не приёмка реализации SDK. Субагенты не использовались.

## Полнота и текущая дельта

| Проверка | Результат |
|:--|:--|
| Inventory / Task contracts | 9 фаз, 67 items; все 67 компилируются |
| Routing / strict execution sheet | 52 admissions; прежние 64 маршрута сохранены, добавлены три solo P9 implementation/high/full |
| Authored delta к предыдущему GREEN | Изменены plan.md и roadmap.md; добавлены P9 phase и три spec; остальные fingerprint inputs совпали |
| Fingerprint | Независимый пересчёт байтов совпал с runtime и finish |
| Supporting artifacts | Strict self-contained-design PASS; прежние P7 dossier/examples/capture сохранены |
| Dependencies | Полный recovery graph без неизвестных producers и циклов |
| P9 readiness | P9.1 START_ITEM; P9.2/P9.3 OUT_OF_ORDER_REQUEST до завершения P9.1 |
| Dry bundles | Все три P9 PASS; только dry rendering, без materialization и выдуманных результатов |
| Generated views | Все 67 states, status и decision views свежие; P9 Not started |
| Acceptance runbook | SHA-256 совпал с привязкой в P9 phase, входящей в fingerprint |

SHA-256 runbook:
`9229d01f74502f03ca3e56669e407bebd239c3acc1992355755fd354841039d4`.
При его изменении контракт требует обновить phase binding, выполнить finish
и получить новый design GREEN до admission.

Зависимости проверены владельцем алгоритма `plan_recovery`: P9.2 зависит от
P9.1, P9.3 — от P9.1 и P9.2; дополнительные зависимости от исторических
P1/P8 terminal. Поле `producer` в legacy portability-проекции Task Contract v1
всегда null и не использовалось как доказательство порядка. В `checks.json`
сохранены фактический recovery graph и ответы запрета преждевременного запуска.

## Содержательная проверка P9

D77 и первичный запрос в `brief/01-refinements.md#p9-owner-request` задают два
аудита всего принятого P1–P8 SDK scope с автофиксами и финальную проверку дельты.
P9.1/P9.2 требуют coverage каждого из 64 IDs и межпакетных стыков, первичные
источники, негативные сценарии и rechecks. Исторический GREEN не заменяет
текущую проверку. P9.3 не создаёт третий полный аудит и не разрешает писать
продукт; дефект возвращается owning P9 item через штатные repeat/fix gates.

Grok — отдельный read-only reviewer внутри P9.2, Sol сохраняет Task authority.
Первый отчёт Grok не получает findings Sol как подсказку. Raw response, session,
provider-owned model/effort proof, input hashes и проверка отсутствия writes
обязательны; argv без подтверждения ответа недостаточно. Недоступность Grok
или отсутствие proof оставляют P9.2 незавершённым, подмена Sol запрещена.
Таким образом, D38 не обходится. Фактическая доступность/auth/model proof остаются
проверкой P9.2 и этим design audit не заявляются.

Acceptance охватывает реальный Flutter workspace resolve/codegen, format,
analyze, dependency check, unit/SQLite/PG/property/golden, а также специфичные
item checks из coverage. PG обязателен, нулевой выбор тестов не даёт PASS,
Flutter suites требуют соответствующего runner, reuse требует совпадения всех
влияющих source/test/tool/config/environment hashes. Это согласуется с
`plans/erp/01_Data_Model_and_Tax_Engine.md §9`: money minor/rate nano,
temporal supersede, tenant isolation и dialect parity сохраняются.

D76 — известный вход P9.1: root solver/codegen должен реально провериться,
scratch solver не считается acceptance. D77 разрешает минимальные исправления
согласно уже принятому D39; proposed D76 не превращён в blanket upgrade grant.
Новые API, канон, пакеты, foreign repositories, релиз, OQ-3 и внешние outcomes
остаются за границами P9. SDK Blocker/Major требуют исправления и recheck либо
принятого owner решения; самовольное отложение ради GREEN запрещено.

## Пять исторических исключений D72

Проверены P7.1/P7.4/P7.5/P7.7/P7.8: journal schema, terminal_policy, spec hashes,
47 validation log hashes, implementation hashes P7.5 и дополнительный D67
receipt. SDK receipts P7.7/P7.8 привязаны к сохранённым validation и acceptance
contracts; внешние поля остаются pending/DEFERRED. Результаты совпали с прежним
аудитом. Множество и тексты пяти raw errors совпали с прошлым GREEN и finish P9.

Это совместимость исторического представления, не реконструкция allow codes,
не новый Task route P7.8 и не повторный runtime PASS. Raw lint не объявляется
zero-errors. D64/D67/D68/D70/D71 external product/publisher/hardware/platform
acceptance и OQ-3 остаются deferred/unaccepted. Отсутствующая первичная команда
исторических P8.2–P8.6 остаётся provenance limitation.

## Запись и передача

`checks.json`, `candidate.json` и три dry bundles сохраняют проверенный дизайн.
`baseline.json`/`integrity.json` подтверждают неизменность продукта, specs,
канона, прежних evidence, HEAD/index и исторического journal prefix.
До GREEN штатные writers однократно сверяют/обновляют audit-owned projections;
candidate повторно сравнивается. После нового audit event обновляется status.

`phase_close_gate` относится к Pn и здесь неприменим: phase closure и
`audit_finalization(close_admission='allow')` за фазу не утверждаются.
Для design применяется fingerprint-bound journal event и `design_gate`.
Финальные gate, delivery receipt и post-audit checkpoint сохранены отдельно.

В verifier уточнены проверки технических проекций: номера строк Routing
закономерно сдвинулись, supporting registry получил P9, зависимости читаются
из recovery owner, единственное prose warning сохранено. Эти поправки касаются
только audit tooling. Authored design и продукт не правились; commits не создавались.
Проверка delivery выявила неверный формат нового заголовка handoff; выполнена
одна локальная правка audit-owned carrier к каноническому `after P9`, receipt
пересобран. Дополнительный audit event и новый design цикл не создавались.

**Next:** run-items: task:plan-run ERP-IMPL P9.1.
Новый root GPT-6 Sol/high — по прямому запросу D77. P9 этим аудитом не запускалась.
