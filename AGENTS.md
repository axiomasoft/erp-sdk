# AGENTS.md — Axioma Platform ERP SDK (`erp-sdk`)

> **Статус перехода (`v1 Dart → v2 Rust Core`):** Текущие 17 Dart-пакетов в `packages/axioma_*` являются исторической v1-спецификацией и эталоном golden-векторов (`MoneyAllocation`, `CumulativeTargetPoster`, JCS, Paired RLS). Целевая архитектура **Platform ERP SDK v2** строится на **Толстом `Unified Rust Core` + двух ультра-тонких UI-рендерерах (`Thin Flutter Native` + `Thin React 19 Web`)**. Не развивать новый серверный Dart-код в этом репозитории.

---

## 1. Назначение репозитория (Каскад `Platform ERP SDK → Продуктовые SDK`)

**`erp-sdk`** — это **Слой 0 (Базовый платформенный ERP SDK)** экосистемы Axioma. Он предоставляет единый, продуктово- и страново-нейтральный фундамент, поверх которого каскадом строятся самостоятельные вертикальные продукты и их собственные SDK:

```text
Слой 0: erp-sdk (Базовый Platform ERP SDK — 0% бухгалтерии, 0% общепита!)
   ├──► Продукт 1: AiFina + AiFina SDK (Бухгалтерия, Налоги, Финансы, ЗУП, Стройка)
   │       Дописывает только финансы/учёт: ledger, universal tax + packs/<iso>,
   │       assets, treasury, docs, migration-1c, configs/*, GlBalancePublishValidator
   └──► Продукт 2: AiResto + AiResto SDK (Общепит / Ресторанный комплекс)
           Дописывает только ресторанный домен: pos (120 FPS offline), kds,
           ttk (техкарты поверх базового stock), hall, delivery,
           packs/ru-horeca (ЕГАИС/Меркурий/54-ФЗ), TtkRecipePublishValidator
```

### Что ПРИНАДЛЕЖИТ `erp-sdk` (Базовому Platform ERP SDK)
1. **Ядро и примитивы (`Rust Edition 2024`, `#![forbid(unsafe_code)]` в домене):**
   - `core`: `PrefixedUlid` (`ten_`, `org_`, `pty_`, `usr_`, `stk_`, `cmd_`, `cst_`, `ext_`), `Money { minor: i64, currency }` (wire JSON строго `{"currency":"RUB","minor":"1250050"}`, `0` `f32`/`f64`/`double`/`number`), `RationalRate (num, den)` + **явный `RoundingMode` без `Default`**, `QtyScaled11 (i128)`, `QtyMicro (i64)`, `BusinessDate`, RFC 8785 JCS (440 векторов; `serde_jcs 0.1` запрещён), RFC 9457 Problem Details (+ поле `hint`).
   - `ports`: чистые трейты (`CommandBus`, `SemanticQuery`, `UnitOfWork`, `HumanActorProof`, `FileCustodyPort`, `DocumentRenderPort`, `TabularParserPort`, `EntitlementPort`, `EgressPort`, `OutboxPort`) — `0` зависимостей от `axum`/`sqlx`/`rusqlite`/`tokio`.
   - `authz`: 8 ролей, `ActivePersona`, PDP, Adaptive SoD, FLS, `Boundary-Free Payload Law`, `ai_forbidden`, PII Vault (152-ФЗ), `SpotlightingEncoder`, `FrozenPlanBounds`.
2. **Единый Dual-DB и серверно-клиентский рантайм:**
   - `store-pg` (`sqlx 0.9`, `TenantTx` 1-RTT 8-GUC + `pg_advisory_xact_lock_shared`, PG 19 Paired `FORCE RLS` + `axioma_ledger_guard`, `Outbox`, `cmd_receipt`).
   - `store-sqlite` (`rusqlite` + `sqlite3mc 2.7.1` поверх SQLite `>= 3.54 STRICT`, `StorageSafetyGate`, 3-слотовый keystore, `LocalAuthorityAnchor` `seal.jcs`, `VACUUM INTO`, Accounting-Safe Offline Sync).
   - `api` / `server` (`Axum 0.8` + 9-барьерный Tower + `utoipa 6` OpenAPI 3.1 + `rmcp >= 3.12.1` без `chrono` + тикетный WS `/ws/v1/intents`).
   - `wasm-host` (`Wasmtime >= 49.0.3 / 51.x`, WASI 0.2 sync, AOT `.cwasm`, Pooling, `Fuel + Mem + Epoch`), `parser-sandbox` (`bwrap` / `sandbox-exec` / Windows `JobObject`), `render` (`Typst 0.15.1`, `rust_xlsxwriter >= 0.105`), `xml-xsd` (`libxml2 <= 200 LOC` + shadow `uppsala`, `calamine >= 0.39`), `launcher` (4-ролевой TUF `Slot A / Slot B`), `client-bridge` (нативный `flutter_rust_bridge >= 2.13.0` Desktop/Mobile ONLY).
3. **Конструктор решений «Управляемые формы 2.0» (`studio` — 0% бухгалтерии и 0% общепита!):**
   - `FormSchema` Rust Builder + `*.aifina.yaml` / `UiSchemaV2`, `FormSession`, `CatalogGuard` (`allowedParents`/`allowedChildren`), именованные семантические слоты (`0` XPath, `0` monkey-patching, `0` `last writer wins`), Zero-DDL `cst_record` + `cst_module_link`, Zero-Float Google CEL (`cel-interpreter`), `OverlaySandbox`, `PublishGatekeeper` с подключаемым SPI-трейтом **`PublishGateValidator`** (продуктовые валидаторы регистрируются продуктами `AiFina` / `AiResto`, но не живут внутри `studio`).
   - Изолированный Escape Hatch для 5% нестандартных UI-экранов (`af-app-bridge` MCP Apps SEP-1865: разделяемый WebView на Desktop, `<iframe sandbox>` в Web).
4. **Два ультра-тонких UI-рендерера (`0%` бизнес-логики, `0%` прямых БД):**
   - `Thin Flutter Native` (Desktop Win/Mac/Linux + Mobile iOS/Android + POS/KDS 120 FPS Impeller/Skia, `AxDataGrid` поверх `RustOpaque<GridSession>`, `0%` Flutter Web).
   - `Thin React 19 / TypeScript` (Cloud/On-Prem Web, `tsc --strict`, `0 any`, `0 number` для денег, TanStack Table v9 / AG Grid).
5. **Общие кросс-продуктовые модули и инструменты разработчика:**
   - `org`, `parties` (единый реестр деловых партнёров SAP BP), `stock` (универсальный склад, партии FIFO/AVCO, остатки — общий для `AiFina` и `AiResto` ТТК!), `licensing` (`.axlic`), `partners` (мультибаза, OKLCH White-Label), базовый `analytics` (`SemanticQuery` на PG 19 `ROLLUP/CUBE`, `0` `DuckDB` на M1), `ci`, `ctx`, `cli`, `dev-mcp` (12 тулов), `UniFFI` + `Kiota` OEM.

### Что КАТЕГОРИЧЕСКИ ЗАПРЕЩЕНО помещать в `erp-sdk`
- Любой продуктовый код и упоминания конкретных продуктов (`AiFina`, `AiResto` и т.д.) в исходниках и публичных контрактах базового SDK.
- Любую бухгалтерскую/налоговую специфику (`ledger`, планы счетов РСБУ, ФНС/КНД/ПБУ/ФСБУ, ЕНС, КУДиР, 6-НДФЛ, налоги стран) — это зона `AiFina` и `packs/<iso>`.
- Любую ресторанную/HoReCa специфику (POS-чеки, ТТК/блюда, столы/зал, KDS, доставка, ЕГАИС/Меркурий) — это зона `AiResto`.
- Самописную инфраструктуру `> 250 LOC` (криптография, CAdES, XSD, XLSX, PDF, MCP) без ADR (**Reuse First**).

---

## 2. Правила работы агентов в этом репозитории

- Сохраняй чужие изменения в рабочем дереве.
- Все финансовые и темпоральные записи иммутабельны (`supersede()` / сторно; `0` `UPDATE`/`DELETE`), `Tenant` + `Org` изоляция обязательна (`Paired FORCE RLS`).
- Архитектурные решения фиксируются в `docs/adr/`. Исторический v1-канон и итоги `ERP-IMPL` доступны в `CLAUDE.md` и архиве `plans/archive/ERP-IMPL`.
- Память `mAInd`: `maind health --cwd` (scope: `project:axiomaerpsdk`).
