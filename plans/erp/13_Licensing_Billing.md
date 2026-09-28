---
title: "Фаза 13 — Licensing & Billing (Axioma ERP)"
project: Axioma (AxiomaErpSdk / AiFina / AiResto / RegHub)
type: design-spec
phase: 13
version: 1
status: reviewed (RV-9 2026-07-08, правки внесены)
created: 2026-07-08
authoring_model: Fable 5
inputs: [00_MASTER_PLAN_V3, 03_Developer_SDK_and_Module_Platform, 04_UI_Shell_and_Interface, 05_Design_System, 10_Regulatory_Cloud, U12_licensing_billing]
tags: [axioma, licensing, billing, entitlements, reghub, acquiring, unit-economics, offline-license, anti-tamper, phase-13]
---

# Фаза 13 — Licensing & Billing

> **Что это.** Финальная фаза дизайн-программы: как экосистема Axioma **лицензируется** (право
> запускать софт), **тарифицируется** (подписки/планы) и **рассчитывается** (выплаты вендорам
> RegHub, приём платежей, entitlement-мост в оболочку). Формализует **ADR-018** (offline-лицензия
> standalone/on-prem) и **ADR-035-финал** (комиссия RegHub), закрывает `[UNVERIFIED]` UV-1/UV-2 и
> открытый вопрос 00 §12.2 (опорный D по комиссии).
>
> **Место в каноне.** Подчиняется `00_MASTER_PLAN_V3.md` (D28 три контура §5, D66/INV-REGC-9
> entitlement-этика, R-9/R-10 content-ops/ответственность, §11.4-B биллинг-модель). Опирается на:
> 03 §6.6 (RegHub-монетизация, `usage_event`/`publisher_settlement`, A4 §5), 04 §2.1
> (`ShellCapabilities.entitlementCaps`, `licenseKind`, стадия S5), 05 §2.3 (стоп-правило Syncfusion),
> 10 §8 (entitlement-контракт X7, `regc_channel_subscription`). Research-грунт —
> `research/U12_licensing_billing.md` (6 запросов Perplexity LIVE 2026-07-08 + adversarial).
>
> **Дисциплина «16 = 16» (как во всех фазах 08–12):** новая функциональность НЕ создаёт модуль №17.
> License-verify = офлайн-сублой `licensing/` в `axioma_core` (+крипто-примитив в `axioma_utils`,
> мост в `axioma_ui`); billing-backend (эквайринг/settlement/payout) = **publisher/cloud-инфра вне
> 16 модулей** (как `axioma_regcloud` D60); content-entitlement клиента — уже `axioma_regcontent`
> (№15). **16 = 16** (D82).

---

## 0. Несущие решения фазы (TL;DR)

1. **Три ортогональные денежные плоскости (D83/ADR-091):** **License** (право запускать бинарь) ≠
   **Content-entitlement** (право получать регуляторные обновления) ≠ **Plan-entitlement** (доступ к
   платным фичам/модулям). Лапс одной **никогда** не блокирует оплаченное в другой. Прямая калька
   1С:ИТС («право пользоваться версией» ≠ «право обновлений»; U12 §4) — рынок к паттерну приучен.
2. **Offline-лицензия = подписанный Ed25519-lease (D82/ADR-018):** JSON-payload, публичный ключ в
   бинаре, приватный НИКОГДА не в клиенте; machine-fingerprint-биндинг с дрейф-толерантностью;
   TTL+grace; **fail-closed по tamper-классам** (RV-9: классы verify-fail → исходы — §2.5);
   zero-network. Pure-Dart реализуемо (`package:cryptography`, Keygen
   Dart-reference — U12 §1). Anti-tamper = **сдвиг экономики, НЕ абсолют** (честно задокументирован
   предел).
3. **Оплаченный софт не блокируется (INV-BILL-2):** лапс подписки/контента → **grace → read-only**
   на обновлениях/платных фичах, но само приложение работает офлайн на последнем состоянии
   (наследует ADR-030 kill-switch grace + INV-REGC-9; RV-9: «офлайн на последнем состоянии» —
   standalone/on-prem, cloud — §3 retention). Никакого «kill» купленного. RV-9: инвариант scoped к
   lapse/expiry-классам; ДОКАЗАННЫЙ tamper (clone/stubbed-crypto) → fail-closed (§2.5). RV-9: для
   транзакционного ядра read-only = операционная остановка → дефолт Standalone Boxed = **PERPETUAL**
   (лапс A невозможен по конструкции), annual — emergency-extension (§2.4).
4. **RegHub = merchant of record, выплаты вендорам агентской схемой (D86/ADR-094):** приём на счёт
   платформы → payout-леджер → перечисление вендору; сплит через **ЮKassa «Сплитование»** (дефолт) /
   **Т-Банк Т-Касса** (опция под оборот). True multi-merchant split — deferred (per-vendor KYC).
   Закрывает **UV-2**.
5. **Комиссия RegHub = 15%, 0% до 1 млн ₽ lifetime/вендор (D87/ADR-035-финал):** опорный D под цифры,
   что несли 03 §6.6/ADR-035 без решения (закрывает вопрос 00 §12.2, RV-4 g). Коридор 15–20%
   обоснован (Shopify/Atlassian/Figma; Odoo 30%/Инфостарт 40% = рыночная дыра).
6. **Content-SKU X7 (D88/ADR-095):** контент включён в SaaS-тарифы (модель 1С:ИТС-Фреш) + отдельный
   SKU для on-prem/standalone; entitlement per `(org, jurisdiction, channel[, region_scope])` (RV-9:
   имя колонки Δ01-10). Цена —
   `[UNVERIFIED]`, ориентир = доля от 1С:ИТС, финал по customer discovery.
7. **Cloud-подписка = рекуррент карт + 54-ФЗ per operation (D85/ADR-093):** CloudPayments (дефолт —
   иностранные карты + рекуррент), ЮKassa/Т-Банк альт; СБП — дешёвый разовый; чек по каждой операции
   через fiscal-адаптер.
8. **Unit-economics baseline (D89/ADR-096, амендмент D43):** тарифная сетка × COGS (OSS UI без
   обязательной Syncfusion-строки, content-ops OPEX R-9, эквайринг **без НДС** — банковская операция, ст. 149 НК
   (RV-9, verified LIVE 2026-07-08; «×1,22» снят), LLM-inference). Частично закрывает **UV-1**
   (бюджетный ориентир + путь квоты).

---

## 1. Три денежные плоскости (D83 / ADR-091)

Центральное решение фазы. Смешение этих плоскостей = баг 1С (где «право пользоваться» и «обновления»
путают клиентов) и этическая ловушка (блокировка оплаченного за неоплату другого).

| Плоскость | Что даёт | Носитель состояния | Гейт | Лапс → |
|:---|:---|:---|:---|:---|
| **A. License** (право запуска) | бинарь запускается в контуре | подписанный lease (standalone/on-prem) / подписка-флаг (cloud) | standalone/on-prem: `ShellCapabilities.licenseKind` (deployCaps, 04 §2.1); cloud: runtime entitlement-проверка (RV-9: `licenseKind` deployCap — standalone-only, 04 §2.3) | grace → **read-only-режим приложения** (не kill; INV-BILL-2) |
| **B. Content-entitlement** (обновления) | приём новых `.atcp`-пакетов | `regc_channel_subscription` (Δ01-10) | `axioma_regcontent` verify+apply-гейт | обновления стоп, **применённое read-only** (INV-REGC-9), staleness-баннер |
| **C. Plan-entitlement** (фичи/модули) | платные фичи, AI-Tier-3, платные модули | `bill_subscription` + `tenant_module_entitlement` FSM (03 §6.6) | `ShellCapabilities.entitlementCaps` (04 §2.1, стадия S5) | фича-регион hide (не disable), модуль → grace+read-only (ADR-030) |

**Инвариант независимости (INV-BILL-1):** три плоскости резолвятся из **раздельных** источников;
`licenseKind` (A) — deployCaps на S2, (B)/(C) — entitlementCaps на S5 (04 §2.1 два приёма). Отсутствие
подписки B не трогает A; истёкшая C не гасит B. **Anti-паттерн 1С** («выпал из ИТС → часть баз без
обновлений, но программа работает» — U12 §4) воспроизводится сознательно как ПРАВИЛЬНОЕ поведение,
не как компромисс.

**RV-9: классификация операций × плоскости (тестируемость INV-BILL-1).** Без неё инвариант непроверяем:

| Операция | Гейт |
|:---|:---|
| запуск приложения | A |
| приём/apply `.atcp`-контента | **только B** (regcontent-гейт НЕ консультирует C) |
| новые проводки / мутации финсостояния | A (право запуска) + C (фичи модуля) |
| переоценка / пересчёт | = «новая проводка» → гейтится как write (A + C) |
| чтение / экспорт / печать | всегда (D33) — не гейтится ни одной плоскостью |

Ключевые клетки куба: **A valid / B paid / C lapsed** → контент применяется, правила обновляются, но
новые проводки платного модуля блокированы grace→read-only; **A lapsed / B,C paid** → приложение
read-only (grace §2.4), контент принимается и применяется; **A,C valid / B lapsed** → работа и проводки
идут, обновления стоп + staleness-баннер. Property-тест INV-BILL-1 ссылается на эту классификацию
(перебор клеток).

**RV-9: cloud-вырождение.** «Раздельные источники» — свойство **standalone/on-prem**. В cloud плоскость
A вырождена в подписку (§2/§3): A и C резолвятся из **одной** `bill_subscription` (A≡C источник) —
связка задокументирована явно; INV-BILL-1 в cloud сводится к независимости B от (A≡C).

---

## 2. Offline-лицензия standalone/on-prem (D82 / ADR-018 формализован)

Плоскость A для контуров без постоянной сети (D28 standalone файловый / local server). Cloud плоскости
A не имеет — там право запуска = активная подписка на стороне сервера (нет lease-файла).

### 2.1 Модель — подписанный lease (U12 §1)

```
license.lic (canonical JSON, подпись отдельным полем):
{
  "license_id": "01J...",         // ULID (ADR-023)
  "customer_id": "01J...",
  "product": "aifina" | "airesto",
  "edition": "standalone" | "on-prem",
  "issued_at": "2026-07-08",
  "expiry": "2027-07-08",          // license TTL 1 год (продукт), grace 30 дней
  "max_offline_days": 365,         // air-gap: доверие подписи без сети
  "machine_fingerprint": "sha256:...",
  "entitlements": { "seats": 1, "modules": [...] },  // мост в плоскость C для boxed
  "issuer": "axioma-license-authority",
  "build_floor": "2026-06-01"      // sanity: expiry < build_date целевого билда → invalid
}
signature: Ed25519(canonical_bytes, vendor_private_key)
```

- **Подпись — Ed25519** (дефолт; U12 §1). Публичный ключ **вкомпилирован в бинарь**; приватный —
  offline HSM/air-gap на стороне license-authority (родство с root-церемонией RegCloud ADR-016, но
  **отдельная** ключевая иерархия — лицензия ≠ контент). RSA-2048 — только легаси-совместимость, за
  интерфейсом `LicenseVerifier` (депрекируется).
- **Опц. шифрование payload** — AES-256-GCM (`alg: aes-256-gcm+ed25519`, Keygen-паттерн), если lease
  несёт чувствительные customer-данные. MVP — только подпись, без шифрования.
- **Canonical serialization** (canonical JSON/CBOR) до подписи — избежать sig-mismatch на парсинге.
- **RV-9: perpetual-издания** (дефолт Standalone Boxed, §7.1): `expiry`/`max_offline_days` = null/∞ —
  освобождены от потолка офлайна, лапс A невозможен по конструкции. Годовая аренда (annual on-prem) —
  `max_offline_days: 365`. Взаимодействие задокументировано здесь, не только в SP-30.

### 2.2 Machine binding + activation ceremony

- **Fingerprint** = composite стабильных hw-id (Linux `/etc/machine-id`, DMI board/BIOS UUID) → SHA-256.
  **Дрейф-толерантность:** вектор идентификаторов, мелкое изменение железа не флипает лицензию (иначе
  support-hell легитимных юзеров — U12 §1). **RV-9: дефолт-политика дрейфа (в доке; SP-30 только
  калибрует порог):** fingerprint = вектор N компонент (`machine-id`, DMI UUID, + серийник диска);
  совпадение **≥K из N** (дефолт 2 из 3) → OK; полная замена вектора → **re-activation challenge**:
  read-only до реактивации, подписанный unlock-код от license-authority файлом/телефоном — НЕ silent
  fail-closed. Air-gap-сценарий «мать сгорела + переустановка ОС»: read-only + офлайн-реактивация
  файлом — бизнес не убит.
- **Activation:** первая активация с подключённой машины (файл-запрос fingerprint → license-authority
  выдаёт подписанный lease → перенос файлом/USB на air-gap-инстанс) — тот же канал, что `.atcp`-импорт
  (D74 standalone = файлом). Дальше **полностью офлайн**: только локальная verify(signature)+
  match(fingerprint)+check(expiry,TTL,grace). **Никаких phone-home.**
- **Deactivate/move-flow** — явная операция администратора для переноса лицензии на новое железо
  (перевыпуск lease под новый fingerprint). Без неё смена железа = поддержка вручную.

### 2.3 Anti-tamper — economics-shift, НЕ абсолют (несущая честность)

Крипта корректна ≠ безопасно: все офлайн-атаки бьют по клиенту (U12 §1 adversarial). **Явно
документируем предел:** от целеустремлённой reverse-team не спасает; цель — сделать casual sharing и
тривиальный крак дороже оплаты.

| Вектор обхода | Митигация (слой) |
|:---|:---|
| binary patching (выпил проверки) | multi-layer verify (старт + перед критч.операциями + периодически); один пропатченный branch не открывает всё |
| stubbed crypto (подмена либы) | integrity self-check критч. code-region по хэшу; исход по классу отказа — §2.5 (RV-9) |
| license replay/clone | fingerprint-биндинг + sanity `expiry < build_floor → invalid` (ловит древние файлы) |
| VM-snapshot clone (RV-9) | фингерпринт внутри образа → клоны идентичны, zero-network исключает детект; отдельный вектор, явный residual «economics-shift, не абсолют» |
| clock rollback | monotonic-timer вместе с OS-time; human-visible expiry-подсказка |
| offline revocation lock-in | max_offline_days в lease (perpetual — null/∞, RV-9 §2.1); для on-prem с сетью — периодический re-check |

RV-9: drift-толерантность (§2.2) и clone-жёсткость **противонаправлены** (мягкий порог дрейфа облегчает
клон, жёсткий — бьёт легитимную смену железа); дефолт-позиция — **в пользу невиновного пользователя**
(толерантность), клон принимаем как residual-экономику.

Реализация: **изолированный `licensing/`-сублой**, обфускация/control-flow-flattening только этого
модуля (не всего приложения). **Стоп-правило:** anti-tamper НЕ блокирует релиз MVP — базовая
подпись+fingerprint+fail-closed достаточны для boxed-старта; hardening-глубина калибруется SP-30.
**RV-9: exit-критерий SP-30 численный** — cost-to-crack ≥ **10× цены лицензии** (казуальный шеринг
дороже покупки), не качественная фраза.

### 2.4 Grace + read-only (INV-BILL-2)

Истечение lease (за пределами grace) → приложение переходит в **read-only-режим** (просмотр/экспорт
данных, печать, но не новые проводки), **НЕ отключается**. Данные — клиента, не наши (родство
INV-REGC-9). Health-сигнал `license-deadline` (D81, 12 §7) кормит `ShellRuntimeState` → capability-
баннер (04 §2.3) заранее (за N дней). Это плоскость A; плоскости B/C гаснут независимо.

**RV-9: честность про read-only.** Для транзакционного ядра (POS/бухгалтерия) read-only =
**операционная остановка** («не новые проводки» = нельзя пробить продажу). Поэтому: дефолт Standalone
Boxed = **PERPETUAL-лицензия** — лапс A невозможен по конструкции (§2.1); annual-издания →
**emergency-extension**: короткий подписанный grace-токен, выдаваемый по телефону/файлу без сети.

### 2.5 Классы verify-fail → исход (RV-9; снимает конфликт fail-closed ↔ INV-BILL-2)

Fail-closed (§2.2/§2.3) и «no-hard-block» (INV-BILL-2) относятся к **разным классам** отказа verify:

| Класс отказа | Исход | Почему |
|:---|:---|:---|
| clone/replay **ДОКАЗАННЫЙ** (чужой fingerprint + build_floor-sanity) / stubbed crypto | **fail-closed (hard)** | tamper — вне скоупа INV-BILL-2 |
| fingerprint-drift > порога (полная замена вектора, §2.2) | **read-only + offline re-activation challenge** (подписанный unlock-код файлом/телефоном), НЕ silent fail-closed | легитимная смена железа |
| expiry / lapse | grace → read-only (§2.4) | INV-BILL-2 |
| integrity-self-check fail | read-only + диагностика | ложные срабатывания AV/диска не убивают бизнес |

INV-BILL-2 «no-hard-block» — scoped к lapse/expiry-классам; tamper-классы (строка 1) исключены явно.

---

## 3. Cloud-подписка + РФ-биллинг (D85 / ADR-093)

Cloud-контур (D28): право запуска = активная подписка (нет lease-файла, плоскость A вырождена в
серверный флаг). Плоскости B/C — через entitlement (§4).

- **Рекуррент = карта+токен** (U12 §3): первый платёж 3DS2 → токенизация → списания по расписанию.
  Обязателен (ручное продление: отток 15–25%/цикл). Юр-обвязка: оферта + явное согласие на
  автосписания + уведомление до дебета + отписка в один клик.
- **Провайдер:** **CloudPayments** (дефолт — поддержка иностранных карт + рекуррент, U12 §3), ЮKassa/
  Т-Банк — альт (РФ-карты). **СБП** — дешёвый разовый способ (~0,4–1,0% против 2,5–4,0% карт), НЕ основа
  подписки (регулярные СБП-списания в 2026 ограничены). Выбор — за адаптером `PaymentGateway` (провайдер
  = «execution backend», не система записи; 03 §6.6 A4).
- **54-ФЗ (несущее):** чек по **каждой** операции с физлицом (карта И СБП) → покупателю (email/SMS) + в
  ОФД, через fiscal-адаптер (`ru_ffd` 07 §6 / облачную кассу АТОЛ/Orange Data). Возврат = **чек возврата
  прихода** + операция возврата по каналу — встроено в биллинг-движок (INV-BILL-6).
- **RV-9: фискальный чек-outbox для рекуррента:** автосписание проходит без кассира → чек через
  **outbox-очередь** с retry + reconciliation, keyed по `bill_invoice`: fiscal-adapter недоступен в
  момент списания → чек обязан догнаться; расхождение чеков/списаний = алерт. Biller обязан хранить
  **payer-type**: физлицо → чек обязателен; безнал с юрлицом — по правилам 54-ФЗ.
- **Grace на неудачный рекуррент:** N ретраев + баннер → grace → read-only (плоскость C), НЕ мгновенный
  cut-off.
- **RV-9: retention после отмены подписки (cloud):** cancel → read-only + **экспорт-окно N дней
  (дефолт 90)**, затем архив/удаление по ToS. «Офлайн на последнем состоянии» (INV-BILL-2) — свойство
  standalone/on-prem, к cloud не применяется.

---

## 4. Entitlement-мост в оболочку (D84 / ADR-092)

Как биллинг-состояние становится capability оболочки — без ветвления модулей по «оплачено/нет».

- **Источник → caps:** события биллинга двигают FSM `bill_subscription` (trialing/active/past_due/
  suspended/canceled) и `tenant_module_entitlement` (03 §6.6: pending/active/suspended/uninstalled) →
  проецируются в **`ShellCapabilities.entitlementCaps`** (04 §2.1, резолв на стадии S5, per-org план) и
  **`regc_channel_subscription`** (плоскость B, Δ01-10). `hostedBilling` — plan-флаг (04 §2.1), НЕ синоним
  cloud.
- **Гейт — capability, не if-oплата:** платные регионы UI = `visibleIf(entitlementCaps)` (04 §5.4
  алгебра); отсутствие права = **hide** (не disable) для структурных, **grace+read-only** для активных
  данных модуля (ADR-030). Разработчик модуля объявляет `requiresCapability`, не ветвится по подписке.
- **Grace-протокол (переиспользует ADR-030 kill-switch §7.5 03):** past_due → grace-окно (баннер
  «approaching cap»/«подписка истекает») → read-only → suspended. Никогда не delete данных (D33/INV-REGC-9).
- **Runtime-гейт модуля** — существующий `ext_plugin_org.enabled` (v1, ADR-030); billing двигает его,
  не новый механизм.

---

## 5. RegHub-монетизация: комиссия + выплаты (D86/D87)

Формализует то, что 03 §6.6 нёс как «решение v1» без опорного D (RV-4 g).

### 5.1 Комиссия (D87 / ADR-035-финал)

**15% платформенной комиссии, льготный тир 0% до 1 млн ₽ lifetime-выручки вендора** (агрегируется
per-vendor). Обоснование — коридор 15–20% (03 §6.6/A2: Shopify 0%/$1M→15%, Atlassian 17%, Figma 15%);
Odoo 30%/Инфостарт 40% = рыночная дыра, которую занимаем; урок VS Code (0% → «расширение = воронка в
чужой SaaS»). **RegHub = merchant of record** (биллинг только через платформу — иначе расширение не
монетизируется напрямую). Это опорный D под цифры ADR-035 — закрывает открытый вопрос 00 §12.2.

### 5.2 Выплаты вендорам (D86 / ADR-094) — закрывает UV-2

**Агентская схема (U12 §2):** платформа = MoR, эквайер проводит платёж в пользу платформы → деньги на
р/с платформы → удержание комиссии (§5.1) + агентский НДС → перечисление остатка вендору.
- **Провайдер сплита:** **ЮKassa «Сплитование»** (дефолт — гибче, богаче методы, интеграция «Чеки от
  ЮKassa» 54-ФЗ) / **Т-Банк Т-Касса** (опция под стабильный крупный оборот — дешевле, но требует РКО
  Т-Банка + мин. платёж). Механика entitlement/леджера **от провайдера не зависит** (адаптер).
- **True multi-merchant split — deferred:** юр-сплит между несколькими MoR = per-vendor KYC под
  эквайринг (резко усложняет онбординг вендора, U12 §2 adversarial). MVP = single-MoR + payout-леджер.
- **Леджер (03 §6.6, A4 §5, append-only I2):** immutable `usage_event` → `usage_rollup_daily` → расчёт
  доли вендора из **нашего** леджера (провайдер = execution backend) → субледжер `publisher_settlement`
  → `publisher_payout_batch` (gross → комиссия → процессинг → налоги → net; выплаты ежемесячно, порог
  вывода). **INV-BILL-5.**
- **RV-9: НДС-2026 (исправление факта; re-verified LIVE 2026-07-08):** комиссия банка за эквайринг —
  **банковская операция, ОСВОБОЖДЕНА от НДС** (ст. 149 НК РФ) → эквайринг в COGS = расход **без
  входного НДС**, «×1,22» снят (§7.2). НДС 22% (ФЗ-425 от 28.11.2025 — подтверждён) остаётся на самой
  SaaS-услуге и **комиссии платформы**.
- **RV-9: vendor-tax-status:** измерение в `publisher_settlement` — **ОСНО** (плательщик НДС) / **УСН**
  / **НПД** (самозанятый) + ветвление: кто выставляет/возмещает НДС в agent-схеме. НПД-вендор не даёт
  входного НДС → экономика комиссии для этого класса пересчитывается. **Первая проверка SP-31 = именно
  эта матрица.** Unit-economics §7 пересчитывается (держатель — строка 00 §12.2, заводит ревьюер).

### 5.3 Тарификация модуля вендора

**v1 — flat recurring / per-seat** (metered/hybrid — v2, 03 §8 явно откладывает). Metered окно
перерасхода (реал-тайм-начисление vs суточный `usage_rollup`) закрывается на **гейте**: capped amount
с одобрением клиента + предупреждение «approaching cap»; при достижении cap — soft-stop начисления до
подтверждения (закрывает дыру 03 §6.6, отмеченную «F-13»).

---

## 6. Content-SKU X7: тарификация + этика (D88 / ADR-095)

Детализирует entitlement-контракт, который 10 §8 оставил на F-13 (цена/anti-tamper/эквайринг).

- **Модель (00 §11.4-B):** контент включён в SaaS-тарифы (клиент не видит сложности — как 1С:ИТС внутри
  Фреш) + **отдельный SKU** для on-prem/standalone (коробочный платит за то, что реально потребляет —
  ИТС-аналог). Entitlement per `(org, jurisdiction, channel[, region_scope])` (10 §8,
  `regc_channel_subscription` Δ01-10; RV-9: `region_scope` — имя колонки). **Форма ключа (PF-1, канон =
  10 §8):** уникальность `(org, jurisdiction, channel, region_scope)`; `region_scope` — **NULL-компонента
  уникальности** (`NULL` = федеральный скоуп — полноправное значение ключа; PG `UNIQUE NULLS NOT
  DISTINCT` (PG 15+) / SQLite expression-индекс), региональная подписка — отдельная строка.
- **Этика при неуплате (INV-REGC-9, несущее):** entitlement-lapse → последний применённый контент
  **read-only** (клиент продолжает считать по нему), обновления стоп, staleness-баннер (01 §4.4
  усиливается при истечении); применённые правила **НИКОГДА не стираются** — это данные клиента.
  Staleness ↔ entitlement: баннер = мягкий рычаг продления.
- **Цена SKU** — `[UNVERIFIED]`, ориентир = доля от 1С:ИТС-паттерна (00 §12.2), финал после unit-economics
  и customer discovery (остаётся [UNVERIFIED] в реестре — держатель SP-32/CD). Диапазон каналов
  `stable`/`urgent` × регионы влияет на цену SKU.

---

## 7. Тарифная сетка + unit-economics baseline (D89 / ADR-096)

Не финальный прайс (нужен рынок), а **каркас** COGS→цена, чтобы решения фазы не висели без числовой
опоры. Закрывает UV-1 до бюджетного ориентира.

### 7.1 Тарифная сетка (SKU-каркас)

| Тариф | Контур (D28) | Плоскость A | B (контент) | C (фичи) | Кому |
|:---|:---|:---|:---|:---|:---|
| **Standalone Boxed** | standalone | lease (перп./годовой) | SKU on-prem, опц. | базовые модули | ИП/микро «файловая 1С» |
| **On-Prem** | local server | lease годовой | SKU on-prem | + платные модули | офис/ресторан self-host |
| **Cloud Standard** | cloud | подписка | включён в тариф | базовый план | основной SaaS SMB |
| **Cloud Pro** | cloud | подписка | включён | + AI-Tier-3, платные модули, usage-analytics | растущий бизнес |

### 7.2 COGS-строки (baseline, для unit-economics SP-32)

| Строка | Оценка | Источник |
|:---|:---|:---|
| **OSS UI grid/chart** | 0 лицензионных платежей за `trina_grid`/`fl_chart` по MIT; поддержка и реализация PDF/XLSX — отдельные затраты, ещё не оценены | ERP-IMPL D43; SP-14/SP-32 |
| Content-ops OPEX | LLM min diff-подход + человек-валидатор high-impact (источники НПА бесплатны) | R-9; 10 §9 |
| Эквайринг (cloud) | 2,5–3,5% карт, **без НДС** (банковская операция, ст. 149 НК — RV-9, verified 2026-07-08; или СБП ~0,7% разовый) | U12 §2/§3 + RV-9 |
| LLM-inference (AI-фичи) | росс. LLM API (D4), per-tenant usage | R-8 |
| Хостинг (cloud) | Yandex Cloud + PG managed (D14) | 00 §5 |
| Fiscal/54-ФЗ | ~0,1%/чек (агрегатор) | U12 §2 |

RV-9: unit-economics §7 **пересчитывается** после снятия «×1,22» с эквайринга + введения матрицы
vendor-tax-status (§5.2); держатель — строка 00 §12.2 (заводит ревьюер).

**OSS-first (05 §2.3, D43):** дефолтный DI-биндинг — `trina_grid`+`fl_chart`; обязательной
Syncfusion-лицензии и соответствующей COGS-строки нет. CSV+печать ОС — текущий экспортный
минимум, PDF/XLSX требуют отдельной OSS-реализации. Коммерческая Syncfusion — только будущий
условный сценарий с отдельным решением, правовой проверкой и расчётом; Community License не
считается производственным entitlement по умолчанию.

---

## 8. Схема — семейства `lic_*` / `bill_*` (Δ01-13)

Все — **операционный конфиг/финпоток** (mutable, не темпоральные несущие), ULID PK (ADR-023),
DoD 07 §10.4 carve-out (не в mode-migration-паритете несущих таблиц). Финансовые леджеры выплат —
append-only (I2).

| Таблица | Роль | Класс |
|:---|:---|:---|
| `lic_license` | реестр выданных lease (per инстанс: id, product, edition, expiry, fingerprint, entitlements-snapshot, signature) — **у license-authority** (RV-9) | операц., mutable-статус |
| `lic_activation` | биндинг fingerprint ↔ lease, история активаций/деактиваций (move-flow) — **у license-authority** (RV-9) | операц. |
| `bill_subscription` | FSM подписки per-org (trialing/active/past_due/suspended/canceled), провайдер-ref | операц. |
| `bill_invoice` | счета/чеки 54-ФЗ (приход/возврат прихода), fiscal-doc-ref | append-only (фискальное) |
| `bill_payment_method` | токенизированная карта (токен провайдера, не PAN), согласие на автосписание | операц., secret-envelope |
| `usage_event` / `usage_rollup_daily` | immutable usage-леджер (03 §6.6, A4 §5) | **append-only (I2)** |
| `tenant_module_entitlement` | FSM entitlement платного модуля (03 §6.6) | операц. |
| `publisher_settlement` / `publisher_payout_batch` | субледжер выплат вендорам (gross→комиссия→налоги→net; RV-9: + измерение vendor-tax-status ОСНО/УСН/НПД, §5.2) | **append-only (I2)** |

Секреты (токены карт, provider-credentials) — encrypted envelope per-org (03 §7.2 `tenant_module_config`
паттерн), изолированы от модулей и ядра. Cloud-only таблицы (`bill_*`, `publisher_*`) в standalone
отсутствуют (нет плоскости C-биллинга). **RV-9: размещение `lic_*`:** `lic_license` (реестр выданных
lease) и `lic_activation` (история активаций/move-flow) живут у **license-authority** (publisher-инфра,
рядом с `publisher_*`), НЕ на air-gapped клиенте; клиент держит **lease-файл + минимальный локальный
`lic_state`** (текущий verify-статус/grace).

---

## 9. Инварианты фазы

### 9.1 INV-BILL-1..7

| ID | Инвариант | Enforcement-якорь |
|:---|:---|:---|
| **INV-BILL-1** | Три денежные плоскости (License/Content/Plan) независимы: резолвятся из раздельных источников (RV-9: свойство **standalone/on-prem**; cloud — A≡C из одной `bill_subscription`, §1); лапс одной не гейтит другую | раздельные caps deployCaps@S2 / entitlementCaps@S5 (04 §2.1) + property-тест «lapse-изоляция» по классификации операций §1 (RV-9) |
| **INV-BILL-2** | Оплаченный софт НИКОГДА не «kill»: **лапс/expiry** подписки/лицензии → grace → **read-only**, standalone/on-prem работает офлайн на последнем состоянии (cloud — retention §3). RV-9: scoped к lapse/expiry-классам; ДОКАЗАННЫЙ tamper (clone/stubbed-crypto) → fail-closed — исключён явно (§2.5) | license-verify state-enum (§2.5) + ADR-030 grace-протокол; property-тест «no-hard-block» по lapse/expiry-классам |
| **INV-BILL-3** | License-verify — offline, fail-closed по tamper-классам (§2.5, RV-9), zero-network; подпись Ed25519, публичный ключ в бинаре; приватный ключ НИКОГДА не в клиенте | `LicenseVerifier`-контракт + build-гейт «no private key in artifact» (lint/CI) |
| **INV-BILL-4** | Anti-tamper = сдвиг экономики, НЕ абсолют: multi-layer + fail-closed + sanity (`expiry<build_floor`); предел задокументирован | конструкция `licensing/`-сублоя + SP-30 cost-to-crack ≥ 10× цены лицензии (RV-9); НЕ рантайм-гарантия |
| **INV-BILL-5** | RegHub = merchant of record; выплата вендору из **нашего** immutable-леджера (agent scheme), не прямой сплит; usage/settlement append-only (I2) | субледжер `publisher_settlement`/`payout_batch` + провайдер-адаптер; property-тест «gross=комиссия+налоги+net» |
| **INV-BILL-6** | Все расчёты с физлицами → чек 54-ФЗ per operation (приход + возврат прихода); формируется от имени MoR. RV-9: рекуррент — через чек-outbox (retry + reconciliation по `bill_invoice`, §3); biller хранит payer-type | fiscal-адаптер (`ru_ffd`/облачная касса) + `bill_invoice` + outbox-reconciliation-алерт; контракт-тест возврата |
| **INV-BILL-7** | Движение денег недоступно AI на любом tier (наследует ADR-010/D10, INV-ASSIST-3): биллинг-операции вне AI-ability-каталога | отсутствие money-abilities в `authz_ability` (06); property-тест «no billing tool» |

`INV-BILL-*` опирается на: I2 (append-only леджеры), INV-REGC-9 (read-only-этика контента), ADR-030
(grace/read-only kill-switch), ADR-010/INV-ASSIST-3 (money-exclusion AI), `ShellCapabilities` (04 §2.1).
Семейство — **отдельное** от INV-REGC-* (плоскость B — контент) и INV-ASSIST-* (AI).

---

## 10. Ретро-дельты + правки 00 MASTER

### 10.1 Δ01-13 (в `01_Data_Model_and_Tax_Engine.md` — маркер §11)

Клиентские/облачные семейства `lic_*` (standalone/on-prem: `lic_license`, `lic_activation`) и `bill_*`/
`publisher_*` (cloud: §8) — **вне канонической темпоральной бизнес-схемы**: операционный конфиг +
финпоток. Леджеры `usage_event`/`publisher_settlement`/`publisher_payout_batch`/`bill_invoice` —
**append-only (I2)**; статусные FSM (`bill_subscription`, `tenant_module_entitlement`, `lic_license`) —
mutable-статус. Все ULID PK (ADR-023). **DoD 07 §10.4 carve-out** (не несущие, не в mode-migration-
паритете), как `regc_*`/`obs_*`. Секреты — encrypted envelope. **RV-9: канон-размещение `lic_*`** —
`lic_license`/`lic_activation` у license-authority (publisher-инфра), клиент — lease-файл + локальный
`lic_state` (13 §8). Канон — 13 §8. При расхождении — 13.

### 10.2 Δ02-11 (в `02_Codebase_Architecture.md` — маркер после Δ02-10)

(1) `axioma_core` += сублой **`licensing/`** (offline license-verify: parse+Ed25519-verify+fingerprint+
state-enum; изолирован, обфусцируем отдельно). (2) `axioma_utils` += крипто-примитив (Ed25519 через
`package:cryptography` — pure-Dart, U12 §1; RSA-легаси за `LicenseVerifier`-интерфейсом). (3)
`contracts/` += грань **`PaymentGateway`/`LicenseVerifier`** — абстрагируют провайдера/крипту (ядро от
конкретного эквайера не зависит; contracts/ = 5, +интерфейс внутри как `SyncableEntity` §8.4). (4)
Мост biller→caps — `axioma_ui`/`ShellCapabilities` (04 §2.1). (5) **billing-backend (эквайринг/
settlement/payout/RegHub-биллинг) = publisher/cloud-инфра ВНЕ 16 модулей** (как `axioma_regcloud`
D60) — Serverpod-сервис, не SDK-пакет. **16 = 16** (сублой core + примитив utils + грань contracts +
мост ui + publisher-инфра — нового модуля нет). Канон — 13 §1/§2/§8. При расхождении — 13.

### 10.3 Правки в `00_MASTER_PLAN_V3.md`

- **§2.3** — строка «13 Licensing & Billing» из backlog → отдельная строка фаза-таблицы, статус
  ✅ draft-for-review (F-13).
- **§3.2** — добавить D82–D89 (полные формулировки).
- **§3.3** — ADR-018 статус `☐ todo` → ✅ формализован (Фаза 13); ADR-035 → финализирован (Фаза 13);
  указатель ADR-091..096 в 13 §12; амендменты: ADR-030 (grace/read-only переиспользован биллингом),
  ADR-010 (money-exclusion наследуется INV-BILL-7), ADR-045 (`licenseKind`/`entitlementCaps` — мост
  плоскостей A/C), ADR-078 (детальная тарификация X7 материализована в 13 §6).
- **§3.4** — реестр инвариантов += `INV-BILL-1..7` (13 §9.1).
- **§8** — M3.6/M3.9 (лицензия) += указатель на 13 §2 (ADR-018 формализован); X7 (Этап X) += указатель
  13 §6; SP-30/31/32 в спайк-список.
- **§12.2** — закрыть строку «опорное решение по комиссии RegHub» (→ D87/ADR-035-финал, 13 §5.1);
  обновить оценку поддержки OSS UI/PDF-XLSX и «цену контент-SKU» → held by SP-32/CD (13 §7/§6).
- **§12.3** — **UV-1** частично закрыт (OSS-лицензия без платы, но поддержка и PDF/XLSX ещё
  не оценены, D43/SP-32); **UV-2** закрыт (ЮKassa Сплитование/Т-Банк, agent scheme — 13 §5.2). Новый `[UNVERIFIED]` —
  цена content-SKU (customer discovery, держатель SP-32/CD).
- **§13** — провенанс-строка D82–D89 (13 + U12).

---

## 11. Спайки (риск-первыми)

| Спайк | Что валидирует | Этап |
|:---|:---|:---|
| **SP-30** | License-verify + anti-tamper: Ed25519 pure-Dart (`package:cryptography`, Keygen-reference); калибровка дрейф-порога (дефолт K из N — §2.2, RV-9); измерить cost-to-crack базового hardening (multi-layer+integrity+fail-closed); решить глубину обфускации. RV-9: exit-критерий = cost-to-crack ≥ **10× цены лицензии** | Этап 3 (M3.9 standalone) |
| **SP-31** | Split-acquiring интеграция: ЮKassa «Сплитование» / Т-Банк sandbox — agent payout-flow, 54-ФЗ-чек в агентской схеме, НДС-22% на комиссию платформы, `publisher_settlement`→`payout_batch` end-to-end; закрывает UV-2 операционно. RV-9: **первая проверка = матрица vendor-tax-status** (ОСНО/УСН/НПД, §5.2) | Этап X (X7) / IT-9 |
| **SP-32** | Unit-economics калибровка: тарифная сетка §7.1 × COGS §7.2 (поддержка OSS UI, путь PDF/XLSX, content-ops, эквайринг без НДС — RV-9, LLM); break-even по 3 сценариям; закрывает UV-1 бюджетно + цену content-SKU | до первого платящего клиента (M3.11-смежно) |

---

## 12. ADR фазы

| ADR | Название | Решение (сжато) | § |
|:---|:---|:---|:---|
| **018** (формализован) | Offline License Model | Ed25519-signed lease (pure-Dart), fingerprint-биндинг+дрейф (дефолт K из N, RV-9), TTL+grace, fail-closed по tamper-классам (§2.5, RV-9), zero-network; perpetual-дефолт Standalone Boxed (RV-9); anti-tamper = economics-shift не абсолют; RSA-легаси за интерфейсом; отдельная от контента ключевая иерархия | §2 |
| **035** (финал) | RegHub Commission | 15%, 0% до 1 млн ₽ lifetime/вендор; RegHub = MoR; коридор 15–20% (Shopify/Atlassian/Figma) | §5.1 |
| **091** | Three Money Planes | License ≠ Content-entitlement ≠ Plan-entitlement — независимы, лапс одной не гейтит другую (калька 1С:ИТС) | §1 |
| **092** | Billing/Entitlement Bridge | biller-FSM → `ShellCapabilities.entitlementCaps` (S5) + `regc_channel_subscription`; гейт = capability (hide/grace), не if-oплата; grace через ADR-030 | §4 |
| **093** | RF Billing & Acquiring Topology | cloud = рекуррент карт (CloudPayments дефолт, иностранные карты) + СБП разовый; 54-ФЗ per operation; провайдер за адаптером `PaymentGateway` | §3 |
| **094** | RegHub Vendor Payout (Agent Split) | MoR + payout-леджер (append-only), ЮKassa Сплитование/Т-Банк; true multi-merchant deferred (KYC); НДС-22% на комиссию платформы (RV-9: эквайринг НДС не облагается, ст. 149 НК; + vendor-tax-status в settlement) | §5.2 |
| **095** | Content SKU & Entitlement Pricing | контент в SaaS-тарифах + SKU on-prem; entitlement per (org,jurisdiction,channel[,region_scope]) (RV-9); read-only-этика INV-REGC-9; цена [UNVERIFIED] доля 1С:ИТС | §6 |
| **096** | Tariff Grid & Unit-Economics Baseline | 4-тарифная сетка × COGS-строки (OSS UI/support+PDF-XLSX follow-up, content-ops, эквайринг-без-НДС RV-9, LLM); платная Syncfusion не baseline (D43) | §7 |

Амендменты: ADR-030 (grace/read-only переиспользован биллинг-лапсом), ADR-010 (money-exclusion → INV-BILL-7),
ADR-045 (`licenseKind` = плоскость A в deployCaps, `entitlementCaps` = плоскость C), ADR-078 (X7
тарификация материализована), ADR-053 (D43: OSS-first, без Syncfusion COGS в baseline).

---

## 13. Провенанс + DoD

**Провенанс:** `research/U12_licensing_billing.md` (6 запросов Perplexity LIVE 2026-07-08 — offline-
licensing/anti-tamper + Dart-crypto-feasibility + ЮKassa/Т-Банк split-acquiring + РФ SaaS-биллинг +
1С:ИТС-модель + Syncfusion-прайс; adversarial-пасс: anti-tamper-обходы / KYC-нагрузка сплита / лапс-
этика); anchor-факты — 00 §5/§11.4-B/§12.2/§12.3, 03 §6.6/§7.2/§7.5, 04 §2.1/§2.3/§5.4, 05 §2.3/§13.3,
10 §8, 01 §4.4/§9.1 (I2), 06 (money-abilities), ADR-030/ADR-010/ADR-045/ADR-023. Несущее: три денежные
плоскости независимы (калька 1С:ИТС); offline-lease pure-Dart реализуем; RegHub = MoR + agent-payout;
16 = 16.

**Definition of Done фазы:**
- [x] ADR-018 формализован (offline-lease, Ed25519, anti-tamper-честность).
- [x] ADR-035 финализирован опорным D87 (комиссия 15%/0%-до-1млн) — закрыт вопрос 00 §12.2 (RV-4 g).
- [x] Три денежные плоскости + entitlement-мост (D83/D84) — 04 §2.1 стыковка.
- [x] Content-SKU X7 тарификация + этика (D88) — материализует 10 §8 хвост «→ F-13».
- [x] RegHub payout (D86) — закрыт UV-2 (ЮKassa Сплитование/Т-Банк, agent scheme).
- [x] Unit-economics baseline (D89) — UV-1 бюджетно; D43 убрал Syncfusion COGS из baseline.
- [x] INV-BILL-1..7, SP-30/31/32, Δ01-13/Δ02-11, правки 00 MASTER.
- [ ] Цена content-SKU — customer discovery (новый [UNVERIFIED], держатель SP-32/CD).
- [ ] Стоимость поддержки OSS UI и путь PDF/XLSX — оценить в SP-32 до обещания этой функции.
