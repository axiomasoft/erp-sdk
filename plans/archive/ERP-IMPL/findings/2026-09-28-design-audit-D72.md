# ERP-IMPL — design audit после D72

**Вердикт: GREEN** для завершённого SDK scope, с проверенной совместимостью D72.
**Fingerprint:** `127beb1e7fa8d5ab4f4d1dff7b8d43097053082e987829937841a0735b735b11`.
**Reviewer:** Codex GPT-6 Astra/xhigh; маршрут текущего вызова подтверждён
provider-thread-state, `artifacts/design-audit-D72/route.json`.

РЕЖИМ: один design audit по явному `$ task:plan-audit ERP-IMPL design`.
ВХОД: finish D72, его точный fingerprint, D66–D71 и предыдущие design verdicts.
СКОУП: 8 фаз, 64 item contracts, 49 admissions; смысловая дельта D70/D71/D72,
SDK/external boundaries и сохранённые terminal evidence.
НЕ ТРОГАТЬ: product code, принятые item specs, дизайн-канон, чужие изменения,
исторические terminal rows и внешние системы.

## Находки

Blocker/Major в текущем завершённом SDK scope не обнаружены. Новый GREEN
относится к указанному fingerprint; прежний verdict не перенесён.

**N1 — Minor, готовность отдельного повтора P8.1.** В
`phases/P8/P8.1.md:7` группа Inputs содержит один полный plan-relative путь
и сокращённые соседние имена в одной записи. Read-only
`plan_bundle.model(plan_dir, 'P8.1')` воспроизводимо возвращает
`unresolvable_entry` для группы `findings/RAG-P1-stack-melos.md`,
`RAG-P1-custom-lint.md`, `RAG-P2-misc-packages.md`,
`RAG-P2-sp10-drift-temporal.md`, `RAG-P2-sp14-15-ui-stack.md`.
Кроме того, Files в строке 8 ещё называют legacy `phases/P1.md`,
`phases/P4.md`, `phases/P5.md`, `phases/P6.md`.

Это ограничение повторного использования исторического terminal spec,
а не опровержение результата P8.1 от 2026-07-27 или SDK GREEN.
Finish/runtime исключает закрытые items из обязательного нового bundle render;
D72 прямо оставляет повтор P8.1 отдельному admission. Поэтому N1 не блокирует
этот design verdict, но прямой повтор по нынешнему bundle не готов.
Owning continuation: при отдельном admission повторной пересверки P8.1
нормализовать Inputs и Files для Layout v2, проверить dry render и штатный
admission актуального состояния. Только после этого —
`task:plan-run ERP-IMPL P8.1`. Этот аудит не переоткрывает P8 и не меняет spec.

## Проверенное покрытие

| Проверка | Результат |
|:--|:--|
| Finish | Есть journal event `plan-design/finish` и receipt точного текущего fingerprint |
| Все фазы/items | 8/64; Task Contract compiler обработал каждый item; все исходы terminal в принятом scope |
| Routing | 64 compiler rows; strict execution-sheet/v1 совпадает с 49 admissions по команде, маршруту и Review |
| Зависимости | Объявленные producer annotations не содержат неизвестных items или циклов; смысловой порядок P7 отдельно сверен с Phase Context и Implementation Rules |
| Supporting artifacts | Strict self-contained-design PASS; dossier/evidence note/examples/no-search carrier присутствуют |
| P7.7/P7.8 | Dry render PASS без материализации будущих bundles; SDK prerequisites совпадают с D70/D71 |
| D72 historical compatibility | 5 terminal rows прошли journal schema и terminal_policy; spec digests совпали; все 47 validation log hashes совпали |
| P7.5 | Дополнительно сверены D67 validation и три implementation hashes |
| SDK receipts P7.7/P7.8 | Совпадают validation и acceptance-contract hashes; external statuses строго pending/DEFERRED |
| Сохранённые логи | Проверены финальные test/analyze/dependency results и ожидаемые reject pending manifests; продуктовые тесты заново не запускались |

Смысловой review выполнен в этом отдельном root-вызове. Дополнительный
субагент или внешний reviewer не использовался; их участие не заявляется.
Неизменённая историческая часть сверена структурно с reuse ранее принятого
evidence D66/D69; весь продукт повторно не ревьюился.

## D70/D71/D72 и дизайн-канон

D70 ограничивает terminal P7.7 SDK support/redaction, collectors и verifier.
Два прохода санитизации, consent, tenant/PDP host boundary, изоляция durable
audit и отказ от некалиброванных SLO сохраняют требования 12 §8–9.
Actual builds, R/F/SP, 16h hardware soak, restore и OQ-3 остаются непринятыми.

D71 ограничивает P7.8 developer kit/CLI/headless contracts. Пять публичных
contracts изолированы от private core; lifecycle принадлежит module_api
(03 §1.3/§2.2/§2.4). Fake context не объявляется Flutter host или настоящей
финансовой/DB реализацией; RegHub moderation/signing, product train, security
worker shutdown и внешние платформенные outcomes сохраняют своих владельцев.
Offline verifier проверяет структуру/хеши; authenticity и предметную полноту
donor evidence принимает reviewer. Pending manifests не становятся приёмкой.

Plan, roadmap, execution sheet и P7 context согласованы с SDK scope.
Датированные D72 уточнения dossier/examples явно имеют приоритет над
сохранёнными историческими формулировками о product prerequisites.
SDK P7.4/P7.6 → SDK P7.7 → SDK P7.8 не создаёт цикла с внешней приёмкой.
D16/D64/D68, SP-21/X5/AiFina и platform donor obligations сохранены.

## Пять исключений D72

Raw lint сообщает ровно пять missing printed write-site labels:
P7.1/P7.4/P7.5/P7.7/P7.8. Неожиданных ошибок и read-budget exceptions нет.
Это **не raw-lint zero-errors**. Совместимость принята только для этих
исторических записей при проверенном evidence. Старые pre_mutation/pre_final
allow не реконструировались; для P7.8 не заявлен отсутствующий Task route.

Проверен wrapper D72: понижение ограничено указанными items, диагностикой и
phase carrier; перед ним проверяются schema/policy/spec/log/receipt hashes.
Это не waiver RED acceptance, stale inputs, authority или новых route gates.
Installed Task не менялся. Decision files и wrapper не входят в стандартный
design fingerprint, поэтому их bytes закреплены supplemental hashes в checks.json.

## Evidence и передача

`artifacts/design-audit-D72/checks.json` сохраняет snapshot, 64 compiler contracts,
routing/dependencies, supporting artifacts, dry bundles и 47 проверенных хешей.
`baseline.json`/`integrity.json` подтверждают неизменность 1288 product/support
файлов, HEAD, design fingerprint и прежнего journal prefix.
`delivery.json` содержит согласованный Next; `design-gate.json` — текущий gate.
Проекции обновлены штатными writers; новый audit event привязан к fingerprint.

`phase_close_gate` и `audit_finalization` относятся к phase candidate `Pn`;
для design target они не вызываются и phase closure не заявляется.
Сохранён runtime design snapshot; результат проверяется `design_gate`.

**Next:** waiting: P8.1 — отдельный admission повторной пересверки после нормализации Inputs/Files для Layout v2 и успешного dry render.
Маршрут будущего P8.1 из compiler: implementation/high, GPT-6 Sol/high,
continue-root. Аудит завершён; это рекомендация продолжения, не его запуск.
Внешняя product/publisher/hardware/platform приёмка остаётся deferred/unaccepted.
