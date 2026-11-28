# Axioma ERP SDK

Приватное Dart/Flutter SDK; AiFina и AiResto — его конфигурации.

- В дизайн-каноне §9 задаёт [инварианты модели данных](https://github.com/axiomasoft/erp-sdk/blob/73cf647462003aee38d9df15b08326fa71d16c4b/plans/erp/01_Data_Model_and_Tax_Engine.md), а §3 описывает [зависимости и lint](https://github.com/axiomasoft/erp-sdk/blob/73cf647462003aee38d9df15b08326fa71d16c4b/plans/erp/02_Codebase_Architecture.md).
  Архитектурные решения фиксируй в [docs/adr/](docs/adr/).
- Пины и команды — `pubspec.yaml`, version lanes — `versions.yaml`.
- Деньги — int minor, ставки — nano; SQL только в `axioma_data`;
  temporal-запись только через `supersede()`. Tenant isolation обязательна.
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
