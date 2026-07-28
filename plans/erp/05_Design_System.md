---
title: "05 — Design System: визуальный язык Axioma"
project: Axioma (AxiomaErpSdk / AiFina / AiResto)
type: design-spec
status: reviewed (RV-6 2026-07-07 — правки внесены: 1 high / 6 med / 4 low; RV-8 2026-07-07 — §7.5 message/statement по Δ04-1)
created: 2026-07-07
inputs: [00_MASTER_PLAN_V3, 02_Codebase_Architecture, 04_UI_Shell_and_Interface, U6_flutter_ui_kit, U2_1c_interface_dogfood, U3_owner_first_ux]
tags: [axioma, design-system, tokens, dtcg, material3, syncfusion, typography, density, motion, theming, axioma_ui]
---

# 05. Design System — визуальный язык

> **Назначение.** Фаза 04 зафиксировала ФОРМУ контракта (словарь блоков, каталог intent-ролей,
> DTCG-совместимость, инварианты INV-*). Эта фаза даёт контракту **ЗНАЧЕНИЯ**: палитра,
> типографика, spacing/density, motion, пиксельный слой каталога `axioma_ui`, темизация —
> и **финализирует выбор базового Flutter UI-kit** (провизорное D41 → ADR-053).
>
> **Место в каноне.** Подчиняется `00_MASTER_PLAN_V3.md` (D37–D41) и
> `04_UI_Shell_and_Interface.md` (контракт-ограничитель §6 — здесь НЕ пересматривается,
> только наполняется значениями). Research-грунт: `research/U6_flutter_ui_kit.md`
> (верифицирован adversarial-проходом 2026-07-07). Роль `axioma_ui` — по
> `02_Codebase_Architecture.md` (+ретро-дельта D-05.2, §15 здесь).
>
> **Ключевой тезис.** Значения токенов — такие же **данные за контрактом**, как налоговые
> ставки за `TaxRuleResolver`: модуль потребляет intent-роль (04 §6.2), значения живут в
> DTCG-JSON внутри `axioma_ui/theme/tokens/` и компилируются в Flutter-тему. Смена темы/бренда —
> замена данных, не пересборка модулей. Поэтому дизайн-система здесь описана не «гайдлайном
> для дизайнера», а **машинно-потребляемым реестром значений + правилами enforcement**.

---

> **⚠ Ретро-дельта Фазы 07 (Internationalization) → `07_Internationalization.md` §10.3 (Δ05-1..2).**
> `money`-примитив каталога = `(amountMinor, currency, formatLocale)` — decimals из ISO
> 4217/`ref_currency` (не из locale), accounting-формат в финтаблицах, ISO-код при
> неоднозначности символа; `date/number` — по `formatLocale`; custom-lint
> `no-non-directional-geometry` в `catalog/`/`axf/` (RTL structural-ready); CJK вне
> MVP-бандла. Канон дельт — 07 §10.

## 0. TL;DR

1. **ADR-053 (финал D41):** базовый kit = **Material 3 + DTCG-токен-слой** (тема/формы/навигация);
   тяжёлые виджеты (`catalog/table`, `catalog/chart`, export) — **pluggable за адаптерами
   каталога**: дефолт **Syncfusion Flutter**, fallback `trina_grid` + `fl_chart`. Forui/shadcn
   **НЕ включаются** как второй kit — «shadcn-эстетика» достигается значениями токенов поверх
   Material (радиусы, 1px-борта, flat-поверхности). Источник виджета не протекает в плагин-API
   (custom-lint) — выбор обратим.
2. **ADR-054:** токен-архитектура = 3 слоя (primitive → semantic intent-роли → component),
   source of truth — DTCG-JSON в `axioma_ui/theme/tokens/`, Resolver-контексты `mode`
   (light/dark) × `density` (comfortable/compact/dense/touch). Codegen → `ColorScheme` +
   `ThemeExtension` (`AxTokens`); Material-токены — implementation detail, не source of truth.
3. **ADR-055:** типографика = **Inter** (variable, кириллица, **tabular figures — обязательны
   во всех числовых колонках**) + JetBrains Mono для идентификаторов. Шрифты **бандлятся в
   приложение** (offline standalone — сетевых фетчей нет).
4. **ADR-056:** база 4px; три density-режима + touch-профиль POS; density — режим оболочки
   (04 §11.3 закрыт), per-persona дефолты. Числовые бюджеты композиции 04 §5.3 откалиброваны
   в нормативные значения (§6.3), финальная сверка — спайк SP-14 на прототипе журнала/POS.
5. **ADR-057:** motion = токены длительностей/кривых, «motion = feedback, не украшение»,
   reduced-motion обязателен; темизация = light+dark first-class, продуктовая тема
   (`aifina_sdk`/`airesto_sdk`) = seed+overrides токен-пакетом, white-label (Этап 4) —
   токен-пакет, не форк.
6. **Финансовая семантика цвета:** расход ≠ красный. Красный зарезервирован за
   алертами/сторно/разрывом; смысл никогда не кодируется только цветом (знак + иконка + текст).
7. **Enforcement значений:** contrast-lint по токен-JSON (пары role/onRole ≥ WCAG AA) в CI,
   golden-скриншоты каталога (light/dark × density), запрет hardcoded visual уже стоит
   (ADR-037/043) — MCP-кит отдаёт агенту только intent-роли, значения агенту не нужны.
8. Новые спайки: **SP-14** (SfDataGrid 100k строк на Linux + калибровка density),
   **SP-15** (DTCG→Flutter codegen PoC, смена темы без пересборки).

---

## 1. Рамка: значения для контракта 04

Что уже решено и НЕ пересматривается здесь: словарь блоков и запрет raw/canvas (04 §6.1),
«intent-роль, не значение» (04 §6.2 / ADR-043), layout-правила в блоке (04 §6.3), инварианты
INV-HOME/SIGNAL/…/ERROR (04 §7), бюджет композиции на способ+объём (04 §5.3). Эта фаза
поставляет четыре недостающих артефакта:

| Артефакт | Раздел | Потребитель |
|:---|:---|:---|
| Финал kit-выбора (D41) + раскладка адаптеров | §2 | `axioma_ui/catalog`, unit-экономика |
| Реестр значений токенов (DTCG-JSON) + пайплайн | §3–§6, §8 | codegen темы, contrast-lint, MCP-кит |
| Пиксельный слой каталога (~25 виджетов: анатомия, размеры, состояния) | §7 | реализация `catalog/`, golden-тесты |
| Правила темизации (dark, продуктовые темы, white-label) | §9 | `<product>_sdk/theme.dart` |

**Аудитория и порядок значений.** Desktop-first (Linux/Windows back-office AiFina, Linux POS
AiResto), длинные сессии, данные-плотные экраны. Отсюда приоритеты: контраст и различимость
строк > декоративность; борта > тени; плотность калибруется, а не «воздух как в маркетинге».

---

## 2. Финал выбора UI-kit (D41 → ADR-053)

### 2.1 Решение

Принимается фаворит U6 §8 без изменения сути, с двумя ужесточениями (п. b, d):

| Слой | Выбор | Обоснование |
|:---|:---|:---|
| **Тема / формы / навигация** | **Material 3 (Flutter 3.44)** + наш DTCG-токен-слой | прямой маппинг intent-ролей в `ColorScheme` без токен-посредника; родство `reactive_forms` (axf/); Linux first-class; zero-lock-in; first-party longevity (U6 §2) |
| **Data-layer: `catalog/table`, `catalog/chart`, report-export** | **Pluggable за адаптером каталога. Дефолт: Syncfusion Flutter** (SfDataGrid, charts 30+, PDF/XlsIO). **Fallback: `trina_grid` + `fl_chart`/`graphic`** | единственный all-in-one для ERP-плотности; виртуализация/frozen/keyboard-nav/editing на Linux из коробки (U6 §4); lock-in погашен швом D-04.7 |
| **Эстетика** | **Токен-скин поверх Material** («жёсткие рамки»: радиусы 6–8, 1px-борта, flat-поверхности, см. §4/§6) | Forui/shadcn как второй kit = токен-посредник + form-риск (U6 §3); та же эстетика достижима значениями. Пересмотр — только если после SP-14 Material-рендер каталога не достигает целевого вида |
| **ОС-нативность** | вне скоупа; максимум — window-chrome обёртка позже | U6 §6, D-04.7 |

Ужесточения относительно U6:
- **(a)** Syncfusion-типы (`SfDataGrid*`, `SfCartesianChart*` и т.д.) разрешены **только внутри
  `axioma_ui/catalog/adapters/`**; появление в любом другом пакете — ошибка custom-lint
  (тот же класс гейта, что на `DeployProfile`, 04 §2.3).
- **(b)** Forui/shadcn/Moon в зависимости не входят вовсе (Moon — красный флаг U6 §3;
  остальные — сознательно не тащим второй токен-движок).
- **(c)** Адаптерный контракт покрывается **одним contract-test-набором** для обоих бэкендов:
  переключение = смена DI-биндинга, зелёные те же тесты — **для `grid` и `chart` (полный
  паритет)**. Для `export` паритет **не полный**: OSS-бэкенд реализует урезанный контракт
  (CSV + печать через ОС, §2.3), Syncfusion — PDF/XlsIO. Поэтому у `AxExportAdapter` два
  профиля тестов: общий (CSV-минимум, зелёный на обоих) + расширенный (PDF/XLSX, только
  Syncfusion). Переключение на OSS = осознанная **потеря PDF/Excel-export до собственной
  реализации** — для финансового ERP это ближе к деградации фичи, чем к «прозрачной» смене
  биндинга (риск-строка §2.3/RAID).
- **(d)** OSS-fallback сужен до `trina_grid` (единственный живой форк, bus-factor 1 — U6 §5) —
  поэтому fallback **проверяется в CI периодически** (compile-гейт адаптера), а не «когда-нибудь».

### 2.2 Раскладка швов (уточнение U6 §5 по факту решения)

```
axioma_ui/
├── theme/
│   ├── tokens/            ← DTCG-JSON (source of truth значений, §3)
│   ├── generated/         ← codegen: ax_tokens.dart (ThemeExtension), color_scheme.dart
│   └── theme_contract.dart
├── catalog/
│   ├── primitives/        ← text/money/quantity/date/ref/enum/badge/… (Material-based)
│   ├── blocks/            ← словарь ур.2 04 §6.1: kpi-tile/action-bar/dashboard-grid/…
│   ├── table/             ← фасад → adapters/grid_{syncfusion|trina}.dart
│   ├── chart/             ← фасад → adapters/chart_{syncfusion|fl}.dart
│   └── export/            ← фасад → adapters/export_{syncfusion_pdf_xlsio|own_csv}.dart
├── axf/                   ← рендерер: узел → блок каталога + intent-роль (без изменений)
└── slots/
```

Адаптеры — отдельные dart-файлы за общим интерфейсом (`AxGridAdapter`, `AxChartAdapter`,
`AxExportAdapter`); выбор — DI-биндинг продуктового SDK. Модуль/AXF не знает, какой бэкенд
активен (D-04.7 подтверждён финалом).

### 2.3 Лицензия Syncfusion: политика и стоп-правило

- Community License бесплатна при: выручка <$1M/год, ≤5 разработчиков, ≤10 сотрудников,
  привлечённый капитал ≤$3M (все пороги подтверждены U6-верификацией). Solo-стадия Axioma
  проходит; SaaS-масштаб пороги пробьёт → **платная per-developer подписка закладывается в
  unit-экономику как ожидаемая** (цена — через sales, `[UNVERIFIED — цены]`).
- **Действие до реализации UI-эпика Этапа 1:** запросить коммерческий прайс, внести в
  unit-economics; вписано в открытые вопросы 00 §12.2.
- **Стоп-правило:** если цена/условия неприемлемы ИЛИ юр-аудит multi-tenant не проходит —
  переключение DI-биндинга на OSS-адаптер (`trina_grid`+`fl_chart`); PDF/Excel-export в этом
  случае деградирует до CSV+печать через ОС до собственной реализации. Решение о переключении —
  амендмент ADR-053, не новый дизайн.
- Runtime license key не нужен (линия пакетов ≥18.3.0.x), юр. лицензия обязательна — фиксируем
  в `NOTICE`/зависимостях репо SDK.

### 2.4 i18n

Material 3 несёт русскую локализацию из коробки (`GlobalMaterialLocalizations`); Syncfusion —
локализуемые строки через delegate. Вопрос «i18n RU shadcn-трека» из U6 §8 **закрыт by
construction** — shadcn-трек не тащим. Правило каталога: все пользовательские строки виджетов —
через слой локализации оболочки, в токенах/каталоге строк нет.

---

## 3. Токен-архитектура (ADR-054)

### 3.1 Три слоя

| Слой | Что содержит | Кто видит |
|:---|:---|:---|
| **1. Primitive** | физические шкалы: `color.blue.600`, `space.4`, `type.size.14`, `motion.duration.160` | только слой 2 (маппинг); НЕ доступен модулям и НЕ доступен каталогу напрямую |
| **2. Semantic (intent-роли)** | каталог 04 §6.2 со значениями: `primary/neutral/danger/success/warning/info/ai` × `surface/onSurface/border/…` + `fin.*` (§4.3) | каталог `axioma_ui`, AXF-узлы (единственный видимый модулям слой) |
| **3. Component** | точечные оверрайды блоков: `table.row.height`, `kpiTile.value.typeStyle` | только реализация `catalog/`; закрытый список, растёт неохотно |

Правило направления: 3→2→1, ссылки вниз только на соседний слой. Модуль (AXF) видит **только
слой 2** — это уже enforce'ится формой AXF (04 §6.2), здесь закрепляется структурой файлов.

### 3.2 DTCG-структура и Resolver-контексты

Source of truth — `axioma_ui/theme/tokens/*.json` в формате DTCG (`$value`/`$type`/`$description`),
разрешение контекстов — Resolver-документом:

```
tokens/
├── primitive.color.json      primitive.dimension.json
├── primitive.type.json       primitive.motion.json
├── semantic.color.json       ← intent-роли; контекст mode: light|dark
├── semantic.layout.json      ← контекст density: comfortable|compact|dense|touch
├── component.json
└── resolver.json             ← оси: mode × density
```

- Ось **`mode`**: `light` (дефолт) / `dark`. Разрешается на слое semantic.color
  (primitive-шкалы общие).
- Ось **`density`**: `comfortable` / `compact` / `dense` / `touch`. Разрешается на
  semantic.layout + component (высоты строк, паддинги, размеры контролов). Density — режим
  **оболочки** (04 §11.3): пользователь выбирает предустановку, модуль не влияет.
- Осей персон/бренда в resolver **нет**: персона — visibility-политика (04 §1.3), бренд —
  подмена токен-пакета продуктом (§9.2), не runtime-ось.

Каталог intent-ролей — версионируемый контракт (lane из 04 §6.2): добавление роли — minor,
переименование/удаление — major с deprecation ≥2 major.

### 3.3 Codegen-пайплайн → Flutter

```
tokens/*.json ── build_runner (axioma_ui/tool/token_gen) ──▶ theme/generated/
   │                                                            ├── ax_tokens.dart   (ThemeExtension<AxTokens>: роли, fin.*, layout, motion)
   │                                                            └── color_scheme.dart (ColorScheme light/dark из semantic.color)
   └──▶ contrast-lint (CI): все пары role/onRole ≥ AA         └── golden-фикстуры (§11)
```

- Material `ColorScheme` — **implementation detail**: генерируется ИЗ наших ролей
  (`primary→ColorScheme.primary`, `surface→surface`, …), не наоборот. Не-Material потребности
  (zebra-строки, grid-selection, fin.*, статусы) живут в `AxTokens` (ThemeExtension).
- `theme/generated/` — только codegen, ручное редактирование запрещено (CI-diff гейт, как у
  RLS-компилятора 06).
- MCP-кит (ADR-047) и Stage-A lint читают **тот же** `tokens/` реестр — один source of truth
  для «что разрешено» и «какое значение».
- Смена темы (light/dark, бренд-пакет) применяется без пересборки модулей: AXF-декларации
  ссылаются на роли, значения приходят из темы рантайма (ответ на анти-1С «изменение = релиз»).

### 3.4 Маппинг intent-роль → рендер

| Intent-роль (04 §6.2) | Flutter-носитель |
|:---|:---|
| `primary` (+`on`/`Container`) → `ColorScheme.primary*`; `danger` → `ColorScheme.error*` (единственные роли с нативным M3-слотом) | остальные статусы (`success/warning/info/ai`) и `neutral` слота в `ColorScheme` **не имеют** (M3 = primary/secondary/tertiary/error) → живут только в `AxTokens.status[...]` (согласовано с §3.3) |
| `surface/surfaceRaised/surfaceSunken/onSurface/onSurfaceMuted` | `ColorScheme.surface*` (tone-based M3) |
| `border/borderStrong/focusRing/divider` | `AxTokens` (M3 outline + свои) |
| `fin.*` (§4.3) | только `AxTokens` |
| layout/density (`space.*`, `radius.*`, `table.row.height`) | `AxTokens.layout` + `VisualDensity` |
| motion (`duration.*`, `easing.*`) | `AxTokens.motion` |

---

## 4. Палитра — значения

### 4.1 Primitive-шкалы

Нейтраль — холодный slate (борта и текст на плотных таблицах читаются лучше тёплой нейтрали);
шкалы 50–950, опорные значения (полные шкалы — в `primitive.color.json`):

| Шкала | 50 | 200 | 400 | 600 | 800 | 950 | Роль-адресат |
|:---|:---|:---|:---|:---|:---|:---|:---|
| `slate` | #F8FAFC | #E2E8F0 | #94A3B8 | #475569 | #1E293B | #020617 | neutral/surface/border/text |
| `blue` | #EFF6FF | #BFDBFE | #60A5FA | #2563EB | #1E40AF | #172554 | primary (AiFina seed) |
| `orange` | #FFF7ED | #FED7AA | #FB923C | #EA580C | #9A3412 | #431407 | primary (AiResto seed) |
| `green` | #F0FDF4 | #BBF7D0 | #4ADE80 | #16A34A | #166534 | #052E16 | success / fin.income |
| `red` | #FEF2F2 | #FECACA | #F87171 | #DC2626 | #991B1B | #450A0A | danger / алерты / сторно |
| `amber` | #FFFBEB | #FDE68A | #FBBF24 | #D97706 | #92400E | #451A03 | warning / staleness |
| `sky` | #F0F9FF | #BAE6FD | #38BDF8 | #0284C7 | #075985 | #082F49 | info |
| `violet` | #F5F3FF | #DDD6FE | #A78BFA | #7C3AED | #5B21B6 | #2E1065 | **ai** (Ask-AI, anomaly, AI-черновики) |

Роль `ai` — выделенная intent-роль: всё, что произведено/предложено AI (anomaly-карточки,
AI-черновики Tier 2, ответы Ask-AI), маркируется ею единообразно — пользователь всегда
отличает AI-контент от фактов учёта (стык с ADR-010/INV-ASK-1).

### 4.2 Semantic-роли: light / dark

Опорная таблица (полностью — `semantic.color.json`; contrast-гейт §4.5 проверяет все пары):

| Роль | light | dark |
|:---|:---|:---|
| `surface` | #FFFFFF | slate-900 #0F172A |
| `surfaceRaised` (карточки, панели) | slate-50 | #16233B (slate-850) |
| `surfaceSunken` (фон workspace) | slate-100 | slate-950 |
| `onSurface` | slate-800 | slate-100 |
| `onSurfaceMuted` | slate-500 | slate-400 |
| `border` | slate-200 | slate-700 |
| `borderStrong` / `divider` | slate-300 / slate-200 | slate-600 / slate-800 |
| `primary` / `onPrimary` | blue-600 / #FFFFFF | blue-400 / slate-950 |
| `primaryContainer` / `on…` | blue-50 / blue-800 | blue-950 / blue-200 |
| `danger` / container | red-600 / red-50 | red-400 / red-950 |
| `success` / container | green-600 / green-50 | green-400 / green-950 |
| `warning` / container | amber-600 / amber-50 | amber-400 / amber-950 |
| `info` / container | sky-600 / sky-50 | sky-400 / sky-950 |
| `ai` / container | violet-600 / violet-50 | violet-400 / violet-950 |
| `focusRing` | blue-500 | blue-400 |
| `table.zebra` | slate-50 | #131F35 |
| `table.selection` | blue-50 + border blue-400 | blue-950 + border blue-500 |

Тени de-emphasized: elevation через **борта + лёгкий тон поверхности** (`surfaceRaised`),
box-shadow — только overlay-слои (меню, тосты, диалоги). Это и есть «жёсткие рамки, эстетично»
без второго kit.

### 4.3 Финансовая семантика (`fin.*`)

Ключевые правила (стык с INV-SIGNAL-2, P-6):

| Токен | light | dark | Применение |
|:---|:---|:---|:---|
| `fin.income` | green-700 #15803D | green-400 #4ADE80 | приход, положительная дельта |
| `fin.expense` | slate-700 | slate-300 | **расход — нейтральный цвет**: это нормальная операция, не тревога |
| `fin.negativeAlert` | red-600 | red-400 | кассовый разрыв, просрочка, отрицательный остаток — то, что требует действия |
| `fin.storno` | red-700 + badge «сторно» | red-400 + badge «сторно» | сторно-строки журнала (ADR-005) |
| `fin.draftAi` | роль `ai` | роль `ai` (dark-вариант §4.2) | суммы/проводки, предложенные AI и не подтверждённые |

> **dark обязателен (§9.1).** `fin.*` — semantic-токены (слой 2), значит по §9.1 имеют оба
> значения с рождения; таблица держит обе колонки. Светлые значения на dark-поверхности
> проваливают контраст (проверено: `fin.expense` slate-700 на slate-900 = **1.72:1**,
> `fin.income` = 3.56, `fin.negativeAlert` = 3.70, `fin.storno` = 2.76 — все < AA 4.5) →
> в dark журнал проводок нечитаем. Dark-значения (400-вес, зеркало §4.2 600→400) дают 6.5–12:1.
> Контраст-гейт §4.5 обязан проверять `fin.*` в обоих mode.

- **Смысл никогда не кодируется только цветом**: знак/скобки у отрицательных, иконка тренда у
  дельт, badge у сторно (colorblind ~8% мужчин; печать ч/б).
- Красный дефицитен by design: если красным красится каждый расход — сигнал разрыва тонет
  (главный экран Owner — сигнальный, U3).

### 4.4 Data-viz палитра

Data-viz-палитра — **semantic-роли `dataviz.*` (слой 2), не сырые primitive** (иначе адаптер
чарта читает primitive напрямую в обход §3.1). Реестр: `dataviz.categorical.1..8`,
`dataviz.sequential.*`, `dataviz.diverging.{neg,mid,pos}`, `dataviz.grid`, `dataviz.axis`.

- **Categorical (8, colorblind-aware, порядок фиксирован), light:** blue-600, orange-600,
  green-600, violet-600, sky-500, pink-600 #DB2777, yellow-600 #CA8A04, slate-500. **`pink`/
  `yellow` — новые primitive-шкалы**: добавить в `primitive.color.json` и §4.1 (сейчас там их
  нет), иначе роли ссылаются на неопределённые primitive.
- **dark-вариант обязателен** (§9.1 — dark first-class для всех semantic-ролей): фикс-палитра
  600-веса на dark chart-поверхности (slate-900) вибрирует/теряет контраст. Dark-значения
  categorical/sequential/diverging — **калибровка SP-14** (до тех пор dark data-viz — открытый
  слой, а не «взять те же hex»).
- **Различимость серий — НЕ только цветом** (иначе §4.4 нарушает собственный инвариант §4.3/§10
  «смысл не только цветом»; 8 серий одним цветом нечитаемы для ~8% дальтоников, которых §4.3
  сам называет): каталог-чарт обязан дублировать серию маркером/паттерном/прямой подписью
  (direct labeling), не полагаться на hue. Контракт-тест адаптера это проверяет.
- **Текстовая альтернатива чарту** (WCAG 1.1.1): блок `chart` обязан отдавать доступную
  data-table-репрезентацию (Semantics/переключатель «показать таблицей») — чарт без текст-альт
  непредставим (в духе §7.1).
- **Sequential:** blue-ramp 100→800 (5/7 ступеней). **Diverging:** red-600 ↔ slate-200 ↔ blue-600
  (план/факт, отклонения).
- Правила: серия №1 в single-series чартах = `primary`; сетка/оси — `dataviz.grid`/`dataviz.axis`
  (= `divider`/`onSurfaceMuted`); значения в тултипах — tabular figures (§5). Прокидываются в
  адаптер чартов (`AxChartAdapter.palette`), Syncfusion/fl_chart получают одни и те же значения.

### 4.5 Контраст-гейт

CI-lint по токен-JSON (не по скриншотам): пары foreground/background ≥ **4.5:1** (текст) и
≥ **3:1** (крупный текст, иконки, борта интерактивных контролов) в обоих mode. Нарушение =
красный CI, как contract-тест.

**Пары определяются явным «контраст-контрактом», не эвристикой.** Наивная проверка «`on*`
против всех `surface*`» пропускает легитимные кросс-поверхностные пары, а полный декартов
квадрат даёт ложные срабатывания (пары, которые в реальном UI не встречаются, → команда глушит
lint). Поэтому lint читает **перечисленный реестр** `(fg-роль, bg-роль, min-ratio)`: каждая
foreground-роль × те поверхности, на которых она реально рендерится (в т.ч. `onSurfaceMuted` на
`surface`/`surfaceRaised`/`surfaceSunken`; `border*` на `surface*`; статусы на своих
`*Container`; `fin.*` §4.3 в обоих mode; `table.zebra`/`selection` под текстом; серии data-viz
§4.4 против chart-поверхности). Полный реестр пар — предмет SP-15 (см. §12).

> ⚠ Опорные значения §4.2 **не самосертифицированы**: `onSurfaceMuted` (slate-500) на
> `surfaceSunken` (slate-100) = **4.34:1 < 4.5** (на `surfaceRaised` = 4.55, на `surface` = 4.76).
> Либо muted-значение под sunken пересчитать (→ slate-600 в token-JSON), либо явно
> классифицировать muted-текст как ≥3:1-контекст — решение SP-15, не оставлять «как есть».

Пары `*-400 на slate-950` в dark проверяются в том же прогоне.

---

## 5. Типографика (ADR-055)

**Гарнитура: Inter (variable)** — единственная UI-гарнитура. Причины: полноценная кириллица,
**tabular figures** (`tnum`) — критично для колонок сумм, variable-вес (один файл), OFL.
**JetBrains Mono** — идентификаторы/коды (ULID, номера документов, ИНН/КПП, API-ключи).
Golos Text — допустимая замена в white-label-пакете (метрика-совместимость проверяется
golden'ами), в дефолте не используется.

- Шрифты **бандлятся** в приложение (assets), сетевых фетчей нет (standalone offline, S1-рама
  из кэша — 04 §2.2). Фиксация версии файла шрифта — как у любой зависимости.
- **Правило tabular:** любой числовой/денежный контекст (колонки таблиц, KPI-значения, итоги)
  обязан включать `FontFeature.tabularFigures()`. Это зашито в `catalog/primitives/money|quantity`
  — модуль получает автоматически; contract-тест каталога проверяет.

**Типошкала** (desktop-first; px/line-height/вес; `primitive.type.json`):

| Токен | Размер | LH | Вес | Применение |
|:---|:---:|:---:|:---:|:---|
| `display` | 32 | 40 | 600 | KPI-значения cockpit |
| `h1` | 24 | 32 | 600 | заголовок экрана |
| `h2` | 20 | 28 | 600 | секции record-form, заголовки панелей |
| `h3` | 16 | 24 | 600 | подсекции, заголовки карточек |
| `body` | 14 | 20 | 400/500 | базовый текст, формы, ячейки comfortable |
| `bodySm` | 13 | 18 | 400 | ячейки compact/dense, вторичный текст |
| `caption` | 12 | 16 | 400 | подписи, легенды, мета |
| `kpiValue` | 28 | 36 | 600+tnum | значение сигнальной карточки |
| `mono` | 13 | 18 | 400 JBMono | коды/идентификаторы |

Минимальный размер текста в UI — 12px; в dense-таблицах основной — 13px (SP-14 калибрует
читабельность на реальном журнале). Межъязыковой fallback-стек: Inter → Roboto → system.

---

## 6. Плотность, spacing, layout grid (ADR-056)

### 6.1 База и шкалы

- **Base unit 4px.** Spacing-шкала: `space.1..12` = 4, 8, 12, 16, 20, 24, 32, 40, 48, 64
  (+`space.0`=0). В AXF spacing в px запрещён (ADR-043) — блоки берут паддинги из density-контекста.
- **Радиусы:** `radius.control` 6 · `radius.card` 8 · `radius.overlay` 12 · `radius.badge` 4 ·
  `radius.full`. **Борта:** 1px повсюду (2px — focus/selection).
- **Dashboard-grid:** 12 колонок, gutter `space.4` (16); kpi-tile span 3 (desktop) / 6 (tablet) /
  12 (phone); минимальная ячейка виджета **3×2 span** (04 §6.3 — grid-span, не px; согласовано с
  kpi-tile span 3 — cap виджетов §6.3 — это потолок linter'а, не геометрический максимум сетки).
- **Focus ring:** 2px `focusRing`, offset 2px — на всех интерактивных элементах (клавиатурный
  back-office — first-class, §10).

### 6.2 Density-режимы

Density — режим оболочки с предустановками (04 §11.3 — закрыто); модуль не влияет.

| Параметр | comfortable | compact | dense | touch (POS) |
|:---|:---:|:---:|:---:|:---:|
| Высота строки таблицы | 40 | 32 | 28 | 48 |
| Высота контрола формы | 40 | 36 | 32 | 48 |
| Ячейка: h-padding | 16 | 12 | 8 | 16 |
| Типоразмер ячейки | body 14 | bodySm 13 | bodySm 13 | body 14/16 |
| Vert. spacing секций формы | 24 | 16 | 12 | 24 |
| Мин. интерактивная цель | 32 | 28 | 24* | **≥48** |

\* dense — только desktop с курсором; на touch-устройствах dense недоступен (гейт по
platform-предикату оболочки).

**Per-persona дефолты:** Owner — comfortable; Accountant — compact (журнал — dense по выбору);
Operator (POS) — touch, фиксирован. M3 `VisualDensity` подчиняется нашим значениям
(генерируется из density-контекста), не наоборот; текст/иконки M3-density не жмёт — жмут наши
component-токены (U6 §2 учтён).

### 6.3 Калибровка числовых бюджетов композиции (нормирует `[UNVERIFIED]` 04 §5.3/§11.1 — дефолт до SP-14)

Нормативные значения для манифест-linter'а (потолки неснимаемы; плотность per-persona —
04 §11.1 принято). Статус согласован с §15 D-05.3: это **нормативный дефолт**, `[UNVERIFIED —
калибровка]` в 04 §5.3 закрывается результатом SP-14, а не самим фактом этой таблицы:

| Бюджет | Значение | Примечание |
|:---|:---|:---|
| Разделы nav | потолок **9** (7±2); Owner-профиль ≤5, Accountant ≤7 | глубина ≤2 (04) |
| Signal-strip | desktop ≤7 · tablet ≤5 · phone ≤4 | INV-HOME-1 |
| Dashboard-grid | ≤**24** виджетов/страница (потолок linter'а; SAP ≤25 — чуть жёстче) | 24 — независимый cap, не вывод из геометрии сетки (12-col × min-cell 3×2 §6.1) |
| header.actions | 1 primary + ≤4 secondary + overflow | ADR-043/04 §6.3 |
| tabs у record-form | ≤7 видимых + overflow | вклады сверх — в overflow, не ошибка |
| row-actions | ≤3 inline + overflow | |
| Оконный/модальный стек | глубина 1 (confirm поверх экрана), стекинг запрещён | 04 §1.2 |

Статус: **нормативный дефолт**; финальная сверка значений density и бюджетов — SP-14 на
прототипах «журнал 100k строк» и «POS-сетка» (§12). Изменение значений = правка токен-JSON +
конфиг linter'а, не правка контрактов.

### 6.4 Touch-профиль POS

Цели ≥48px (плитки меню POS — ≥64×64, grid-span), увеличенные state-подсветки (нажатие видно
периферийным зрением), запрет hover-only аффордансов (всё доступно по tap), крупный числовой
ввод (numpad-виджет каталога: клавиши 56px). Смена density на POS-станции заблокирована
(device-class гейт, D22).

---

## 7. Компонентная библиотека — пиксельный слой каталога

Полный реестр — ~25 виджетов `catalog/` (02 §2.4.9–16; PF-1: было «02 §403» — битый указатель) + блоки словаря ур.2 (04 §6.1). Здесь —
нормативный слой значений: анатомия/размеры/состояния несущих; остальные следуют общим
правилам (§7.1, §7.7). Детальные спеки каждого виджета — в коде каталога рядом с golden'ами
(spec = тест, не отдельный документ).

### 7.1 Сводные правила блоков

| Блок (04 §6.1) | Ключевые значения |
|:---|:---|
| `list`/table | §7.2 |
| `record-form` | контролы §6.2; секции h2 + divider; 2-колоночная сетка ≥1200px, 1 колонка уже; label сверху (не слева — локализация длинных русских label) |
| `detail-tab` | высота таба 40 (comfortable)/36; активный — underline 2px `primary` |
| `action-bar` | §7.4 |
| `kpi-tile` | §7.3 |
| `chart` | палитра §4.4; высота по grid-span; легенда — caption; оси — onSurfaceMuted |
| `dashboard-grid` | §6.1; drag-resize только в границах span-брейкпоинтов |
| `menu-entry` | высота 36; иконка 20px; активный — `primaryContainer` фон + `onPrimaryContainer` |

### 7.2 `table` (несущий блок — журнал проводок, реестры)

- **Анатомия:** toolbar (фильтры/поиск/bulk) → header-row (sticky/frozen) → viewport
  (виртуализация) → footer (итоги, tabular). Высоты строк — §6.2.
- **Колонки по типу:** числа/деньги — right-align + tnum, примитив `money(amountMinor, currency,
  formatLocale)` (decimals из ISO/`ref_currency`, accounting-формат — Δ05-1/07 §10.3); **колонка
  со смешанными валютами** показывает ISO-код на значении (символ неоднозначен) — Δ05-1; даты —
  фикс. ширина, `date`-примитив по `formatLocale`; статусы — badge (`*Container` роли); текст —
  left, ellipsis+tooltip.
- **Состояния строки:** hover `slate-50`/dark `#16233B` → selected `table.selection` →
  focused (keyboard) — focus ring по строке. Zebra — опция плотных журналов (`table.zebra`).
- **Сторно-строка:** текст `fin.storno`, badge «сторно»; **не** strikethrough (читаемость).
- **AI-черновик:** left-border 2px роли `ai` + badge.
- **Итоги/группировки:** строка итога — `surfaceRaised` + вес 600 + верхний `borderStrong`.
- Серверная пагинация/фильтрация обязательна (04 §3.3); адаптер обязан отдавать
  keyboard-nav (стрелки/PgUp/PgDn/Home/End, Enter=открыть, Space=select) в обоих бэкендах.

### 7.3 `kpi-tile` / сигнальная карточка (INV-SIGNAL-2)

- Сетка: label (caption, onSurfaceMuted) → value (kpiValue, tnum) → comparison-строка
  (bodySm: стрелка тренда + дельта + период). Карточка: `surfaceRaised`, border 1px,
  radius.card, padding `space.4`.
- Цвет дельты — `fin.income`/`fin.negativeAlert` **по смыслу метрики** (рост расходов —
  негатив), направление задаёт биндинг метрики семантического слоя, не виджет.
- Состояния: loading — skeleton (не спиннер); stale — badge warning; alert —
  left-border 3px `fin.negativeAlert`.

### 7.4 `action-bar`

Высота 48 (touch 56). Primary — filled `primary` (ровно один — enforce'ится блоком, 04 §6.3);
secondary — outlined; остальное — overflow-меню. Destructive — text-button `danger` +
confirm-диалог. Write-действия AI Tier≥2 рендерят structured confirmation (INV-ASK-1) — это
поведение блока, модуль не реализует.

### 7.5 INV-блоки (04 §7 — визуальная нормировка)

| Блок | Значения |
|:---|:---|
| `empty-state` | иконка 48 onSurfaceMuted + h3 + body (3-полевой копирайт) + primary-CTA; 4 типа INV-EMPTY-1 |
| `error-block` | контейнер `dangerContainer`, иконка + `message` (locale-разрешаемое, Δ04-1/RV-8; body 500) + `next_step` (CTA); stack trace непредставим |
| `anomaly-card` | рамка роли `ai` + иконка sparkle; `statement` (locale-разрешаемое, Δ04-1/RV-8; body) + confidence (badge) + suggested_action (кнопка → command-bus) |
| `narrative` (report) | блок над таблицами: h3 + body; фон `surface`, левый border 3px `info` |
| `async-status` | progress + ETA + ссылка на history (INV-ASYNC-1); спиннер без ETA непредставим |
| staleness/offline-баннеры | полоса `warningContainer`/`infoContainer` в STATUS-STRIP, высота 32, не перекрывает workspace |

### 7.6 Единая машина состояний контролов

Все интерактивные примитивы: `enabled → hover → focused → pressed → disabled` +
`error/readonly` для полей. Значения: hover = поверхность +1 тон; pressed = +2 тона; disabled =
38% opacity контента (не фона); error = border `danger` + caption `danger` под полем;
readonly = фон `surfaceSunken`, без border-акцента. Focus — всегда ring (§6.1), не только
цвет. Реализуется миксином каталога — не переизобретается по-виджетно.

---

## 8. Motion (ADR-057, часть 1)

**Принцип: motion = feedback, не украшение.** Санкционированные случаи: смена состояния
контрола, раскрытие/сворачивание (панель, секция, overflow), drill-down переход, skeleton,
тосты. Декоративные анимации (parallax, staggered-появление таблиц) — отсутствуют в каталоге
(нет примитива — в духе 04 §6.1).

| Токен | Значение | Применение |
|:---|:---|:---|
| `duration.instant` | 0 | смена данных в ячейках (данные не анимируются!) |
| `duration.fast` | 80ms | hover/pressed |
| `duration.base` | 160ms | раскрытия, тосты, табы |
| `duration.slow` | 240ms | панели, drill-down переход |
| `duration.skeleton` | 1200ms loop | shimmer |
| `easing.standard` | cubic(0.2, 0, 0, 1) | по умолчанию |
| `easing.decelerate` | cubic(0, 0, 0, 1) | появление overlay |
| `easing.accelerate` | cubic(0.3, 0, 1, 1) | уход/закрытие |

- **Числа и деньги не анимируются** (никаких count-up на KPI): значение либо есть, либо skeleton.
- **Reduced-motion:** OS-настройка (`MediaQuery.disableAnimations`) + переключатель оболочки →
  все длительности схлопываются к 0 (кроме skeleton → статичный placeholder). Обязателен, не опция.
- Переходы навигации — 160ms fade-through; drill-down — 240ms shared-axis; POS — instant
  (скорость кассы > эстетика).

---

## 9. Темизация (ADR-057, часть 2)

### 9.1 Режимы

`light` (дефолт) + `dark` — **first-class оба**: каждый токен semantic.color имеет оба значения
с рождения, golden-тесты гоняются в обоих (§11). Выбор — пользователь (system/light/dark);
POS — light фиксирован (яркая смена, читабельность на дешёвых экранах) с опцией dark для
баров/вечерних залов на уровне настроек точки.

### 9.2 Продуктовые темы

Продуктовый слой (D30) поставляет **токен-пакет**, не код темы:

| Продукт | Seed / отличия |
|:---|:---|
| AiFina | primary = blue; остальное — дефолт SDK |
| AiResto | primary = orange; touch-density дефолт; layout-акценты POS |

`<product>_sdk/theme.dart` = ссылка на токен-пакет + DI-биндинги адаптеров (§2.2). Продукт НЕ
может: менять семантику ролей, отключать contrast-гейт, добавлять оси resolver'а. Может:
значения primitive-шкал (бренд), radius/шрифт в допустимых пределах (метрики проверяют golden'ы).

### 9.3 White-label (Этап 4 — граница уже сейчас)

White-label = **ещё один токен-пакет + ассеты (лого/шрифт)**, применяемый конфигурацией — не
форк и не пересборка модулей. Инварианты white-label: contrast-гейт обязателен, fin.*-семантика
(§4.3) и INV-блоки не переопределяются. Это готовит «UI factory» Этапа 4 без отдельного дизайна.

---

## 10. Accessibility (нормы, не пожелания)

| Норма | Значение | Enforcement |
|:---|:---|:---|
| Контраст текста / UI-элементов | ≥4.5:1 / ≥3:1 (WCAG 2.2 AA) в обоих mode | contrast-lint CI (§4.5) |
| Смысл не только цветом | знак/иконка/текст дублируют (§4.3) | форма блоков каталога |
| Focus visible | ring 2px на всём интерактивном | миксин состояний §7.6 |
| Keyboard-first desktop | полный обход: таблицы (§7.2), формы (Tab/Shift-Tab, Enter=submit primary), command palette | contract-тесты каталога |
| Touch-цели POS | ≥48px | density-профиль touch (§6.4) |
| Reduced motion | обязателен | §8 |
| Семантика для скринридеров | `Semantics` на примитивах каталога; деньги озвучиваются с валютой и знаком | contract-тест money/quantity |
| Текстовая альтернатива не-текста | чарт отдаёт data-table-репрезентацию (§4.4) | contract-тест chart-адаптера |
| Мин. размер текста | 12px | типошкала §5 |
| **Масштабирование текста (SC 1.4.4)** | пользовательский/OS text-scale поддержан до **min 130%** без потери контента; фикс-высоты строк §6.2 при scale>порога переходят на comfortable/rely on min-height, не clip | §13.6 (dev-развилка) + golden при увеличенном `textScaleFactor` |

Целевой уровень MVP — AA (не AAA); аудит полного WCAG — пострелизно. **Ловушка:** фикс-px
типошкала (§5) + фикс-высоты density-строк (28–40px, §6.2) структурно конфликтуют с SC 1.4.4
(Resize Text, уровень **AA**) — это не «пострелизный аудит», а решение, которое надо принять
сейчас (строка выше + §13.6), иначе dense-таблицы клипуют текст при OS-масштабе.

---

## 11. Enforcement: как значения входят в гейты

Продолжение лестницы 04 §6 («нет примитива → MCP-кит → lint → тесты») на слой значений:

1. **Contrast-lint** (CI, по токен-JSON) — §4.5. Дешевле скриншотов, ловит на PR с правкой токена.
2. **Golden-скриншоты каталога**: каждый виджет/блок × {light, dark} × {comfortable, compact,
   dense, touch} × ключевые состояния — базовая матрица рендера. Прогон в CI (golden-lane,
   как golden-tax). Изменение значения токена = осознанное обновление golden'ов в том же PR.
3. **Contract-тесты адаптеров** (§2.1c): один тест-набор для Syncfusion- и OSS-бэкенда
   (keyboard-nav, virtualization smoke, палитра чартов из токенов).
4. **CI-diff на `theme/generated/`** — ручные правки сгенерированного невозможны (§3.3).
5. **MCP-кит** (ADR-047) отдаёт агенту intent-роли и словарь блоков из `tokens/`-реестра;
   значения агенту не отдаются — агенту нечем захардкодить hex (нарушение нельзя сформулировать).
6. **Custom-lint**: no-hardcoded-visual (ADR-037/D-04.4, уже принят) + новый гейт **утечки
   типов kit** (§2.1a: Syncfusion/Material-виджеты вне `axioma_ui` — ошибка; Material-виджеты
   разрешены только в `catalog/primitives`).
7. **Custom-lint RTL structural-ready** (ретро-дельта Δ05-2, канон 07 §10.3): `no-non-directional-
   geometry` в `catalog/`/`axf/` — только `EdgeInsetsDirectional`/`AlignmentDirectional`/start-end,
   запрет `EdgeInsets.left/right`, `Alignment.centerLeft` и т.п. Блокирующий CI-гейт наравне с
   п.6; готовит зеркалирование к первому RTL-рынку без переписывания каталога. CJK — вне
   MVP-бандла (шрифты не бандлятся), fallback-стек §5 расширяется контентом.

---

## 12. Спайки Фазы 05

| Спайк | Вопрос | Критерий |
|:---|:---|:---|
| **SP-14 Grid & density калибровка** | SfDataGrid на Linux desktop: 100k строк журнала — fps скролла, память, keyboard-nav; визуальная калибровка density-значений (§6.2) и бюджетов (§6.3) на прототипах «журнал проводок» и «POS-сетка»; та же матрица на `trina_grid` (fallback-паритет); **+ dark-палитра data-viz (§4.4) — калибровка categorical/sequential/diverging значений на dark chart-поверхности; + golden при увеличенном `textScaleFactor` (§13.6/SC 1.4.4)** | 60fps скролл на референс-железе; подтверждённые/скорректированные значения → правка токен-JSON; вывод о fallback-паритете; dark data-viz читаем и различим; text-scale не клипует |
| **SP-15 Token codegen pipeline** | PoC: DTCG-JSON + resolver → codegen `AxTokens`/`ColorScheme`; смена mode/density в рантайме без пересборки; contrast-lint по JSON; golden на смену темы; **+ явный «контраст-контракт» — перечисленный реестр пар `(fg, bg, min-ratio)` (§4.5), включая `fin.*` оба mode; + фикс опорной пары `onSurfaceMuted`/`surfaceSunken` (4.34 < AA)** | пайплайн живёт в build_runner; тема меняется рантаймом; contrast-lint падает на подсаженном нарушении **и на реальной паре muted/sunken до фикса** |

Оба — в пакет спайков Этапа 1 (IT-1), до реализации UI-эпика. SP-15 — предусловие эпика UI;
SP-14 — предусловие финальной фиксации density-значений (до тех пор значения §6 — нормативный
дефолт).

---

## 13. Обсуждение — развилки

### 13.1 Forui/shadcn-скин vs токен-темизация Material — РЕШЕНО (темизация)
Второй kit = второй токен-движок (посредник между intent-ролями и рендером) + form-риск + 0.x
зрелость (U6 §3). Целевая эстетика («жёсткие рамки») выражается значениями: борта вместо
теней, радиусы 6–8, slate-нейтраль, flat-поверхности (§4, §6). **Условия пересмотра:** после
SP-14/первых реальных экранов каталог визуально не достигает целевого вида без борьбы с
Material-дефолтами — тогда рассмотреть Forui как реализацию `catalog/primitives` (НЕ как
плагин-API: словарь блоков не меняется).

### 13.2 Шрифт: Inter vs Golos Text — РЕШЕНО (Inter)
Inter: variable, tnum, нейтральность, огромная экосистема. Golos — кириллица-first и
«российский» характер, но нет tabular figures в том же качестве вариативности и беднее
начертания. Golos допустим как white-label-замена (§9.3) с golden-проверкой метрик.

### 13.3 Syncfusion Commercial: цена — ОТКРЫТ `[UNVERIFIED — цены]`
Не публична. Действие: запрос sales до UI-эпика Этапа 1; внесение в unit-economics; стоп-правило
§2.3. Держатель вопроса — 00 §12.2.

### 13.4 Визуальный конструктор для конечного пользователя (перенос 04 §11.2) — РЕШЕНО (сужен)
Полный конструктор экранов конечному пользователю **не нужен** (композиция — забота host'а;
разработчику — MCP-кит). Пользовательская потребность сужается до **«добавить реквизит»**:
form-lite-редактор ext_fields (label, тип, обязательность, секция) поверх `ext_field_def`
(ADR-017) — v1.1, не MVP. Drag-drop-конструктор экранов из бэклога убирается совсем.

### 13.5 Dark на POS — ОТКРЫТ (не блокер)
Дефолт light (§9.1); опция dark для точки — решается по фидбеку пилотных ресторанов. Токены
готовы, вопрос продуктовый.

### 13.6 Масштабирование текста (WCAG SC 1.4.4) на плотных таблицах — ОТКРЫТ (dev-развилка)
Data-dense desktop-ERP c фикс-высотами строк vs AA-требование «текст масштабируется до 200% без
потери контента». Полные 200% на dense-журнале (высота строки 28px) несовместимы без реордера
раскладки. **Развилка (решить до UI-эпика):** (а) поддержать text-scale до порога (напр. 130%) c
переходом density на comfortable и min-height вместо clip; (б) поддержать полные 200% только вне
таблиц (формы/карточки/диалоги), таблицы — горизонтальный скролл + zoom-контрол; (в) явно
scope-out 1.4.4 для табличных экранов с обоснованием (data-table exception) и таргетом на
формах. Рекомендация — (а)+(б) гибрид. Кандидат в открытые вопросы 00 §12.2. Верификация — golden
при увеличенном `textScaleFactor` (SP-14 добавляет строку в матрицу).

---

## 14. Проекты ADR (продолжение нумерации за 06 §12: ADR-048..052)

| ADR | Решение (одной строкой) | Основание |
|:---|:---|:---|
| **ADR-053 Base UI Kit Selection** | Material 3 + DTCG-токен-слой (тема/формы/навигация); data-layer pluggable за адаптерами каталога: дефолт Syncfusion Flutter, fallback trina_grid+fl_chart (CI-паритет contract-тестами); Forui/shadcn/Moon не включаются; kit-типы не покидают `axioma_ui` (custom-lint); стоп-правило по лицензии | §2; U6; финал D41 |
| **ADR-054 Token Architecture & Pipeline** | 3 слоя (primitive→semantic→component), source of truth DTCG-JSON в `axioma_ui/theme/tokens/`, resolver-оси mode×density; codegen → ColorScheme+ThemeExtension (`generated/` — только codegen, CI-diff); MCP-кит и lint из того же реестра; смена темы без пересборки модулей | §3; ADR-043/047 |
| **ADR-055 Typography** | Inter variable (единственная UI-гарнитура, бандлится) + JetBrains Mono для кодов; tabular figures обязательны во всех числовых контекстах (зашито в money/quantity-примитивы); типошкала §5; Golos — только white-label-замена | §5 |
| **ADR-056 Density & Layout** | База 4px; density-режимы comfortable/compact/dense/touch как контекст resolver'а (режим оболочки, per-persona дефолты, dense — desktop-only); числовые бюджеты композиции §6.3 — нормативные значения манифест-linter'а; POS-профиль ≥48px | §6; 04 §5.3/§11.1/§11.3 |
| **ADR-057 Motion & Theming Strategy** | Motion = feedback (санкционированный список, данные/деньги не анимируются, reduced-motion обязателен); light+dark first-class; продуктовая/white-label тема = токен-пакет, не код/форк; fin.*-семантика и contrast-гейт не переопределяемы | §8–§9 |

**Амендменты существующих:** ADR-037/043 (+contrast-lint и golden-матрица как enforcement
значений, §11); ADR-047 (+MCP-кит читает `tokens/`-реестр, значения агенту не отдаются);
ADR-018/unit-economics (+строка затрат «Syncfusion Commercial» `[UNVERIFIED]`).

---

## 15. Ретро-дельты (правки предыдущих фаз)

| # | Цель | Правка | Статус |
|:--|:---|:---|:---|
| D-05.1 | **00 MASTER** | D41 → [ФИНАЛИЗИРОВАН Фазой 05]; новый D43 (токен-пайплайн); фаза-таблица §2.3 и карта чтения §2.1; указатель ADR-053..057; спайки SP-14/SP-15 в §8/IT-1; открытый вопрос «цена Syncfusion» в §12.2 | ✅ внесено этой фазой |
| D-05.2 | **02** (`axioma_ui`) | `theme/` = `tokens/` (DTCG-JSON) + `generated/` (codegen); `catalog/table|chart|export` = фасады над адаптерами (Syncfusion дефолт / OSS fallback) | ✅ внесено (строка модуля в §5 02) |
| D-05.3 | **04** | Правок не требует: 04 ссылался на Фазу 05 за значениями — значения поставлены; `[UNVERIFIED — калибровка]` в 04 §5.3 остаётся до SP-14 (закрывается результатом спайка) | — |
| D-05.4 | **03 §6.2 (Stage-A)** | +линт «утечка kit-типов за пределы axioma_ui» (§2.1a/§11.6) — внести при первом ADR-раунде вместе с D-04.5 | ☐ отложено до ADR-раунда |

---

## 16. Провенанс

- **Research:** `research/U6_flutter_ui_kit.md` (2026-07-07, adversarial-верификация: 6/7
  подтверждено, `pluto_grid_plus` опровергнут → fallback только `trina_grid`). Открытые
  внешние факты: цены Syncfusion Commercial `[UNVERIFIED — не публичны]`.
- **Канон-грунт:** `04_UI_Shell_and_Interface.md` §5–§7, §11 (форма контракта, developments →
  сюда); `02_Codebase_Architecture.md` (роль `axioma_ui`); `research/U2` (анти-1С, плотность
  журналов), `research/U3` (owner-first, сигнальные карточки).
- **Значения палитры/типошкалы/density** — проектные решения этой фазы (не внешние факты);
  подлежат калибровке SP-14, изменяются правкой токен-JSON без пересмотра контрактов.
- **Дата:** 2026-07-07. **Статус:** reviewed (RV-6 + RV-8 2026-07-07; stale «draft-for-review» снят PF-1).
- **Следующие кандидаты программы (00 §2.3 backlog):** reporting/BI semantic layer ·
  AI-assistant orchestration UX · onboarding/миграция из 1С · Regulatory Cloud детальный ·
  observability/SLO · licensing/billing.
