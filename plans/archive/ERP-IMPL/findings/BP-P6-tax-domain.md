---
type: blueprint
plan: ERP-IMPL
verified: 2026-07-12
canon:
  - "02_Codebase_Architecture.md §2.4.6 (раскладка axioma_tax)"
  - "01_Data_Model_and_Tax_Engine.md §3.3 (tax_rule, tax_rate_schedule/tax_bracket, ref_jurisdiction, tax_payer_state)"
  - "01_Data_Model_and_Tax_Engine.md §3.4 (Applicability + резолюция), §3.5 (три слоя формул), §3.6 (чистая функция), §3.7 (trace), §9.2 (property-тесты), §9.4 (NFR p99<10мс)"
consumers: [P6.1, P6.2, P6.3, P6.4, P2.11]
---

# Blueprint: домен `axioma_tax` (Dart, монорепо `axioma_erp_sdk`)

Транскрипция замороженного канона в код-уровень. Ничего не пересматривается: расхождение кода с этим файлом = расхождение с каноном. Money = int minor units (ADR-008), промежуточные вычисления — `Decimal`; `Money`/`Decimal`/`Date` (date-only value type)/`Ulid` импортируются из `axioma_utils`.

**Жёсткие запреты (линт + ревью):** ни один налоговый параметр как enum/const в Dart (P1/D25); `legal_source_id` NOT NULL (I10); `applicability.predicate` в v1 НЕ реализуется (P9, R2 §4.3); внутри `domain/` — ни БД, ни clock, ни IO.

## 0. Дерево пакета (канон 02 §2.4.6, до файла)

```text
packages/axioma_tax/
├── lib/
│   ├── axioma_tax.dart                     # экспорт: calculate, TaxRuleResolver, TaxFacts/TaxResult/
│   │                                       #   EvaluationTrace, TaxSchemaModule
│   └── src/
│       ├── domain/                         # ЧИСТЫЙ слой: без БД/clock/IO
│       │   ├── model/
│       │   │   ├── tax_rule.dart           # TaxRule, RuleKind, DateBasis
│       │   │   ├── rate_schedule.dart      # sealed RateSchedule + Bracket
│       │   │   ├── applicability.dart      # typed-селектор §3.4
│       │   │   ├── formula.dart            # sealed FormulaStep — слой 2 §3.5
│       │   │   ├── jurisdiction.dart       # Jurisdiction (path, kind, depth)
│       │   │   ├── activity_set.dart       # ActivitySet + матч по code_prefix
│       │   │   └── ruleset.dart            # TaxRuleset — снимок для calculate
│       │   ├── calculate.dart              # calculate({ruleset, facts}) → TaxResult
│       │   ├── facts.dart                  # TaxFacts, FactDates, AccumulatorFact
│       │   ├── trace.dart                  # EvaluationTrace, TraceStep, trace-hash
│       │   ├── rounding.dart               # Rounding Contract per-rule (T5)
│       │   └── schedule_eval.dart          # evalSchedule + инварианты шкал
│       ├── application/
│       │   ├── tax_rule_resolver.dart      # TaxRuleResolver → TaxRuleset
│       │   ├── ruleset_cache.dart          # кэш per (org, date), инвалидация пакетом
│       │   ├── obligation_generator.dart   # календарь + перенос (вне этого blueprint)
│       │   ├── payer_state.dart            # накопители: инкремент + идемпотентный rebuild (T6)
│       │   └── explain_tax_tool.dart       # MCP-tool 'explain_tax' (Tier 0)
│       ├── infrastructure/
│       │   ├── schema/tax_schema.dart      # SchemaModule tax_* — поля строго по канону 01 §3.3/§3.7
│       │   ├── schema/ref_tax_schema.dart  # ref_jurisdiction, ref_activity_set(+item),
│       │   │                               #   ref_index_coefficient, ref_legal_source, ref_production_calendar
│       │   └── repositories/               # поверх TemporalRepository из axioma_data
│       └── dev_seed/                       # T8: мини-контент УСН/НДС/НДФЛ, пометка
│                                           #   «не является налоговым контентом»; боевое — только .atcp
└── test/
    ├── property/                           # ВЕСЬ набор §9.2 — карта в §9 этого файла
    │   └── support/gen.dart                # seeded-генераторы (детерминированный Random(seed))
    └── golden/                             # бит-в-бит SQLite↔PG — блокирующий CI-гейт
```

## 1. Шкалы: `sealed RateSchedule` + `Bracket` (`domain/model/rate_schedule.dart`)

```dart
/// tax_rate_schedule + tax_bracket (канон 01 §3.3). rate_nano: ставка × 1e9 (6% = 60_000_000).
sealed class RateSchedule {
  final String id;              // ULID версии шкалы
  final String baseRef;         // накопитель-база: 'income_ytd' | 'employee_base_ytd' | 'income_ytd_combined_psn_usn'
  final List<Bracket> brackets; // отсортированы по seq; интервалы [from, to)
  const RateSchedule({required this.id, required this.baseRef, required this.brackets});
}

/// НДФЛ-семантика: ставка к превышению.
/// КОНТРАКТ (инвариант, property schedule_continuity_test):
///   1) brackets[i].toMinor == brackets[i+1].fromMinor — непрерывность, без дыр и пересечений;
///   2) последний bracket: toMinor == null (открыт вверх);
///   3) f(base) непрерывна на границах и монотонно неубывающая по базе.
final class MarginalSchedule extends RateSchedule {
  const MarginalSchedule({required super.id, required super.baseRef, required super.brackets});
}

/// НДС-УСН-семантика: ВСЯ база по ставке ступени, в которую попала.
/// КОНТРАКТ (property schedule_switch_test):
///   на каждой границе результат меняется скачком РОВНО один раз;
///   ставка до/после границы соответствует соседним brackets.
final class SwitchSchedule extends RateSchedule {
  const SwitchSchedule({required super.id, required super.baseRef, required super.brackets});
}

/// Взносы: до/сверх предельной базы per-сотрудник. Математика == marginal,
/// но base — накопитель КОНКРЕТНОГО сотрудника (facts.accumulators per party_id);
/// агрегация по сотрудникам — шаг calculate, не шкалы.
final class SplitBaseSchedule extends RateSchedule {
  const SplitBaseSchedule({required super.id, required super.baseRef, required super.brackets});
}

final class Bracket {
  final String id;              // tax_bracket.id — уходит в TraceStep.bracketId
  final int seq;
  final int? fromMinor;         // null ⇒ граница из параметра (lowerParamRef)
  final int? toMinor;           // null ⇒ +∞ (только последний bracket)
  final String? lowerParamRef;  // 'social.base_cap' → ref_index_coefficient; резолвер
                                //   МАТЕРИАЛИЗУЕТ fromMinor при сборке TaxRuleset (as-of year)
  final int rateNano;
  final int? fixedMinor;        // фиксированная часть
  final int? minMinor;          // кап/минимум per-bracket (турналог ≥100 ₽/сутки)
  final int? maxMinor;
  const Bracket({...});
}
```

`domain/schedule_eval.dart` — единственная точка вычисления шкал:

```dart
Decimal evalSchedule(RateSchedule s, Decimal base) => switch (s) {
      MarginalSchedule() => _evalMarginal(s, base),
      SwitchSchedule()   => _evalSwitch(s, base),
      SplitBaseSchedule()=> _evalMarginal(s, base), // та же математика; per-employee base — забота calculate
    };

Decimal _evalMarginal(RateSchedule s, Decimal base) {
  var total = Decimal.zero;
  for (final b in s.brackets) {
    final lo = Decimal.fromMinor(b.fromMinor!);          // материализовано резолвером
    if (base <= lo) break;
    final hi = b.toMinor == null ? base : Decimal.min(base, Decimal.fromMinor(b.toMinor!));
    var part = (hi - lo) * Decimal.fromNano(b.rateNano) + Decimal.fromMinor(b.fixedMinor ?? 0);
    total += _clamp(part, b.minMinor, b.maxMinor);
  }
  return total;
}

Decimal _evalSwitch(RateSchedule s, Decimal base) {
  final b = s.brackets.lastWhere((b) => base >= Decimal.fromMinor(b.fromMinor!)); // [from, to)
  return _clamp(base * Decimal.fromNano(b.rateNano) + Decimal.fromMinor(b.fixedMinor ?? 0),
      b.minMinor, b.maxMinor);
}

/// validateSchedule(s) — контракт-валидатор инвариантов выше; вызывается импорт-валидатором
/// .atcp (axioma_regcontent/validate) и в debug-assert конструктора TaxRuleset.
void validateSchedule(RateSchedule s);
```

## 2. `TaxRule` + `Applicability` + `Formula` (`domain/model/`)

```dart
enum RuleKind { rate, threshold, exemption, minTax, coefficient, deduction, baseRule, deadline }
/// По какой дате резолвится версия правила (V3 V-6):
enum DateBasis { accrual /*отгрузка: НДС, прибыль*/, cash /*оплата: УСН, НПД*/,
                 paymentDue, registration /*каникулы: дата регистрации плательщика*/ }

final class TaxRule {
  final String id;                 // ULID — суррогат ВЕРСИИ (не lineage)
  final String ruleKey;            // стабильный бизнес-ключ: 'usn.income.rate.base', 'vat.rate.standard'
  final String taxCode;            // FK tax_tax
  final String? regimeCode;        // FK NULL tax_regime
  final RuleKind kind;
  final String jurisdictionId;     // хранится один раз на максимально высоком уровне; наследуется вниз
  final Applicability applicability;
  final DateBasis dateBasis;
  final int? valueNano;            // скаляр (ставка 6% = 60_000_000) — простые правила
  final RateSchedule? schedule;    // шкалы
  final Formula? formula;          // составные (слой 2 §3.5)
  final Rounding rounding;         // контракт округления PER-RULE, не глобаль (V3 V-7)
  final int priority;              // tie-break при равной специфичности
  final String legalSourceId;      // NOT NULL — инвариант I10, FK ref_legal_source
  final Date? freezeUntil;
  final String? contentPackageId;  // FK regc_package — как доставлено (нужен инвалидации кэша)
  final Date validFrom;            // valid time, [validFrom, validTo)
  final Date? validTo;
  final DateTime recordedAt;       // knowledge time
  final String? supersededById;
  const TaxRule({...});
}

/// §3.4: каждое поле — конъюнктивный предикат; null/пусто = «любое». Тьюринг-полного кода НЕТ (P9).
final class Applicability {
  final List<String>? payerKind;       // ['entrepreneur']
  final List<String>? regime;          // ['usn_income']
  final String? activityInSet;         // 'holidays.reg73' → ref_activity_set (матч по code_prefix)
  final List<String>? statusRequired;  // ['msp_small','msp_micro']
  final List<String>? statusAbsent;
  final ShareOfIncomeCond? shareOfIncome;   // {activity_set, gte_pct}
  final FirstRegisteredCond? firstRegistered; // {within_periods}
  final RegisteredInCond? registeredIn;     // {jurisdiction, min_years}
  final ThresholdCond? threshold;           // {metric: 'income_ytd.usn', lt_minor / gte_minor}
  final String? objectKind;
  // final String? predicate;  — ЗАРЕЗЕРВИРОВАН (CEL-подобный), v1 НЕ реализуется; включение = ADR (§10.2)

  /// Конъюнкция всех непустых полей против фактов. Threshold читает facts.accumulators.
  ApplicabilityMatch evaluate(TaxFacts facts); // {applies: bool, note: String — сработавшая ветка для trace}

  /// Заполненность селектора — младший разряд specificity score (§6). Полей ≤ 11 ⇒ count < 100.
  int get filledFieldCount;
}

/// §3.5 слой 2: линейная последовательность типизированных шагов; НЕ Тьюринг-полная;
/// расширение enum = минорный релиз SDK. Скрипты (dart_eval/hetu/Lua) ЗАПРЕЩЕНЫ.
sealed class FormulaStep {}
final class PercentOfBase extends FormulaStep { final int rateNano; }
final class FixedPerUnit extends FormulaStep { final int amountMinor; final String unitRef; }
final class BracketApply extends FormulaStep { final String scheduleId; }
final class SubtractDeduction extends FormulaStep { final String deductionRef; }
final class MinCap extends FormulaStep { final String paramRef; }     // минимальный налог УСН 1%
final class MaxCap extends FormulaStep { final String paramRef; }
final class MultiplyParam extends FormulaStep { final String paramRef; } // 'deflator.psn', 'mrot'
final class CompoundOnPrevious extends FormulaStep { final int rateNano; }
typedef Formula = List<FormulaStep>;   // ПСН = ПВД × физпоказатель × коэффициенты
```

## 3. `TaxFacts` (`domain/facts.dart`)

```dart
/// Явный контекст расчёта. ВСЁ, что нужно движку, — здесь; изнутри calculate НЕТ обращений к БД.
final class TaxFacts {
  final String orgId;
  final FactDates dates;                 // {doc, shipment, payment} + производные плательщика (RV-1 N-1)
  final String? regimeCode;              // СНО = РФ-значение (Δ02-5)
  final String payerKind;                // 'legal_entity' | 'entrepreneur' | 'person'
  final Set<String> statuses;            // 'msp_small', 'it_accredited', ...
  final List<String> activityCodes;      // ОКВЭД плательщика (матч по префиксу против ActivitySet)
  final String jurisdictionId;           // самая специфичная зона субъекта (нас. пункт если известен)
  final List<LineFacts> lines;           // строки документа: суммы Money, qty, object_kind
  final Map<String, AccumulatorFact> accumulators; // metric_key → накопитель (ВХОД, не побочный эффект)
  final int requiredWatermark;           // позиция последнего постинга, влияющего на metrics (I-10)
  const TaxFacts({...});
}

final class FactDates {
  final Date docDate; final Date? shipmentDate; final Date? paymentDate;
  final Date? registrationDate;          // party_registration self-party — для DateBasis.registration
  /// Дата для резолюции версии правила по его date_basis; null-фоллбэк на docDate.
  Date byBasis(DateBasis b);
}

final class LineFacts {
  final String lineId; final Money amount; final Decimal? quantity; final String? objectKind;
}

/// tax_payer_state как факт (канон 01 §3.3). Свежесть проверяет и сборщик фактов, и сам calculate.
final class AccumulatorFact {
  final String metricKey;                // 'income_ytd.usn', 'employee_base_ytd', ...
  final String? partyId;                 // базы per-сотрудник (split_base)
  final int valueMinor;                  // или valueNano — по метрике
  final int sourceWatermark;             // позиция журнала, до которой агрегировано
}
```

## 4. `calculate()` — чистая функция (`domain/calculate.dart`)

```dart
/// Детерминированная ЧИСТАЯ функция: без clock/random/IO/БД (§3.6).
/// ∀ (ruleset, facts): бит-в-бит одинаковый результат на SQLite и PG, на любом устройстве.
TaxResult calculate({required TaxRuleset ruleset, required TaxFacts facts}) {
  // Шаг 0 — freshness gate накопителей (RV-1 I-10): устаревший накопитель = ОТКАЗ расчёта
  // с re-агрегацией, не тихий неверный налог на кассе.
  for (final a in facts.accumulators.values) {
    if (a.sourceWatermark < facts.requiredWatermark) {
      throw StaleAccumulatorError(metricKey: a.metricKey,
          have: a.sourceWatermark, need: facts.requiredWatermark);
    }
  }
  final steps = <TraceStep>[]; final perTax = <String, Money>{};
  final warnings = <TaxWarning>[]; var seq = 0;

  for (final rule in ruleset.rules) {          // победители per rule_key; порядок стабилен: ruleKey asc
    // Шаг 1 — применимость (конъюнкция typed-полей против facts)
    final match = rule.applicability.evaluate(facts);
    if (!match.applies) continue;

    // Шаг 2 — база: rounding.scope диктует гранулу (per_line ⇒ цикл по lines; иначе Σ lines / накопитель)
    // Шаг 3 — ставка: schedule → evalSchedule; valueNano → base × rate; formula → линейный прогон шагов
    // Шаг 4 — округление строго через rule.rounding.apply (Decimal → Money)
    // Шаг 5 — trace-шаг c legal_source_id (денормализовано для отчёта «почему»)
    final outcome = _applyRule(rule, facts, ruleset);   // List<(Decimal base, int? rateNano, Money out, String? bracketId)>
    for (final o in outcome) {
      steps.add(TraceStep(seq: seq++, taxCode: rule.taxCode, ruleVersionId: rule.id,
          stepKind: _stepKindOf(rule), baseMinor: o.base.toMinorFloor(), rateNano: o.rateNano,
          resultMinor: o.out, bracketId: o.bracketId, note: match.note,
          legalSourceId: rule.legalSourceId));
      perTax.update(rule.taxCode, (m) => m + o.out, ifAbsent: () => o.out);
    }
  }
  return TaxResult(
    amountsPerTax: perTax,                                    // Money per налог
    appliedRuleVersionIds: steps.map((s) => s.ruleVersionId).toSet(),
    trace: EvaluationTrace(steps: steps, engineVersion: ruleset.engineVersion,
        rulesetKnowledgeAt: ruleset.knowledgeAt, factsHash: canonicalFactsHash(facts)),
    warnings: warnings,
  );
}
```

Нормативные свойства (проверяются property-lane §9): детерминизм; дата-семантика (версия правила уже выбрана резолвером по `date_basis` — НДС по отгрузке 31.12.2025 → 20%, УСН по оплате 05.01.2026 → правила 2026); округление — параметр правила; накопители — вход; ноль обращений к БД.

## 5. `EvaluationTrace` + trace-hash (`domain/trace.dart`)

```dart
final class TraceStep {           // персистится в tax_calc_step (канон §3.7), поля 1:1
  final int seq; final String taxCode;
  final String ruleVersionId;     // FK → tax_rule.id (версия!) — документ самодостаточен
  final String stepKind;
  final int baseMinor; final int? rateNano; final Money resultMinor;
  final String? bracketId; final String? note;   // note — сработавшая ветка applicability
  final String legalSourceId;
}

final class EvaluationTrace {
  final List<TraceStep> steps;
  final String engineVersion;         // semver axioma_tax → tax_calculation.engine_version
  final DateTime rulesetKnowledgeAt;  // as-of knowledge сборки ruleset
  final String factsHash;             // sha256 канонизированных входов → tax_calculation.facts_hash

  /// ДЕТЕРМИНИЗМ (§9.2 «trace-hash»): sha256 канонической сериализации
  /// (JSON: ключи отсортированы, только int/string — НИКАКИХ float, Money как int minor,
  /// DateTime как ISO-8601 UTC с фикс. точностью). Одинаковые (ruleset, facts) ⇒ одинаковый traceHash.
  String get traceHash => sha256Hex(canonicalJson(steps));
}

/// Канонизация facts для facts_hash и facts_snapshot (RV-1 I-2): суммы, даты, статусы,
/// значения накопителей + их watermark. Replay (§3.9 п.3) читает СНАПШОТ, не реконструирует проекции.
String canonicalFactsHash(TaxFacts facts);
Map<String, Object?> factsSnapshot(TaxFacts facts);
```

## 6. `TaxRuleResolver` (`application/tax_rule_resolver.dart`)

```dart
final class TaxRuleResolver {
  TaxRuleResolver({required TaxRuleReadPort port, required RulesetCache cache,
      required String engineVersion});

  /// Каскад SAP access sequence × 1С СрезПоследних (R2 §7.1). Бюджет: p99 < 10 мс на строку чека
  /// (NFR §9.4, item P2.11); кэш покрывает шаги 2–3 (кандидаты + юрисдикция),
  /// applicability-фильтр по фактам строки — внутри бюджета.
  Future<TaxRuleset> resolve({
    required FactDates dates,        // версия КАЖДОГО правила выбирается по ЕГО date_basis
    required String jurisdictionId,  // самая специфичная зона субъекта
    String? regimeCode,
    required ResolveContext context, // payerKind, статусы, ОКВЭД, накопители — для applicability
    DateTime? knowledgeAt,           // null = текущее знание; задан = replay §3.9
  });
}
```

Алгоритм `resolve` — нумерованные шаги (норматив):

1. **Кэш**: ключ `(orgId, date)` (date = `dates.docDate`; при заданном `knowledgeAt` кэш ОБХОДИТСЯ — replay всегда мимо кэша). Hit → перейти к шагу 4 с кэшированным `CandidateSet`.
2. **Кандидаты as-of двух времён**: выборка по `rule_key`-семейству или `(tax_code, rule_kind)`; **valid time** — `valid_from ≤ dates.byBasis(rule.dateBasis) < valid_to` ([from,to) эксклюзивно); **knowledge time** — `knowledgeAt == null` ⇒ `superseded_by_id IS NULL`, иначе `recorded_at ≤ knowledgeAt` и замещение произошло позже `knowledgeAt`.
3. **Каскад юрисдикций по path**: `path` зоны субъекта (`ru/73/73701000`) разворачивается в цепочку префиксов — нас. пункт → МО → субъект → РФ — плюс спецзоны организации; кандидат остаётся, если его `jurisdiction_id` ∈ цепочке. Правило хранится один раз на максимально высоком уровне и наследуется вниз, если ниже не переопределено. Результат шагов 2–3 → `cache.put`.
4. **Фильтр applicability** против фактов `context` (конъюнкция typed-полей; threshold сравнивает накопитель на дату).
5. **Победитель per `rule_key`**: `max(specificityScore)`; tie-break — `priority`:

   ```dart
   /// §3.4: «глубина юрисдикции × заполненность селектора» — глубина доминирует
   /// (мы уже внутри каскада path), заполненность — младший разряд.
   int specificityScore(TaxRule r, JurisdictionIndex jx) =>
       jx.depthOf(r.jurisdictionId) * 100 + r.applicability.filledFieldCount;
   ```

   **Равный score + равный priority**: если кандидаты НЕ побайтно эквивалентны → `TaxResolveTieError(ruleKey, candidateIds, score, priority)` — ошибка резолва наружу, НЕ молчаливый выбор (RV-1 I-6). `id`-tie-break допустим только для полных дублей. Per-pack валидатор ловит ничьи внутри пакета; кросс-пакетные коллизии (федеральный × региональный, применённые независимо) видит ТОЛЬКО этот resolve-time детект — он обязателен.
6. **Сборка `TaxRuleset`**: победители + их schedules/brackets (граничные `lowerParamRef` материализуются в `fromMinor` из `ref_index_coefficient` as-of year) + коэффициенты (`param_ref` формул) + `knowledgeAt` (при null — фиксируется момент сборки: clock живёт ЗДЕСЬ, не в calculate) + `engineVersion` + `rulesetHash`.

```dart
final class TaxRuleset {
  final List<TaxRule> rules;              // победители, отсортированы по ruleKey asc (стабильность trace)
  final Map<String, int> params;          // param_key → value_nano/minor as-of (deflator.usn, mrot, ...)
  final DateTime knowledgeAt; final String engineVersion; final String rulesetHash;
}
```

## 7. `RulesetCache` (`application/ruleset_cache.dart`)

```dart
/// Кэш шагов 2–3 резолюции per (org, date). NFR: p99 резолвера < 10 мс на строку чека (SP-11/P2.11).
final class CacheKey { final String orgId; final Date date; }   // ==/hashCode по значению

abstract interface class RulesetCache {
  CandidateSet? get(CacheKey key);
  void put(CacheKey key, CandidateSet set);
  /// Инвалидация ПАКЕТОМ: вызывается axioma_regcontent/apply после применения .atcp.
  /// v1 — полный сброс (пакеты применяются редко, SQLite — в idle-окно вне смены);
  /// таргетный сброс по пересечению valid-диапазонов затронутых правил — оптимизация, не требование.
  void invalidateByPackage(String contentPackageId);
  void invalidateAll();
}

/// Дефолт: in-memory LRU (емкость ~366 дат × org), потокобезопасность не требуется (isolate-local).
final class LruRulesetCache implements RulesetCache { LruRulesetCache({int capacity = 512}); }
```

## 8. `Rounding` — контракт per-rule, T5 (`domain/rounding.dart`)

```dart
/// Юрисдикционно-нейтральные литералы (PF-1). Для РФ: major = рубль (НК ст. 52),
/// minor = копейки (счета-фактуры). Источник — tax_rule.rounding JSON.
enum RoundingUnit { major, minor }
enum RoundingMode { halfUp, halfEven }
enum RoundingScope { perDocument, perLine, perPayerPeriod }

final class Rounding {
  final RoundingUnit unit; final RoundingMode mode; final RoundingScope scope;
  const Rounding({required this.unit, required this.mode, required this.scope});

  /// Decimal → Money (int minor). ИДЕМПОТЕНТНОСТЬ (property): apply(apply(x).toDecimal()) == apply(x).
  Money apply(Decimal raw);

  /// scope=perPayerPeriod — накопительное округление за период:
  ///   out = apply(rawYtdPrev + raw) − emittedYtdPrev
  /// где rawYtdPrev / emittedYtdPrev — пара накопителей из facts.accumulators (метрики
  /// '<tax>.raw_ytd' / '<tax>.emitted_ytd'). Гарантия: Σ emitted за период == apply(Σ raw).
  Money applyCumulative(Decimal raw, {required Decimal rawYtdPrev, required Money emittedYtdPrev});
}
```

Применение scope в `calculate`: `perLine` — округлить каждую строку, суммировать Money; `perDocument` — суммировать Decimal, округлить раз; `perPayerPeriod` — через `applyCumulative`. Расхождение Σ(per-line) vs per-document ≤ n копеек — property.

Накопители (T6, P6.3, `application/payer_state.dart`):

```dart
abstract interface class PayerStateProjector {
  /// Инкремент от события постинга/сторно; идемпотентен по event id; двигает source_watermark.
  Future<void> applyPosting(PostingEvent e);
  /// Полный rebuild от журнала — идемпотентная операция; rebuild(журнал) == инкрементальное
  /// состояние (property payer_state_rebuild_test), в т.ч. после сторно.
  Future<void> rebuild({required String orgId, required int periodYear});
}
```

## 9. Карта property-тестов §9.2 → `test/property/` (P6.4)

Генераторы — `test/property/support/gen.dart`: чистые seeded-генераторы (`Random(seed)`, seed печатается при падении); поверх `package:test`. Никакой сети/clock в тестах домена.

| Свойство §9.2 | Файл |
|:---|:---|
| Детерминизм (calculate ×2 → идентичный результат + trace-hash) | `determinism_test.dart` |
| Диалект-паритет SQLite↔PG (бит-в-бит до копейки) | `dialect_parity_test.dart` (тег `dialect`; гоняется и в `test/golden/` CI-гейте) |
| Replay (ruleset as-of knowledge_at + facts из снапшота == сохранённый результат) | `replay_test.dart` |
| Непрерывность marginal (непрерывна в границах, монотонно неубывающая) | `schedule_continuity_test.dart` |
| Switch: ровно один скачок на границе, ставки соответствуют brackets | `schedule_switch_test.dart` |
| Границы дат: valid_to=D ⇒ D−1 старая, D новая; 31.12→01.01 (НДС 20→22%) | `date_boundary_test.dart` |
| Дата-семантика: shipment=2025-12-31 / payment=2026-01-05 ⇒ НДС-2025, УСН-2026 | `date_basis_test.dart` |
| Округление: Σ(per-line) vs per-document ≤ n коп.; per_payer_period; идемпотентность | `rounding_test.dart` |
| Резолвер: ровно один победитель; перестановка порядка вставки не меняет результат | `resolver_determinism_test.dart` |
| Резолвер: наследование зон (субъект ⊃ федеральное, МО ⊃ оба; удаление МО возвращает субъектное) | `resolver_inheritance_test.dart` |
| Ничья специфичности (I-6): равный score+priority, неэквивалентные ⇒ TaxResolveTieError; кросс-пакетный кейс | `resolver_tie_test.dart` |
| Non-overlap: supersede-последовательности (вкл. конкурентные) без пересечения интервалов | `non_overlap_test.dart` |
| Накопители: rebuild == инкремент; после сторно тоже | `payer_state_rebuild_test.dart` |
| Ретро-нейтральность: ретро-версия не меняет сохранённые tax_calculation; diff находит ровно затронутые | `retro_neutrality_test.dart` |
| Свежесть накопителей (I-10): watermark < позиции постинга ⇒ StaleAccumulatorError | `accumulator_freshness_test.dart` |
| Мультивалютный баланс (I-1), сторно на version-грануле (I-9) | вне `axioma_tax` — lane `axioma_finance`/`axioma_data` (в §9.2 общей таблицы, но fin_journal-скоуп) |

Скелеты (шаблон для всех файлов):

```dart
// test/property/schedule_continuity_test.dart
import 'package:test/test.dart';
import 'support/gen.dart';

void main() {
  group('§9.2 Непрерывность marginal-шкал', () {
    test('f непрерывна на границах brackets и монотонно неубывающая', () {
      forAll2(genMarginalSchedule(), genBaseNearBracketEdges(), runs: 500, (s, base) {
        final eps = Decimal.parse('0.01');
        expect(evalSchedule(s, base + eps) >= evalSchedule(s, base), isTrue);      // монотонность
        final jump = evalSchedule(s, base + eps) - evalSchedule(s, base - eps);
        expect(jump <= maxRate(s) * eps * Decimal.two, isTrue);                    // нет скачка
      });
    });
  });
}

// test/property/resolver_tie_test.dart
void main() {
  group('§9.2 / RV-1 I-6 Ничья специфичности', () {
    test('равный score+priority, неэквивалентные правила ⇒ ошибка резолва, не выбор по id', () async {
      final (a, b) = genTwinRulesDifferentValue(sameKey: 'usn.income.rate.base',
          sameJurisdiction: 'ru/73', samePriority: 100);
      await port.seed([a, b]);   // эмуляция двух независимых пакетов (кросс-пакетный кейс)
      expect(() => resolver.resolve(dates: d, jurisdictionId: 'ru/73/73701000',
          regimeCode: 'usn_income', context: ctx), throwsA(isA<TaxResolveTieError>()));
    });
    test('полные побайтные дубли ⇒ id-tie-break, БЕЗ ошибки', () async { /* ... */ });
  });
}
```

## 10. Как использовать (привязка к items)

| Item | Что брать из blueprint | Дополнительно из канона |
|:---|:---|:---|
| **P6.1** (T1–T2: сущности + резолвер) | §2 TaxRule/Applicability/Formula; §6 resolver (алгоритм 1–6 — норматив); §7 cache; дерево §0 → `infrastructure/schema/*` | поля таблиц 1:1 из 01 §3.3 (`tax_rule`, `tax_rate_schedule`, `tax_bracket`, `ref_jurisdiction`, `ref_activity_set`, `ref_index_coefficient`, `ref_legal_source`, `tax_payer_state`); §8 канона — полный перечень tax_/ref_ |
| **P6.2** (T3–T4: calculate + шкалы + trace) | §1 RateSchedule/Bracket/schedule_eval + инварианты; §4 calculate (шаги 0–5); §5 trace + trace-hash + factsSnapshot | 01 §3.7 — персист `tax_calculation`/`tax_calc_step`, связывание doc_line/doc_document/fin_journal_line |
| **P6.3** (T5–T6: rounding + накопители) | §8 Rounding (enum'ы, apply, applyCumulative, scope-семантика в calculate) + PayerStateProjector | 01 §3.3 `tax_payer_state` (source_watermark, rebuilt_at) |
| **P6.4** (T7–T8: property/golden + dev-seed) | §9 карта файлов + скелеты; dev_seed из §0 с пометкой «не является налоговым контентом» | 01 §9.3 golden-кейсы (живут в контент-пакете); §9.4 NFR — CI-гейты |
| **P2.11** (SP-11 латентность) | §6 (кэш покрывает шаги 2–3; replay мимо кэша) + §7 LruRulesetCache | 01 §9.4: p99 < 10 мс/строка чека, as-of на истории 5+ лет p99 < 100 мс |

Порядок реализации внутри P6: `model/` → `schedule_eval` → `rounding` → `facts`/`trace` → `calculate` → `resolver`+`cache` → `payer_state` → тесты. Всё в `domain/` компилируется и тестируется без единого импорта из `infrastructure/` — это проверяемый линтом инвариант (02 §3.2, `tools/axioma_lints`).
