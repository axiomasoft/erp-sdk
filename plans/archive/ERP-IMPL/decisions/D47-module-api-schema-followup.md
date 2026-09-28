---
id: D47
date: 2026-09-26
status: accepted
item: P5.1
items: [P5.1, P7.2]
supersedes: []
superseded_by: null
---
## Решение

Нормативные JSON Schema 2020-12 и typed parser manifest принадлежат
`axioma_module_api`. `axioma_plugins/ManifestLoader` делегирует этому контракту
и сохраняет существующий immutable `PluginManifest` API. Принято и закрыто
реализацией P7.2: schema/manifest.schema.json, ModuleManifestParser и owner/consumer
conformance tests находятся в том же product diff.

## Почему

P5.1 использовал явно разрешённый локальный fallback по канону 03 §2.1/§3,
пока владелец контракта был пуст. P7.2 переносит единственную реализацию validator
к владельцу; fallback в plugins удалён. Closed structural schema не вводит
новые top-level tools/abilities/sdkConstraint. Parser дополнительно проверяет
SemVer, namespaces, duplicates и l10n consistency. Проверены transport roundtrip,
immutable data, typed targets, MCP tier и одинаковые rejection diagnostics.

Evidence: `../artifacts/P7.2/schema-validation.log`, scoped module_api/plugins
logs и `../findings/P7.2-completion.md`. Vendor performance claims и runtime
финансовых команд этим решением не расширяются.
