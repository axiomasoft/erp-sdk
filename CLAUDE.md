# Axioma Platform ERP SDK v2

Приватный Layer 0 Rust ERP SDK (`Rust Edition 2024`, `rustc >= 1.99.1`, `#![forbid(unsafe_code)]`); вертикальные продукты строятся поверх базовых контрактов и SPI-трейтов.

- Основной нормативный регламент агентов — [AGENTS.md](AGENTS.md), архитектурные решения — [docs/adr/](docs/adr/).
- Workspace и пины зависимостей (`default-features = false`) — [Cargo.toml](Cargo.toml), политика запретов — [deny.toml](deny.toml), 8 version lanes — [versions.toml](versions.toml).
- Исторический Dart v1 заморожен в `legacy/dart-v1/` (тег `v1.0-dart-final`), эталонные векторы вынесены в `golden-vectors/`.
- Инварианты ядра: `0` продуктовых/страновых токенов, `0` `f32`/`f64` для денег (строго `i64` minor units, на wire строкой), явный `RoundingMode` без `Default`, RFC 8785 JCS (`serde_json_canonicalizer =0.4.1`), Dual-DB паритет PG 19 Paired `FORCE RLS` === SQLite 3.54+ `STRICT`.
- mAInd: `maind health --cwd`; при необходимости `--fix` до connected.
  Scope: `project:axiomaerpsdk`.

<!-- maind:healthcheck hash=652e6f3ea60f (managed by maind — do not edit manually) -->
## mAInd — temporary project context and graph

Memory defaults to this project's private scope `project:axiomaerpsdk`. Read `ns:*` or `global`
only for an explicit cross-project request and when the scope is authorized.

Store only short useful temporary context: 48-hour default TTL, 72-hour maximum,
800 characters, at most 8 live entries per scope. Use one replaceable `active-handoff`
for continuity, then forget it when work finishes. Keep plans, decisions, progress,
commit history and durable rules in repository artifacts. Empty memory is normal.

Use `maind health --cwd` for connection symptoms or setup changes; repair with
`maind health --cwd --fix`. A memory outage does not block ordinary repository work.
Project connections: `maind graph --project axiomaerpsdk`.
<!-- /maind:healthcheck -->

<!-- swissknifeman:hub:start -->
<!-- swissknifeman hub: stub — skills and task-commands are connected natively; index and priority rules are not duplicated here. -->
<!-- swissknifeman:registry sha=695f52f0312f skills=209 -->
<!-- Full index: `skiller status` or generate-hub.sh --target <dir> --full-index. -->
<!-- swissknifeman:hub:end -->
