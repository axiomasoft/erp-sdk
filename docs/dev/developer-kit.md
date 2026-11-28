# Developer kit SDK 0.1.0

Одна зависимость — `axioma_dev_sdk: 0.1.0`: exact pins и реэкспорт
axioma_contracts, axioma_module_api, axioma_dev_runtime, axioma_cli.
SDK пока publish_to:none. Для локальной разработки CLI генерирует overrides
только на пять public contracts, без доступа к private core.

Из корня SDK:

```sh
dart pub global activate dart_apitool 0.23.2
dart run contracts/axioma_cli/bin/axioma.dart create module plg_demo \
  --output /tmp/plg_demo --sdk-path "$PWD/contracts"
cd /tmp/plg_demo
dart pub get --offline
dart test
# Бинарь можно вызвать абсолютным путём из исходного SDK checkout:
dart run /path/to/sdk/contracts/axioma_cli/bin/axioma.dart manifest validate
dart run /path/to/sdk/contracts/axioma_cli/bin/axioma.dart api-check \
  --host 0.1.0 --sdk-root /path/to/sdk/contracts \
  --baselines /path/to/sdk/tools/api_baselines
dart run /path/to/sdk/contracts/axioma_cli/bin/axioma.dart submit \
  --output /tmp/plg_demo-review.zip
```

`axioma test` передаёт выполнение dart test. Create не перезаписывает каталог.
Manifest validate использует общий normative parser и проверяет безопасные file
references, closed object JSON argsSchema, доступность migrations/l10n files и
source policy. Это структурная проверка, AXF не выдаётся за скомпилированный.

API-check извлекает пять public API models через отдельно установленный
[dart_apitool](https://pub.dev/packages/dart_apitool/versions/0.23.2), pinned 0.23.2.
Baseline index содержит host, tool и SHA-256 каждой модели. API-check также
проверяет package_config: модуль должен быть resolved против именно этого SDK,
и dart analyze должен подтвердить корректность API вызовов в lib/. Проверка консервативна:
любая дельта public model требует review, в том числе совместимое добавление.
Из сравнения исключён только machine-local packagePath. Host вне диапазонов
manifest или без exact baseline отклоняется. SDK 0.1.0 не доказывает product
host 2.3/N-1 compatibility; это отдельные pinned product CI builds.
`python3 tools/api_baselines/generate.py` обновляет SDK snapshots **после** review
изменений контрактов. CLI не обновляет baseline для достижения PASS.

Submit создаёт ZIP и .sha256, не отправляет их. Порядок paths, modes и UTC timestamp
нормализованы, одинаковые source bytes дают одинаковый hash. Artifact metadata
содержит plugin/version/SDK и file hashes. Исходные файлы с локальными path overrides
остаются исходными файлами: перенос в другую машину меняет inputs. Review archive
не является signed release. Output должен лежать вне module tree, оба destination
файла должны отсутствовать.

Упаковка разрешает lib/test/axf/schemas/migrations/l10n и фиксированные root files;
исключает build/.dart_tool/.git, отклоняет неизвестные entries, links в source,
бинарные файлы, превышение quotas и распространённые credential patterns. Error
не печатает source/exception payload. Secret scan — локальная базовая проверка,
RegHub сохраняет полный secret/dependency allowlist/CVE/moderation pipeline.
AST source policy проверяет import/export/part и conditional URIs, private core
и public src imports; production lib не может импортировать dart:io/ffi/mirrors/
isolate или использовать raw-SQL/process/network tokens. Test fixtures могут
использовать IO. Compile-time код всё равно требует approved build pipeline;
SDK facade не является изоляцией произвольного Dart кода на уровне ОС.

`AxiomaPlugin` — manifest/register/unload. Опциональный `ModuleRegistration`
adapter принимает ModuleBinding(declaration, handler) с lifecycle owner. Existing
AxiomaContext facets не получили новых обязательных методов; старые host adapters
продолжают компилироваться. Host без adapter явно отклоняет compiled registration.
Production host связывает handlers с owning command/router/UI/MCP catalogs.
`PluginRegistry.refreshActivation()` вызывается host после изменения durable flags;
снимает contributions, cleanup retries сохраняют ownership. Самостоятельно
реактивировать модуль метод не пытается. Security revoke также требует остановки
host image/workers по ADR-036, доставка и rebuilding — внешние операции.

`FakeAxiomaContext` — headless host, без Flutter renderer, настоящей БД, налогового
или финансового движка. Все девять граней доступны. Clock по умолчанию фиксирован;
advance двигает логическое время и manual scheduler (один catch-up tick за advance).
Command/event helpers создают deterministic ID и correlation. Manifest permissions
и org scope проверяются на каждом вызове, caller grants дополнительно ограничивают
commands. Empty caller abilities — deny. Fake Authz records explanations, а не ABAC
эмулятор. Репозитории подключаются typed factory через guarded FakeRepository;
core read stores read-only, core writes идут через commands. Transaction rollback
восстанавливает JSON sample rows; это single-process test fixture, не SQL engine.
Revoke блокирует сохранённые facade/repository handles и сохраняет sample data.

PluginContractTests.run возвращает явный набор выполненных checks. Проверяет
normative manifest, exact contributions/handlers, denied access, unload без listeners/
tasks/contributions и data loss, повторную регистрацию и revocation. При наличии
file references, AXF или migrations соответствующий PluginContractHooks validator
обязателен. Owning-layer hook должен реально компилировать AXF или применять
forward-only миграции дважды на чистую storage с namespace/idempotence checks.
Отсутствующий hook — failure, а не пропущенный PASS. Расширение grant coverage и
настоящие product PDP/integration scenarios проверяются в product/RegHub CI.

`examples/example_plugin` содержит declared command/MCP Tier-0 projection, JSON
argsSchema, listener, contract suite с file validator и тесты denied caller grant,
cleanup и сохранения данных. Минимальный scaffold без contributions позволяет
сначала собрать и протестировать lifecycle; AXF добавляется вместе с validator.
Внешняя приёмка описана отдельно в docs/contracts/platform-expansion-acceptance.md.
