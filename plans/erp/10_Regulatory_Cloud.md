---
title: "10 — Regulatory Cloud: детальный дизайн Этапа X (контент-конвейер + доставка)"
project: Axioma (AxiomaErpSdk / AiFina / AiResto / Regulatory Cloud)
type: design-spec
status: reviewed (RV-9 2026-07-08, правки внесены; F-10 2026-07-08 — создана; research R8 ✅ Perplexity LIVE + adversarial)
created: 2026-07-08
inputs: [00_MASTER_PLAN_V3, 01_Data_Model_and_Tax_Engine, 02_Codebase_Architecture, 03_Developer_SDK_and_Module_Platform, 06_Roles_and_Access, 07_Internationalization, 08_Reporting_Semantic_Layer, R5_law_monitoring, R8_regcloud_2026]
tags: [axioma, regulatory-cloud, law-watch-agent, atcp, tuf, content-pipeline, schema-constrained-extraction, human-in-the-loop, key-ceremony, golden-corpus, entitlements, country-parameterized, offline-first]
---

# 10. Regulatory Cloud (Этап X — детальный дизайн)

> **Назначение.** Самодостаточный канон **издательского конвейера регуляторного контента** — четвёртого
> компонента экосистемы (00 §2). Определяет: **границу «издатель ↔ клиентский SDK»** (сервис
> `axioma_regcloud` вне репо продуктов; клиент получает только подписанные ДАННЫЕ, код в пакетах
> запрещён — P9); **контент-сервис X1** (дистрибуция `.atcp` по TUF, каналы `stable/urgent` × страна);
> **Law Watch Agent X2** (пайплайн Stages 0–6: детерминированный сбор → relevance-каскад → structural
> diff → schema-constrained LLM-экстракция → валидаторы → human-in-the-loop → подпись); **review-UI X3**;
> **key ceremony X4** (формализация ADR-016: root offline, threshold, ротация/компрометация);
> **baseline-контент X5** (вынесен тайм-гейтовым item'ом — недели ручной работы); **golden corpus +
> eval-set X6**; **биллинг-entitlements X7**; **ops-контур + SLA X8**; и **параметризацию страной** всего
> конвейера (T2 — 07 §2.4). Документ достаточен для генерации ТЗ реализации сервиса и клиентского
> контракта **без чтения переписки**.
>
> **Место в каноне.** Подчиняется `00_MASTER_PLAN_V3.md` (Этап X §8, D27, риски R-9..R-11/R-14/R-15,
> §11.4 финансирование, §11.6 X5) и опирается на: `01` §4 (ЦЕЛЫЙ — формат `.atcp`, TUF-схема, реестр
> применённых пакетов `regc_*`, канал доставки, bootstrap-пакет) и §3.8 (append/supersede-семантика —
> RuleChange = вставка версии); `02` §пакеты (`axioma_regcloud` приватный — публикатор; `axioma_regcontent`
> №15 — клиент); `06` (review-UI под PDP; роль контент-редактора/релиз-инженера); `07` §2.3/§2.4
> (jurisdiction first-class в пакете, каналы per-страна, параметризация конвейера); `08` §6.1 (statutory-
> отчёты = суб-пакет country pack — потребитель контента). Спорные развилки — §13; новые ADR — §14; ретро-
> дельты в 01/02 + 00 — §12 (нормативный канон).
>
> **Research-грунт.** `research/R5_law_monitoring.md` (источники НПА, пайплайн, TUF, ToS, рынок; V1-
> верифицирован 2026-07-07) + **`research/R8_regcloud_2026.md`** (3 точечных запроса Perplexity LIVE
> 2026-07-08: TUF-for-data-2026 · schema-constrained-legal-extraction · HITL-review-UI + adversarial-пасс).
> Внешние факты — из R5/R8 с источником; `[UNVERIFIED]` — в реестр 00 §12.3 (UV-6). **Главный несущий
> факт R8: нативного Dart/Flutter TUF-клиента НЕ существует (2026)** → клиент реализует минимальную ручную
> верификацию метаданных и персистит TUF-state (§3.4, D61/ADR-016). Издательский signer — на python-tuf/
> go-tuf.

---

## 0. TL;DR

1. **Издатель ≠ клиент (жёсткая граница, D60/ADR-074).** `axioma_regcloud` — приватный облачный сервис
   (Law Watch Agent, review-UI, packager, signer), **вне репо продуктов и вне 16 SDK-модулей** (16 = 16 —
   `regcloud` это publisher-инфра, не SDK-пакет). Клиент видит только `.atcp`-пакеты данных через
   `axioma_regcontent` (№15). **Код в пакете запрещён by design (P9)** — пакет не может исполнять логику.
2. **TUF на ДАННЫЕ, ручная верификация на клиенте (D61/ADR-016).** Пакеты — immutable TUF-targets; издатель
   ведёт `root/targets/snapshot/timestamp`. Нативного Dart TUF нет (R8) → `axioma_regcontent` реализует
   **минимальную верификацию вручную** (threshold-подписи, монотонность версий, expiry) и **персистит
   TUF-state** (`regc_tuf_state`, Δ01-10) для rollback/freeze/replay-защиты **через рестарт и офлайн**.
   Signer издателя — python-tuf/go-tuf (R8 §1). RV-9: TUF-репозиторий **отдельный per (jurisdiction,
   channel)** — свой pinned root, `regc_tuf_state` ключуется (role, jurisdiction, channel); подписная
   схема — **ed25519** (контракт signer↔клиент).
3. **Каналы `stable/urgent` × страна (D65/07 §2.3).** Version-lane считается **per (jurisdiction, channel)**;
   клиент подписан только на каналы своих org-стран (`regc_channel_subscription`, Δ01-10); air-gap — файл.
   CalVer `YYYY.MM.seq`. CDN/API для cloud; HTTPS-автозагрузка для local; импорт файла для standalone.
4. **Law Watch Agent = Stages 0–6 (D63/ADR-075).** Детерминированный сбор (pravo.gov.ru/api.duma/regulation/
   nalog — с fallback, V1) → ingest/normalize (snapshot append-only) → relevance-каскад (~95% отсев) →
   structural diff → **schema-constrained LLM-экстракция RuleChange** (constrained decoding гарантирует
   валидный формат, НЕ семантику — R8 §2) → rule-валидаторы → routing по impact. **LLM = кандидат-
   экстрактор (F1 ~0.6–0.8, R8), НИКОГДА не финал на high-impact.**
5. **Human-in-the-loop обязателен для high-impact (D64/ADR-076).** Review-UI: side-by-side оригинал+diff+
   RuleChange+confidence; accept/correct/reject. **High-impact (ставка/порог/срок/санкция) — всегда человек;
   auto-approve — только low-impact + sampling-аудит 1–5%** (R8 §3). RV-9: `impact` — **детерминированный
   классификатор по таксономии §4.5.1, не LLM-поле**; auto-approve включается только после замера SP-22.
   Правки → eval-set (X6).
6. **Key ceremony формализована (ADR-016).** Root-ключ offline; threshold целевая **2-из-3** (контент-
   редактор + релиз-инженер + резерв); при bus factor = 1 на старте — временно **1-из-2** с **блокирующим
   гейтом** (RV-9: переход на 2-из-3 — до первого платящего on-prem/standalone клиента). Процедуры ротации
   и компрометации — §6. Enforced на издателе.
7. **Baseline-контент X5 — тайм-гейтовый item (own item X5.pkg, §11.2).** Недели ручного контент-инжиниринга
   (федеральный УСН/ПСН/НДС/взносы/НДФЛ/НПД + календарь + дефляторы/МРОТ + субъекты + 1–2 пилотных региона).
   Предусловие M3.8 (календарь). Пайплайн генерирует кандидатов, платный консультант ревьюит high-impact
   (00 §11.6-в+б). **Оценивать объём ДО обещаний клиентам** (R-9).
8. **Биллинг-B, этика read-only при неуплате (D66/ADR-078).** Контент включён в SaaS-тарифы + отдельный SKU
   on-prem/standalone (00 §11.4-B). Entitlement-lapse → **последний применённый контент остаётся read-only,
   обновления прекращаются + staleness-баннер**; уже применённые правила НИКОГДА не стираются (INV-REGC-9).
   RV-9: lapse переносит compliance-риск на клиента; неприменённый high-impact `urgent` после `valid_from`
   → блокирующий диалог, не только баннер (§8).
9. **Параметризация страной (D65/ADR-077).** Конвейер per-страна: источники/валидаторы/консультант — свои;
   формат `.atcp` уже нейтрален (07 §2.4). **T2 = новый инстанс конвейера, НЕ переделка формата и НЕ
   изменение клиентского контракта.** РФ — первый инстанс; T2 (KZ/BY/UZ) — после customer discovery.
10. **Ops X8 (D67).** Каденция baseline 2 нед + urgent out-of-band; SLA доставки после публикации закона;
    мониторинг источников (техработы api.duma! V1); unit-economics прогонов LLM (OPEX = валидатор + LLM,
    источники бесплатны — R5 §6.7).

---

## 1. Принципы Regulatory Cloud

| # | Принцип | Следствие в дизайне |
|:--|:---|:---|
| **P-RC1** | **Данные, не код (P9).** Пакет — подписанный ZIP данных; исполнять нечего. | Клиент парсит и применяет как вставку версий; никакого eval кода из пакета. INV-REGC-1. |
| **P-RC2** | **Издатель отделён от клиента.** Пайплайн (сбор/экстракция/ревью/подпись) — облачный сервис вендора, вне SDK. | `axioma_regcloud` ≠ один из 16. Клиент знает только контракт формата + верификацию. §2.1. |
| **P-RC3** | **Только официальные источники.** pravo.gov.ru / api.duma / regulation.gov.ru / nalog.gov.ru — бесплатны, тексты НПА не охраняются АП. СПС (К+/Гарант) — только **справочный канал валидатора**, не источник данных (лицензия «внутреннее использование»). | Stage 0 §4.1. R5 §1.2/§5 (PF-1: было «§10» — в R5 нет §10). |
| **P-RC4** | **LLM — кандидат, человек — решение.** F1 legal-IE ~0.6–0.8 (R8); high-impact без human accept не публикуется. | Stage 4/5 §4.5–4.6; routing по impact §5.2. INV-REGC-4. |
| **P-RC5** | **Append-only, исправление = supersedes.** RuleChange = вставка версии в темпоральную таблицу; ошибка контента = сторно-пакет, не мутация. | §4.7; согл. I2/01 §3.8. INV-REGC-6. |
| **P-RC6** | **Подпись делает транспорт недоверенным.** HTTPS/CDN/USB/вложение — неважно; доверие даёт TUF-цепочка. | §3.1/§3.4; air-gap AiResto/on-prem. |
| **P-RC7** | **Каждое правило несёт legal anchor.** `eo_number` НПА + unit (статья/пункт) в provenance — и UX-drill, и юрзащита ToS. | §4.7; provenance.jsonl (01 §4.1). INV-REGC-5. |
| **P-RC8** | **Конвейер параметризуется страной, формат нейтрален.** | §10; T2 не трогает клиентский контракт. INV-REGC-8. |

---

## 2. Архитектура: границы и топология

### 2.1 Издатель `axioma_regcloud` vs клиент `axioma_regcontent`

**Решение (D60/ADR-074):** два разных артефакта по разные стороны границы доверия.

| | `axioma_regcloud` (издатель) | `axioma_regcontent` (клиент, №15) |
|:---|:---|:---|
| Где | приватный облачный сервис вендора; **вне репо продуктов** (02 §пакеты — «Dart + инфра») | SDK-модуль №15 (01 §4.2); часть клиентского графа |
| Считается в 16? | **НЕТ** (publisher-инфра) | **ДА** (№15). 16 = 16 сохраняется |
| Функции | сбор НПА, relevance, diff, LLM-экстракция, review-UI, packager, **signer** (python-tuf/go-tuf) | verify(TUF-цепочка) → schema-validate → dry-run валидаторов → транзакционное применение → golden-прогон → реестр `regc_*` |
| Ключи | держит **приватные** signing-ключи (root offline, targets threshold) | держит только **публичные** `root.json` (pinned per (jurisdiction, channel) — RV-9, §3.2) + `regc_tuf_state` |
| Доверие | доверенная зона издателя | недоверенная зона клиента; всё, что приходит, — untrusted до verify |

> **Почему сервис, а не SDK-модуль.** Пайплайн держит секреты (signing-ключи), тяжёлые внешние
> зависимости (LLM-провайдер, скрейперы, structural-diff), human-workflow (review-UI) — всё это **не
> должно** попадать в клиентскую сборку. Rule of Three не за расширение клиента: клиенту нужен только
> **контракт формата** (01 §4) и **минимальная верификация** (§3.4). Граница = киллер-ответ на 1С, где
> ставки зашиты в код конфигурации (R5 §4, анти-паттерн).

### 2.2 Внутренний контур сервиса (сублои `axioma_regcloud`)

```
axioma_regcloud/  (приватный сервис — вне 16 SDK-модулей; НЕ в клиентском графе 02 §3.1)
├── collectors/        # Stage 0: адаптеры источников per-страна (pravo/duma/regulation/nalog + region)
├── ingest/            # Stage 1: dedup, text-extract(+OCR), канонизация в юниты, snapshot-store (append)
├── relevance/         # Stage 2: rule-based → cheap-LLM классификатор тем; ~95% отсев + FN-sampling
├── diff/              # Stage 3: structural diff редакция-vs-snapshot → изменённые юниты
├── extraction/        # Stage 4: schema-constrained LLM (constrained decoding) → RuleChange + валидаторы
├── review/            # Stage 5: review-UI (side-by-side, accept/correct/reject) + routing по impact
├── packager/          # Stage 6: сборка .atcp (rules/dictionaries/golden/release-notes/provenance)
├── signer/            # TUF-подпись: root(offline)/targets(threshold)/snapshot/timestamp — python-tuf/go-tuf
├── distribution/      # CDN/API stable+urgent × страна; файл-экспорт для air-gap
├── eval/              # X6: golden-corpus, gold-standard eval-set 200–300, agreement-rate monitor
└── ops/               # X8: каденция-планировщик, source-health-мониторинг, unit-economics прогонов
```

> Топология сервиса — внутренняя (не связана графом зависимостей SDK 02 §3.1). Единственные **контрактные**
> пересечения с SDK: (1) **формат `.atcp`** (01 §4 — общий source of truth издателя и клиента); (2) **схема
> RuleChange** (§4.5 — payload = строка темпоральной таблицы 01 §3.8); (3) **TUF-метаданные** (§3.1 — что
> подписывает издатель ↔ что верифицирует клиент; RV-9: подписная схема — **ed25519**, контрактно §3.4).
> Всё остальное в сервисе — свободный выбор реализации.

### 2.3 Каналы доставки × три контура деплоя клиента (01 §4.4)

| Контур клиента (D28) | Как получает пакет | Верификация | Staleness-политика |
|:---|:---|:---|:---|
| **cloud (AiFina SaaS)** | издатель применяет пакеты централизованно в облаке; тенанты получают правила мгновенно | издатель (доверенная зона) | не применимо (всегда актуален) |
| **local server / on-prem** | автозагрузка по HTTPS/CDN при наличии сети + ручной импорт файла в admin-UI | клиент `axioma_regcontent` (полная TUF-верификация §3.4) | баннер при `applied_at` старше 30/90 дней |
| **standalone / air-gapped** | импорт файла (USB/вложение); канал недоверен by design (P-RC6) | клиент (полная TUF-верификация) | баннер + связь с entitlement (§8) |

---

## 3. Контент-сервис X1: дистрибуция

### 3.1 TUF-модель (роли, threshold, timestamp)

Канон формата — 01 §4.1–4.2 (не дублируем). Здесь — детализация **ролей и порогов** (R8 §1).

| Роль TUF | Кто подписывает | Threshold | Хранение ключа | Защищает от |
|:---|:---|:---|:---|:---|
| **root** | издатель (церемония §6) | целевая 2-из-3; старт 1-из-2 (bus factor) | **offline** (air-gap/HSM) | подмены корня доверия; якорь всей цепочки |
| **targets** | контент-редактор + релиз-инженер | целевая 2-из-3; старт 1-из-2 | online-signer (защищённый) | подмены содержимого пакета |
| **snapshot** | автоматический (signer) | 1 (частая ротация) | online | rollback метаданных (version < принятой) |
| **timestamp** | автоматический (signer) | 1 (частая ротация, короткий expiry) | online | freeze/replay (клиент знает, что канал жив) |

- Пакеты — **immutable targets**: имя+sha256+size+custom-поля (`jurisdiction`, `channel`, `valid_from`,
  `content_schema_version`); custom-семантику задаёт клиент (R8 §1 — TUF artifact-agnostic).
- **timestamp** с коротким expiry — обязателен: заставляет офлайн-клиента переподключиться, а не считать
  бесконечно по устаревшему снапшоту (R8 §1). Для air-gap это переводится в **staleness-баннер** (§8).
- Ротация root — редко, через церемонию; RV-9: новый root принимается при **≥threshold СТАРОГО ∧
  ≥threshold НОВОГО** набора ключей; отставший клиент верифицирует все промежуточные root последовательно
  (§3.4 шаг 1, §6.2; R8 §1).

### 3.2 Каналы `stable/urgent` × страна (07 §2.3)

- **Version-lane считается per (jurisdiction, channel)** (07 §2.3; Δ01-2 ADR-009 lane `contentPackVersion`
  получает страновую ось). CalVer `YYYY.MM.seq` сохраняется внутри lane.
- **RV-9: отдельный TUF-репозиторий per (jurisdiction, channel).** Единый root с одной монотонной осью
  версий несовместим с независимыми lane (targets v5 новой страны < v100 ru — вечный fail монотонного
  guard'а). Каждый репозиторий — свой pinned root; `regc_tuf_state` ключуется (role, jurisdiction, channel)
  (Δ01-10); root новой страны дистрибутируется при онбординге подписки (bootstrap через основной канал /
  установщик странового пакета). Rollback и монотонность — независимы per lane by construction.
- **`stable`** — плановая каденция (baseline 2 нед, §9); **`urgent`** — out-of-band при срочном изменении
  (закон принят, вступает скоро — R-11 регуляторный lag).
- Клиент **подписан только на каналы своих org-стран** (`regc_channel_subscription`, Δ01-10): jurisdiction +
  channel + region-scope. «Регионы присутствия» (субъекты РФ) догружаются отдельной подпиской (01 §4.4
  bootstrap-строка; 01 §9.4 — PF-1: голый «§9.4» указывал в никуда, в этом доке §9 кончается на §9.2).
- Пакеты разных стран **сосуществуют** в одной БД (multi-tenant cloud / multiOrg): non-overlap по
  юрисдикционному поддереву — движок (I-инварианты 01), изоляция — `org_id`/RLS (06). Rollback независим
  per (jurisdiction) через supersedes (07 §2.3).

### 3.3 Формат метаданных на клиенте и совместимость

- Клиент хранит: pinned `root.json` **per (jurisdiction, channel)** (RV-9: root страны инсталляции — ship
  out-of-band с инсталлятором; root новых стран — при онбординге подписки, §3.2) + `regc_tuf_state`
  (последние принятые версии per (role, jurisdiction, channel) + expiry + verified_at — Δ01-10).
- Совместимость `content_schema_version` ↔ `min_sdk_version` (01 §4.4): SDK принимает мажор схемы и N-1;
  несовместимый пакет отклоняется **до любых записей**.
- Bootstrap-пакет (страна-узел, `ref_currency` с RUB, схемы идентификаторов/статусов) — **предусловие
  создания первого org** (01 §4.4 RV-1 I-7): shipается с инсталлятором standalone/on-prem, в cloud применён
  издателем заранее.

### 3.4 Клиентская верификация — минимальный TUF без нативной либы (D61/ADR-016)

**[Несущее, R8 §1]** Нативного Dart/Flutter TUF-клиента нет → `axioma_regcontent` реализует **минимальную
ручную верификацию**. Delegated roles на клиенте НЕ нужны (упрощает) — только 4 базовые роли. Алгоритм
применения пакета (порядок строгий, любой fail = пакет НЕ применён, транзакция не начата):

```
0. контекст:         верификация — в TUF-репозитории (jurisdiction, channel) пакета (RV-9, §3.2);
                     state ниже = строки regc_tuf_state с этим ключом.
1. verify Root:      threshold root-подписей ≥ порог; version ≥ state.root; not expired.
                     RV-9: ротация принимается ТОЛЬКО при ≥threshold СТАРОГО ∧ ≥threshold НОВОГО набора
                     ключей; клиент, отставший на N версий, верифицирует ВСЕ промежуточные root
                     vN+1..vM по порядку (sequential root chaining).
2. verify Timestamp: подписи; version ≥ state.timestamp (rollback); not expired (freeze).
3. verify Snapshot:  подписи; version ≥ state.snapshot; hash соответствует timestamp-записи.
4. verify Targets:   подписи; RV-9: version И hash targets == значению, зафиксированному в snapshot
                     (mix-and-match защита, не только «≥ персистентного floor»); для пакета —
                     sha256+length против targets-записи (mismatch=reject).
5. schema-validate:  content_schema_version совместим (§3.3)? иначе reject ДО записей.
6. dry-run валидаторы: non-overlap периодов, ставки в диапазонах, valid_from ≥ published_at,
                     jurisdiction резолвится (01 §4.2).
7. APPLY (открыть ОДНУ транзакцию): вставка версий через TemporalRepository (supersede-семантика 01 §3.8).
8. golden-прогон пакета (X6) внутри транзакции: кейсы из golden/ — вход→ожидаемый налог. Fail → rollback.
9. в ТОЙ ЖЕ транзакции: запись regc_apply_log (append) + обновление regc_tuf_state (монотонно) → commit.
   RV-9: шаги 7–9 атомарны — иначе crash между commit правил и state-update даёт replay/повторное применение.
```

- **Монотонность персистентна; скоуп угрозы — сетевой/издательский адверсарий (INV-REGC-3, RV-9):**
  `regc_tuf_state` — mutable операционный конфиг на диске клиента → защищает от rollback/freeze/replay по
  каналу доставки, НЕ от локального оператора. Монотонный floor дополнительно **ДЕРИВИРУЕТСЯ при старте**
  из append-only `regc_apply_log` (I2): floor = max applied version — мутация/подмена `regc_tuf_state`
  floor не откатывает. Честная оговорка: restore backup'а ВСЕЙ БД переоткрывает окно rollback; детект —
  server-side reconciliation в online-контурах; в air-gap — документированный предел (оператор-как-
  адверсарий → threat-model STRIDE, держатель 00 §12.2). Урок CVE-2025-2888: не кэшировать отклонённые/
  expired метаданные как авторитетные (R8 §1).
- **RV-9: freeze-защита офлайн — advisory, не криптографическая.** Клиент персистит max-seen-timestamp
  и отклоняет метаданные с expiry раньше него; но в офлайн/air-gap «свежесть» недоказуема —
  staleness-баннер (§8) = advisory-механизм.
- **SQLite (standalone/POS)**: apply-транзакция блокирует постинг на своё время (один писатель, §3.8/01);
  планируется в idle-окно (вне смены AiResto; транзакция < 5 c — 01 §9.4); при недоступности окна —
  отложенный apply + баннер (01 §4.4).
- Крипта: **RV-9: ed25519 — контрактная схема подписи signer↔клиент** (pure-Dart verify доступен —
  подтверждено live 2026-07-08); signer (python-tuf/go-tuf) обязан генерить ed25519-ключи; типы ключей
  вне контракта запрещены. FFI — опция позже для тяжёлой крипты (R8 §1). **Верификация подписи — не «на
  веру»**: реализуется явно, покрывается тестами (SP-21).

---

## 4. Law Watch Agent — пайплайн X2 (Stages 0–6)

Канон — R5 §3.2 (диаграмма). Здесь — детализация с параметризацией страной и 2026-фактами R8.

### 4.1 Stage 0 — Sources (детерминированный сбор, без LLM; параметризуется страной)

- **РФ-инстанс** (per-source адаптеры в `collectors/`):
  - `pravo.gov.ru`: RSS-триггер + Open Data CSV (30/90/360 дней) + API-детализация. **Верифицирован LIVE**
    (V1: CSV обновлены 07.07.2026).
  - `api.duma.gov.ru`: `search.json` по налоговым комитетам/тематике. **⚠ Fallback обязателен** — с
    01.01.2026 часть методов (поиск по законопроектам) временно недоступна (V1) → fallback на **RSS без
    ключа / веб-СОЗД**. Лимит 50 000 req/сутки, RSS без ключа (V1).
  - `regulation.gov.ru`: `npalist` XML (проекты НПА).
  - `nalog.gov.ru`: скрейпер новостей `rnXX/news` + сервис имущественных ставок (структура «налог/год/
    субъект/муниципалитет» — подтверждает jurisdiction-модель, R5 §6.3).
  - Региональные порталы: `pravo.gov.ru` региональный контур по субъектам.
- **Параметризация страной (INV-REGC-8):** для T2 адаптеры источников — свои (национальный правовой портал,
  парламент, налоговый орган); интерфейс collector'а стабилен, реализация per-страна. Формат snapshot —
  общий. `trackerStatus` законопроекта (РФ: «подписан Президентом») даёт **lead time** — грузить будущую
  версию правила заранее (knowledge time, R-11).

### 4.2 Stage 1 — Ingest & Normalize

- Дедупликация по `EoNumber`/ID; выкачка PDF/HTML; text-extraction (+OCR для сканов).
- Канонизация: документ → **адресуемые юниты** (статья/пункт) — вход для structural diff.
- **Snapshot-хранилище всех редакций** — append-only (как JournalEntry; никогда не мутируем прошлую
  редакцию). Обеспечивает citation cross-check (R8 §2 — цитируемая статья обязана совпасть с retrieved).

### 4.3 Stage 2 — Relevance filter (дёшево, ~95% отсев)

- Каскад: **rule-based** (тип органа, ключевые слова НК/ККТ/УСН/страховые взносы/54-ФЗ/МРОТ) → **cheap-LLM
  классификатор тем** {налоги, ККТ/фискализация, учёт, отчётность, МСБ-режимы, общепит, торговля} → score.
- **FN-контроль (риск):** еженедельный **sampling отсева** — отброшенное перепроверяется выборкой (пропуск
  релевантного закона = R-11). Метрика recall отсева мониторится (§9).

### 4.4 Stage 3 — Structural diff

- Новая редакция vs предыдущий snapshot → изменённые юниты (added/modified/repealed).
- **В LLM идут ТОЛЬКО diff-фрагменты + узкий контекст** — ключевая митигация галлюцинаций (R8 §2:
  retrieval-centric + structural diff резко снижает поверхность ошибки; citation cross-check возможен).

### 4.5 Stage 4 — LLM extraction (schema-constrained)

- **Constrained decoding гарантирует валидный JSON по схеме** (R8 §2: Outlines/XGrammar/strict-mode зрелы
  2026) — но **синтаксис ≠ семантика**. Три прохода:
  - Pass 1: классификация изменения (`new`/`amendment`/`repeal`/`clarification`).
  - Pass 2: экстракция `RuleChange`-объектов по JSON-схеме (§4.5.1).
  - Pass 3: нормализация значений (даты, деньги в minor units per currency, ОКВЭД/ISIC, ОКТМО).
- **Валидаторы (детерминированные, после LLM):** schema-check, диапазоны ставок, `valid_from ≥ published_at`,
  регион-код существует, ссылки резолвятся, сумма ступеней шкалы. RV-9: legal-anchor не только «резолвится» —
  **кросс-чекается с source-unit структурного diff**, вызвавшего экстракцию (anchor обязан указывать в
  изменённый юнит; INV-REGC-5).
- **Ensemble (R8 §2):** независимая мульти-модельная экстракция + agreement-flagging; дешёвая модель —
  первый проход, премиальная — подтверждение. RV-9: ensemble гоняется на **всех auto-eligible items**
  (не по LLM-метке impact). Расхождение → обязательный human.
- **RV-9: `impact` — ДЕТЕРМИНИРОВАННЫЙ post-LLM классификатор, не LLM-поле.** Классификация по таксономии
  §4.5.1: любой rate/threshold/deadline/penalty-параметр = high by construction; параметр вне известной
  таксономии = high (fail-safe). LLM проставляет только `confidence_model`. Иначе mislabeled high-impact
  item авто-апрувился бы в §5.2. Оба поля → вход routing'а Stage 5.

#### 4.5.1 Схема RuleChange (канон — R5 §3.3; payload = строка темпоральной таблицы 01 §3.8)

Ключевые поля: `change_id`, `source{doc_eo_number, unit, url, published_at}`, `change_type`, `domain`
(таксономия параметров), `parameter`, `old_value`/`new_value` (typed: percent/money-minor/int), `valid_from`/
`valid_to`, `jurisdiction{level: federal|region|municipality, region_code, oktmo}`, `conditions[]` (DSL-
предикаты **фиксированной грамматики** — закрытый набор: `taxpayer.kind`/`okved in_prefix`/
`registered_after`…; RV-9: произвольные выражения из контента запрещены, INV-REGC-1; региональные льготы
**не выражаются плоской таблицей**, R5 §6.4), `impact` (high|medium|low), `confidence_model`, `review{status, reviewer,
reviewed_at}`. **Каждый RuleChange = вставка версии** (`op: append|supersede`, `supersedes: [ids]`) — UPDATE
существующих периодов не существует by construction (P-RC5, 01 §4.1).

> Таксономия `domain/parameter` (стартовый набор РФ): ставки УСН (оба объекта), патент (потенц. доход по
> видам), НДС (ставки, льготы общепита), страховые взносы (тарифы, предельные базы), НДФЛ (шкала), МРОТ,
> лимиты УСН/ПСН, торговый сбор, ККТ/54-ФЗ (реквизиты чека, ФФД), сроки отчётности/уплаты ЕНС, налоговые
> каникулы. **Первый боевой тест knowledge time** — реформа НДС-2026 (22%, УСН-НДС порог 60→20 млн с
> 01.01.2026; ступени перенесены на 2030/2031, № 228-ФЗ; 00 §10) — «уже принятое будущее» грузится заранее.

### 4.6 Stage 5 — Human validation (routing по impact) → §5

Детально в §5 (review-UI). Правило маршрутизации (INV-REGC-4): **high-impact — всегда человек;
low-impact — автоапрув + sampling-аудит**; всё с `confidence_model` ниже порога — на человека независимо от
impact.

### 4.7 Stage 6 — Package & publish

- Approved RuleChanges → сборка `.atcp` (01 §4.1: `manifest.json` + `rules/*.jsonl` + `dictionaries/` +
  `golden/` + `release-notes.md` + `provenance.jsonl`).
- **provenance.jsonl** per-rule: `eo_number`, reviewer, timestamps, confidence — доказательная база ToS
  (claim-процедура R5 §5.3 п.7-8) и legal-anchor drill (P-RC7).
- Подпись (signer, §6) → публикация в канал (§3.2). **Исправление ошибки = supersedes-пакет** (append
  новых версий), не удаление (P-RC5; R-14 — клиент не применит зафейленный golden-пакет).

---

## 5. Review-UI (X3, human-in-the-loop)

Канон паттернов — R8 §3 (Perplexity LIVE). Под PDP (06): доступ к review-UI — ability контент-редактора/
релиз-инженера; действия аудируются (`sys_audit_record`).

### 5.1 Layout и действия

- **Side-by-side (R8 §3):** панель оригинала НПА (подсвеченный diff-юнит) ↔ панель предложенного RuleChange
  (поля + `confidence` + `impact`). Выбор поля подсвечивает сегмент-источник.
- **Inline before/after diff:** `old_value`→`new_value`, акцент на локальные изменения (числа/даты) — плотный
  diff перегружает (R8 §3).
- **Действия:** `accept` / `correct`(редактирование поля) / `reject`, на уровне поля И записи, с reason-code.
- **Keyboard-first triage** (R8 §3: паттерн Prodigy/Label Studio) — accept/reject/next горячими; batch-view
  для однотипных low-impact, single-item deep-review для high-impact.

### 5.2 Confidence-threshold routing (R8 §3)

Порог — **governance-решение по business-cost, не только ROC**. Очереди:

| Очередь | Условие | Действие |
|:---|:---|:---|
| **A (auto)** | low-impact (по детерминированной таксономии §4.5.1) **И** `confidence` > порог(A) | автоапрув; **sampling-аудит 1–5%** — RV-9: стратификация частично по **детерминированному домену** (high-impact домены — 100% ревью до замера SP-22), не только по LLM-меткам; oversample edge/high-value |
| **B (quick)** | medium-impact или средний confidence | быстрый human-review |
| **C (deep)** | **high-impact** (ставка/порог/срок/санкция) **ИЛИ** `confidence` < порог(C) **ИЛИ** ensemble-расхождение | обязательный human-decision; для критичного — **double-review** + adjudicator (R8 §3) |

- **Escalation-правило:** пауза автоапрува при rejection-rate auto-очереди > 5% за 48 ч **ИЛИ** по
  rolling-окну последних N пакетов (RV-9: низкий трафик не размывает метрику; R8 §3) → всё на человека
  до разбора.
- **RV-9: гейт включения очереди A.** Auto-approve включается только по результату SP-22: measured
  per-field P/R **+ recall high-impact-классификации ≥ 0.99** на gold-set; до замера — ВСЁ через человека.
- Валидатор сверяется с СПС (**своя** подписка Гарант/К+) — законно как справочный канал (P-RC3).

### 5.3 Feedback-loop → eval-set (вход X6)

- **Каждая правка reviewer'а — training-сигнал**, не терминальный фикс (R8 §3): correction логируется,
  пополняет **gold-standard eval-set** (X6), тюнит промпты (с regression-protection).
- Мониторинг **human–model agreement rate** во времени, **per field-type** (ставки vs пороги vs даты — R8
  §2/§3): падение agreement = сигнал дрейфа модели/источника.

---

## 6. Key ceremony + подписание (X4) — формализация ADR-016

**Решение (D62/ADR-016 финализируется этой фазой из draft 01 §4.2/§11).** Enforced на издателе
(`axioma_regcloud/signer`); клиент проверяет результат (§3.4).

### 6.1 Церемония и хранение ключей (R8 §1)

- **Root offline:** генерация в изолированной среде (air-gap/HSM), высокая энтропия, tamper-resistant
  хранение, разделение обязанностей (крипто-офицер ≠ аудитор). Backup — зашифрованный air-gap.
- **Threshold (m-of-n):**
  - **root:** целевая **2-из-3** (n ≥ 3); хранится offline, извлекается только на церемонию.
  - **targets:** целевая **2-из-3** (контент-редактор + релиз-инженер + резерв) — «четыре глаза» на
    криптографическом уровне для stable-канала.
  - **snapshot/timestamp:** 1-из-1, автоматические, частая ротация, короткий expiry (§3.1).
- **Bus factor = 1 (старт, честно):** временно **1-из-2** для root/targets (один maintainer + один offline-
  резервный ключ). RV-9: пересмотр привязан к **блокирующему гейту**, не к дате: переход на **2-из-3 — ДО
  первого платящего on-prem/standalone клиента** (второй maintainer — способ, гейт — дедлайн; R-7/R-15).
  Компромисс зафиксирован в ADR-016 (не скрыт).

### 6.2 Ротация и компрометация (R8 §1)

| Событие | Процедура |
|:---|:---|
| **Плановая ротация** | timestamp/snapshot — регулярно; targets — периодически; **root — редко, церемонией**: RV-9 — новый root принимается при **≥threshold СТАРОГО ∧ ≥threshold НОВОГО** набора ключей; отставшие клиенты верифицируют промежуточные root последовательно (§3.4 шаг 1); затем старый ретайрится |
| **Компрометация targets-ключа K1** | RV-9: удалить keyid может только root — **root выпускает новый root.json без K1** (version-bump, через chaining); до его доставки клиенты принимают K1-подписи — **окно компрометации**; root-доверие цело; выпуск нового targets-ключа |
| **Компрометация root** | церемония с backup/surviving root-ключами; при потере ВСЕХ root — **out-of-band редистрибуция** нового `root.json` клиентам (переустановка pinned-корня). RV-9: при 1-из-2 компрометация уже ОДНОГО root-ключа **невосстановима in-band** (атакующий сам набирает threshold) → fleet-wide out-of-band редистрибуция — документированная цена bootstrap-фазы |
| **Ошибочный подписанный пакет** (R-14) | supersedes-пакет (P-RC5) + Retroactive Change Playbook (P7); клиент не применит зафейленный golden; sampling-аудит автоапрувов |

- **Против компрометации всем клиентам (R-15):** TUF root offline + threshold (даже временный 1-из-2
  честно) + timestamp против freeze/replay. Подпись **не спасает от ошибки контента** → golden-тесты в
  пакете + human-in-the-loop high-impact — вторая линия (R-14).

---

## 7. Golden corpus + eval-set (X6)

Две разные вещи, обе обязательны:

| Артефакт | Где живёт | Назначение |
|:---|:---|:---|
| **Golden-корпус («закон как тест»)** | **в каждом `.atcp`** (`golden/*.cases.jsonl`, 01 §4.1) | вход→ожидаемый налог; **исполняется КЛИЕНТОМ после применения пакета** (§3.4 шаг 8); fail = откат → клиент не считает по битому правилу (R-14) |
| **Gold-standard eval-set** | в сервисе (`axioma_regcloud/eval`) | 200–300 размеченных изменений (R5/R8); измеряет качество **LLM-экстрактора** per-field precision/recall; растёт из правок reviewer'а (§5.3) |

- **Замер реального F1 (SP-22):** tax-статут-специфичного бенчмарка НЕ существует (R8 §2) — цифра ~0.7
  экстраполирована; собственный gold-set даёт **измеренный** per-field P/R на РФ-налоговых нормах (UV-6).
- **RV-9: SP-22 = гейт auto-approve.** Включение очереди A (§5.2) — только по measured per-field P/R +
  recall high-impact-классификации ≥ 0.99 на gold-set; до замера — всё через человека.
- **Agreement-rate monitoring:** human↔model во времени (§5.3) — прод-метрика дрейфа.
- **Risk-weighted scoring (R8 §2):** ошибка `valid_from`/effective-date весит тяжелее — регуляторный lag
  (R-11) опаснее мелкой неточности.

---

## 8. Биллинг-entitlements (X7)

**Решение (D66/ADR-078):** модель **B** (00 §11.4 — рекомендация): контент включён в SaaS-тарифы + отдельный
SKU для on-prem/standalone.

- **Entitlement-механизм:** подписка на контент = entitlement per (org, jurisdiction, channel[,
  region_scope]) (RV-9: имя унифицировано с колонкой Δ01-10).
  **Форма ключа (PF-1, канон):** уникальность = `(org, jurisdiction, channel, region_scope)`, где
  `region_scope` — **NULL-компонента уникальности**: `region_scope=NULL` (федеральный скоуп) —
  полноправное значение ключа, а не «нет строки»; региональная подписка — отдельная строка с непустым
  `region_scope`. На PG уникальность с NULL — через `UNIQUE NULLS NOT DISTINCT` (PG 15+; или
  COALESCE-выражение), на SQLite — expression-индекс;
  один и тот же скоуп не задваивается. Зеркальный канон — 13 §6.
  Связан с `regc_channel_subscription` (Δ01-10) и `ShellCapabilities.entitlementCaps` (04 §2.1 — стадия S5).
- **[Несущее — этика при неуплате, INV-REGC-9]:** entitlement-lapse → **последний применённый контент
  остаётся read-only** (клиент продолжает считать по нему), **обновления прекращаются**, показывается
  **staleness-баннер**. Уже применённые правила **НИКОГДА не стираются** (это данные клиента, не наши). Мягкий
  рычаг продления, а не выключатель (00 §11.4-B; повторяет 1С:ИТС-паттерн).
- **RV-9: flip-side read-only.** Lapse переносит **compliance-риск на клиента** — он считает по устаревшим
  правилам. High-impact `urgent`-пакет, доступный, но не применённый после `valid_from` → **hard-surface
  предупреждение**: блокирующий диалог при старте, не только баннер — в т.ч. при lapse. Оговорка к
  INV-REGC-6: офлайн/lapsed клиент не получает и supersede-фиксы ошибок контента — устаревание включает
  неисправленные ошибки.
- **Staleness ↔ entitlement:** баннер «контент старше N дней» (01 §4.4) усиливается при истечении подписки;
  ToS-claim действует **только при актуальных пакетах** (R5 §5.3 п.7 — `regc_apply_log` = доказательство).
- **Цена SKU X7** — `[UNVERIFIED]` (00 §12.2: ориентир доля от 1С:ИТС; после unit-economics) → детальная
  тарификация в **Фазе 13 (Licensing & Billing)**, эта фаза даёт только entitlement-контракт и этику.
- Полная механика лицензий/anti-tamper/RegHub-эквайринг — **F-13** (не здесь; §13 F-10.4).

---

## 9. Ops-контур + SLA (X8)

### 9.1 Каденция и SLA

| Параметр | Значение | Источник |
|:---|:---|:---|
| **baseline `stable`** | раз в 2 недели (модель Sovos) | R5 §4/§6.6 |
| **`urgent` out-of-band** | при срочном изменении (закон принят, вступает скоро) | R-11 |
| **SLA доставки** | целевое окно от публикации закона до доступности пакета в канале; жёстче для high-impact | X8; SP-23 калибрует |
| **Lead time** | трекинг законопроектов (статус «подписан Президентом», api.duma) → пакет ДО вступления в силу | R5 §6.6; knowledge time |

### 9.2 Мониторинг источников и unit-economics

- **Source-health (риск R-11):** активный мониторинг доступности источников — **api.duma периодически на
  техработах** (V1!); падение источника → алерт + fallback-канал (§4.1). Мониторинг Regulatory Cloud
  источников — часть Observability (00 §8/RUNBOOK F-12 — там телеметрия контура).
- **Unit-economics прогонов (R-9, R5 §6.7):** источники бесплатны; OPEX = (а) LLM-экстракция —
  минимизирована diff-подходом (§4.4) + relevance-отсевом ~95% (§4.3); (б) **человек-валидатор** —
  единственный существенный OPEX (на старте — основатель + парт-тайм консультант, 00 §11.6). Метрика:
  стоимость прогона per baseline-цикл; при росте — расширять регионы по платящему спросу (R-9 митигация).
- **Content-ops burden (R-9):** ~34 ФЗ/год + региональщина; solo+LLM может не успевать → MVP-скоуп контента
  = федеральный + 1–2 региона; каденция 2 нед; расширение — по спросу.

---

## 10. Параметризация страной (T2)

**Решение (D65/ADR-077):** конвейер параметризуется страной; формат `.atcp` уже вендор- и страно-нейтрален
(07 §2.4, 00 §11.4-C). **T2 = новый инстанс конвейера, НЕ переделка формата и НЕ изменение клиентского
контракта** (INV-REGC-8).

| Что параметризуется | РФ-инстанс | T2 (KZ/BY/UZ — по customer discovery) |
|:---|:---|:---|
| **Источники (Stage 0)** | pravo.gov.ru / api.duma / regulation / nalog | национальный правовой портал / парламент / налоговый орган; адаптер per-страна (§4.1) |
| **Валидаторы (Stage 4)** | диапазоны РФ-ставок, ОКВЭД/ОКТМО, ЕНС-сроки | национальные справочники (ISIC/местные коды), национальный календарь |
| **Консультант (Stage 5)** | РФ налоговый консультант | национальный эксперт |
| **jurisdiction в `.atcp`** | `ru`-поддерево (07 §2.3) | ISO-код страны; `scope` относителен к `jurisdiction` |
| **Каналы** | `stable/urgent` × `ru` | `stable/urgent` × `<country>` (клиент подписан на свои org-страны) |
| **golden/eval** | РФ-кейсы | национальные кейсы |

- **Что НЕ меняется:** формат `.atcp`, схема RuleChange, TUF-механика, клиент `axioma_regcontent`, темпоральная
  модель. Org — одна страна (07 §2.2); мультистрановая инсталляция держит пакеты разных стран одновременно
  (§3.2).
- **T2 не добавляет работ сейчас** (07 §2.4) — фиксируется как требование к дизайну; технический вход — 07
  §8/§11.5 + этот §10. Выбор конкретной T2 — открытый вопрос 00 §12.2 (после MVP, customer discovery).

---

## 11. Инварианты и спайки

### 11.1 Инварианты фазы (семейство INV-REGC-*; канон — этот док)

| ID | Инвариант | Enforcement-якорь |
|:--|:---|:---|
| **INV-REGC-1** | Пакет — только данные; клиент не исполняет ничего из пакета (P9). RV-9: «данные» = ограниченная 3-слойная formula-модель (таблица/шкала/именованные функции — 01) + **фиксированная грамматика** `conditions[]`-предикатов (§4.5.1); произвольные выражения из контента запрещены; formula-слой — единственное аудируемое исключение, названное явно | формат `.atcp` = данные; закрытая грамматика в schema-validate (§3.4 шаг 5); отсутствие code-eval пути в `axioma_regcontent`; code-review |
| **INV-REGC-2** | Применение только после verify(TUF)→schema→dry-run→**golden-прогон**; любой fail = не применён (транзакция не начата/откачена) | §3.4 алгоритм; контракт-тест `regcontent` (SP-21) |
| **INV-REGC-3** | TUF-state **монотонен и персистентен против сетевого/издательского адверсария** (RV-9): reject version < принятой (rollback) и expired (freeze), в т.ч. офлайн и через рестарт; floor дополнительно деривируется при старте из append-only `regc_apply_log`; backup-restore всей БД — документированный предел (детект: server-side reconciliation online; air-gap → STRIDE, 00 §12.2) | `regc_tuf_state` per (role, jurisdiction, channel) (Δ01-10) + верификатор §3.4 + floor-derivation из `regc_apply_log`; property-тест монотонности (SP-21) |
| **INV-REGC-4** | High-impact RuleChange не публикуется без human accept; LLM = кандидат; auto-approve только low-impact + sampling-аудит. RV-9: **high-impact определяется детерминированной таксономией §4.5.1, не моделью**; включение auto-approve гейтится SP-22 | routing §5.2; детерминированный impact-классификатор (§4.5); review-workflow сервиса; аудит `sys_audit_record` |
| **INV-REGC-5** | Каждое правило несёт legal anchor (`eo_number` + unit) в provenance | packager §4.7; schema RuleChange обязательное `source`; RV-9: валидатор кросс-чекает anchor с source-unit структурного diff (§4.5) |
| **INV-REGC-6** | Исправление контента = supersedes-пакет (append), не мутация/удаление применённого правила. RV-9-оговорка: офлайн/lapsed клиент supersede-фикс не получает (§8) | §4.7; согл. I2 (01 §3.8); формат `op: append\|supersede` |
| **INV-REGC-7** | RV-9 (restate): threshold ≥ 2 для stable-канала — **target-state свойство** с блокирующим гейтом «до первого платящего on-prem/standalone» (§6.1); bootstrap-период 1-из-2 — документированное исключение, не нарушение; root offline — всегда; ни один одиночный targets-ключ не публикует stable в целевой схеме | signer §6; TUF threshold-метаданные; клиент проверяет порог (§3.4); гейт — ADR-016 |
| **INV-REGC-8** | Конвейер параметризован страной (источники/валидаторы/консультант per jurisdiction); формат нейтрален; T2 не меняет клиентский контракт | §10; интерфейс collector/validator; клиент не знает про страну сверх подписки |
| **INV-REGC-9** | Entitlement-lapse → контент read-only (последний применённый остаётся), обновления стоп, staleness-баннер; применённые правила не стираются. RV-9: compliance-риск при lapse — на клиенте; неприменённый high-impact `urgent` после `valid_from` → блокирующий диалог (hard-surface), даже при lapse | §8; entitlement-мост (04 §2.1); `regc_apply_log` неизменен |

> Семейство `INV-REGC-*` — отдельное; не рантайм-проверки, а свойства формата/пайплайна/подписи +
> контракт/property-тесты. Не путать с I1–I12 (схема) — INV-REGC опирается на них (append-only I2).

### 11.2 Тайм-гейтовый item X5 (baseline-контент) — вынесен явно

**X5 (Baseline Content Pack RU-2026) — НЕ обычный проектный item, а календарное окно** (00 §8, R-9, §11.6):
недели ручного контент-инжиниринга. Downstream-зависимость: **M3.8 (налоговый календарь) без X5 пуст**;
IT-9 обязан закрыть X5 до IT-10/M3.8 (00 §9). Поэтому X5 на статус-борде — **собственная строка**, честно
открытая, пока контент не написан и не отревьюен (пайплайн-кандидаты + консультант high-impact, 00 §11.6-в+б).
**Объём оценить ДО обещаний клиентам** (R-9). Golden-кейсы пишутся одновременно с правилами (X6).

### 11.3 Спайки (риск-первыми)

| SP | Что доказать | Зелёный критерий |
|:--|:---|:---|
| **SP-21** | Клиентская TUF-верификация в Dart без нативной либы (root/timestamp/snapshot/targets + rollback/freeze через рестарт на `regc_tuf_state`) | подделанный/откаченный/expired пакет ОТКЛОНЁН; валидный применён; монотонность переживает рестарт; подпись реально проверяется (не заглушка) |
| **SP-22** | Реальный F1 schema-constrained экстракции на РФ-налоговых нормах (нет tax-бенчмарка — R8/UV-6) | gold-set 200–300 размечен; measured per-field P/R по ставкам/порогам/датам; high-impact ensemble-расхождение → флаг на человека работает |
| **SP-23** | Надёжность source-адаптеров + relevance-каскад (api.duma fallback; ~95% отсев без потери релевантного) | api.duma-падение → fallback-канал даёт данные; FN-sampling отсева recall выше порога; structural-diff корректно ловит added/modified/repealed на реальных редакциях |

---

## 12. Ретро-дельты (НОРМАТИВНЫЙ канон; в доках-целях — маркеры сюда)

Конвенция как 07/08/09: этот раздел — единственный канон намерения; при расхождении инлайн-текста —
канон здесь. Дельты фазы 10 → доки 01 (`Δ01-10`) и 02 (`Δ02-8`).

### 12.1 Схема (01) — Δ01-10

| Δ | Правка |
|:--|:--|
| **Δ01-10** | Клиентское семейство `regc_*` дополняется двумя **операционными** (не несущими, не audit-class) таблицами поверх существующих `regc_package`/`regc_apply_log` (01 §4.3): **`regc_tuf_state`** (RV-9: **PK = (`role`, `jurisdiction`, `channel`)** — отдельный TUF-репозиторий per (jurisdiction, channel), свой pinned root, §3.2; `role` root/timestamp/snapshot/targets, `version INT`, `expires_at`, `raw_meta`, `verified_at`) — персист TUF-метаданных для rollback/freeze/replay-защиты через рестарт и офлайн (§3.4; INV-REGC-3; RV-9: floor дополнительно деривируется из `regc_apply_log` при старте); **монотонный version-guard в app-логике** (не CHECK — версии растут, но mutable-строка current-state, обновляется при принятии новой метадаты). **`regc_channel_subscription`** (`org_id` FK, `jurisdiction`, `channel` stable\|urgent, `region_scope NULL`, `entitlement_ref NULL`) — на какие каналы подписан клиент (§3.2/§8; регионы присутствия — 01 §9.4/00 §12.2 ОКТМО; PF-1: голый «§9.4» был битым). Обе — **операционный конфиг** (не финанс/темпорал → mutable допустимо, DoD 07 §10.4 carve-out: не несущие). Ключи — ULID (ADR-023). Канон — 10 §3.4/§8. Маркер в 01 → §11. |

### 12.2 Топология кода (02) — Δ02-8

| Δ | Правка |
|:--|:--|
| **Δ02-8** | (1) `axioma_regcontent` (клиент №15) += сублой **`tuf/`** — ручная минимальная верификация метаданных (**нет Dart-native TUF**, R8 §1): root/timestamp/snapshot/targets, threshold, монотонность на `regc_tuf_state` (§3.4) — и сублой **`subscription/`** (каналы §3.2). Модуль НЕ новый (№15 как был). (2) Публикатор **`axioma_regcloud`** (02 §пакеты — приватный, «Dart + инфра») формализован как сервис-конвейер: сублои `collectors/ingest/relevance/diff/extraction/review/packager/signer/distribution/eval/ops` (§2.2). **`axioma_regcloud` — вне клиентского графа зависимостей (02 §3.1) и НЕ один из 16 SDK-модулей** (publisher-инфра) → **16 = 16 сохраняется**. Signer — python-tuf/go-tuf (R8). Contracts/ остаётся 5. Единственные контрактные швы издатель↔клиент: формат `.atcp` (01 §4), схема RuleChange (§4.5.1), TUF-метаданные (§3.1). Канон — 10 §2. Маркер в 02 → §11. |

### 12.3 00 MASTER (обязательная часть фазы)

Внесены этой фазой в `00_MASTER_PLAN_V3.md`:
- **§2.3 фаза-таблица:** `10` вынесен из backlog-строки в собственную строку (draft-for-review); backlog
  сокращён до 11/12/13.
- **§3.2 решения D60–D67** (маппинг на ADR — §14).
- **§3.3 ADR-реестр:** **ADR-016** переведён из «☐ draft» в «✅ формализован (10 §6/§14)»; указатель
  `ADR-074..078 — 10_… §14`; амендмент ADR-009 (страновая ось lane уже была Δ01-2 — подтверждается).
- **§3.4 реестр инвариантов:** группа «Regulatory Cloud» = `INV-REGC-1..9`, канон `10_… §11`.
- **§8 Этап X:** вехи X1–X8 получают указатель на детальный дизайн 10; **X5 — тайм-гейтовый item** (§11.2);
  спайки **SP-21/SP-22/SP-23** (после SP-20).
- **§12.3 UNVERIFIED:** **UV-6** (реальный F1 schema-constrained экстракции на РФ-налоговых нормах — tax-
  специфичного бенчмарка нет, R8 §2; держатель — SP-22).
- **§13 провенанс:** строка фазы 10.

### 12.4 Статус внесения
Δ01-10 ✅ инлайн 01 · Δ02-8 ✅ инлайн 02 · 00-дельты ✅ · RUNBOOK F-10 ✅.

---

## 13. Обсуждение (развилки — закрыты решением, не вопросом)

- **F-10.1 — TUF-клиент: своя реализация vs FFI к нативной либе.** Нативного Dart TUF нет (R8). FFI к tough/
  python-tuf добавляет нативную зависимость в клиентскую сборку (тяжело для standalone/desktop). **Решение
  (D61):** минимальная **ручная** верификация в Dart (нужны только 4 базовые роли, delegated не нужны на
  клиенте) — тонко, тестируемо (SP-21); FFI — опция позже, если понадобится тяжёлая крипта. Signer издателя —
  python-tuf/go-tuf (там делегирование и зрелость уместны).
- **F-10.2 — `axioma_regcloud`: модуль SDK vs отдельный сервис.** Рассмотрено включение пайплайна в SDK.
  **Отклонено (D60):** держит секреты (signing-ключи), тяжёлые зависимости (LLM/скрейперы), human-workflow —
  всё это не должно попадать в клиентскую сборку; клиенту нужен только контракт формата + верификация. 16 = 16
  (regcloud вне SDK-счётчика).
- **F-10.3 — auto-approve контента вообще.** Развилка «пускать ли low-impact без человека». **Решение (D64):**
  да, но **только low-impact + confidence выше порога + sampling-аудит 1–5% + escalation при rejection > 5%**
  (R8 §3); high-impact — всегда человек. Полный ручной режим не масштабируется (R-9); полный авто — недопустим
  (R-14, hallucination 58–88% R8 §2). RV-9: `impact` — детерминированная таксономия (§4.5), не LLM-метка;
  включение auto-approve гейтится замером SP-22 (§5.2).
- **F-10.4 — детальная тарификация X7 здесь или в F-13.** **Решение (D66):** эта фаза даёт entitlement-
  контракт + этику read-only-при-неуплате (INV-REGC-9); цена/anti-tamper/эквайринг/RegHub-комиссия — **F-13**
  (Licensing & Billing), где закрывается UV-1/UV-2 и опорное D по комиссии. Не дублируем.
- **F-10.5 — threshold при bus factor = 1.** Идеал 2-из-3 недостижим при одном maintainer. **Решение (D62):**
  временно **1-из-2** (maintainer + offline-резерв) — честный компромисс, не скрытый (R-15). RV-9: пересмотр =
  **блокирующий гейт** «2-из-3 до первого платящего on-prem/standalone клиента» (§6.1), не календарная дата;
  цена bootstrap: компрометация одного root-ключа невосстановима in-band (§6.2). Root всё равно offline.
- **F-10.6 — гарантия точности (Accuracy Guarantee) сейчас или позже.** Avalara-паттерн (компенсация пеней с
  капом 12 мес). **Решение:** **deferred** (00 §10, M3.11) — вводить после стабилизации пайплайна (возможно со
  страхованием проф. ответственности); MVP ToS = дисклеймер + cap + «гарантия только при актуальных пакетах».
  Не критпуть Этапа X.

---

## 14. Новые ADR (проекты)

| ADR | Название | Решение | Блокирует |
|:--|:--|:--|:--|
| **ADR-016** (формализуется; **amended RV-9**) | Regulatory Content Pack + Key Ceremony | `.atcp`-формат (01 §4) + TUF на данные + **клиентская ручная верификация** (нет Dart-native, R8) с персистом `regc_tuf_state` + **key ceremony** (root offline; threshold целевая 2-из-3, старт 1-из-2; ротация/компрометация §6). RV-9: **TUF-репозиторий per (jurisdiction, channel)**, свой pinned root (§3.2); ротация root — ≥threshold старого ∧ нового + sequential chaining; при 1-из-2 компрометация одного root-ключа невосстановима in-band → fleet-wide out-of-band редистрибуция (документированная цена bootstrap); гейт 2-из-3 — **до первого платящего on-prem/standalone**; **ed25519** — контрактная схема подписи | Этап X; клиент `axioma_regcontent`; signer |
| **ADR-074** | Publisher/Client Boundary (`axioma_regcloud` вне SDK) | Regulatory Cloud = приватный сервис-издатель вне репо продуктов и вне 16 SDK-модулей (16=16); клиент получает только подписанные ДАННЫЕ (P9); контрактные швы = формат/RuleChange/TUF-метаданные | §2; топология 02 §3.1 |
| **ADR-075** | Law Watch Agent Pipeline (Stages 0–6) | детерминированный сбор (per-страна, с fallback) → relevance-каскад → structural diff → **schema-constrained LLM = кандидат** → валидаторы → routing по impact → подпись; LLM НИКОГДА не финал на high-impact; retrieval-centric + diff как митигация галлюцинаций | §4; SP-22/SP-23 |
| **ADR-076** | Human-in-the-Loop Review + Confidence Routing | review-UI side-by-side/accept-correct-reject; очереди A(auto low-impact + sampling 1–5%)/B(quick)/C(high-impact→human, критичное→double-review); escalation rejection>5%/48ч; правки→eval-set; agreement-rate monitoring | §5; §7 (X6) |
| **ADR-077** | Country-Parameterized Conveyor | конвейер per-страна (источники/валидаторы/консультант/golden); формат `.atcp` нейтрален; **T2 = новый инстанс, не переделка формата и не изменение клиентского контракта**; org — одна страна | §10; 07 §2.4; T2 |
| **ADR-078** | Content Entitlements & Staleness | биллинг-B (контент в SaaS-тарифах + SKU on-prem); **entitlement-lapse → read-only последний контент, обновления стоп, staleness-баннер; применённые правила не стираются**; staleness↔entitlement; детальная тарификация → F-13 | §8; 04 §2.1; F-13 |

Амендмент существующего: **ADR-009** (страновая ось version-lane `contentPackVersion` — уже внесена Δ01-2
Фазы 07; фаза 10 подтверждает per-(jurisdiction, channel)). Регистрируется в 00 §3.3 приписыванием к
указателю, не правкой оригинальных строк (конвенция 00). ADR-010 (вендорский актор Law Watch) —
подтверждается, не меняется.

## 15. Провенанс

| Блок | Основа |
|:--|:--|
| D60–D67, ADR-016(формализация)/ADR-074..078, SP-21/22/23, INV-REGC-1..9, Δ01-10/Δ02-8 | `10_Regulatory_Cloud.md` (Фаза 10); `research/R5_law_monitoring.md` (V1-верифицирован 2026-07-07) + `research/R8_regcloud_2026.md` (3 запроса Perplexity LIVE 2026-07-08 + adversarial); anchor-факты — 01 §4/§3.8, 02 §пакеты/§3.1, 07 §2.3/§2.4/§8, 08 §6.1, 00 §8/§10/§11.4/§11.6/§12 |
| Контент-сервис X1 + TUF (§3) | R5 §4.1/§6 + R8 §1 (TUF-for-data, нет Dart-native → ручная верификация, key management) + 01 §4.1–4.4 |
| Law Watch пайплайн X2 (§4) | R5 §3.1–3.3 (Stages 0–6, RuleChange) + R8 §2 (constrained decoding, F1, retrieval+diff митигация) + V1 (api.duma fallback, источники LIVE) |
| Review-UI X3 (§5) | R8 §3 (side-by-side, accept/correct/reject, confidence-routing, sampling-аудит, feedback-loop, IAA) + R5 §3.2 Stage 5 + 06 (PDP) |
| Key ceremony X4 (§6) | R8 §1 (offline root, m-of-n, ротация/компрометация) + 01 §4.2 + R5 §4.1; риски R-7/R-15 |
| Golden/eval X6 (§7) | R5 §3.2/§6 + R8 §2 (gold-set, per-field P/R, agreement, нет tax-бенчмарка → SP-22/UV-6) |
| Биллинг X7 (§8) | 00 §11.4-B + R5 §4/§5.3 + 04 §2.1 (entitlementCaps); детали → F-13 |
| Ops/SLA X8 (§9) | R5 §4/§6.6–6.7 (Sovos-каденция, unit-economics) + V1 (api.duma техработы) + риски R-9/R-11 |
| Параметризация страной (§10) | 07 §2.2–2.4 + 00 §11.4-C; открытый вопрос T2 (00 §12.2) |
