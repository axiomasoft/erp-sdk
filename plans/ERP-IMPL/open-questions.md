# ERP-IMPL — Open Questions

Спорное/нерешённое, вынесенное из тела плана (plan-protocol §3). Статусы:
`Exploration` · `Decision pending (owner needed)` · `Resolved → D#`.

---

## OQ-1 — mcp_dart: версия 2.2.0 (Lockfile) vs 0.6.1 (RAG latest stable)

**Статус:** Resolved → D10 (2026-07-12)
**Резолюция:** канон был ПРАВ. Детерминированная сверка pub.dev (RAG-жатва wf_807a2df5,
`findings/RAG-P1-stack-melos.md` + `RAG-P2-sp1-mcp.md`, adversarial ✅): community
`mcp_dart` latest = **2.2.2** (пиннить `^2.2.2`, дельта 2.2.0→2.2.2 patch). Ранний
вердикт «0.6.1» (`P1-stack-lockfile-rag.md`) был путаницей с ДРУГИМ пакетом: официальный
`dart_mcp` (labs.dart.dev) = 0.5.2 «experimental, likely to evolve quickly» — НЕ пиннить,
занесён в радар миграции при стабилизации. Ранний findings-файл помечен устаревшим.

## OQ-2 — evaluator-placement: `axioma_expr` (#17) vs utils-размещение

**Статус:** Decision pending (owner needed) — решается P1.10 (ADR-раунд #2)
**Суть:** общий AXF-предикат-evaluator нужен и `axioma_ui`, и `axioma_authz` (RV-3 F2,
`02 §8.5`). Размещение — отдельный пакет `axioma_expr` (17-й, меняет счётчик пакетов)
ЛИБО в `axioma_utils`. До решения evaluator НЕ реализуется дважды. Влияет на P1.3-scaffold
(16 vs 17 пакетов) и все доки-счётчики.
**Что нужно:** решение в P1.10 (opus/high) → ADR + `Resolved → D#` здесь + фиксация счётчика
во ВСЕХ доках (CLAUDE.md / 00 §4 / 02 §2.1). Если #17 — добавить пакет-скелет (правка P1.3-результата).
**Владелец:** exec-исполнитель P1.10 + review opus/xhigh.

## OQ-3 — SQLCipher-путь для standalone at-rest устарел (канон 00 §6)

**Статус:** Decision pending (owner needed) — держатель P7.6 (IT-10 / M3.9), НЕ на критпути
**Суть:** Stack Lockfile `00 §6` фиксирует «SQLCipher ✅ для standalone at-rest» (ADR-015/018).
RAG-жатва (adversarial verify LIVE 2026-07-12, `findings/RAG-P2-misc-packages.md` §Adversarial):
`sqlcipher_flutter_libs` **0.7.0+eol — официально no-op** («no longer does anything»); текущий
канон drift ≥2.32 (drift.simonbinder.eu/platforms/encryption) = **SQLite3MultipleCiphers через
build hooks sqlite3 3.x** (`hooks.user_defines.sqlite3.source: sqlite3mc`), `PRAGMA key` в
`setup:` у `NativeDatabase.createInBackground`, проверка `PRAGMA cipher`; про SQLCipher прямо:
«no longer supported with a straightforward setup» (legacy-открытие: `PRAGMA cipher='sqlcipher';
PRAGMA legacy=4` перед key).
**Что нужно:** к моменту M3.9 (standalone-инсталлятор) — новый D# «sqlite3mc вместо SQLCipher»
(supersedes формулировку 00 §6/ADR-015-строку по механике шифрования; сам принцип at-rest
encryption НЕ меняется). До M3.9 ничего не блокирует.
**Владелец:** plan-design при развёртке P7.6; техвердикт уже собран в findings.

## OQ-4 — `docs/03_Dev/modules/*.md` устарели относительно замороженного канона v3

**Статус:** Decision pending (owner needed) — держатель: отдельный docs-item после кодовой волны
(кандидат — P7.3, IT-7 «документы-контракты»); критпуть НЕ блокирует
**Суть:** модуль-доки vault'а (`docs/03_Dev/modules/*.md`, обновлены 2026-06-11 — эпоха v1)
материально расходятся с дизайн-каноном v3 (`plans/erp`, заморожен D2). Найдено при детализации P4:
- `axioma_utils.md`: `Money` с типом `Currency`, методом `formatted()` и дефолтным half-even-округлением
  vs канон — `currencyCode` (ISO-4217 String), форматирование в l10n-слое, округление ВСЕГДА явное
  (`RoundingMode` параметром, дефолта нет — `02 §7.5`, `01 §9.1 I7`); `DatePeriod` vs `BusinessDate`+`DateRange`;
  `Pagination` и `Validators` (ИНН/БИК/ОГРН) — в дереве `02 §2.4.1` отсутствуют (см. OQ-5).
- `axioma_events.md`: `CoreEvent` + `StreamController.broadcast` vs канон — `EventEnvelope` + `EventTypeRegistry`
  + приоритеты/sync-async/изоляция подписчиков; frontmatter объявляет `deps: [axioma_core]` — **инверсия
  направления зависимостей** (канон: core → events, `02 §2.4.3`).
- `axioma_core.md`: `AxiomaLocator` (сервис-локатор) vs Riverpod 3 (`02 §7.4`); `SdkLifecycle` из 5 стадий
  vs kernel-FSM из 8 (`02 §2.4.3`); раздел «SDK Client Framework» (BaseSdkClient/RateLimiter) в каноне v3
  отсутствует как часть `axioma_core`.
**Риск:** модуль-доки прописаны в Required Reads скелетов P4–P7 — исполнитель, прочитав их как источник,
реализует v1-архитектуру (сервис-локатор, широковещательный Stream, Money с форматированием) и пройдёт
собственные тесты. Это дефект уровня «зелёный, но не тот продукт».
**Что сделано сейчас (D14):** items P4.1–P4.3 несут явную пометку «НЕ источник» с перечнем расхождений;
`plans/erp` — единственный источник для кодовой волны.
**Что нужно:** решение владельца — (а) переписать модуль-доки под v3 после закрытия соответствующих фаз
(доки следуют за кодом), либо (б) пометить их `status: legacy-v1` во frontmatter сразу, либо
(в) удалить, оставив каноном только `plans/erp` + генерируемые API-доки. Вариант (б) дёшев и снимает риск
немедленно.

## OQ-5 — `Pagination` и `Validators` РФ-реквизитов: чей это пакет

**Статус:** Decision pending (owner needed) — держатель: **exec P5.2** (`axioma_data` — потребитель
`Pagination`); не блокирует P4.1, там они явно вынесены из Scope. Перенос держателя (сверка P8.6, D19):
детализация P5.2 (прогон 2, 2026-07-27) вердикта не дала — вердикт фиксируется D# исполнителем exec P5.2
ДО реализации list-методов репозиториев
**Суть:** legacy-модуль-док `axioma_utils.md` относит к utils `Pagination` (принимается всеми list-методами
репозиториев) и `Validators.inn/bik/ogrn` (используются формами и импортом справочников). В каноне v3
дерево `02 §2.4.1` этих подпапок НЕ содержит (`ids/money/time/json/crypto/logging`), и явного владельца
в других разделах при детализации P4 не найдено.
**Варианты:** (а) `Pagination` → `axioma_contracts` (его типы в сигнатурах репозиториев data — значит,
контрактный тип), `Validators` → `axioma_regcontent`/`axioma_data` (РФ-специфика = контент/справочники);
(б) оба в `axioma_utils` как «примитивы без бизнес-логики» (позиция legacy-дока);
(в) `Validators` — вообще не ядро, а продуктовый слой (у AiFina/AiResto разные наборы реквизитов).
**Что нужно:** вердикт на exec P5.2 (`axioma_data` — потребитель `Pagination`) с фиксацией D#;
до вердикта ни один item их не реализует (двойная реализация в двух пакетах — худший исход).
**Доведено до носителя (2026-07-27, D24):** обязанность вписана в ТЕЛО item'а P5.2 —
Implementation Rules («ГЕЙТ OQ-5: вердикт ДО первого list-метода»), Deliverables («без записи
item не закрывается») и Required Reads (п. 6 — этот файл). До `finish` обязанность жила только
здесь, а исполнитель читает ТЗ item'а (§2 Execution Rules) — находка аудита M5.

## OQ-6 — приоритет программы: скорость до первого кода vs полнота дизайна

**Статус:** Decision pending (owner needed) — держатель: **владелец**; ничего не блокирует
(план де-факто уже выбрал полноту)
**Суть:** реконструкция слоя 0 (`brief/`, D20) показала: директивы владельца на этот счёт в
носителях НЕТ. План де-факто выбрал полноту — три дизайн-прогона + фаза P8 + `finish` + аудит,
при нулевых строках кода спустя 15 дней. Это может быть ровно тем, чего владелец хочет (ядро
экосистемы, цена ошибки — переделка 16 пакетов), а может быть незамеченным дрейфом.
Сопряжено с причиной 19 pre-mortem'а (`research/01-premortem.md`): волна ведётся соло с
многомесячными паузами (WIP-limit D12), и каждый лишний дизайн-заход отодвигает момент, когда
план начнёт проверяться реальностью кода.
**Варианты:** (а) статус-кво — полнота, exec стартует после GREEN-аудита; (б) сузить первый
заход до P1 (IT-0) и начать код, остальное дособирать по ходу; (в) поднять WIP программы
(снять D12) — вопрос к оркестру `2026.07.17-AXIOMA-ORCHESTRA`, не к этому плану.
**Что нужно:** явное «да, полнота» либо коррекция; при (б)/(в) — новый D# и пересборка
`roadmap.md`.

## OQ-7 — аппетит к риску по ⛔ ГЕЙТ-0: волна без машинных линт-гейтов

**Статус:** Decision pending (owner needed) — держатель: **владелец**, триггер — исход (3)
item'а P1.6 (D21); заранее решать не требуется, вопрос сформулирован ДО того, как исполнитель
в него упрётся
**Суть:** `custom_lint 0.8.1 (analyzer ^8)` и `drift_dev 2.34.5 (analyzer ^13)` не резолвятся
в одном workspace (RAG:✅ 2026-07-27, переподтверждено P8.1). Основной кандидат — native
`analysis_server_plugin` — на момент планирования вердиктом НЕ является. Если оба пути
провалятся, волна лишается пяти машинных запретов (`no_double_money`, `no_raw_sql`,
`no_autoincrement`, `no_temporal_update`, `no_src_import`), от которых условно зависят пять
Validation в P4.1/P4.2/P4.3/P5.1/P6.1.
**Варианты:** (а) понизить `drift_dev` до совместимого с analyzer ^8 — платим отказом от фич
drift 2.34 (нативный `BEGIN IMMEDIATE` — норматив P5.3, `research/22 §Р-1`), то есть чиним
линты ценой темпорального слоя; (б) принять волну без машинных линтов, заменив их обязательным
ревью-чеклистом в PR-template (P1.8) и грепами в Validation каждого item'а — дешевле, но
защита становится дисциплинарной, а не машинной; (в) отложить кодовую волну до стабилизации
`analysis_server_plugin` — самый дорогой вариант, зато не платит ничем из архитектуры.
**Что нужно:** решение владельца в момент срабатывания триггера; исполнитель P1.6 выбирать
между этими вариантами НЕ уполномочен (D21) — он останавливается на `🔴 Blocked` и эскалирует.

## OQ-8 — конфликт канона: `plan-close.md`:103 разрешает closure `🟠`, `plan_lint.py` D76 её запрещает

**Статус:** Decision pending (owner needed) — держатель: **владелец swissknifeman**
(`packages/task`); ERP-IMPL — потребитель канона, править чужой SSOT из плана-потребителя
запрещено (`plan-protocol` §12, §11 cross-plan gate)
**Суть:** для одного и того же сочетания кодов `task_contract` — `pre_mutation: allow` +
`pre_final: block:ACCEPTANCE_NOT_PUBLIC` — два канонических носителя дают противоположный
вердикт:
- `commands/plan-close.md`:103 (таблица код→действие): «реальный — … `🟠 Done with deviations`
  с Known Deviations, НЕ тихий `🟢`» → **закрытие разрешено**;
- `lib/task/plan_lint.py`:402-435 (`_lint_write_site_codes_44`, D91/D76): item со статусом
  `🟢`/`🟠` и `Updated` ≥ `2026-07-27` обязан нести ОБА кода `allow`, иначе `diag.error` →
  **закрытие запрещено**.

Расхождение живёт и внутри самого `plan-close.md`: абзацем выше таблицы стоит «Гейт бинарен …
любой `block:*` — красное», что строке 103 противоречит; `plan-protocol` §13 повторяет бинарную
формулировку. Гейт `_lint_write_site_codes_44` — **не opt-in** (Meta-поле `Closure Protocol` он
не проверяет, вызов `plan_lint.py`:1831), поэтому задевает любой план флота.
**Кого задевает:** любой план, чей item закрывается без публично проверяемого acceptance-пункта
— структурно это все кросс-репо планы, где дом плана и дом deliverables различаются. ERP-IMPL
упёрся первым (P1.1, 2026-07-28).
**Варианты (не выбираются здесь — чужой канон):** (а) признать правым `plan_lint.py` и
переписать строку 103 `plan-close.md` под бинарный гейт (тогда `ACCEPTANCE_NOT_PUBLIC` —
блокер, а не material-триггер); (б) признать правой строку 103 и сузить
`_lint_write_site_codes_44` до `pre_mutation`, оставив `pre_final: block:ACCEPTANCE_NOT_PUBLIC`
маркером `🟠`; (в) развести случаи явно: `ACCEPTANCE_NOT_PUBLIC` — material-триггер `🟠`,
остальные `block:*` — блокеры.
**Влияние на ERP-IMPL:** после D29 (переезд SSOT в репо) ни один item плана в это сочетание не
попадает — замер `research/32-P1-writesite-conflict.md §3`/§8: 52 items из 62 уже дают
`allow`/`allow`, оба исключения (P1.1, P4.1) чинятся переездом. То есть ERP-IMPL **не ждёт**
резолюции OQ-8; вопрос вынесен ради флота, а не ради разблокировки этого плана.
**Носитель уведомления:** строка `Consumed` в `## 7. Contracts` + строка Open risks
`handoff.md` (граница честная: swissknifeman — другой корень `plans/`, `plan-lint` эту связь
не сверяет, `plan-protocol` §11).
