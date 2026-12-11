# GEMINI.md — Axioma Platform ERP SDK (`erp-sdk`)

> Читай [`AGENTS.md`](AGENTS.md) как основной нормативный источник правил этого репозитория.

## Назначение `erp-sdk` (краткая карта для Gemini / Antigravity)

`erp-sdk` — **Базовый платформенный ERP SDK (Слой 0)** всей экосистемы Axioma. Он не является конечным продуктом: поверх него каскадом строятся самостоятельные продукты со своими доменными SDK:

1. **`erp-sdk` (Слой 0 — этот репозиторий, `0%` бухгалтерии и `0%` общепита):**
   - **Толстое Rust Core ядро (`Edition 2024`, `#![forbid(unsafe_code)]`):** `core` (`PrefixedUlid`, строковый `Money { minor: i64, currency }`, `RationalRate` + явный `RoundingMode`, RFC 8785 JCS 440 векторов, RFC 9457 + `hint`), `ports` (`CommandBus`, `SemanticQuery`, `UnitOfWork`, `HumanActorProof`), `authz` (8 ролей, Active Persona, SoD, PII Vault), Dual-DB (`PG 19 FORCE RLS` `sqlx 0.9` === `SQLite >= 3.54 STRICT` `sqlite3mc 2.7.1`), `api` (`Axum 0.8 + utoipa 6 + rmcp >= 3.12.1` без `chrono`), `wasm-host` (`Wasmtime >= 49.0.3/51.x` WASI 0.2), `parser-sandbox`, `launcher` (TUF `Slot A/B`), `client-bridge` (нативный `flutter_rust_bridge` v2).
   - **Движок Конструктора решений «Управляемые формы 2.0» (`studio`):** `FormSchema`, `FormSession`, `UiSchemaV2`, `CatalogGuard` (`allowedParents`/`allowedChildren`), семантические слоты, Zero-DDL `cst_record`/`cst_module_link`, Zero-Float Google CEL, `OverlaySandbox`, `PublishGatekeeper` с подключаемым SPI `PublishGateValidator`.
   - **Два ультра-тонких UI-рендерера (`0%` бизнес-логики, `0%` прямых БД):** `Thin Flutter Native` (Desktop + Mobile + POS 120 FPS, `0%` Flutter Web) и `Thin React 19 / TS` (Web SPA, `tsc --strict`, `0 any`, `0 number` для денег).
   - **Общие кросс-продуктовые домены:** `org`, `parties` (SAP BP), `stock` (склад/партии/FIFO), `licensing`, `partners`, базовый `analytics` (`SemanticQuery`), `ci`, `ctx`, `cli`, `dev-mcp`, `UniFFI` + `Kiota`.
2. **`AiFina` + `AiFina SDK` (Слой 1 — Бухгалтерия, Налоги и Финансы):** расширяет `erp-sdk` модулями `ledger`, универсальным `tax` + `packs/<iso>`, `assets`, `treasury`, бухгалтерскими `docs`, `migration` (1С), `configs/*` и `GlBalancePublishValidator`.
3. **`AiResto` + `AiResto SDK` (Слой 1 — Общепит / Рестораны):** расширяет тот же `erp-sdk` модулями `pos`, `kds`, `ttk` (поверх базового `stock`), `hall`, `delivery`, `packs/ru-horeca` и `TtkRecipePublishValidator`.

## Жёсткие запреты (проверять до любой правки!)
- **0 продуктовой логики в `erp-sdk`:** никакой бухгалтерии (`ledger`, ФНС, КНД, ПБУ, счетов РСБУ), никакого общепита (ТТК, POS-чеков, ЕГАИС) и никаких имён продуктов (`aifina`, `airesto`) в базовых контрактах и исходниках.
- **0 нового серверного Dart-кода:** существующие `packages/axioma_*` — историческая v1-база и источник golden-векторов; целевой стек v2 — `Rust Core + Thin Flutter Native + Thin React 19 Web`.
- **0 `float`/`double`/`number` для денег**, `0` дефолтного `RoundingMode`, `0` самописной криптографии/XSD/XLSX/PDF `> 250 LOC` без ADR (**Reuse First**), `0` `UPDATE`/`DELETE` на темпоральных/финансовых записях.
- Сохраняй чужие изменения в рабочем дереве; `mAInd` scope: `project:axiomaerpsdk`.
