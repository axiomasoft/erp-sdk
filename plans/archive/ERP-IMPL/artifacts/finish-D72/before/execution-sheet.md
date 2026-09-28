# Исполнительный лист ERP-IMPL — 2026-09-27

Актуальная граница whole-plan refresh D65/D66: P1–P6 и P8 терминально закрыты;
P1 имеет принятые deviations. P7.1/P7.2/P7.3 GREEN; P7.4 closed-deviations
по D64. P7.5 SDK-only закрывается по D67. Остались P7.6–P7.8. Закрытые items повторно не выполнять.

**Design gate:** GREEN для fingerprint
`285dc866bb1872171c3f043ffa3682b6c6e923ee601e89089b03a14d5577f423`,
`findings/2026-09-27-design-audit-D66.md`. D66 рассмотрен явно: 10 известных
raw-lint diagnostics, остальные проверки PASS. Прежний GREEN исторический.
**Следующий шаг:** P7.6 после его admission; D67 разрешает SDK-only closure P7.5,
внешняя приёмка вынесена в docs/backlog/regcloud-external-acceptance.md.
Исторический design GREEN не переносится на изменённый fingerprint.
Точное состояние: `plan-work.py design-gate --plan-dir plans/ERP-IMPL`.

Один ряд — один admission; команды копируются из execution-sheet/v1 в roadmap.md.
В текущей сессии перед командой добавляется literal `$ `. Новая сессия нужна по
реальной границе контекста/возможностей или явному выбору владельца, а не номеру
строки. Для отдельного запуска launch-session.sh сохраняет соответствующие pins.
Маршруты и максимальный Review проверяет Task-компилятор. Формальная Batch для
P7 не задана: каждый outcome имеет собственные prerequisites и acceptance.

| Порядок | Item | Команда | Model class/effort | Review | Вход / terminal gate |
|:--|:--|:--|:--|:--|:--|
| 1 | P7.5 | `task:plan-run ERP-IMPL P7.5` | implementation/medium | light | D67: SDK contract/validator/negative corpus; external acceptance deferred вне плана. |
| 2 | P7.6 | `task:plan-run ERP-IMPL P7.6` | implementation/high | full | P7.1/P7.3 закрыты; нужен verified SP-21, разработка на signed fixtures. Production/terminal требует X5 и AiFina donor receipts. |
| 3 | P7.7 | `task:plan-run ERP-IMPL P7.7` | implementation/high | full | Требует product builds P7.4/P7.6; D64 не подтверждает AiResto build/hardware. 16h soak, restore, R/F и SP-28/SP-29 evidence. |
| 4 | P7.8 | `task:plan-run ERP-IMPL P7.8` | implementation/high | full | После P7.7; developer kit и все external platform donor receipts. |

P7.5 не ждёт полного P7.4/P7.6: X5 readiness экспортируется отдельно до полного
publisher closure, затем X5/M3.7 e2e сверяются интеграционно. Поэтому ссылки
P7.5↔P7.6 в Inputs не означают цикл terminal prerequisites. Missing donor pins
или receipts оставляют соответствующий внешний gate pending; сохраняется
независимая локальная SDK работа. SDK fixtures/emulator не заменяют production
content, expert review или hardware evidence.

Model mapping: implementation → gpt-6-sol; frontier → gpt-6-astra.
Scope/Required Reads/Validation — в item spec; supporting dossier P7 — в Inputs.
До внешних действий нужна соответствующая авторизация контура. Push/publish,
release, payment и правки чужих repo не входят в design finish.
