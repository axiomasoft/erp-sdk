---
type: implementation-brief
plan: erp
slice: M2.3
module: axioma_fiscal
risk: high
model_routing: "impl opus/high · review opus/xhigh (handoff AIRESTO 2026-07-08)"
inputs:
  - "00_MASTER_PLAN_V3.md §8 Этап 2 / §9 IT-8 / D25 / D48 / D76 / D79"
  - "02_Codebase_Architecture.md §2.3–2.4 (структура пакета), §3.1/§4.2 (deps), Δ02-4/Δ02-5"
  - "07_Internationalization.md §6 (ADR-062 fiscal adapter per-страна)"
  - "01_Data_Model_and_Tax_Engine.md §3.6–3.7 (calculate/резолвер/trace), §9"
  - "05-Projects/03-Packages/AxiomaErpSdk/plans/erp/legacy/axioma-plan-v2.md §6.7 (fiscal as serial resource), H6"
  - "erp-sdk docs/03_Dev/modules/axioma_fiscal.md (v1-спека — частично superseded, см. §1)"
created: 2026-07-11
status: ready-for-impl
---

# M2.3 — `axioma_fiscal`: фискализация 54-ФЗ (ФФД 1.2, АТОЛ FFI, CI-эмулятор)

> **Кому:** модель-исполнитель IT-8. Инварианты плана erp НЕ пересматривать — этот brief их
> операционализирует. При конфликте brief ↔ план — план главнее, конфликт фиксировать в handoff.
> ⚠️ Критпуть экосистемы (v1 §7: `fiscal` FFI-spike — блокер Этапа 3).

---

## 0. Резюме среза

Модуль №«fiscal» слоя hardware: единый интерфейс фискального регистратора (ККТ, 54-ФЗ) поверх
вендорских драйверов через `dart:ffi`. Двухслойная граница (D48/ADR-062, Δ02-4):

```
axioma_fiscal/
├── core/                ← jurisdiction-agnostic: нормализованный чек (case-поля),
│                           FSM очереди fiscal-job, uncertain-result recovery (контракт H6),
│                           диспетчеризация драйверов, append-only журнал, audit
└── adapters/
    └── ru_ffd/          ← РФ (единственный адаптер MVP): модели ФФД 1.2, АТОЛ FFI-драйвер
                            (libfptr10) + CI-эмулятор, ОФД-мониторинг,
                            tax_bridge (regime_code/ставка чека → TaxRuleResolver)
```

Правки v3 против v1-спеки модуля (`modules/axioma_fiscal.md`) — **обязательны к применению**:

| v1 (superseded) | v3 (норматив) | Источник |
|:---|:---|:---|
| `enum TaxSystem`, `enum VatRate` в чеке | **Enum'ов НЕ существует.** СНО/ставка каждой строки — через `TaxRuleResolver` (`axioma_tax`); lint `axioma_no_tax_literals` блокирует мерж | D25, V-10, 02 §5 |
| deps: `[core, events]` | deps: **`tax, core`** (events — транзитивно через core; шина — грань core) | 02 §4.2 таблица |
| РФ-монолит (ФФД/АТОЛ в корне модуля) | весь РФ-скоуп внутри `adapters/ru_ffd/`; generic-контракты не знают слова «СНО» — `TaxFacts.regime_code` | D48, Δ02-4/Δ02-5 |
| «ошибка регистрации → диалог оператору» (эскиз) | полный H6-цикл: persisted intent → idempotency key → single-writer → timeout ⇒ `uncertain` → reconciliation, blind retry запрещён | v2 §6.7, H6 |

**Скоуп-границы (жёсткие):**
- fiscalization ≠ e-invoicing: ЭДО/УПД/СФ — отдельный слой, сюда не тащить (D48).
- Нефискальная печать (пречеки, KOT) — `axioma_receipt`, не здесь.
- Приём платежей/эквайринг — `Payment_Queue_Contract` (отдельный документ-блокер Этапа 3); fiscal
  потребляет уже свершившийся факт оплаты.
- Контент реальных ставок — Этап X; в тестах только dev-seed «иллюстративно».
- Облачный контур — «НЕ трогать» IT-8 (00 §9).

---

## 1. Нормативные инварианты (операционализация)

| ID | Формулировка для этого среза | Enforcement |
|:---|:---|:---|
| **D25/V-10** | Ставка/режим чека приходят ТОЛЬКО из `TaxRuleResolver`; чек AiResto и проводка AiFina считаются одним движком | `tax_bridge` — единственная точка получения ставок; lint `axioma_no_tax_literals` (числовые const `*rate*/*vat*/*threshold*`, enum `VatRate/TaxSystem` по имени = ошибка) |
| **H6** | Blind retry после неясного результата запрещён; каждый fiscal-attempt имеет persisted intent + idempotency key + reconciliation | FSM §4 + property-тест «двойной submit одного intent → ровно один ФД» |
| **I2 (01 §9.1)** | Журнал фискальных команд/ответов append-only | таблица `fiscal_journal` без UPDATE/DELETE; custom-lint темпоральных UPDATE |
| **D29/D31** | ULID PK; схему владеет Drift (SchemaModule) | `FiscalSchemaModule` в `infrastructure/` |
| **D76/INV-OBS-1** | Каждая fiscal-op несёт `correlation_id` из command-bus envelope; операция без него отклоняется | параметр обязателен в `FiscalService.register()`; пишется в `fiscal_job`, `fiscal_journal`, telemetry-span |
| **D79** | SLI: fiscal-op success-rate + uncertain-rate | счётчики через `ObservabilitySink` (12_…), не свой логгер |
| **D34** | Драйвер версионируется lane `hardwareDriverVersion` в `versions.yaml` | bump при смене ДТО; contract-suite — гейт lane |
| **02 §2.3** | Трёхслойка пакета: `domain/` (чистые модели, без Drift/IO), `application/`, `infrastructure/` (Drift, FFI); единственный публичный баррел | структура §2 ниже |
| **02 §3.3** | Публичная поверхность: `FiscalService` + контракт драйвера; FFI и ФФД-кодеки — src-private | баррел `axioma_fiscal.dart` экспортирует только их |
| **02 §3.4** | Драйвер-контракт, реализуемый вовне, — `abstract class` c `extends`-эволюцией (не `interface`) | сигнатуры §3 |

---

## 2. Структура пакета

```
packages/axioma_fiscal/
├── lib/
│   ├── axioma_fiscal.dart                  # баррел: FiscalService, FiscalDriver, модели чека/результата
│   └── src/
│       ├── domain/
│       │   ├── receipt.dart                # NormalizedReceipt + case-поля (см. §3.1)
│       │   ├── outcome.dart                # sealed FiscalOutcome
│       │   ├── job.dart                    # FiscalJob + FSM-статусы
│       │   └── shift.dart                  # ShiftState, отчёты
│       ├── application/
│       │   ├── fiscal_service.dart         # оркестратор: register/openShift/closeShift/xReport/status
│       │   ├── job_queue.dart              # FSM, single-writer, диспетчеризация
│       │   ├── reconciler.dart             # H6: разбор uncertain
│       │   └── di/providers.dart
│       ├── infrastructure/
│       │   ├── schema.dart                 # FiscalSchemaModule (Drift): fiscal_job, fiscal_journal
│       │   └── repositories.dart
│       └── adapters/
│           └── ru_ffd/
│               ├── ffd/                    # модели/кодеки ФФД 1.2 (теги — типами)
│               ├── tax_bridge/             # regime_code/ставка → TaxRuleResolver
│               ├── ofd/                    # мониторинг непереданных документов
│               └── drivers/
│                   ├── atol/               # libfptr10 FFI (isolate)
│                   └── emulator/           # CI-эмулятор протокола
└── test/
    ├── unit/  ├── property/  ├── integration/  ├── golden/  └── contract/
```

---

## 3. Контракты (Dart)

### 3.1 Нормализованный чек (core, jurisdiction-agnostic)

```dart
/// Никаких «СНО», «НДС», «ФФД» в этом слое. Money = int minor units (ADR-008).
final class NormalizedReceipt {
  final ReceiptKind kind;            // income / incomeReturn / correction / correctionReturn
  final String orgId;                // ULID core_organization
  final String? regimeCode;          // generic-код налогового режима (Δ02-5); null ⇒ дефолт org_tax_profile as-of
  final List<ChargeItem> items;
  final List<PayItem> payments;
  final Customer? customer;          // email/phone для электронного чека
  final CorrectionInfo? correction;  // только для kind=correction*
}

final class ChargeItem {
  final String title;
  final Money unitPrice;             // за единицу, tax-inclusive
  final Decimal qty;
  final String measureUnit;          // канонический код меры («piece», «kg», …) — адаптер маппит в теговое значение
  final String? taxRuleHint;         // опц. подсказка резолверу (категория товара)
  final String? markingCode;         // сырой код маркировки (если товар маркируемый)
  final Map<String, Object?> caseFields; // расширяемые case-поля (subject/method расчёта и т.п.)
}

final class PayItem {
  final PayKind kind;                // cash / electronic / prepaid / credit / other
  final Money amount;
}
```

`caseFields` — карта с реестром ключей в `core/` (константы), НЕ enum: страновой адаптер читает
нужные ему ключи (`payment.subject`, `payment.method`, `agent.*`), незнакомые игнорирует.
Причина: признаки предмета/способа расчёта — РФ-семантика (теги 1212/1214), но структурно
аналогичные поля есть в других юрисдикциях; enum в generic-слое зафиксировал бы РФ-модель.

### 3.2 Результат — sealed, `uncertain` первоклассен

```dart
sealed class FiscalOutcome {}
final class FiscalConfirmed extends FiscalOutcome {
  final String fiscalDocNumber;      // ФД
  final String fiscalSign;           // ФП
  final DateTime deviceTime;
  final Map<String, Object?> raw;    // сырой ответ драйвера — в журнал
}
final class FiscalRejected extends FiscalOutcome {
  final String driverErrorCode;      // код драйвера как строка (не enum — коды вендорские)
  final String message;
  final bool retriable;              // классификация адаптером: занят порт/бумага ≠ логическая ошибка
}
final class FiscalUncertain extends FiscalOutcome {
  final UncertainReason reason;      // timeout / connectionLostAfterSubmit / processCrash
}
```

### 3.3 Драйвер-контракт (реализуют адаптеры и эмулятор)

```dart
/// abstract class + extends (02 §3.4). Один экземпляр = одно физическое устройство.
/// Контракт НЕ гарантирует идемпотентность — её обеспечивает слой очереди (§4).
abstract class FiscalDriver {
  Future<void> connect(DriverConfig config);
  Future<void> disconnect();
  Future<DeviceStatus> status();            // смена открыта? ФН: unsent docs, days offline, memory %
  Future<FiscalOutcome> openShift(OperatorInfo op);
  Future<FiscalOutcome> registerReceipt(DriverReceipt receipt); // уже страно-специфичный вид
  Future<FiscalOutcome> closeShift(OperatorInfo op);            // Z-отчёт
  Future<ReportData> xReport();
  /// Ключ H6-reconciliation: последний зарегистрированный ФН документ.
  Future<LastDocumentInfo> queryLastDocument();
}
```

### 3.4 Публичный сервис

```dart
abstract class FiscalService {
  /// Единственная точка регистрации. correlationId обязателен (D76) — без него ArgumentError.
  /// Возвращает jobId немедленно; исход — через watch(jobId) / события.
  Future<String> register(NormalizedReceipt receipt, {
    required String correlationId,
    required String idempotencyKey,   // детерминированный: ULID исходного заказа/операции + kind
  });
  Stream<FiscalJobState> watch(String jobId);
  Future<void> openShift(OperatorInfo op, {required String correlationId});
  Future<void> closeShift(OperatorInfo op, {required String correlationId});
  Future<DeviceStatus> deviceStatus();
}
```

Триггер регистрации в проде — подписка на `PaymentProcessedEvent` (шина через core);
продуктовый код фискализацию напрямую не зовёт (v1 §B — в силе).

---

## 4. Схема данных и FSM очереди

### 4.1 Таблицы (`FiscalSchemaModule`, Drift, ULID PK)

**`fiscal_job`** — outbox фискальных намерений:
`id ULID PK` · `org_id` · `correlation_id NOT NULL` · `idempotency_key NOT NULL UNIQUE(org_id, device_id, idempotency_key)` ·
`device_id` · `kind` · `receipt_snapshot JSON` (канонизированный NormalizedReceipt) ·
`tax_calculation_id FK NULL` (линк на trace `axioma_tax` — §5) · `status` · `attempt_count` ·
`fiscal_doc_number NULL` · `fiscal_sign NULL` · `error_code NULL` · `created_at` · `updated_at`.

**`fiscal_journal`** — append-only лог команд/ответов (I2): `id ULID PK` · `job_id FK` ·
`seq` · `direction` (`command`/`response`) · `payload JSON` (санитизированный: без ФИО покупателя
в телеметрию — но в durable-журнале полный) · `recorded_at`. UPDATE/DELETE запрещены.

### 4.2 FSM `fiscal_job.status`

```
created ──> intent_persisted ──> dispatched ──┬──> confirmed            (терминал)
                                              ├──> rejected_final       (терминал)
                                              ├──> rejected_retriable ──> intent_persisted (attempt++)
                                              └──> uncertain ──> reconciling ──┬──> confirmed
                                                                               ├──> not_registered ──> intent_persisted
                                                                               └──> manual_recovery_required (терминал-alert)
```

Правила:
1. **Single-writer:** одна очередь на устройство; воркер — единственный, кто говорит с драйвером.
   Все обращения к `FiscalDriver` сериализованы per-device mutex (v2 §6.7: «serial resource»).
2. **Intent persisted ДО обращения к железу:** переход `created → intent_persisted` = коммит строки
   `fiscal_job` + записи journal(`command`). Только потом dispatch.
3. `rejected_retriable → intent_persisted` — с экспоненциальным backoff, cap `attempt_count`
   (конфиг, дефолт 5) → далее `manual_recovery_required`.
4. **Никакого auto-retry из `uncertain`** — только через `reconciling` (H6, §4.3).
5. Любой недопустимый переход = exception + журнал; property-тест на матрицу переходов обязателен.

### 4.3 Reconciliation (H6) — псевдокод

```
reconcile(job):
  assert job.status == uncertain
  last = driver.queryLastDocument()          # ФН помнит последний ФД
  ourMark = job.receipt_snapshot markers:    # сумма итога, kind, число позиций, время dispatch ±окно
  if last совпадает с ourMark (total_minor == и kind == и last.time ∈ [dispatched_at, now]):
      job -> confirmed(last.fdNumber, last.fiscalSign)   # чек прошёл, ответ потерялся
  elif last заведомо старее job.dispatched_at:
      job -> not_registered                              # чек не прошёл — можно переотправить
  else:
      job -> manual_recovery_required                    # неоднозначно (напр. параллельная касса) —
                                                         # диалог оператору + предложение чека коррекции
  journal.append(response, last.raw)
```

Сопоставление по сумме+типу+временнóму окну, НЕ по «последний = наш»: между dispatch и
reconcile теоретически мог пройти чужой документ — тогда только manual. Порог окна — конфиг.

### 4.4 Boot-recovery

При старте сервиса: все job в `dispatched` → перевести в `uncertain` и прогнать `reconcile()`
(процесс мог упасть между отправкой и ответом — power loss mid-registration). Job в
`intent_persisted` → повторный dispatch (железо ещё не трогали — безопасно, но idempotency_key
защищает и от ложного срабатывания).

---

## 5. `tax_bridge`: ставка и режим чека из `axioma_tax` (D25/V-10)

Псевдокод обогащения чека перед сборкой DriverReceipt (внутри `adapters/ru_ffd/tax_bridge/`):

```
enrich(receipt: NormalizedReceipt, at: DateTime) -> List<FiscalPart>:
  regime = receipt.regimeCode ?? orgTaxProfile.asOf(at).regime_code   # СНО as-of даты чека
  for item in receipt.items:
      facts  = TaxFacts(amounts: item.total, dates: {doc_date: at}, regime_code: regime,
                        hints: item.taxRuleHint, payerProfile: org)
      # свежесть накопителей проверяет сборщик фактов (01 §3.6 п.4, I-10):
      # устаревший watermark = ОТКАЗ расчёта (job -> rejected_retriable), не тихая ставка
      ruleset = TaxRuleResolver.resolve(date: at, jurisdiction: org.jurisdiction,
                                        regime: regime, context: facts)     # p99 < 10 мс/строка
      result  = calculate(ruleset: ruleset, facts: facts)                   # pure, из axioma_tax
      item.vatRateNano = result.ratePerTax['vat']?.rate_nano   # null ⇒ «НДС не облагается»
      item.vatAmountMinor = result.amounts['vat']
      trace links -> fiscal_job.tax_calculation_id
  # один фискальный документ = один режим (тег 1055):
  parts = groupBy(items, item -> item.effectiveRegime)
  if parts.length > 1: разбить платежи пропорционально итогам частей (round half-up, невязка — в последнюю часть)
  return parts   # каждый part станет отдельным ФД
```

Маппинг `rate_nano → вендорская константа ставки` (20% → VAT20, 22% → VAT22, 5%/7% УСН, 10%,
0%, «без НДС») — **данные адаптера** (таблица в `ru_ffd/tax_bridge/`), не enum в контракте;
неизвестная ставка = `rejected_final` с понятным сообщением, не «ближайшая похожая».

---

## 6. Адаптер `ru_ffd`

### 6.1 ФФД 1.2 — обязательные реквизиты (маппинг типами)

Формат: **только ФФД 1.2** (для новых ФН иные не регистрируются с 06.08.2021; 1.3/1.4 для ККТ
не существуют — v1 §10.6 подтверждён). Приказ ФНС № ЕД-7-20/662@ в действующей редакции.

| Тег | Реквизит | Источник в модели |
|:---|:---|:---|
| 1055 | применяемая СНО чека | `regime_code` части чека (§5); карта regime_code→битовая маска СНО — данные адаптера |
| 1212 | признак предмета расчёта | `caseFields['payment.subject']`, дефолт «товар» |
| 1214 | признак способа расчёта | `caseFields['payment.method']`, дефолт «полный расчёт»; аванс/кредит/постоплата — обязаны прокинуться из POS |
| 2108 | мера количества | `measureUnit` → таблица 114 приказа; **обязателен: ОФД/ФНС не принимают чек 1.2 без 2108** (письмо ФНС АБ-4-20/15520@) |
| 1163 (+2106/2115) | код товара / результат проверки КМ | `markingCode`; проверка КМ (разрешительный режим) — через драйвер до регистрации |
| 1173/1174 | тип/основание коррекции | `CorrectionInfo` (самостоятельно / по предписанию: дата, номер) |

### 6.2 АТОЛ libfptr10 через `dart:ffi`

- Драйвер: **ДТО 10, ветка 10.10.x; пин 10.10.9.0** (см. §7). Ветка ≥10.10.8 обязательна —
  поддержка НДС 22% с 01.01.2026 (реформа №228-ФЗ уже в контенте X5; см. §7 источник).
- Биндинги генерятся `ffigen` из заголовков ДТО (`libfptr10.h`); руками сигнатуры не писать.
  Конкретные имена констант (`LIBFPTR_PARAM_*`, коды ошибок) снимать с заголовков установленного
  ДТО — v1 R-1 «Python-пример → снять сигнатуры» остаётся рабочим путём. Точные имена в этом
  brief не фиксируются `[UNVERIFIED — сверить с libfptr10.h из ДТО 10.10.9.0]`.
- **Native process isolation:** все FFI-вызовы — в serial isolate с одним handle
  внутри отдельного host-enrolled worker executable. Dart isolate сам по себе не
  изолирует native segfault от POS-процесса. Private bounded stdin/stdout, без
  network listener; settings не передаются в argv. Exit/deadline permanently
  fences session; команда в полёте → uncertain/reconciliation, без autoretry.
  См. [ADR-107](../../../docs/adr/ADR-107.md). Termination не доказывает отсутствие
  физического эффекта и не разрешает повтор чека.
- Хэндл драйвера — один на устройство, не thread-safe: гарантируется single-writer из §4.
- **Деньги:** libfptr принимает цены/суммы `double` в рублях. Правило: вся арифметика — в
  `Money` (int minor units); конверсия `minor / 100.0` — единственная, в самом низу драйвера,
  без каких-либо дальнейших операций над double. Обратная конверсия ответов — `(x * 100).round()`.
  **Как легально пройти lint-гейт no-double-деньги (ADR-008/D8: double = lint-ошибка):**
  обе конверсии изолировать в один файл `drivers/atol/money_ffi.dart` — и ТОЛЬКО его внести
  в санкционированный carve-out: allowlist правила no-double-деньги в конфиге custom-lint
  (`custom_lint`-конфиг пакета, exclude по пути) либо точечные `// ignore:`-маркеры правила
  (имя правила — как заведено в IT-0) на строках конверсии этого файла, с комментарием-ссылкой
  на §6.2. Расширение carve-out за пределы этого файла = блокер ревью; DoD §10 остаётся
  «lint зелёный», а не «lint выключен».
- Linux: пакет ДТО кладёт `.so` + правила udev для USB-ККТ; путь к библиотеке — `DriverConfig`,
  не хардкод. Инсталлер-обвязка — не этот срез (v2 P2), но конфиг-поверхность заложить.

### 6.3 CI-эмулятор (`drivers/emulator/`)

Headless-эмулятора у АТОЛ нет (v1 §10.7-research) — пишем свой **на уровне контракта
`FiscalDriver`** (не байт-протокола): скриптуемые сценарии.

```dart
final emulator = EmulatedFiscalDriver(script: [
  OnRegister.ok(),                          // счётчик ФД инкрементится, ФП детерминирован от seed
  OnRegister.error(code: 'EBUSY', retriable: true),
  OnRegister.timeoutAfterAccept(),          // ← ключевой: ФД зарегистрирован, ответ не доставлен
  OnRegister.timeoutBeforeAccept(),         // ФД НЕ зарегистрирован
  OnRegister.crash(),                       // isolate умирает
  OnShift.alreadyOpen(), OnShift.expired24h(),
  OnFn.nearCapacity(pct: 93), OnFn.offlineDays(26),
]);
```

Эмулятор ведёт внутренний «ФН»: счётчик документов, последний ФД (для `queryLastDocument`),
смену с таймером 24 ч, счётчик непереданных в ОФД. Это позволяет тестировать reconciliation
без железа. Реальный АТОЛ-драйвер в CI — за тегом `@Tags(['hardware'])`, skip по умолчанию.

### 6.4 Смены и мониторинг ФН/ОФД (v1 §D/§E — в силе, уточнено)

| Состояние | Реакция |
|:---|:---|
| Смена открыта > 23 ч | событие `ShiftExpiringEvent`, баннер кассиру |
| Смена ≥ 24 ч | ККТ откажет в регистрации: новые job → `rejected_final('SHIFT_EXPIRED')` до Z-отчёта; SDK НЕ закрывает смену сам (кассовая дисциплина — решение оператора) |
| ФН > 90 % | `FnNearCapacityEvent` |
| ≥ 25 дней без ОФД | `OfdOfflineCriticalEvent` (легальный лимит автономки — 30 календарных дней) |
| 30 дней без ОФД | ККТ блокируется — касса в режим «только пречеки» с явным предупреждением |

Опрос `status()` — фоновый poll (интервал конфиг, дефолт 60 с), через ту же single-writer
очередь с приоритетом ниже регистраций.

---

## 7. Пины библиотек и внешних артефактов (RAG 2026-07-11, perplexity-web)

| Артефакт | Пин | Факт/URL |
|:---|:---|:---|
| `ffi` (pub.dev) | `^2.2.0` | 2.2.0 — текущий стабильный на главной странице пакета; страница versions в кэше показывала 2.1.4 — **перед стартом перепроверить `dart pub add ffi`**. https://pub.dev/packages/ffi |
| `ffigen` (dev_dependency) | `^20.1.1` | 20.1.1 stable (21.0.0-dev.0 prerelease); кэшированные выдачи показывали 11.0.0/19.1.0 — верить главной странице. https://pub.dev/packages/ffigen |
| `test` | `^1.31.0` | https://pub.dev/packages/test |
| `mocktail` | `^1.0.4` | https://pub.dev/packages/mocktail |
| `meta` | `^1.17.0` | https://pub.dev/packages/meta |
| Drift | **не пиннить здесь** | версию владеет ядро (D31, схема — только через SchemaModule `axioma_data`) |
| АТОЛ ДТО 10 (libfptr10) | **10.10.9.0**, lane `hardwareDriverVersion` | последняя в «Центре загрузок» fs.atol.ru (ПО → ДТО → 10.x); в архиве deb x64/arm + доки. Поддержка НДС 22 % — ветка ≥10.10.8. https://fs.atol.ru/SitePages/Центр%20загрузки.aspx |
| ФФД | 1.2, приказ ФНС № ЕД-7-20/662@ (ред. действ.) | тег 2108 обязателен (письмо ФНС от 12.12.2023 № АБ-4-20/15520@ — чеки 1.2 без 2108 не принимаются); теги 1212/1214 — таблицы 100/101 приложения 2. https://normativ.kontur.ru/document?moduleId=8&documentId=456465 |
| freezed/decimal | версии — как уже запинено в ядре (contracts allowlist 02 §4.2) | не вводить свои |

Новые 3rd-party зависимости сверх таблицы — запрещены без ADR (deps-матрица 02 §4.2:
`axioma_fiscal → tax, core` и только).

---

## 8. Известные ловушки (где ломаются предыдущие реализации)

1. **Двойной чек на blind retry** — главный юридически-денежный риск. Timeout ≠ «не прошло»:
   ККТ могла зарегистрировать ФД, а ответ потеряться. Единственный путь из `uncertain` —
   `queryLastDocument`-reconciliation (§4.3). Автоповтор по таймеру из `uncertain` = баг P0.
2. **Retry без persisted intent**: если intent пишется после вызова драйвера, крэш процесса
   оставляет «чек без следа» — reconcile не с чем сравнивать. Порядок из §4.2 п.2 строгий.
3. **Идемпотентность на уровне драйвера не существует** — libfptr её не даёт; UNIQUE-ключ
   `(org, device, idempotency_key)` в `fiscal_job` — единственная защита от двойного submit
   одной оплаты (двойной `PaymentProcessedEvent` при sync-replay — реальный сценарий M2.1).
4. **double-деньги**: любые операции над `double`-суммами кроме финальной конверсии §6.2 —
   ошибка (ловит базовый lint `double`-деньги из IT-0). Классика: `0.1 + 0.2` в итоге чека.
5. **Ставка из enum/константы**: реформа НДС-2026 (22 %, УСН-порог 60→20 млн) уже показала,
   почему enum `VatRate` мёртв. Ставка на дату чека ≠ ставка «сейчас»: НДС по отгрузке
   31.12.2025 → 20 %, тот же товар 01.01.2026 → 22 % — обязана решать `date_basis`-механика
   резолвера, не код кассы (01 §3.6 п.2).
6. **Чек с позициями разных СНО** — один ФД не может нести две СНО (тег 1055): сплит §5.
   Ловушка внутри ловушки: пропорциональное деление платежей даёт копеечную невязку —
   детерминированное правило (невязка в последнюю часть) + property-тест «Σ частей == итог».
7. **Тег 2108 забыт** → ОФД принимает, ФНС отбраковывает чек постфактум, нужен чек коррекции.
   Мера количества обязательна на каждой позиции; отсутствие маппинга `measureUnit` =
   `rejected_final`, не молчаливый «шт.».
8. **Смена > 24 ч**: регистрация упадёт на железе с невнятным кодом. Проверять `status()`
   ДО dispatch и давать осмысленный отказ (§6.4).
9. **Крэш isolate ≠ ошибка регистрации**: команда в полёте при падении isolate — `uncertain`,
   не `rejected`. Маппинг «isolate умер → rejected_retriable» приводит к п.1.
10. **ОФД-очередь не наша**: чеки в ОФД доставляет сам ФН (легально до 30 дней автономки).
    НЕ строить свою очередь доставки в ОФД — только мониторинг `unsentDocuments/daysOffline`.
    Своя очередь = вторая правда и рассинхрон с ФН.
11. **Маркировка**: для маркируемых товаров ФФД 1.2 требует проверку КМ до регистрации
    (теги 1163/2106/2115). В MVP AiResto скоуп узкий, но поле `markingCode` и проход через
    драйверную проверку заложить сразу — дата поэкземплярного списания ЧЗ (01.03.2026) в
    handoff AIRESTO помечена как низкоавторитетная → пересверить в P9.3, здесь только каркас.
12. **Z-отчёт и выручка**: `closeShift` эмитит `ShiftClosedEvent` → `axioma_sync` → AiFina.
    Не постить проводки из fiscal напрямую (fiscal НЕ зависит от finance — 02 §4.2); чек и
    проводка сойдутся, потому что оба считаны одним движком (D25), а не потому что fiscal
    что-то записал в леджер.
13. **`org_tax_profile` as-of**: режим чека берётся на дату чека, не «текущий» (§5) — смена
    СНО с нового года иначе даёт неверный тег 1055 в переходную ночь.

---

## 9. Тест-оракулы (обязаны существовать; CI-гейты)

### 9.1 Unit (`test/unit/`)
- FSM: полная матрица переходов — каждый недопустимый переход бросает; терминальные статусы
  не покидаются.
- tax_bridge: маппинг `rate_nano → константа ставки` по таблице данных; неизвестная ставка →
  `rejected_final`; regime as-of даты (кейс «смена СНО 01.01»).
- Сплит по regime_code: 2 СНО → 2 части; Σ итогов частей == итог чека (включая невязку копейки).
- Money-конверсия: `minor→double→minor` round-trip для граничных сумм (0,01 ₽; 99 999 999,99 ₽).
- Маппинг `measureUnit → 2108`: полный словарь + отказ на неизвестной единице.

### 9.2 Property (`test/property/`)
- **Идемпотентность (H6):** ∀ receipt: два `register()` с одним `idempotency_key` → ровно один
  `fiscal_job`, ровно один confirmed ФД на эмуляторе.
- **Ровно-один-ФД при uncertain:** ∀ сценарий эмулятора из {ok, timeoutAfterAccept,
  timeoutBeforeAccept, crash} × повторные reconcile → счётчик ФД эмулятора == числу логически
  успешных регистраций (никогда 2 на один intent).
- **Append-only журнал:** ∀ последовательность операций: `fiscal_journal` монотонен по seq,
  UPDATE/DELETE отсутствуют (проверка на уровне репозитория + lint).
- **Сплит-инвариант:** ∀ чек с произвольным распределением режимов: Σ платежей частей == Σ
  платежей чека; каждая часть несёт ровно один режим.

### 9.3 Contract (`test/contract/`) — граница драйвера
Единый suite `FiscalDriverContractTests`, параметризованный реализацией (эмулятор — всегда;
реальный АТОЛ — `@Tags(['hardware'])`, skip в CI):
- connect/status/openShift/register/close/xReport happy-path;
- `queryLastDocument` после регистрации возвращает совпадающие итог/тип;
- повторный `openShift` при открытой смене → детерминированная ошибка;
- регистрация при смене ≥24 ч → отказ.
Suite экспортируется и в `axioma_dev_runtime` (02 §2: «эмулятор fiscal-ответов» — часть
dev-runtime; contract-suite гоняет и разработчик плагина, и RegHub Stage A).

### 9.4 Replay (`test/…`, v2 §12 «Replay tests»)
- Прогон записанного `fiscal_journal` по FSM с нуля → тот же терминальный статус job'ов и те же
  ФД-номера. Журнал — источник истины для support.

### 9.5 Golden-векторы (`test/golden/`, лейн из 02 §2.3 — «golden-lane (tax, fiscal)»)
Формат: вход `NormalizedReceipt` (JSON) + dev-seed ruleset → эталон = каноничный JSON
`DriverReceipt` (полный набор тегов ФФД per-позиция) + последовательность команд драйверу.
Бит-в-бит, SQLite↔PG matrix (числа из tax-движка обязаны совпадать — D25/01 §9.3). Минимум векторов:

| # | Вектор | Что фиксирует |
|:---|:---|:---|
| G1 | обычный товар, полный расчёт, электронно | базовый маппинг 1055/1212/1214/2108 |
| G2 | НДС 20 % чек от 31.12.2025 vs 22 % от 01.01.2026, тот же товар | date_basis резолвера в чеке (ловушка 5) |
| G3 | УСН «доходы», НДС 5 % (порог) | пост-2025 УСН-НДС через резолвер |
| G4 | позиции двух СНО | сплит: 2 ФД + распределение платежей + невязка |
| G5 | аванс (1214=предоплата), затем зачёт | способ расчёта из caseFields |
| G6 | возврат прихода | kind=incomeReturn, симметрия тегов |
| G7 | чек коррекции (самостоятельно, с основанием) | 1173/1174 |
| G8 | маркированный товар | 1163 + запрос проверки КМ до регистрации |
| G9 | «НДС не облагается» (НПД/патент-режим dev-seed) | rate=null → «без НДС», не 0 % |
| G10 | весовой товар (kg, дробное qty) | 2108≠шт., Decimal qty |

Изменение эталона — только сознательным коммитом с объяснением (golden-дисциплина 01 §9.3).

### 9.6 Recovery-сценарии (integration, на эмуляторе)
- kill процесса между `intent_persisted` и dispatch → boot-recovery повторяет dispatch, один ФД;
- kill между dispatch и ответом → `uncertain` → reconcile → confirmed без второго ФД;
- `timeoutBeforeAccept` → reconcile → `not_registered` → авторепост → один ФД;
- «чужой документ» после нашего dispatch (эмулятор вставляет посторонний ФД) → `manual_recovery_required`, НЕ ложный confirm.

### 9.7 Наблюдаемость
- каждый job/journal-row несёт `correlation_id`; `register()` без него — ArgumentError (тест);
- счётчики `fiscal_op_success`, `fiscal_op_uncertain` инкрементятся через `ObservabilitySink`
  (fake в тестах); uncertain-rate считаем по терминалам, не по промежуточным (D79).

---

## 10. Definition of Done среза

- [ ] Пакет по структуре §2; баррел экспортирует только `FiscalService`, драйвер-контракт, модели (02 §3.3).
- [ ] deps ⊆ {tax, core} — `tools/dep_graph_check` зелёный.
- [ ] Lint-набор: `axioma_no_tax_literals` (нет enum TaxSystem/VatRate, нет числовых ставок), no-double-деньги (единственный carve-out — файл конверсии `drivers/atol/money_ffi.dart` по механизму §6.2), no-raw-SQL — зелёные.
- [ ] FSM+reconciliation H6 реализованы; все тесты §9.1–9.7 существуют и зелёные; golden G1–G10 бит-в-бит на SQLite и PG.
- [ ] CI-эмулятор — отдельная задача внутри среза (v1 R-1), закрыта: contract-suite гоняется в CI без железа.
- [ ] ffigen-биндинги libfptr10 генерятся скриптом (`tool/generate_bindings.sh`), пин ДТО 10.10.9.0 записан в `versions.yaml` lane `hardwareDriverVersion`.
- [ ] Реальный smoke на АТОЛ-железе — ручной прогон, чек-лист в handoff (не CI-гейт).
- [ ] `fiscal_job.tax_calculation_id` линкуется на trace `axioma_tax`: «фискальный чек берёт СНО/ставку из axioma_tax» — DoD IT-8 (00 §9).
- [ ] Статус-борд 00 §8 (M2.3) обновлён; конфликты brief↔план — в handoff.
- [ ] Контракт-документ H6 (если IT-7 ещё не дал файл `Fiscal recovery spec`) — написать/дополнить из §4 этого brief, положить рядом с контрактами v2 §15.

## Открытые вопросы (в handoff, не блокеры старта)

1. Глубина фискального адаптера (07 §11.4 — ОТКРЫТ): допустимо временно широкий интерфейс `FiscalDriver`; сужение — после второго адаптера.
2. Точные имена `LIBFPTR_*`-констант и минимальный поднабор команд — снять со заголовков ДТО 10.10.9.0 при FFI-spike `[UNVERIFIED до спайка]`.
3. Штрих-М/ПИРИТ драйверы (v1 упоминал) — вне MVP-скоупа M2.3; только контракт должен их не исключать.
4. Дата поэкземплярного списания ЧЗ 01.03.2026 — низкоавторитетный источник (handoff AIRESTO), пересверить в P9.3.
