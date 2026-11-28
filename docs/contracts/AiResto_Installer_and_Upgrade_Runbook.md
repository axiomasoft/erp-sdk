# H4 — Installer, upgrade and RB-RESTORE

Version: `it7-installer/1`. Owner: product installation operator. Producer: signed
release bundle; consumers: local runtime, operator recovery. Норматив H4 — этот
файл; update trust/channel нормативно принадлежат
[app-autoupdate-signing.md](app-autoupdate-signing.md), не копируются сюда.
Основания: v2 §9, [00 M3.9](../../plans/erp/00_MASTER_PLAN_V3.md).

## Preflight and install

Installer проверяет заявленные OS/arch, runtime libs/libc, disk space, business DB
location, timezone/clock, USB/serial permissions, network interfaces и профили.
Linux: Debian/Ubuntu и rpm target только при проверенном bundle, service registration
(systemd), driver libraries/udev/group permissions. Windows: supported bundle arch,
service registration, signed driver availability/serial permissions и firewall
rules; msi проходит отдельный clean install/rollback smoke. Поддержку платформы
нельзя заявить по наличию файла: missing prerequisite → deny install с code.

Standalone: instance-lock, запрет network FS, SQLCipher store и backup location.
Local server: DB bootstrap, secure store и локальный admin без default secret,
LAN publish. Установка: preflight → verify → bootstrap → service-start → smoke →
ready; partial install остаётся not-ready. Smoke: DB integrity/tenant isolation,
registry, login, printer/fiscal connectivity без реальной продажи, LAN publish.

## Upgrade recovery

Stage/verify согласно update contract → compatibility по versions.yaml → freeze
new writes, drain active → consistent backup DB+config → binary/schema upgrade →
registry/migration smoke → unfreeze. Gate AiResto: open shift AND nonempty fiscal
queue запрещают старт update. Не заменять этот AND другим условием молча.
Persist checkpoint этапа и artifact/backup digests вне заменяемого binary.
Crash → сверить checkpoint и установленную schema/binary, продолжить ровно
незавершённый этап; applied binary не означает завершённую registry migration.

Failure после migration: вернуть предыдущий verified binary и согласованный
DB/config backup; никакого binary-only rollback поверх несовместимой схемы.
Если rollback/restore smoke failed → frozen recovery UI, escalation operator,
не «успешно установлено». Ранее действующая сборка сохраняется до cutover.

## RB-RESTORE

Symptom: corrupt DB, failed migration либо recovery drill. Diagnostic: backup
manifest/digest, schema/binary compatibility, доступность encryption keys из secure
store. Mitigation: freeze/fence writes, preserve damaged evidence, restore в отдельное
место, проверить integrity/FK/org scope, journal head/counts/hashes и config;
rebuild disposable projections, выполнить login/registry/read smoke на clean host.
Нельзя объединять restored outbox с текущей без idempotent reconciliation; unknown
fiscal/payment — H6. Cutover только после verification. При failure не размораживать
старое повреждённое или новое непроверенное store; operator выбирает другой
проверяемый backup. Post-actions: receipt с actual loss window/RPO и elapsed RTO,
backup/build hashes, smoke results, limitations. Не выдумывать RPO/RTO SLA до SP-28.
SQLite backup — consistent VACUUM INTO; PG — согласованный snapshot backup/restore
по deployment profile. Disposable telemetry в business backup не включается.

## Acceptance

Installation operator: clean Linux и Windows install; N-1/N-2 migration; crash
после schema apply; failed restore → writes denied; verified restore clean host
→ разрешён cutover. Документ не заменяет installer/restore-smoke evidence M3.9.
