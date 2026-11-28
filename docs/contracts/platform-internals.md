# H2 and P1–P6 — Platform internals

Version: `it7-platform/1`. Нормативный источник — этот файл по секциям ниже.
Основания: v2 §8/§13, [03 §7](../../plans/erp/03_Developer_SDK_and_Module_Platform.md),
[12](../../plans/erp/12_Observability_SLO.md). Все wire/schema values берутся
из [versions.yaml](../../versions.yaml), contract version не новая version lane.

## H2 versions

Owner: SDK compatibility registry maintainer. Producer: release/version registry;
consumers: installer, plugin/tool/sync/content gates. sdkVersion, schemaVersion,
syncProtocolVersion, pluginManifestVersion, aiToolSchemaVersion,
hardwareDriverVersion, installerVersion, contentPackVersion — независимые gates.
Observed → compatible → admitted либо incompatible → denied → verified upgrade.
Нельзя вывести lane из sdkVersion или bump docs version как wire change.
H9/content N-1 только по собственным правилам; остальные требуют явной supported
matrix, missing compatibility = deny. H4 upgrade сверяет весь набор до writes.
Acceptance: новая sdkVersion не разрешает неизвестный sync/driver/manifest lane.

## P1 command

Owner: axioma_core command host. Producers: UI/API/AI/system via envelope factory;
consumers: registered handlers. Validated envelope → authenticated/scoped → PDP
+ obligations → idempotency → transaction → committed → post-commit signal.
Unknown command/missing correlation/untrusted actor/org/obligation failure → deny
без handler. Retried command проверяет текущие rights и stable key/hash; conflicting
payload → conflict. Durable domain/audit атомарны; external I/O не под DB lock.
Current CommandBusImpl delegates fixed middleware chain; AuthzMiddleware requires
trusted resolver/recorder и obligation executor. Наличие bus не означает готовый
product login. Acceptance: UI/MCP одинаковый command key проходит тот же PDP;
denied obligation даёт 0 writes, lost response возвращает original result.

## P2 journal

Owner: owning-domain journal adapter. Producers: committed critical mutations;
consumers: replay/reconciliation/projections. Durable intent prepared до external
I/O; transactional journals append committed domain/audit атомарно. Records несут
org, stable ID/key, sequence, event/schema version, origin node/device/session,
correlation/causation, UTC timestamps, business date, payload hash, tombstone или
reversal relation по owning contract. SQL только axioma_data.
Transaction pending → committed либо rolled back; delivery pending → acknowledged
согласно H9. Finance/fiscal/payment/order/inventory/sync/AI journals не единый
универсальный EventBus. EventBus notification после commit можно потерять/repeat;
journal prefix восстанавливает consumer. Append-only деньги не LWW и не delete.
Current EventJournal abstraction в events не доказательство реализации всех доменов.
Acceptance: restart после commit до signal находит запись и не повторяет эффект.

## P3 projection

Owner: axioma_data projection host. Producer: scoped ProjectionSource durable
journal; consumers: pure reducers + authorized read layer. Unready/invalid →
building → ready(watermark, reducer version) либо failed (prior state сохранён).
head/read — один committed org prefix, sequence ascending, no gaps/unknown versions;
source гарантирует полноту, не только last=head. State+watermark заменяются атомарно
под projection lock; версия reducer меняется → rebuild from zero. Нельзя advance
watermark при decode/source failure. Finance lock order ledger→projection.
Current ProjectionBuilder: ensureReady/rebuild/invalidate; financial source проверяет
contiguous groups, generic builder не доказывает отсутствующие intermediate events.
Governed analytics только SemanticQuery, stale watermark раскрыт caller.
Acceptance: gap/foreign org отказ без checkpoint advance; rebuild эквивалентен replay.

## P4 station

Owner: AiResto station profile host. Producer: authorized station configuration;
consumers: hardware adapters/routing. Profile binds org/station/device, profile
revision, driver lane, receipt/kitchen printers, KDS, drawer/scanner/card terminal/
fiscal device и fallback policy. Draft → validated → active → retired; incompatible
lane/missing trust → deny activation. Binding не permission человека. Смена profile
не перенаправляет executing fiscal intent: reconcile original device по H6.
Acceptance: profile другой org или incompatible driver denied; remap новым revision
не меняет old intent. Generic hardware profile не заявлен реализованным в SDK.

## P5 discovery

Owner: venue discovery coordinator. Producer: LAN probes + approved config;
consumers: station profile validator/network operator. Unknown → discovered →
operator-verified → cache fresh → stale/unreachable. Cache stores endpoint identity,
capabilities/driver, observedAt и expiry из обязательной configured TTL.
Stale/IP change требует revalidation identity, не automatic fiscal rebinding.
Discovery не trust enrollment, открытому порту нельзя доверять credentials.
Missing TTL/probe limits → не запускать discovery. После reboot cache не proof.
Acceptance: rogue endpoint и reused IP не становятся trusted hardware, outage
сохраняет last-known diagnostic с stale отметкой. Transport discovery вне SDK wire.

## P6 degraded

Owner: product shell runtime coordinator. Producer: scoped current health;
consumers: banner/action affordances/operator. Healthy → degraded(reason, observedAt)
→ recovering → healthy только verification. Отдельные internet/LAN/hardware/storage/
auth/content/license states; UX показывает разрешённое продолжение и recovery owner
по H1. Статические capabilities не подменяются health; server PEP всё равно deny.
Critical restriction нельзя dismiss/mute; update/restore failure не healthy.
Acceptance: internet outage сохраняет LAN kitchen actions; expired POS session
показывает login и action deny; dismiss баннера не размораживает DB.
