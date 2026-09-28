# Пересверка готовности — 2026-09-23

Статус: датированный замер среды и источников, не изменение замороженного дизайн-канона.
Версии из `pub.dev` ниже — факт наличия, не решение об обновлении. Пины проекта менять только через ADR.

## Репозиторий и локальная среда

- `pubspec.yaml` теперь содержит `workspace: [packages/axioma_*, contracts/*]` (D35). Каталогов `examples/` и `tools/` пока нет. Четыре отсутствующих пути, описанные в D33 на 2026-07-28, уже удалены из корневого списка незакоммиченной правкой. Это не следует приписывать P1.11 как выполненный результат.
- Под `packages/` сейчас 16 `axioma_*` модулей и отдельный незакоммиченный `agentools_bridge` (`packages/agentools_bridge/pubspec.yaml`). По выбору владельца мост — отдельная интеграция; новый glob исключает его из root workspace. Счётчик ядра P1.6 считает только `axioma_*`. Path-зависимость моста `../../../agentools/dart/agentools` выходит за пределы этого репозитория; его самостоятельную резолюцию и сборку должен проверить отдельный integration item до включения в CI. Мост не является 17-м core-модулем и не решает OQ-2.
- До D35 незакоммиченный корневой `pubspec.lock` разрешал `mcp_dart 2.4.2` из диапазона `^2.2.2` моста. После сужения workspace выполнен `dart pub get`: корневой lockfile больше не содержит `agentools`/`mcp_dart`, но пока не отслеживается git; его закрепляет P1.6. Диапазон `^2.2.2` не фиксирует minor-версию. P2.1 создаёт отдельный пакет `spikes/sp1_mcp_dart` вне root workspace и свой lockfile; исполнитель читает версию оттуда, проверяет API и воспроизводимость `--enforce-lockfile`.
- `dart pub get --dry-run` 2026-09-23 после D35: exit 0 после `dart pub get`; резолюция корня работает до P1.11, не зависит от незакоммиченного моста.
- `dart --version`: 3.13.4 stable; `flutter --version --machine`: Flutter 3.35.7 с Dart 3.9.2. CI `.github/workflows/ci.yaml` задаёт Flutter 3.44.0; официальные release notes подтверждают Dart 3.12 в этой ветке. На дату пересверки опубликован Flutter 3.47, но наличие новой версии не даёт оснований менять CI-пин без отдельного compatibility/ADR-решения. Плановый нижний SDK `^3.12.0` совместим с локальным standalone Dart; локальные Flutter-клиентские задачи требуют отдельного выравнивания (OQ-9).
- Текущая миграция плана Layout v2 незакоммичена. `status.md` использует `1970-01-01` как детерминированный timestamp импорта; хронология исходника сохранена в `artifacts/migration-source-v1/`.

## Доступные upstream-версии (pub.dev, проверено 2026-09-23)

| Пакет | Текущий канон / точка плана | Доступная стабильная | Действие исполнителя |
|:--|:--|:--|:--|
| `melos` | 7.8.2 | 8.9.0 | оставить пин; мажор требует ADR |
| `drift_dev` | 2.34.5 в ГЕЙТ-0 | 2.35.0 | не подменять пробу новой версией; отдельно проверить совместимость, если будет ADR |
| `analysis_server_plugin` | 0.3.20 как кандидат P1.6 | 0.3.23 | выбирать версию по фактической резолюции и API, наблюдать диагностик CLI; обновить cookbook при расхождении |
| `mcp_dart` | ^2.2.2 (диапазон) | 2.4.2 | P2.1 проверяет фактическую версию lockfile и её API; не считать диапазон точным пином |
| `riverpod` | 3.4 | 3.4.3 | patch не меняет архитектурный выбор; всё равно сверить lockfile перед P2.7 |

Первоисточники: https://pub.dev/packages/melos/versions · https://pub.dev/packages/drift_dev/versions · https://pub.dev/packages/analysis_server_plugin/versions · https://pub.dev/packages/mcp_dart/versions · https://pub.dev/packages/riverpod/versions · https://docs.flutter.dev/release/release-notes/release-notes-3.44.0 · https://docs.flutter.dev/release/release-notes. Наличие версии не доказывает совместимость зависимостей или готовность к переносу. Для P1.6 решает фактическая резолв-проба и негативная CLI-фикстура.

## Ревизия маршрута

D33 исходил из красного корня и ставил P1.11 перед P1.6. Корень теперь зелёный без examples, поэтому D34 возвращает порядок по item ID: P1.6 → P1.7–P1.8 → P1.9 → P1.10 → P1.11. P1.11 сохраняет владение двумя примерами, но больше не блокирует ГЕЙТ-0. Перед исполнением P1.6 повторить сухую резолюцию; если она стала красной, открыть отдельный ремонтный пункт с точным выводом solver.

## Инструменты агента

- Локальный swissknifeman: `skiller version` → v0.24.6, HEAD `5c53e72a` от 2026-09-23; локальный тег `v0.24.6` и удалённая release-ветка `origin/release/v0.24.5-audit` указывают на тот же SHA (проверено `git ls-remote`). Удалённый `HEAD` указывает на `main` с v0.24.4; для проекта выбран более новый release-коммит. `skiller doctor` проходит. `maind health --cwd --deep` показывает connected и успешный memory round-trip.
- Канал скиллов — `connect` по выбору владельца. Для Codex включены `architect`, `axioma`, `core`, `dart`, `quality`, `task` (6 плагинов, 37 скиллов); dependency closure зелёный, measured listing 7170 символов < 8000. `general` выключен после D37: недоступный Codex Workflow carrier больше не нужен; `oss-dev`, `system`, преждевременный `mobile` также отключены. `mobile` понадобится при разработке Flutter UI после детализации P7. Предметный `dart-package-development` и скиллы Axioma доступны через локальный marketplace.
- Сравнение с локальными AgenTools/CoreX и другими пакетами показало пользу короткого корневого указателя и вынесения детальных правил в канон. `AGENTS.md` сокращён до 5 строк; `CLAUDE.md` остаётся компактным. С семью необходимыми плагинами `skiller budget --first-turn` ≈4906 токенов против исходных 6315; это цена доступности workflow-авторинга. Три сгенерированных maintenance-агента удалены через `harness agent-packs remove`: они относятся к приёму внешних PR/релизам, а не к текущей кодовой волне.
- Codex `plugin list` из корня показывает выбранные семь плагинов `installed, enabled`; нерелевантные `devops/mobile/oss-dev/system` — disabled. Устаревшие симлинки `.agents/skills/*` на те же пакеты удалены после `skiller connect --cleanup-codex-links`; карта оставшихся ссылок сохранена в `.swissknifeman/backups/legacy-codex-links-final-20260923.json`. Два проектных скилла `ecosystem-mcp`/`ecosystem-setup` сохранены. Новые сессии должны перечитать plugin/skill discovery.
- Исполнительный маршрут моделей: Codex GPT-6 Sol принят исходным Task mapping как `implementation`, GPT-6 Astra как `frontier`; команды с явным cwd/model/effort находятся в `execution-sheet.md`. У владельца нет моделей Claude; Terra/Composer исключены. Cursor `agent --list-models` показывает суффиксные Grok 4.5/4.6/4.7, пока не совпадающие с Task selectors. Codex не предоставляет исполняемый `Workflow({scriptPath})` carrier; D37 заменяет W1 тремя Task workset. Официальная линейка Grok: https://docs.x.ai/developers/models и https://docs.x.ai/developers/release-notes.
