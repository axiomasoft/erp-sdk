# Версии SDK

Пакеты следуют SemVer и версионируются через `melos version`. Продуктовый SDK выпускается
релизным поездом как BoM с точными версиями пакетов. Правила совместимости и матрица
SDK ↔ продукты определяются ADR-009; при релизе матрица генерируется из графа workspace
в `docs/compat_matrix.md` и JSON для installer/OTA.

Корневой `versions.yaml` содержит восемь независимых version lanes из D34:
`sdkVersion`, `schemaVersion`, `syncProtocolVersion`, `pluginManifestVersion`,
`aiToolSchemaVersion`, `hardwareDriverVersion`, `installerVersion` и
`contentPackVersion`. `sdkVersion` — SemVer SDK; `schemaVersion` — одно число итоговой
схемы ядра. Каждый lane меняется осознанно в PR и проверяется собственным compatibility gate.
Пины пакетов задаются в `pubspec.yaml`, а не в реестре lanes.

Облако принимает текущую и предыдущую версии sync-протокола. SDK принимает текущую и
предыдущую мажорные версии схемы контент-пакета. Несовместимый манифест отключает плагин,
не останавливая приложение. Изменение контракта указывается в PR вместе с нужным lane bump.

Перед коммитом включите локальный hook командой `git config core.hooksPath tools/hooks`.
Он выполняет `dart run melos run format` и `dart run melos run analyze`; форматирование
проверяется без записи в файлы.
