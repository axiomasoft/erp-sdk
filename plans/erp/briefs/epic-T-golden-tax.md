---
type: implementation-brief
plan: erp
slice: "Эпик T — axioma_tax + golden-tax lane (IT-4)"
risk: high
model_hint: "impl opus/high · review opus/xhigh (handoff AIRESTO: high-risk срез)"
sources: "00_MASTER_PLAN_V3.md §6 (строка T), §9 (IT-4); 01_Data_Model_and_Tax_Engine.md §3, §4.1–4.2, §8, §9.1–9.4, §10.5, §11 (ADR-014/019/022/023)"
created: 2026-07-11
---

# Implementation Brief: Эпик T — `axioma_tax` (темпоральный налоговый движок) + golden-tax lane

> Brief **операционализирует** инварианты плана erp, не пересматривает их. Канон — `01_Data_Model_and_Tax_Engine.md` (далее `01`). При любом расхождении brief проигрывает канону.

---

## 0. Контекст и предусловия

- **Место в конвейере:** IT-4 (`00_MASTER_PLAN_V3.md §9`). Жёсткий порядок: IT-0→IT-1→IT-2→IT-3→**IT-4**→IT-5. Критпуть слоёв: `utils → events → core → data → tax → finance` (ADR-022). `axioma_tax` — модуль SDK №14, между `axioma_data` и `axioma_finance`.
- **Предусловия (проверить до старта, блокеры):**
  1. **ADR-019** (Tax Scope AiFina, `01 §10.5`) принят как файл в репо. MVP-скоуп = вариант (а) «расчёт-для-прогноза»: нужны `tax_rule`/`tax_obligation`/`tax_payer_state`; КУДиР/декларации/ЕНС — вне эпика.
  2. **SP-10** (IT-1) зелёный: property-тест non-overlap `TemporalRepository` на SQLite и PG.
  3. **SP-11** (IT-1) зелёный: замер NFR-профиля резолвера (`01 §9.4`).
  4. `TemporalRepository` реально существует в `axioma_data` (IT-2) — эпик T его **потребляет, не реализует**.
- **Потребитель ниже по течению:** AiResto P8-design гейтится IT-2+IT-3+**IT-4** (handoff AIRESTO, D26/D28) — «tax-резолвер реален». Фискальный чек (IT-8/M2.x) возьмёт СНО/ставку из `axioma_tax`. Значит: API резолвера и `calculate()` — публичный контракт, менять после IT-4 дорого.
- **DoD IT-4 (из `00 §9`, дословно):** (i) все property-тесты `01 §9.2` в CI; (ii) golden-lane: dev-seed кейсы **бит-в-бит SQLite↔PG**; (iii) p99 резолвера < 10 мс; (iv) **ни одной налоговой константы в Dart-коде**.
- **Сквозной DoD Этапа 1 (частично на T):** golden-tax lane зелёный на обоих диалектах; `VatCalculator`-фасад (в finance) не содержит налоговых констант — на стороне эпика T это значит: фасаду достаточно API `TaxRuleResolver.resolve()` + `calculate()`.

## 0.1 Scope / Out of scope

**In:** T1 сущности `tax_*`/`ref_*` (Drift-схема), T2 `TaxRuleResolver`, T3 `calculate()` + шкалы 3 типов, T4 evaluation trace + снапшот, T5 Rounding Contract, T6 накопители `tax_payer_state`, T7 property-тесты §9.2 + golden-lane, T8 dev-seed мини-контента.

**Out (не трогать):** модуль `axioma_finance` и `VatCalculator`; реальный контент ставок (Этап X) — только dev-seed с пометкой «иллюстративно»; модуль `axioma_regcontent` (подпись/apply `.atcp` — §4.2) — эпик T лишь **читает формат golden-кейсов** и даёт golden-runner; CEL-предикаты (`applicability.predicate`) — зарезервировано, **в v1 не реализуется** (YAGNI, `01 §3.4`); Law Watch / издательский конвейер; retro-workflow «Retroactive Change» как UI (движок даёт только diff-прогон §3.9 п.2–4).

## 0.2 Инварианты (enforce, не обсуждать)

| Инвариант | Операционализация в эпике T |
|:--|:--|
| I3 non-overlap версий per `(rule_key, jurisdiction_id)` | вся запись темпоральных таблиц — только `TemporalRepository.supersede()`; property-тест PT-11 |
| I4 монотонность `recorded_at`, ацикличность `superseded_by_id` | внутри supersede(); движок это не проверяет — доверяет данным |
| I5 ссылки на версии | `doc_line.tax_rule_version_id`, `*.tax_calculation_id` — только version-id, никогда «текущая» запись |
| I7 деньги BIGINT minor, ставки `*_nano`, `double` запрещён | в `axioma_tax` **нет ни одного `double`** — custom-lint SP-9 блокирует мерж |
| I10 `legal_source_id NOT NULL` | резолвер отказывается включать в ruleset версию без правового якоря |
| Чистая функция (`01 §3.6`) | `calculate()` без clock/random/IO/БД; все входы — `TaxRuleset` + `TaxFacts` |
| Rounding per-rule (V3 V-7) | никакого глобального режима округления; см. §5 |
| date_basis per-rule (V3 V-6) | одна операция законно резолвится двумя датами по разным налогам |
| «Налоговые параметры не бывают кодом» (P9, Фаза 0.4) | ставки/пороги/даты — только строки таблиц из seed/пакета |
| RV-1 I-10 свежесть накопителей | сборщик фактов сверяет `source_watermark`; устаревший → отказ расчёта |

---

## 1. Пины библиотек (Dart)

Проверено RAG (perplexity-web → pub.dev) 2026-07-11:

| Пакет | Пин | Зачем | Источник |
|:--|:--|:--|:--|
| `drift` | `^2.34.1` | схема/запросы, единственный владелец схемы (ADR-020/D31) | https://pub.dev/packages/drift |
| `drift_postgres` | `^1.3.1` | PG-диалект golden/property lane (план требовал stable 1.3.x — совпало) | https://pub.dev/packages/drift_postgres |
| `postgres` | `^3.5.12` | транспорт под drift_postgres | https://pub.dev/packages/postgres |
| `sqlite3` | `3.x` (лок 00 §6: «sqlite3 v3»; RAG-пин SP-10 §6: 3.3.4, 2026-07-01, pub.dev) | нативный SQLite под drift | https://pub.dev/packages/sqlite3 |
| `decimal` | `^3.2.4` | промежуточные вычисления (итог — Money int minor) | https://pub.dev/packages/decimal |
| `crypto` | `^3.0.7` | sha256 для `facts_hash` / trace-hash | https://pub.dev/packages/crypto |
| `kiri_check` | `^1.3.0` | property-based testing (обновлялся ~5 мес назад — жив) | https://pub.dev/packages/kiri_check |
| `glados` | **не брать** | dormant ~23 мес — та же судьба, что `cel` (V2 №15) | https://pub.dev/packages/glados |
| `ulid` | `^2.0.1` (либо `uuid ^4.5.3` v7) | ULID PK (ADR-023) — **брать то, что уже выбрал IT-0/IT-2**, не вводить второй генератор | https://pub.dev/packages/ulid |

Правило: точные версии фиксирует Stack Lockfile Фазы 0; brief задаёт нижние границы. Новых зависимостей сверх таблицы не вводить без reuse-gate.

---

## 2. Структура модуля

```text
packages/axioma_tax/
├── lib/axioma_tax.dart              # публичный экспорт: Resolver, calculate, типы
├── lib/src/schema/                  # Drift-таблицы tax_* / ref_* (T1)
│   ├── tax_tables.drift.dart
│   └── ref_tables.drift.dart
├── lib/src/model/                   # TaxRuleset, TaxFacts, TaxResult, enums
├── lib/src/resolver/                # T2: TaxRuleResolver + specificity + cache
├── lib/src/engine/                  # T3: calculate() + appliers шкал + formula steps
│   ├── calculate.dart
│   ├── schedule_marginal.dart
│   ├── schedule_switch.dart
│   ├── schedule_split_base.dart
│   └── formula_steps.dart
├── lib/src/rounding/                # T5: RoundingContract
├── lib/src/trace/                   # T4: EvaluationTrace, canonical json, facts_hash
├── lib/src/state/                   # T6: PayerStateProjector (rebuild/incremental)
├── lib/src/golden/                  # T7: GoldenCase-модель + раннер (формат §4.1 golden/)
├── seed/dev/                        # T8: JSONL dev-seed «иллюстративно»
│   ├── rules.jsonl · params.jsonl · jurisdictions.jsonl · schedules.jsonl
│   └── golden/*.cases.jsonl
├── test/property/                   # PT-1..PT-17
├── test/golden/                     # GT-раннер по seed/dev/golden
├── test/parity/                     # диалект-паритет SQLite↔PG
└── tool/bench/resolver_bench.dart   # NFR p99
```

Зависимости модуля: `axioma_data` (TemporalRepository, ULID, Money/Decimal-конвенции), `axioma_core`. **Ни одной зависимости на finance/fiscal.**

---

## 3. T1 — схема (что именно кодогенить в Drift)

Полный перечень полей — `01 §3.3/§8` (не дублирую; таблицы: `tax_tax`, `tax_regime`, `tax_rule`†, `tax_rate_schedule`, `tax_bracket`, `tax_deadline_rule`†, `tax_obligation`, `tax_payer_state`, `tax_calculation`, `tax_calc_step`, `ref_jurisdiction`†, `ref_activity_set`†+items, `ref_index_coefficient`†, `ref_legal_source`, `ref_production_calendar`†, `ref_working_week`†). Требования сверх «перепечатать таблицу»:

1. **Темпоральные конвенции (`01 §3.2`)**: `valid_from DATE NOT NULL`, `valid_to DATE NULL` — интервал `[from, to)`, NULL = открыт; `recorded_at` (knowledge time), `superseded_by_id`. UPDATE/DELETE запрещены (кроме `valid_to`/`superseded_by_id` внутри `supersede()`); linting уже стоит с SP-9.
2. **Типы дат**: `DATE` хранить как ISO-строку `YYYY-MM-DD` либо int-days — сравнение строго лексикографическое/целочисленное, **никаких `DateTime` с временем/зоной для valid time**. `recorded_at` — UTC microseconds since epoch (int64) в обоих диалектах: PG `timestamptz` усечь до микросекунд при чтении — иначе бит-паритет ломается на наносекундах.
3. **Деньги/ставки**: `*_minor BIGINT`, `*_nano BIGINT` (6% = `60_000_000`). Drift-типы int, mapper в value-object `Money`/`RateNano` из `axioma_data`.
4. **Индексы (`01 §8`, низ):** `(rule_key, jurisdiction_id, valid_from)`, `(jurisdiction_id, tax_code, valid_from)`, `tax_calc_step.rule_version_id`, частичный «текущий срез» `WHERE superseded_by_id IS NULL`; disposable-проекция `tax_rule_current` — обычная таблица + rebuild (P5).
5. `applicability`/`formula`/`rounding` — JSON-колонки с типизированными Dart-моделями и **строгой валидацией при десериализации** (неизвестное поле = ошибка, зеркалит I11).
6. Драфтовых статусов у версий правил **нет** (I10) — не добавлять колонку `status` в `tax_rule`.

---

## 4. T2 — `TaxRuleResolver`

### 4.1 Контракт

```dart
abstract interface class TaxRuleResolver {
  /// Собирает снимок правил для calculate(). IO живёт здесь, НЕ в движке.
  /// knowledgeAt == null → «текущее знание» (superseded_by_id IS NULL).
  Future<TaxRuleset> buildRuleset({
    required OrgTaxContext org,        // СНО, юрисдикции присутствия, статусы
    required TaxDates dates,           // {docDate, shipmentDate?, paymentDate?} + производные плательщика
    required Set<String> taxCodes,     // какие налоги считаем
    DateTime? knowledgeAt,             // replay §3.9
  });
}
```

### 4.2 Алгоритм резолюции (канон `01 §3.4`, шаги 1–4)

```text
resolve(family, dates, jurisdictionPath, facts, knowledgeAt):
  # ШАГ 0 — дата per-basis: у каждого правила date_basis ∈ {accrual, cash, payment_due, registration}
  #   taxDate(rule) = dates[rule.date_basis]  — резолв valid-интервала делается ЭТОЙ датой.
  #   Реализация: кандидаты выбираются широким окном по всем basis-датам, интервал-фильтр — per rule.

  # ШАГ 1 — кандидаты (SQL, покрыт индексами):
  candidates = SELECT * FROM tax_rule
    WHERE (rule_key IN family  OR (tax_code, rule_kind) = селектор)
      AND valid_from <= :maxBasisDate AND (valid_to IS NULL OR valid_to > :minBasisDate)
      AND visible_asof_knowledge(:knowledgeAt)
  # visible_asof_knowledge:
  #   knowledgeAt == null → superseded_by_id IS NULL
  #   иначе → recorded_at <= K AND (superseded_by_id IS NULL
  #            OR (SELECT recorded_at FROM tax_rule s WHERE s.id = superseded_by_id) > K)

  # ШАГ 2 — юрисдикция: от самой специфичной зоны вверх по materialized path
  #   ru/73/73701000 → ["ru/73/73701000", "ru/73", "ru"] + спецзоны субъекта (kind=special_zone) отдельным списком.
  keep candidates whose jurisdiction.path ∈ ladder

  # ШАГ 3 — applicability: конъюнкция typed-полей против facts (отсутствие поля = любое):
  #   payer_kind, regime, activity_in_set (матч по code_prefix!), status_required/absent,
  #   share_of_income (gte_pct по activity_set), first_registered (within_periods),
  #   registered_in (jurisdiction+min_years), threshold (metric против tax_payer_state),
  #   object_kind. predicate — если не null → ContentError (v1 не поддерживает).

  # ШАГ 4 — победитель per rule_key:
  score(r) = depth(r.jurisdiction) * 1000 + count(non-null полей applicability)
  winner   = argmax score;  tie → max priority
  if всё ещё tie:
    if кандидаты побайтно эквивалентны (canonical JSON payload) → взять любой (id-tie допустим ТОЛЬКО тут)
    else → ResolutionTieError (surface, не молчаливый выбор)  # включая кросс-пакетный случай — resolve-time детект ОБЯЗАТЕЛЕН
```

### 4.3 Материализация ruleset

После выбора победителей резолвер **дотягивает и впекает**: `tax_rate_schedule`+`tax_bracket` (у bracket с `lower_param_ref` — резолвит `ref_index_coefficient` на год taxDate и подставляет число; **параметр не найден → RulesetBuildError, не 0**), значения `ref_index_coefficient` для `multiply_param`-шагов формул, `rounding`-контракт, `legal_source_id`. `TaxRuleset` — полностью самодостаточный immutable-снимок + `knowledgeAt`.

### 4.4 Кэш (NFR p99 < 10 мс на строку чека)

Кэш per `(org_id, date)` покрывает шаги 1–2 (кандидаты+юрисдикция) — `01 §9.4`. Шаги 3–4 (applicability по фактам строки) — всегда живьём, внутри бюджета. Инвалидация: событие применения контент-пакета + смена `org_tax_profile`. Кэш — обычная in-memory LRU (напр. 64 записи), без TTL-магии: ключ содержит дату.

---

## 5. T3+T5 — `calculate()`: чистая функция, шкалы, округление

### 5.1 Сигнатура (нормативная, `01 §3.6`)

```dart
TaxResult calculate({required TaxRuleset ruleset, required TaxFacts facts});
// TaxResult: per-налог Money, применённые rule_version_id, EvaluationTrace, warnings.
```

Свойства: детерминизм бит-в-бит; без clock/random/IO/БД; накопители — вход (из facts), не побочный эффект.

### 5.2 Числовая дисциплина

- Вся арифметика — `Decimal` (`package:decimal`); входы Money → `Decimal.fromBigInt(minor)`, ставки → `nano / 1e9` как `Rational`.
- **Ловушка decimal:** деление `Decimal / Decimal` возвращает `Rational`; `.toDecimal()` у непериодического деления кидает — **все деления только через один хелпер**:
  ```dart
  Decimal divScaled(Decimal a, Decimal b, {int scale = 12}) =>
      (a / b).toDecimal(scaleOnInfinitePrecision: scale); // half-even дорезка хвоста делает финальный rounding-шаг
  ```
  Прямые вызовы `.toDecimal()` вне хелпера — запрет (ревью/грep-гейт).
- Итог каждого налога — Money int minor **только после** применения RoundingContract. Промежуточные значения не округлять (кроме scale-гарда 12 знаков в divScaled).

### 5.3 Шкалы (`01 §3.3 tax_rate_schedule`)

Брэкеты приходят отсортированными по `seq`, границы — `lower_minor` (уже материализованные, §4.3), верх брэкета = `lower` следующего, у последнего — ∞.

```text
marginal(base, brackets):            # НДФЛ: ставка к превышению
  tax = Σ по brackets: rate_i * clamp(base - lower_i, 0, upper_i - lower_i) + fixed_i(если base > lower_i)
  # непрерывна и монотонно неубывающая по base — property PT-4

switch(base, brackets):              # НДС УСН: ВСЯ база по ставке ступени
  b = единственный bracket: lower <= base < upper
  tax = rate_b * base + fixed_b      # на границе — скачок ровно один раз (PT-5)

split_base(baseYtd, brackets):       # взносы: до/сверх предельной базы, per-сотрудник
  # вход per party: employee_base_ytd ДО операции + сумма операции
  ниже cap: rate_1 * min(cap - ytd, amount); сверх: rate_2 * max(0, ytd + amount - cap)

после шкалы: min_minor / max_minor брэкета (кап/минимум: «турналог ≥ X/сутки» — значение из контента)
```

### 5.4 Formula-шаги (слой 2, `01 §3.5`)

Линейная последовательность типизированного enum: `percent_of_base | fixed_per_unit | bracket_apply | subtract_deduction | min_cap | max_cap | multiply_param | compound_on_previous`. Интерпретатор — простой fold по шагам с аккумулятором `{base, current}`; каждый шаг пишет trace-строку. Неизвестный шаг в JSON = `ContentError` на десериализации (не в рантайме расчёта). Никакого dart_eval/hetu/Lua — запрещено конструкцией (`01 §3.5`, ADR-010).

### 5.5 RoundingContract (T5)

```dart
final class RoundingContract {
  final RoundingUnit unit;    // major | minor   (для РФ: major=рубль ст.52 НК, minor=копейки СФ — но это КОНТЕНТ)
  final RoundingMode mode;    // half_up | half_even
  final RoundingScope scope;  // per_document | per_line | per_payer_period
}
```

- `per_line`: округлить каждую строку, документ = Σ строк. `per_document`: считать на Decimal по строкам, округлить итог. `per_payer_period`: накопительное — `round(cum_after) - round(cum_before)` (нужен вход «сумма периода до операции» в facts; так реализуется идемпотентность PT-8).
- Округление — **свойство правила** (`tax_rule.rounding`), никакой глобали и никаких дефолтов в Dart: отсутствие контракта в правиле = `ContentError`.

### 5.6 Дата-семантика внутри calculate

`calculate()` дат не резолвит — правила в ruleset уже отобраны per `date_basis` (§4.2 шаг 0). Движок лишь фиксирует в trace, какая дата использована (`note`).

---

## 6. T4 — trace и снапшот

- `tax_calculation`: `engine_version` = semver `axioma_tax` (из константы пакета, инжектится снаружи в persist-слое — сама функция pure), `ruleset_knowledge_at`, `facts_hash`, `facts_snapshot JSON` (RV-1 I-2 — сами канонизированные входы, включая значения накопителей + их watermark), `status ∈ {applied, superseded_by_recalc}`.
- `tax_calc_step`: `seq`, `tax_code`, `rule_version_id`, `step_kind`, `base_minor`, `rate_nano`, `result_minor`, `bracket_id?`, `note` (сработавшая ветка applicability), `legal_source_id` (денормализован — отчёт «почему»).
- **Canonical JSON** (для `facts_hash` и trace-hash): ключи отсортированы byte-wise, без пробелов, UTF-8, деньги/ставки — int (не float!), даты — ISO-строки, null-поля опущены. Одна функция `canonicalJsonBytes(Object)` в `lib/src/trace/`, sha256 через `package:crypto`. Это фундамент диалект-паритета — float в снапшоте мгновенно ломает бит-в-бит.
- Документ самодостаточен: удаление/замещение версии правила не меняет ни копейки истории (оракул PT-13).

## 6.1 Ретро-механика (только движковая часть, `01 §3.9`)

- Поиск затронутых документов — детерминированный запрос: `tax_calc_step.rule_version_id` замещён новой версией с пересекающимся valid-интервалом (индекс `tax_calc_step.rule_version_id` обязателен).
- Replay: `buildRuleset(knowledgeAt = исходный ruleset_knowledge_at)` + facts из `facts_snapshot` (не реконструкция проекций!) → бит-в-бит исходный результат (PT-3).
- Diff-прогон: replay vs `knowledgeAt=now`, разница = сумма корректировки. Корректировочные документы/workflow — вне эпика.

---

## 7. T6 — накопители `tax_payer_state`

- Материализованная **пересобираемая** проекция (P5): `metric_key` (`income_ytd.usn`, `income_ytd.combined_psn_usn`, `employee_count`, `employee_base_ytd`, `vat_special_rate_quarters`), `period_year`, `as_of`, `value_*`, `source_watermark` (позиция журнала), `rebuilt_at`.
- Два пути с одним оракулом: `rebuild(журнал с нуля) == инкрементальное состояние` (PT-12), в т.ч. после сторно.
- Инкремент — от событий постинга (подписка на event-bus `axioma_events`); идемпотентность по позиции журнала: событие с позицией ≤ watermark игнорируется.
- **Freshness-гейт (RV-1 I-10):** сборщик фактов перед `calculate()` сверяет `source_watermark ≥ позиция последнего влияющего постинга`; иначе — `StaleAccumulatorError` + запуск re-агрегации. Тихий расчёт по устаревшему накопителю на кассе — худший из возможных багов, поэтому это ошибка, не warning.

---

## 8. T7 — golden-lane + property-тесты

### 8.1 Формат golden-кейса (совместим с `.atcp` `golden/*.cases.jsonl`, `01 §4.1`)

```json
{"case_id": "usn-income-basic-01",
 "description": "УСН доходы, базовая ставка, per_document/major/half_up",
 "legal_ref": {"kind": "illustrative", "note": "dev-seed, значения НЕ канон"},
 "ruleset": {"tax_codes": ["usn"], "tax_date": "2026-03-15", "jurisdiction": "ru/73"},
 "facts": {"payer_kind": "entrepreneur", "regime": "usn_income",
           "dates": {"doc": "2026-03-15", "payment": "2026-03-15"},
           "lines": [{"amount_minor": 1234567}],
           "state": {"income_ytd.usn": {"value_minor": 500000000, "watermark": 42}}},
 "expected": {"total_tax_minor": 74074,
              "per_tax": [{"tax_code": "usn", "amount_minor": 74074,
                           "rule_keys": ["usn.income.rate.base"]}],
              "trace_hash": "sha256:..."}}
```

Раннер: загрузить dev-seed → `buildRuleset` → `calculate` → сравнить `total_tax_minor`, `per_tax` и `trace_hash` **побайтно**. `expected.trace_hash` генерится один раз командой `--bless` и коммитится; расхождение = красный CI без «допустимой дельты».

### 8.2 Матрица golden-lane (CI, блокирующий гейт)

| Lane | Что | Оракул |
|:--|:--|:--|
| golden-sqlite | seed → SQLite (in-memory, `drift`+`sqlite3`) → все кейсы | expected бит-в-бит |
| golden-pg | тот же seed → PG (service-контейнер, `drift_postgres`) | expected бит-в-бит |
| parity | результаты обеих lane | хэши результатов попарно идентичны (не «оба зелёные», а **равны**) |

Стартовый набор кейсов (все значения — dev-seed «иллюстративно», T8): НДС 20/22% + ступени УСН 5/7% (switch), НДФЛ 5 ступеней (**marginal — обязательно с базой, пересекающей ≥3 границы**), взносы 30/15,1 + МСП 15% (split_base + threshold 1,5 МРОТ через `multiply_param`), УСН 6/15 + минимальный 1% (`min_cap`) + региональная ставка (override юрисдикции), ПСН = ПВД × физпоказатель × дефлятор (formula-цепочка), каникулы (applicability: first_registered + activity_in_set + share_of_income), НПД (freeze_until).

### 8.3 Property-тесты (kiri_check; таблица `01 §9.2` — обязательный CI-lane, все 17)

Генераторы (общие): `genMoneyMinor` (0..10^13, + граничные 0/1/значения на границах брэкетов), `genBrackets` (сортированные непересекающиеся, 1..6 ступеней), `genDates` (вокруг 31.12/01.01 и `valid_from`-границ с плотностью выше), `genRuleVersions` (цепочки supersede с ретро-`valid_from`).

| # | Тест | Оракул (что именно assert'ится) |
|:--|:--|:--|
| PT-1 Детерминизм | `calculate()` дважды на тех же (ruleset, facts) | результат и trace-hash идентичны |
| PT-2 Диалект-паритет | ruleset собран из SQLite vs PG на одинаковом seed | `TaxResult` бит-в-бит до копейки, trace-hash равны |
| PT-3 Replay | persist расчёта → replay as-of его `knowledge_at` c facts из снапшота | == сохранённый результат |
| PT-4 Непрерывность marginal | f(base) на границах брэкетов | `|f(b)-f(b-1)| ≤ rate_max/1e9 + ε`; f неубывающая |
| PT-5 Switch-скачок | скан base через границу | результат меняется ровно один раз; ставка до/после = brackets |
| PT-6 Границы дат | правило с `valid_to = D` | расчёт на D−1 → старая версия, на D → новая (`[from,to)`); спец-кейс 31.12→01.01 |
| PT-7 Дата-семантика | shipment=2025-12-31, payment=2026-01-05 | НДС по правилам 2025, УСН по правилам 2026 — в одном расчёте |
| PT-8 Округление | Σ(per-line) vs per-document | расходятся ≤ n копеек (n = кол-во строк), соответствуют decl. scope; `per_payer_period` накопительно; round идемпотентен |
| PT-9 Резолвер-детерминизм | перестановка порядка вставки правил | победитель тот же; ровно один победитель |
| PT-10 Наследование зон | федеральное + субъектное + муниципальное с одним rule_key | муниципальное бьёт оба; удаление (supersede) муниципального возвращает субъектное |
| PT-11 Non-overlap | последовательность supersede, вкл. конкурентные | пересечений интервалов активных версий нет никогда |
| PT-12 Накопители | rebuild(журнал) vs инкремент, вкл. сторно | состояния равны |
| PT-13 Ретро-нейтральность | ретро-версия правила | ни один сохранённый `tax_calculation` не изменился; diff-прогон находит ровно затронутые документы (не больше, не меньше) |
| PT-14 Мультивалютный баланс (RV-1 I-1) | смежный с finance — здесь только чтение `base_amount_minor` в facts | Σд=Σк по base; по transaction-валютам не применяется |
| PT-15 Сторно на version-грануле (RV-1 I-9) | reversal | копирует `account_version_id`/`tax_calculation_id`; вклад пары в проекцию = 0 |
| PT-16 Ничья специфичности (RV-1 I-6) | два неэквивалентных правила, равный score+priority, один `(rule_key, jurisdiction)` | `ResolutionTieError`, не молчаливый выбор по id; **включая кросс-пакетный сценарий** (правила из двух независимых применений) |
| PT-17 Свежесть накопителей (RV-1 I-10) | watermark < позиции последнего влияющего постинга | `calculate()`-пайплайн отклоняет до re-агрегации |

PT-14/PT-15 требуют минимального журнального стенда — если `Ledger` (finance) ещё не готов, оформить против `axioma_data`-фикстур и пометить в handoff как «догнать в IT-5».

### 8.4 NFR-бенч (tool/bench, в CI как smoke с мягким порогом ×2, строгий замер — вручную)

- p99 `resolve()` < 10 мс на строку чека при тёплом кэше; корпус: ~5k версий правил, 3 уровня юрисдикций.
- as-of запрос на истории 5+ лет: p99 < 100 мс (проверяет индексы §3 п.4 + `tax_rule_current`).

---

## 9. T8 — dev-seed

- JSONL в формате записей `.atcp` (`{rule_key, op, supersedes, payload, valid_from, valid_to, legal_source, jurisdiction}` — `01 §4.1`), загрузка **через `TemporalRepository.supersede()`** — тем самым seed-загрузчик = черновой прототип apply-пути `axioma_regcontent` (но подпись/TUF — вне эпика).
- Каждый файл — шапка-комментарий `# ILLUSTRATIVE DEV SEED — не является налоговым контентом`; `legal_source` указывают на фиктивный `kind: illustrative`. Реальные ставки/пороги в репо не коммитить даже «для удобства» — канонический источник значений только контент-пакеты (`01 §12`, футер).
- Seed обязан содержать: ≥1 ретро-цепочку supersede (для PT-3/PT-13), ≥1 региональный override (PT-10), ≥1 правило с `lower_param_ref` (материализация параметров), все три вида шкал, ≥1 formula-цепочку, производственный календарь на 1 год + `ref_working_week` (для `tax_deadline_rule`/`tax_obligation` smoke).

---

## 10. Известные ловушки (где предыдущие реализации ломаются)

1. **`double` где угодно** — включая JSON-десериализацию (`jsonDecode` даёт `double` для `1.5`!). В payload'ах контента дробей быть не должно вообще; при десериализации любое `is double` = `ContentError`.
2. **Rational без scale** — `(a/b).toDecimal()` кидает на 1/3. Только `divScaled` (§5.2).
3. **`[from, to)`-эксклюзивность** — «правило действует по 31.12» = `valid_to = 2026-01-01`, не `2025-12-31`. Классическая ошибка контента и тестов; PT-6 ловит.
4. **Таймзоны** — `DateTime.parse("2026-01-01")` в Dart даёт **локальное** время; для valid time сравнивать даты как строки/int-days, для `recorded_at` — только `DateTime.utc`/микросекунды UTC. Любой `DateTime.now()` в engine/resolver — бан (clock инжектится в repository-слое).
5. **PG vs SQLite точность времени** — PG timestamptz = микросекунды, Dart тоже, но драйверы могут отдавать разное; канонизировать в int64 микросекунд UTC на границе чтения, иначе parity-lane флапает.
6. **Switch-ретро «с начала периода»** (потеря ПСН) ≠ «с месяца, следующего за» — оба выражаются данными (разные версии/threshold-правила), движок не должен содержать зашитой семантики «со следующего месяца». Если она понадобилась в Dart — это ошибка модели контента, стоп и эскалация.
7. **Ничья специфичности через два пакета** — per-pack валидатор её не видит; резолвер обязан детектить в рантайме (PT-16). Соблазн «взять по max(recorded_at)» — запрещён.
8. **Накопитель до/после операции** — split_base и threshold сравнивают base **до** текущей операции + сумму операции; включение текущей операции в ytd до расчёта = двойной счёт (частый баг). В facts фиксировать `value_before` явно.
9. **Округление per_payer_period** — нельзя реализовать как «округлить дельту»; только `round(cum_after) − round(cum_before)`, иначе накопленная ошибка до рубля за период.
10. **Кэш резолвера и ретро-пакет** — применение пакета с прошлым `valid_from` обязано инвалидировать кэш всех дат, не только сегодняшней (ключ кэша содержит дату → сброс всего org-сегмента).
11. **`activity_in_set` по префиксу** — матч только в пределах одной `scheme`; голый `startsWith` запрещён. Единая формула (уточнение префикс-семантики Δ01-3: «префикс» = по границе сегмента): `matches(prefix, code) ⇔ scheme совпадает И (code == prefix ИЛИ (code.startsWith(prefix) И символ code на позиции len(prefix) — НЕ цифра))` — т.е. посимвольный префикс с запретом разрыва цифрового сегмента: сразу за префиксом в коде может стоять только `.` или конец строки, если последний символ префикса — цифра. Эталоны (входят в PT/golden-набор): `62.` → `62.01` ✅ (префикс кончается точкой); `10.1` → `10.1` и `10.1` → `10.1.2` ✅ (полное совпадение / граница на точке); `10.1` → `10.11` ❌ (цифровой сегмент продолжился: сегмент `1` ≠ `11`); `10.13` → `10.130` ❌ (то же); `10.1` → `10.2` ❌ (не префикс). Если контент рассчитывал на иную семантику Δ01-3 — эскалация, не самовольная правка.
12. **`freeze_until`** — это атрибут-гарантия для валидатора контента (нельзя ухудшать до даты), НЕ ветка расчёта. В движке он не участвует; проверка — в валидаторе seed/пакета.
13. **facts_snapshot ≠ ссылка** — replay читает снапшот, не реконструирует disposable-проекции (RV-1 I-2). Если replay пошёл в `tax_payer_state` — это баг.
14. **ULID в одной транзакции** — немонотонная генерация в одном мс ломает воспроизводимость сортировок trace; использовать monotonic-фабрику, seq в `tax_calc_step` — единственный порядок, не полагаться на сортировку по id.
15. **`p99 < 10 мс`** — не пытаться достигать за счёт кэширования шага 3 (applicability зависит от фактов строки — кэш даст неверный налог); только шаги 1–2 (`01 §9.4`).

---

## 11. Definition of Done (чек-лист приёмки)

- [ ] Все таблицы T1 в Drift, миграции применяются на SQLite и PG (ADR-020: два владельца схемы запрещены).
- [ ] PT-1..PT-17 зелёные в CI на обоих диалектах; parity-lane сравнивает **хэши**, не статусы.
- [ ] Golden-lane: полный стартовый набор §8.2, бит-в-бит SQLite↔PG, `--bless`-механика работает.
- [ ] `grep -rn "double" packages/axioma_tax/lib` → 0 совпадений в числовых путях; custom-lint SP-9 включён для модуля.
- [ ] Ни одной налоговой константы (ставка/порог/дата вступления) в Dart-коде — только seed/контент; ревью-проверка отдельным пунктом.
- [ ] `ResolutionTieError`, `StaleAccumulatorError`, `ContentError`, `RulesetBuildError` — типизированы и покрыты тестами.
- [ ] Бенч: p99 resolve < 10 мс (тёплый кэш), as-of 5 лет < 100 мс — числа зафиксированы в отчёте IT-4.
- [ ] Публичный API (`TaxRuleResolver`, `calculate`, `TaxRuleset/TaxFacts/TaxResult`, golden-runner) задокументирован dartdoc — это контракт для P8 AiResto и `VatCalculator`.
- [ ] Handoff: отклонения от `01 §3` (если были) — списком с обоснованием; PT-14/15, если сделаны на фикстурах, — помечены «догнать в IT-5».

## 12. Открытые хвосты для исполнителя (не блокеры)

- Точная минорная `sqlite3` — при пине сверить с pub.dev (нижняя граница 3.x по локу 00 §6; ориентир 3.3.4 — см. §1 / SP-10 §6).
- Выбор `ulid` vs `uuid v7` — унаследовать решение IT-0/IT-2, не решать здесь.
- `tax_obligation`/`tax_deadline_rule` в скоупе ADR-019(а) нужны для «календаря обязанностей» — реализовать генератор обязанностей минимально (formula «25-е число месяца, следующего за кварталом» + `shift_policy: next_workday` через `ref_production_calendar`+`ref_working_week`), полный UX — вне эпика.
