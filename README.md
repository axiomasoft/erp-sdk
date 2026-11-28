# axioma_erp_sdk

Приватное AI-native Dart/Flutter SDK-ядро экосистемы **Axioma** — финансовый движок, data layer, система плагинов, UI-kit, MCP-слой и AI-ассистент. Отраслевые продукты собираются как конфигурации ядра:

- **AiFina** — управленческий финансовый SaaS («финансовый мозг» МСБ), Serverpod cloud
- **AiResto** — offline-first ресторанная автоматизация на Linux (POS + 54-ФЗ), Shelf local

## Документация

- **Канон SDK:** [дизайн-канон](https://github.com/axiomasoft/erp-sdk/tree/73cf647462003aee38d9df15b08326fa71d16c4b/plans/erp)
- **Архив реализации:** [ERP-IMPL](https://github.com/axiomasoft/erp-sdk/blob/73cf647462003aee38d9df15b08326fa71d16c4b/plans/archive/ERP-IMPL/ARCHIVE.md)
- **Архитектура и зависимости:** [канон](https://github.com/axiomasoft/erp-sdk/blob/73cf647462003aee38d9df15b08326fa71d16c4b/plans/erp/02_Codebase_Architecture.md)
- **ADR:** [docs/adr/](docs/adr/)
- **Контракты исполнения и проверки:** [docs/contracts/](docs/contracts/)
- **Аудит и исправления:** [audits/2026-10-08/implementation.md](audits/2026-10-08/implementation.md)
- **Регламент агентов:** [CLAUDE.md](CLAUDE.md)

## Стек

Dart `^3.13.0` · Flutter `3.47.3` (CI pin) · melos `^8.9.0`
(pub workspaces) · Drift + sqlite3 v3. Источники версий: [pubspec.yaml](pubspec.yaml),
[pubspec.lock](pubspec.lock), [CI](.github/workflows/ci.yaml) и
[version lanes](versions.yaml). Native analyzer plugin имеет отдельный lockfile.

## Подготовка и проверки

```bash
python3 tool/preflight.py                 # проверяет версии; ничего не устанавливает
flutter pub get --enforce-lockfile
dart run melos bootstrap
python3 tool/preflight.py --resolved
docker compose -f packages/axioma_data/test/docker-compose.yaml up -d --wait
dart run melos run analyze
dart run melos run deps:check
dart run melos run test:unit --no-select
dart run melos run test:sqlite --no-select
dart run melos run test:pg --no-select
python3 tools/coverage/check.py            # все уровни, 21 пакет; требует Flutter и PG
```

Используется один workspace lockfile. Для `tools/axioma_lints` отдельно выполняется
`dart pub get --enforce-lockfile --directory=tools/axioma_lints`.
Если pinned SDK отсутствует, preflight выдаёт FAIL; системный Flutter другой
версии не является проверкой этого lockfile. API extractor для CLI integration:
`dart pub global activate dart_apitool 0.23.2`.

Публичные поверхности и порядок их изменения — [host API](tools/host_api_baselines/README.md).
Миграция host composition после аудита — [ADR-108](docs/adr/ADR-108.md),
[ADR-109](docs/adr/ADR-109.md), [ADR-110](docs/adr/ADR-110.md).

## Статус

ERP-IMPL завершён в принятом SDK scope и архивирован 2026-09-28: 67 items, 9 фаз, итоговая приёмка P9.3. Внешние продуктовые и production обязательства остаются pending; их границы описаны в [финальном handoff](https://github.com/axiomasoft/erp-sdk/blob/73cf647462003aee38d9df15b08326fa71d16c4b/plans/archive/ERP-IMPL/handoff.md). Порядок чтения для AI-исполнителей — [CLAUDE.md](CLAUDE.md).

> Приватное ядро. Не для публичного распространения.
