---
title: "07 — Internationalization: мульти-страна, мультивалюта, мультиязычность"
project: Axioma (AxiomaErpSdk / AiFina / AiResto / Regulatory Cloud)
type: design-spec
status: reviewed (RV-7 2026-07-07 — правки внесены; RV-8 2026-07-07 — open-пункты a–e закрыты)
created: 2026-07-07
inputs: [00_MASTER_PLAN_V3, 01_Data_Model_and_Tax_Engine, 02_Codebase_Architecture, 03_Developer_SDK_and_Module_Platform, 04_UI_Shell_and_Interface, 05_Design_System, 06_Roles_and_Access, U8_multi_country_i18n]
tags: [axioma, i18n, l10n, multi-currency, multi-country, jurisdiction, ias21, iso4217, iso6523, fiscal-adapter, country-pack]
---

# 07. Internationalization — мульти-страна, мультивалюта, мультиязычность

> **Назначение.** GATE-аудит 2026-07-07 нашёл 16 РФ/RUB/ru-хардкодов в схеме, контрактах и
> UI-словаре (реестр — §10). Эта фаза убирает их **до первой строчки кода** по паттерну
> «design-in сейчас, ship потом» (00 §11.1-C, как со standalone): сейчас цена = правки
> текста спецификаций ≈ ноль; после IT-4 — миграции append-only-журнала и breaking публичных
> контрактов. Продукт при этом НЕ становится «международным» в MVP: первый рынок — РФ,
> но схема/контракты со второй страной справляются контентом, а не переделкой.
>
> **Место в каноне.** Подчиняется `00_MASTER_PLAN_V3.md`; вносит **нормативные ретро-дельты**
> в 01/02/03/04/05/06 (§10 — единственный канон дельт, в самих доках — маркеры-ссылки сюда).
> Research-грунт: `research/U8_multi_country_i18n.md` (RAG-верифицирован 2026-07-07).
>
> **Ключевой тезис.** Индустрия (Odoo/ERPNext/SAP — U8 §C) сходится на нашем же паттерне:
> ядро = страно-нейтральный движок, страна = **пакет данных**. `.atcp` и rules-as-data (D25/D26)
> уже это реализуют для налогов — фаза распространяет принцип на валюты, идентификаторы,
> календарь, план счетов, фискализацию и язык. РФ из «зашитой природы системы» становится
> **первым country pack**.

---

## 0. TL;DR

1. **ADR-058:** страна = **country pack** (контент `.atcp`): COA, налоги (уже), календарь,
   схемы идентификаторов, реестровые статусы; statutory-отчёты — отдельный суб-пакет.
   Мультистрановость по модели Odoo: **одна страна на org** (`org.country_jurisdiction_id`),
   разные страны в одной инсталляции через org-изоляцию. `.atcp` получает `jurisdiction`
   first-class в манифесте + страновую ось в lane/TUF-каналах/golden.
2. **ADR-059 (валюты, IAS 21):** `functional_currency` — атрибут **org** (не системы);
   нога журнала хранит **обе** суммы: `amount_minor`+`currency` (transaction) и
   `base_amount_minor` (functional; переименование `rub_amount_minor`); Σд=Σк — в functional.
   Новая `ref_currency` (ISO 4217: `minor_exponent` 0/2/3/4 + rounding-профиль);
   `ref_exchange_rate` → ключ `(from, to, rate_type, date, source)` (RV-8). `Money`-контракт получает
   `currency`; cross-currency арифметика запрещена by construction.
3. **ADR-060 (язык):** **три ортогональные оси** в Session-грани `AxiomaContext`:
   `ui_language` / `format_locale` / `jurisdiction` (страна права ≠ язык). i18n данных =
   **JSONB locale-map** (`name_i18n`, путь Odoo 16+) с fallback-цепочкой; UI-строки ядра —
   ARB/gen-l10n (у модулей уже есть — 03 §2.1); контракт блоков 04: `message_ru` →
   `message` (locale-разрешаемый) — правится ДО принятия ADR-044.
4. **ADR-061 (идентификаторы):** колонки `inn/kpp/ogrn/okved_main` и ENUM `party_status.status_kind`
   упраздняются → реестры **`party_identifier (scheme, value)`** по ISO/IEC 6523
   (ИНН = `scheme=ru.inn`) и **`party_industry_code (scheme, code)`** (ОКВЭД/NACE/ISIC +
   crosswalk); реестровые статусы — каталог-контент. `tax_tax.in_ens` → атрибут контента.
5. **ADR-062 (фискализация):** двухслойный паттерн fiskaltrust — **fiscal core**
   (jurisdiction-agnostic нормализованный чек) + **страновой адаптер** (РФ ФФД/АТОЛ — первый);
   e-invoicing/ЭДО — отдельный слой, НЕ фискализация.
6. **UI:** money/date/number-примитивы каталога принимают `format_locale`+`currency`
   (decimals из ISO, символ/сепараторы из CLDR, accounting-формат); RTL — **structural-ready**
   (custom-lint на directional API), зеркалирование и CJK — отложенные слои.
7. **MVP не раздувается:** функционально AiFina/AiResto остаются РФ+RUB (один org =
   RU-jurisdiction, functional=RUB, вторая валюта может даже не включаться в UI). Меняются
   только ФОРМЫ схемы/контрактов. Новый спайк **SP-16** (i18n-поля и generated-индексы
   на Drift SQLite+PG).
8. Deferred явно: RTL-зеркалирование, CJK, presentation currency/консолидация группы,
   второй country pack (по customer discovery СНГ), e-invoicing адаптеры.

---

## 1. Tier-модель поставки (что когда)

| Tier | Что | Когда |
|:---|:---|:---|
| **T0 — нейтральность** (эта фаза) | Все ретро-дельты §10: схема/контракты/UI-словарь без страновых хардкодов | до кода (IT-0+) |
| **T1 — RU pack** | РФ как первый country pack: X5-контент + RU-identifier-schemes + RU-календарь + RU fiscal adapter | Этапы 1–3/X (без изменения сроков) |
| **T2 — вторая страна (СНГ)** | Country pack №2 доказывает шов: контент + фиск.адаптер (если требуется) + локаль | по customer discovery, после MVP |
| **Deferred** | RTL-зеркалирование, CJK, presentation-валюта/консолидация, e-invoicing-адаптеры не-РФ | по спросу |

Инвариант tier'ов: переход T1→T2 **не требует миграций схемы и breaking-правок контрактов** —
это definition of done фазы (проверяется чек-листом §10.4).

---

## 2. Мульти-страновость: country pack as content (ADR-058)

### 2.1 Ядро vs страна

Валидация U8 §C.1–C.2 (Odoo `l10n_xx`-CSV, ERPNext COA-JSON, SAP local version): ядро —
country-agnostic движок (модели, постинг, темпоральность, резолвер, отчёты-engine); страна —
данные. Состав country pack (расширение `.atcp` D26):

| Компонент | Сейчас | Дельта |
|:---|:---|:---|
| Налоговые правила/справочники | уже данные (D25/D26) | — |
| Юрисдикции | уже данные (`ref_jurisdiction`, поддерево страны) | — |
| **План счетов (COA)** | Database_Schema фиксировал РФ-план | COA = контент-шаблон пакета; инстанцируется per org при setup (Odoo-путь). Разделение operating/statutory-mapping — по SAP-образцу, alternative-account-mapping в reporting-слое (v2+) |
| **Производственный/праздничный календарь** | одна таблица без страны | `ref_production_calendar` + `jurisdiction_id` (§10 Δ01-4); данные — контент пакета; РФ-переносы = override-записи |
| **Схемы идентификаторов** | колонки ИНН/КПП | каталог `party_identifier_scheme` — контент (§5) |
| **Реестровые статусы** | ENUM РФ-реестров | каталог `party_status_kind` — контент (§5.3) |
| **Statutory-отчёты** | — (v1.1+) | отдельный **суб-пакет** country pack (Odoo-правило `l10n_xx_reports`): другой цикл обновления, другой риск |

### 2.2 Одна страна на org; мультистрановость инсталляции

- **`core_organization.country_jurisdiction_id FK → ref_jurisdiction(kind=country)`** — новое
  обязательное поле (Δ01-1). Страна органиченно определяет: активный country pack, дефолтную
  functional currency, схемы идентификаторов, календарь.
- Org **не бывает мультистрановым** (модель Odoo/ERPNext; подтверждено U8 §C.1). Группа юрлиц
  разных стран = несколько org (у нас уже есть multiOrg, D38) — консолидация групповой
  отчётности = deferred (presentation currency, v2+).
- Инсталляция (cloud multi-tenant / self-hosted multiOrg) может держать org разных стран
  одновременно: country pack'и разных стран сосуществуют в одной БД — non-overlap по
  юрисдикционному поддереву гарантирует движок (I-инварианты 01), изоляция — `org_id`/RLS (06).

### 2.3 `.atcp`: страна — first-class атрибут пакета

GATE-находка: юрисдикция жила внутри правил, но не в шапке пакета. Дельты (Δ03-1, Δ02-3):

- `manifest.json` пакета: **`jurisdiction`** (ISO-код страны или `ru`-поддерево) — обязательное
  поле; `scope {federal|region-XX}` становится относительным к `jurisdiction`.
- Version lane: `contentPackVersion` получает страновую ось — версии считаются
  **per (jurisdiction, channel)**; CalVer сохраняется.
- TUF-каналы: `stable/urgent` × страна (клиент подписан только на каналы своих org-стран);
  air-gap-импорт — без изменений.
- Golden-прогон пакета — в разрезе своей юрисдикции; пакеты разных стран применяются
  независимо (независимый rollback через supersedes).

### 2.4 Regulatory Cloud

Пайплайн X2 (источники pravo.gov.ru и т.д.) — РФ-инстанс конвейера. Для T2 конвейер
**параметризуется страной** (источники/валидаторы/консультант — свои), формат `.atcp` уже
вендор- и страно-нейтрален (00 §11.4-C). В Этап X это не добавляет работ сейчас; фиксируется
как требование к дизайну Фазы 10 (Regulatory Cloud detailed; нумерация исправлена RV-8 — 09 = AI Orchestration UX).

---

## 3. Мультивалютность (ADR-059)

### 3.1 Модель (IAS 21 — U8 §A.1)

| Уровень | Носитель у нас | Правило |
|:---|:---|:---|
| Transaction currency | `doc_document.currency`, `fin_journal_line.currency` (уже есть) | валюта факта; хранится всегда |
| **Functional currency** | **`core_organization.functional_currency CHAR(3)`** (новое, Δ01-1) | валюта измерения книг org; Σд=Σк проверяется в ней; дефолт из country pack (RU→RUB); смена — проспективно, отдельная процедура (v2, не MVP) |
| Presentation currency | отчётный слой | deferred (v2+, консолидация) |

### 3.2 Дельты схемы (нормативно; полный список §10)

- **`fin_journal_line.rub_amount_minor` → `base_amount_minor`** — сумма в functional currency
  org; семантика «фиксируется при постинге по курсу на дату» сохраняется. Инвариант I1 (Σд=Σк)
  — по `base_amount_minor`.
- **Новая `ref_currency`**: `code CHAR(3) PK` (ISO 4217), `numeric_code`, `minor_exponent
  SMALLINT` (0/2/3/**4** — источник SIX List One; экспонента 4 реальна и в обороте: CLF/UYW —
  RAG-подтверждено Perplexity 2026-07-07 против ISO 4217; **не** ограничивать CHECK'ом до 0/2/3),
  `rounding_mode_amount ENUM(half_even|half_up)`,
  `rounding_mode_price ENUM`, `override_source TEXT NULL` (процессорные отклонения — Adyen-кейс
  U8 §A.2). Сид — контент (базовый набор в SDK, полный — пакетом).
- **`ref_exchange_rate`** → ключ **`(currency_from, currency_to, rate_type, rate_date, source)`**
  (RV-8: `source` — в ключе, не атрибутом: в cloud org разных юрисдикций легитимно держат два
  официальных источника на одну пару/дату — ЦБ РФ vs нацбанк T2-страны; ключ фризится до IT-0,
  расширять позже = миграция против DoD §10.4); `rate_type ENUM(spot|closing|average|historical)`;
  `method ENUM(multiply|divide)`. Каталог источников **`ref_rate_source`** — контент country pack
  (`ru.cbr`, …); org резолвит курс по приоритетному источнику своей юрисдикции (правило — контент);
  для T1 источник единственный (`ru.cbr`) — поведение MVP не меняется.
  Прямые пары к functional валютам org; кросс-курсы — triangulation в runtime, не хранятся.
- **`fin_fx_revaluation`** — контракт-заглушка (F6) уточняется: unrealized (closing rate на
  отчётную дату, монетарные статьи) ≠ realized (spot при settlement) — раздельные счета;
  сторно-механика ADR-005. Реализация — v1.1 (без изменений).

### 3.3 Money-контракт (Δ02-1 — breaking сейчас, пока контрактов нет)

```dart
Money { int amountMinor; CurrencyCode currency; }
```
- Экспонента/округление — **не в Money**, резолвятся из `ref_currency` (CurrencySpec).
- `add/subtract/compare` — только same-currency, иначе ошибка типа/lint (нет примитива
  нарушения — в духе 04 §6). Cross-currency — только через явный `FxService.convert(rate)`.
- `allocate(weights)` — largest remainder в minor units, Σчастей = total бит-в-бит,
  детерминированный tie-break (property-тест).
- Rounding-режим — per-domain: налоги = per-rule контракт 01 §3 (уже есть, half-up НК);
  ledger/FX = half_even. Внутренние вычисления Decimal, округление на границах (постинг,
  документ, презентация).

### 3.4 PDP: валюта в лимитах (Δ06-1)

GATE-находка: `resource.amount_minor <= subject.post_limit_minor` без валюты — скрытый баг SoD.
Дельта: атрибутный словарь 06 §4.2 получает **`resource.currency`**; шаблон «Лимит суммы»
нормативно: сравнение валидно **только при равенстве валют**; иначе — конверсия в functional
org по **последнему доступному spot-курсу** (`rate_type=spot`, max `rate_date ≤ today`) с явной
пометкой в obligations (`rate_date` + `source`). **Staleness-guard (RV-8, закрыт HIGH RV-7-a):**
курс старше порога (org-настройка `fx_limit_rate_max_age_days`, дефолт 7) приравнивается
к «курса нет» → deny (deny-by-default INV-AZ); при отсутствии курса — deny. **Closing-курс
в real-time контроле лимитов НЕ используется:** он обновляется на отчётные даты, устаревший
closing занижает functional-сумму и пропускает over-limit платёж (обход SoD); closing —
только отчётная переоценка (`fin_fx_revaluation`, §3.2). Лимиты ролей номинируются
в functional currency org.

### 3.5 MVP-скоуп

Функционально MVP остаётся моно-валютным (RUB): `ref_currency` сидится RUB (+базовые мировые), все org
functional=RUB, UI второй валюты может быть выключен entitlement'ом. **Вся цена фазы — формы,
не функциональность.** Активация мультивалюты (валютные счета, переоценка) — v1.1 по D-домену
«Валютная переоценка» (00 §7, уже запланирована).

---

## 4. Мультиязычность (ADR-060)

### 4.1 Три оси locale (U8 §B.2)

Session-грань `AxiomaContext` (Δ02-2) получает **`LocaleContext`**:

| Ось | Что | Дефолт |
|:---|:---|:---|
| `uiLanguage` (BCP 47) | язык интерфейса (ARB-строки) | `ru` |
| `formatLocale` (BCP 47) | форматы чисел/дат/валют (CLDR) | `ru-RU` |
| `jurisdiction` | страна права — **из org**, не выбор пользователя | org.country |

Оси независимы (кейс: en-бухгалтер в РФ). Резолв — новая под-стадия startup **S5b org-locale**
(04 §2.2): после выбора org известна юрисдикция/functional currency; uiLanguage/formatLocale —
пользовательские настройки с org-дефолтами. `DeployProfile`-анти-контурность (04 §2.3)
распространяется на locale: модуль не ветвится по языку/стране кодом — только контентом/AXF.

### 4.2 i18n данных: JSONB locale-map (Δ01-7, SP-16; PF-1: было «Δ01-6» — это валютная дельта)

- Локализуемые поля справочников (`ref_jurisdiction.name`, `tax_tax.name`, `tax_regime.name`,
  `fin_account_version.name`, `ext_field_def.label`, каталог abilities/ролей 06 — уже JSON)
  переходят на **`*_i18n` locale-map** (`{"ru": "...", "en": "..."}`) — путь Odoo 16+ (U8 §B.1).
- Fallback-цепочка: `uiLanguage → default-язык пакета → ru`. Пустой перевод — ошибка валидации
  контента, не рантайма.
- Сорт/поиск по активному языку: PG — expression-индекс `((name_i18n->>'ru'))`; SQLite —
  generated column + индекс (инфраструктура D33 переиспользуется). **SP-16** доказывает
  бит-в-бит паритет обоих диалектов на Drift.
- **Оговорка индексируемости (RV-7).** Фиксированный `->>'ru'`-индекс покрывает **один** язык.
  Индексируемый сорт по *другому* активному языку требует своей generated-колонки/expression-
  индекса — это (a) миграция схемы и (b) языковой токен в имени индекса. Для MVP `uiLanguage=ru`
  индексируется только `ru`-проекция — достаточно. Не-дефолтный язык: справочники ≤10k строк
  (критерий SP-16) → рантайм-сорт без индекса приемлем; индекс под второй язык — **добавляемая
  колонка, не переделка** (append-миграция каталога, не breaking контрактов), поэтому DoD §10.4
  «T1→T2 без миграций схемы» толкуется как «без миграций *несущих* таблиц журнала/документов»,
  а не «ни одной append-колонки в каталог». Carve-out формализован в DoD §10.4 (RV-8);
  подтверждение механики — SP-16 (§9).
- НЕлокализуемое (по определению): коды, `rule_key`, идентификаторы, `name` организаций/
  контрагентов (это имена собственные — одна строка).
- Транзакционные данные НЕ локализуются (назначение платежа — как ввёл пользователь).

### 4.3 UI-строки: ядро и модули

- **Модули — уже готово** (03 §2.1: `l10n {default, supported, dir}` + ARB + i18n-map в
  label/AXF; ADR-025). Дельта Δ03-2: `l10n.supported` — декларация; отсутствие языка
  инсталляции → fallback на default модуля, **не** ошибка установки.
- **Ядро** (Δ02-2): строки `axioma_ui`-каталога, меню core, Failure-сообщения — ARB
  (`gen-l10n`); `Failure` несёт машинный `code` + параметры, текст рендерится на клиенте
  по uiLanguage (сервер не форматирует человеческий текст — уже так по 02 §7.3, закрепляем).
- Динамическая поставка локалей модулей — `LocalizationsDelegate.load()` (данные, не код) —
  совместимо с D20 (никакого remote code).

### 4.4 Контракт блоков 04: `message_ru` → locale-разрешение (Δ04-1)

`business-error {message_ru, next_step}` и anomaly `{statement_ru, …}` — поля переименовываются
в **`message` / `statement`** с контрактом «значение — locale-разрешённая строка ИЛИ
`{code, params}` для рендера по uiLanguage». Правка вносится в 04 §7/ADR-044 **до** принятия
ADR (сейчас draft — дёшево). Инвариант INV-ERROR-1 не меняется по сути: business-language,
next_step, stack trace непредставим.

### 4.5 UI-примитивы каталога (Δ05-1)

- `money`: вход `(amountMinor, currency, formatLocale)` → decimals из `ref_currency`
  (**не** из locale — U8 §B.5), символ/позиция/сепараторы из CLDR, **accounting-формат**
  (скобки) в финтаблицах, ISO-код вместо символа при неоднозначности/мультивалютной колонке.
- `date/quantity`: форматирование по `formatLocale` (intl), ISO-хранение.
- Смешанные валюты в одной колонке: код валюты на значение или отдельная колонка; decimals
  не выравниваются искусственно (05 §7.2 дополняется).

### 4.6 RTL/CJK: structural-ready, ship later (Δ05-2)

- **Дисциплина с первого дня** (почти бесплатно — U8 §B.4): в каталоге `axioma_ui` только
  directional API (`EdgeInsetsDirectional`, `AlignmentDirectional`, start/end) — **custom-lint
  запрещает** `EdgeInsets.only(left:/right:)` и `Alignment.*Left/*Right` в `catalog/`/`axf/`;
  `Directionality` — из uiLanguage.
- RTL-зеркалирование (иконки/анимации/bidi-полировка) — отложенный слой при первом RTL-рынке.
- CJK (шрифты, kinsoku, вертикаль) — отдельный крупный слой; в MVP-бандл шрифты CJK не входят
  (05 §5 — Inter покрывает latin+cyr; fallback-стек расширяется при выходе).

---

## 5. Идентификаторы и классификаторы (ADR-061)

### 5.1 `party_identifier` — registry вместо колонок (Δ01-2)

Паттерн Peppol/UBL/ISO 20022 (U8 §C.3): **`(party_id, scheme, value, valid_from/to,
source, recorded_at)`**; каталог схем **`party_identifier_scheme`** — контент country pack:
`ru.inn`, `ru.kpp`, `ru.ogrn`, `ru.okpo`, … (ISO 6523 ICD-коды — где существуют; РФ-схемы —
национальное расширение). Схема несёт validation-правило (маска/checksum) — данными.

- `core_organization.inn/kpp` и `party_party.inn/kpp/ogrn` — **упраздняются как колонки**;
  доступ — через registry (`party.identifier('ru.inn')`). Дедупликация контрагентов —
  по приоритетной схеме **юрисдикции самого контрагента** (не org: у РФ-org бывают иностранные
  поставщики по импорту уже в MVP; для РФ-стороны — ИНН), правило — контент. **Fallback (RV-7):**
  party без идентификатора приоритетной схемы (иностранец без ИНН) → дедуп по вторичному ключу
  `(normalized_name, party_country)` либо ручной merge; «нет приоритетной схемы» **не** должно
  молча плодить дубли-стороны с раздвоенной проводочной атрибуцией.
- Бонус: e-invoicing/Peppol-совместимость бесплатно; вторая страна = новые схемы контентом.

### 5.2 `party_industry_code` (Δ01-3)

`okved_main`-колонка и `ref_activity_set_item.okved_prefix` → **`party_industry_code
(party_id, scheme, code)`** + `ref_industry_scheme` (`okved2`, `nace2`, `isic4`) — контент;
`ref_activity_set_item` → `(scheme, code_prefix)`. ISIC — канонический pivot (crosswalk-таблицы —
контент при T2; для РФ живёт ОКВЭД как есть). Налоговые предикаты `applicability` ссылаются
на `(scheme, prefix)` — сейчас фактически так и есть, схема становится явной.

### 5.3 `party_status` → каталог (Δ01-3)

`status_kind ENUM` (msp_micro/…/npd_payer) → FK на **`ref_party_status_kind`** — каталог-контент
country pack (реестры МСП/Минцифры — РФ-реалии, у других стран свои). Интервальная модель
(valid_from/to, source) — без изменений.

### 5.4 `tax_tax.in_ens` → атрибут контента (Δ01-5)

Колонка-boolean упраздняется → поле `attrs JSON` реестра `tax_tax` (`{"ru.ens": true}`).
Движок/календарь читают атрибут по ключу из правил — сам ключ приходит контентом. Аналогично
любые будущие национальные флаги налогов не трогают схему.

---

## 6. Фискализация: страновой адаптер (ADR-062)

Паттерн fiskaltrust (U8 §C.5) на наш модуль (Δ02-4):

```
axioma_fiscal/
├── core/        ← jurisdiction-agnostic: нормализованный чек (receipt/charge-item/pay-item
│                   case-поля), FSM очереди, uncertain-result recovery (H6), audit
└── adapters/
    └── ru_ffd/  ← РФ: ФФД 1.2 модели, АТОЛ FFI-драйвер, ОФД-протокол, tax_bridge (СНО→резолвер)
    └── <country>/ ← будущие: EU-принтеры/TSE/SAF-T-выгрузка — по T2-рынку
```

- **Первый и единственный адаптер MVP — `ru_ffd`** (весь текущий скоуп M2.3 переезжает внутрь
  адаптера; объём работ не меняется — меняется граница модуля).
- `tax_bridge` (СНО/ставка чека через резолвер, D25/V-10) — часть RU-адаптера: «СНО» — РФ-понятие
  и уходит из общего контракта (Δ02-5: `TaxFacts` несёт generic `regime_code`, не «СНО»).
- **Fiscalization ≠ e-invoicing** (U8 §C.5): ЭДО/УПД (`plugin_edo`, v2) — отдельный слой
  invoice lifecycle, не адаптер фискализации; SAF-T-подобные выгрузки — reporting-адаптер.
  Фиксируется границей модулей, чтобы v2-планирование их не склеило.

---

## 7. Календарь per jurisdiction (Δ01-4)

`ref_production_calendar`: `cal_date UNIQUE` → **`UNIQUE(jurisdiction_id, cal_date)`** +
`jurisdiction_id FK`. Модель SAP-эталона (U8 §C.4) в минимальном виде: страновой календарь +
возможность региональных override-записей (jurisdiction-каскад уже есть в резолвере).
Данные — контент country pack (РФ-переносы постановлений — уже так по 01, D26).
`obligation_generator` резолвит календарь по юрисдикции org.

**Рабочая неделя — тоже контент (RV-8, закрывает open RV-7-d).** Правило «день без записи
в календаре = рабочий» опиралось на неявное Sat/Sun-допущение (срезанный слой SAP
WorkingCalendar). Норматив: недельная маска рабочих дней — запись **`ref_working_week
(jurisdiction_id, weekday_mask, valid_from/to, recorded_at, superseded_by_id)`** (темпоральная
конвенция 01 §3.2; расширение Δ01-4), сид — country pack (РФ/СНГ: Mon–Fri);
`obligation_generator` / `shift_policy: next_workday` резолвят «рабочий день» как
(маска юрисдикции + календарь исключений) — зашитого Sat/Sun в коде нет. Gulf-неделя
(Sun–Thu) становится контентом при соответствующем рынке — deferred-слой §8 не меняется.

---

## 8. Что сознательно НЕ делаем сейчас (deferred, с триггерами)

| Отложено | Триггер возврата |
|:---|:---|
| RTL-зеркалирование UI, bidi-полировка | первый RTL-рынок (не СНГ) |
| CJK-шрифты/line-breaking/вертикаль | выход в CJK-регион |
| Presentation currency, консолидация группы, group COA | спрос холдингов (v2+) |
| Второй country pack (СНГ: KZ/BY/…) | customer discovery; вход — Фаза 10 (RegCloud параметризация) + контент-инжиниринг |
| Активация мультивалютных операций в UI (валютные счета, переоценка) | v1.1 (уже в 00 §7) |
| e-invoicing-адаптеры (Peppol/нац.) | `plugin_edo` v2 |
| Смена functional currency org (процедура re-measurement) | v2; до тех пор — фиксирована при создании org |

---

## 9. Спайк

| Спайк | Вопрос | Критерий |
|:---|:---|:---|
| **SP-16 i18n-поля на Drift** | JSONB/JSON1 locale-map (`name_i18n`) на PG и SQLite через Drift: expression/generated-индексы, сорт/поиск по активному языку, fallback-цепочка в запросе | паритет результатов бит-в-бит SQLite↔PG; план запроса использует индекс на обоих; замер на 10k строк справочника; **+ carve-out DoD §10.4 (RV-8):** индекс/generated-колонка под второй язык добавляется append-миграцией каталога, несущие таблицы не затрагиваются |

(Валютные дельты спайка не требуют — чистая схема; allocation/property-тесты входят в эпик U
`Money`, уже в плане.)

---

## 10. Ретро-дельты (НОРМАТИВНЫЙ канон правок; в доках 01–06 — маркеры сюда)

### 10.0 Реестр находок GATE-аудита → дельты (материализован RV-8)

> **Провенанс.** Исходный сессионный список 16 находок GATE-аудита 2026-07-07 (4 независимых
> прохода по 00–06) как артефакт не сохранился (RV-7-c). Канон закрытия — нормативные дельты
> ниже; настоящая таблица — **реконструкция RV-8 по дельтам** и объявляется каноническим
> реестром находок для GATE-2 (closure проверяется по ней). Арифметика меток: 18 меток Δ,
> из них Δ03-1 ≡ Δ02-3 (двойная метка одной дельты), Δ05-2 — профилактическая дельта фазы
> (RTL-дисциплина, не найденный хардкод) → 16 находок.

| F# | Находка (РФ/RUB/ru-хардкод) | Где жила | Закрыта | Статус |
|:--|:---|:---|:--|:--|
| F-01 | Org без страны и functional currency (RUB = валюта книг by construction) | `core_organization` | Δ01-1 | ✅ инлайн 01 |
| F-02 | ИНН/КПП/ОГРН — колонки схемы | `core_organization`, `party_party` | Δ01-2 | ✅ инлайн 01 |
| F-03 | ОКВЭД-колонки + ENUM РФ-реестровых статусов | `party_*`, `ref_activity_set_item` | Δ01-3 | ✅ инлайн 01 |
| F-04 | Производственный календарь без юрисдикции (единственный, РФ) | `ref_production_calendar` | Δ01-4 (+`ref_working_week`, RV-8) | ✅ инлайн 01 |
| F-05 | `in_ens` (ЕНС — РФ-реалия) как boolean-колонка реестра налогов | `tax_tax` | Δ01-5 | ✅ инлайн 01 |
| F-06 | `rub_amount_minor` + «курс ЦБ»; нет `ref_currency`/экспоненты; ключ курса без типа/источника | `fin_journal_line`, `ref_exchange_rate` | Δ01-6 (+`source` в ключе, RV-8) | ✅ инлайн 01 |
| F-07 | Одноязычные `name`/`label`/`title` справочников | `ref_*`/`tax_*`/`ext_field_def` | Δ01-7 | ✅ инлайн 01 (аннотации RV-8) |
| F-08 | `Money` без `currency` в контракте | `axioma_contracts` | Δ02-1 | ✅ инлайн 02 |
| F-09 | Язык/форматы зашиты (`ru`/`ru-RU`), нет `LocaleContext` | `AxiomaContext.Session` | Δ02-2 | ✅ инлайн 02/04 (S5b) |
| F-10 | `.atcp` без `jurisdiction` (страна внутри правил, не в шапке пакета) | манифест `.atcp` | Δ02-3 ≡ Δ03-1 | ✅ инлайн 02/03 |
| F-11 | Фискализация — РФ-монолит (ФФД/АТОЛ/ОФД не за страновым адаптером) | `axioma_fiscal` | Δ02-4 | ✅ инлайн 02 |
| F-12 | «СНО» в generic-контракте `TaxFacts` | `axioma_tax` | Δ02-5 | ✅ инлайн 02 |
| F-13 | Отсутствие языка инсталляции = ошибка установки модуля | манифест модуля (03) | Δ03-2 | ✅ инлайн 03 |
| F-14 | `message_ru`/`statement_ru` в словаре блоков | 04 §7 (ADR-044) | Δ04-1 | ✅ инлайн 04 (+05 §7.5, RV-8) |
| F-15 | `money`/`date`-примитивы каталога без `currency`/`formatLocale` | 05 каталог | Δ05-1 | ✅ инлайн 05 |
| F-16 | PDP-лимит суммы без валюты (скрытый обход SoD) | 06 §4.2 | Δ06-1 (+spot/staleness, RV-8) | ✅ инлайн 06 |

### 10.1 Схема (01)

| Δ | Правка |
|:--|:---|
| **Δ01-1** | `core_organization`: **+`country_jurisdiction_id FK`** (обязательное), **+`functional_currency CHAR(3) FK ref_currency`**; колонки `inn`, `kpp` — упраздняются (→ Δ01-2) |
| **Δ01-2** | Новые: **`party_identifier`** `(id, org_id, party_id FK, scheme FK, value, valid_from, valid_to, source, recorded_at, superseded_by_id)` — полная темпоральная конвенция 01 §3.2 (RV-1 I-11); non-overlap I3 по ключу `(party_id, scheme)` + каталог **`party_identifier_scheme`** (контент; `ru.inn/ru.kpp/ru.ogrn/…`, validation-маска данными). `party_party.inn/kpp/ogrn` — упраздняются. Дедуп — по приоритетной схеме юрисдикции |
| **Δ01-3** | Новые: **`party_industry_code`** `(party_id, scheme, code)` + `ref_industry_scheme` (`okved2/nace2/isic4`); `party_party.okved_main` и `ref_activity_set_item.okved_prefix` → `(scheme, code/prefix)`. `party_status.status_kind ENUM` → FK **`ref_party_status_kind`** (каталог-контент) |
| **Δ01-4** | `ref_production_calendar`: +`jurisdiction_id FK`, UNIQUE(`jurisdiction_id`,`cal_date`); **+`ref_working_week (jurisdiction_id, weekday_mask, valid_from/to, …)`** — недельная маска рабочих дней контентом (RV-8, §7) |
| **Δ01-5** | `tax_tax`: `in_ens BOOL` → `attrs JSON` (`{"ru.ens": true}`) |
| **Δ01-6** | `fin_journal_line`: `rub_amount_minor` → **`base_amount_minor`** (functional currency org); «курс ЦБ» → «курс из `ref_exchange_rate` на дату»; `exchange_rate_id NULL` для transaction=functional. Новая **`ref_currency`** (`code PK, numeric_code, minor_exponent, rounding_mode_amount, rounding_mode_price, override_source`). `ref_exchange_rate` → PK **`(currency_from, currency_to, rate_type, rate_date, source)`** + `method`; каталог `ref_rate_source` — контент (RV-8) |
| **Δ01-7** | i18n-поля: `ref_jurisdiction.name`, `tax_tax.name`, `tax_regime.name`, `fin_account_version.name`, `ext_field_def.label`, `ref_legal_source.title` → `*_i18n` JSON locale-map + fallback; правило «имена собственные не локализуются» (party/org name — TEXT). **Уточнение RV-7 по `fin_account_version.name`:** локализуется имя счёта **из шаблона COA пакета** (контент); имя счёта, **переименованное/добавленное пользователем** per org — instance-данные, single-string (как party/org name), locale-map не требует перевода (fallback на введённое). Флаг «localizable» — свойство источника записи (pack vs user), а не таблицы |

### 10.2 Контракты/код (02, 03)

| Δ | Правка |
|:--|:---|
| **Δ02-1** | `axioma_contracts` `Money` = `{amountMinor, currency}`; same-currency арифметика; `allocate` largest-remainder; экспонента из CurrencySpec (`ref_currency`); cross-currency — только `FxService` |
| **Δ02-2** | `AxiomaContext.Session` += **`LocaleContext {uiLanguage, formatLocale, jurisdiction}`**; ядровые строки — ARB/gen-l10n; `Failure` = code+params, рендер на клиенте |
| **Δ02-3** | `.atcp` manifest += **`jurisdiction`** (обязательное); lane `contentPackVersion` — per (jurisdiction, channel); TUF-каналы per-страна; golden per-юрисдикция |
| **Δ02-4** | `axioma_fiscal` → `core/` (agnostic receipt-модель, очередь, recovery) + `adapters/ru_ffd/` (ФФД 1.2 + АТОЛ + ОФД + tax_bridge). M2.3-скоуп не меняется, меняется граница |
| **Δ02-5** | `TaxFacts`: «СНО» → generic `regime_code` (FK tax_regime — уже данные); термин СНО остаётся только в RU-контенте/адаптере |
| **Δ03-1** | = Δ02-3 (манифест пакета — канон в 03 §6/RegHub-конвейер; PF-1: было «03 §5» — там серверная логика модулей) |
| **Δ03-2** | Манифест модуля: `l10n.supported` — декларация с fallback на default (не ошибка установки); AXF label i18n-map — уже есть, без изменений |

### 10.3 UI/Authz (04, 05, 06)

| Δ | Правка |
|:--|:---|
| **Δ04-1** | 04 §7: `message_ru`→`message`, `statement_ru`→`statement` (locale-разрешаемые: строка или `{code, params}`); ADR-044 — до принятия. +под-стадия **S5b org-locale** в S0–S7; `LocaleContext` — отдельная грань (НЕ в ShellCapabilities) |
| **Δ05-1** | 05 §7.2/каталог: `money(amountMinor, currency, formatLocale)` — decimals из ISO/`ref_currency`, accounting-формат, ISO-код при неоднозначности; `date/number` — по formatLocale; mixed-currency колонки — код на значение |
| **Δ05-2** | 05: custom-lint **`no-non-directional-geometry`** в `catalog/`/`axf/` (только `EdgeInsetsDirectional`/start-end); CJK вне бандла MVP; fallback-стек шрифтов расширяем контентом |
| **Δ06-1** | 06 §4.2: +`resource.currency`; шаблон «Лимит суммы»: same-currency или конверсия в functional по **последнему spot-курсу со staleness-guard** (устаревший/отсутствующий курс → deny; RV-8 — closing давал stale-rate-обход SoD) + obligation-пометка. Лимиты ролей — в functional currency org |

### 10.4 Чек-лист DoD фазы (T1→T2 без миграций)

☑ ни одной валюты/страны/языка в именах колонок и ENUM'ах схемы · ☑ Money несёт currency ·
☑ страна org — данные · ☑ пакет несёт jurisdiction · ☑ фискализация РФ — адаптер ·
☑ UI-словарь без `_ru`-полей · ☑ PDP-лимиты валютно-корректны · ☑ RTL-structural lint ·
☑ рабочая неделя — контент (`ref_working_week`, RV-8).

**Толкование «без миграций схемы» (RV-7/RV-8, нормативно):** T1→T2 не требует миграций
**несущих** таблиц (журнал/документы/party) и breaking-правок контрактов. **Carve-out:**
append-операции над каталогами/справочниками — generated-колонка/индекс под новый язык (§4.2),
новые записи `ref_*`/схем идентификаторов, **расширение ENUM-подобных каталогов = append**
(PF-1: новое kind/status/scheme-значение приходит контентом, не миграцией) — допустимы и
«миграцией» в смысле DoD не считаются; механику подтверждает SP-16 (§9). Сверка выполнимости
DoD по текстам — GATE-2.

### 10.5 Статус внесения

Маркеры «Ретро-дельта Фазы 07 → 07 §10» вставлены в 01/02/03/04/05/06 (шапки документов);
инлайн-редактура затронутых секций **уже выполнена** в ходе RV-1..RV-6 (2026-07-07) — дельты
вшиты в тело 01/02/04/06 и местами **уточнены сверх** формулировки §10 (напр. 06 §4.2:
`amount_in_functional_minor` + «PEP пред-конвертирует, AXF без I/O» — богаче Δ06-1;
01 §3.2: ключ non-overlap `(party_id, scheme)`; PF-1: было «01 §3.4» — там каскад юрисдикций резолвера).
**Правило разрешения конфликтов (исправлено RV-7):** §10 — канон *намерения* дельты; там, где
инлайн-текст 01–06 уточнил дельту в RV-1..6, **управляет уточнённый инлайн-текст**; §10 берёт
верх только при *непримирённом* противоречии (не при уточнении). Финальная сверка §10 ↔ инлайн
выполнена RV-8 (2026-07-07): единственный найденный конфликт — `message_ru`/`statement_ru`
в 05 §7.5 (Δ04-1 не был донесён до 05) — исправлен; Δ01-7-аннотации в 01 §3.3/§8 дополнены.

---

## 11. Обсуждение — развилки

### 11.1 JSONB locale-map vs таблица переводов — РЕШЕНО (locale-map)
Odoo прошёл оба пути и мигрировал к JSONB (v16) ради устранения JOIN'ов; наш контур включает
SQLite (standalone), где JSON1 + generated columns уже в инфраструктуре D33. Translation-table
вернётся в рассмотрение, только если SP-16 покажет неприемлемый план запросов на SQLite.

### 11.2 Registry идентификаторов vs колонки — РЕШЕНО (registry)
Цена сейчас — ноль (кода нет); выгода — вторая страна контентом + Peppol-совместимость.
Контр-довод «ИНН-колонка проще для дедупа» гасится приоритетной схемой юрисдикции.

### 11.3 Money: currency в типе vs «валюта из контекста» — РЕШЕНО (в типе)
Антипаттерн №1 U8 §A.5. Компенсация вербозности: `Money.rub()`-фабрики в RU-контенте тестов/сидов.

### 11.4 Глубина фискального адаптера — ОТКРЫТ (не блокер)
Граница core/adapter зафиксирована; но полный контракт agnostic-чека (case-поля по fiskaltrust)
детализируется в M2.3/H6 — до тех пор адаптер может временно иметь широкий интерфейс.
Держатель — IT-8.

### 11.5 Вторая страна: какая — ОТКРЫТ (продуктовый)
KZ/BY/UZ кандидаты (СНГ, кириллица/латиница, без RTL). Выбор — customer discovery после MVP;
технический вход — Фаза 10 (параметризация Regulatory Cloud) + контент-инжиниринг с локальным
консультантом (паттерн X5/§11.6 00).

---

## 12. Проекты ADR (продолжение за 05: ADR-053..057)

| ADR | Решение (одной строкой) | Основание |
|:---|:---|:---|
| **ADR-058 Country Pack as Content** | Страна = контент-пакет (COA/календарь/схемы идентификаторов/статусы/налоги; statutory-отчёты — суб-пакет); org scoped на одну страну (`country_jurisdiction_id`); мультистрановость инсталляции через org-изоляцию; `.atcp` несёт `jurisdiction` first-class (+lane/TUF per-страна) | §2; U8 §C |
| **ADR-059 Multi-Currency Model** | IAS 21: functional per org, transaction per документ; нога журнала = обе суммы (`base_amount_minor` + `amount_minor`/`currency`); `ref_currency` (ISO 4217 exponent + rounding); `ref_exchange_rate (from,to,type,date,source)` + каталог `ref_rate_source` контентом (RV-8); PDP-лимиты — последний spot + staleness-guard, closing только для отчётной переоценки (RV-8); Money = amount+currency, same-currency ops, largest-remainder allocation; MVP функционально RUB | §3; U8 §A |
| **ADR-060 Locale Triple & Data i18n** | Три ортогональные оси `uiLanguage/formatLocale/jurisdiction` в Session (S5b); i18n данных = JSONB locale-map + fallback (SP-16); ядро — ARB/gen-l10n, Failure = code+params; блоки 04 — locale-разрешаемые поля (не `_ru`); RTL structural-ready (lint), CJK deferred | §4; U8 §B |
| **ADR-061 Party Identifier & Industry Registry** | `(party, scheme, value)` по ISO 6523 вместо колонок ИНН/КПП/ОГРН; `party_industry_code (scheme, code)` + ISIC-pivot вместо okved-колонок; реестровые статусы — каталог-контент; нац. атрибуты налогов — `attrs JSON`, не колонки | §5; U8 §C.3 |
| **ADR-062 Fiscal Adapter per Country** | `axioma_fiscal = core (agnostic receipt) + adapters/ru_ffd (ФФД/АТОЛ/ОФД/tax_bridge)`; СНО уходит из generic-контрактов; fiscalization ≠ e-invoicing (ЭДО — отдельный слой) | §6; U8 §C.5 |

**Амендменты существующих:** ADR-008 Money (+currency, +allocation-контракт); ADR-016 (+`jurisdiction`
в манифест пакета, страновая ось каналов); ADR-025 (+семантика `l10n.supported`-fallback);
ADR-044 (поля `message/statement` вместо `_ru` — до принятия); ADR-011 (драйверы ККТ — внутри
странового адаптера).

---

## 13. Провенанс

- **Research:** `research/U8_multi_country_i18n.md` (три RAG-прохода Perplexity 2026-07-07:
  валюты/IAS 21 · i18n/Flutter · страновые локализации Odoo/ERPNext/SAP/fiskaltrust/Peppol;
  остаточные `[UNVERIFIED]` — в U8 «Верификация», не несущие).
- **Вход:** реестр 16 находок GATE-аудита 2026-07-07 (4 независимых прохода по 00–06);
  материализован в §10.0 (RV-8: реконструкция по нормативным дельтам — исходный сессионный
  список не сохранился; §10.0 — канонический реестр для GATE-2).
- **Канон-грунт:** 01 §2–3/§8 (схема), 02 §2 (контракты), 03 §2/§5 (манифесты), 04 §2/§7,
  05 §5/§7, 06 §4.
- **Дата:** 2026-07-07. **Статус:** reviewed (RV-7; open-пункты закрыты RV-8).
- **Следующие фазы программы:** 08 Reporting/Semantic Layer → 09 AI Orchestration UX →
  10 Regulatory Cloud detailed (+параметризация страной, §2.4) → 11 Onboarding/1С →
  12 Observability → 13 Licensing/Billing → GATE-2.
