# Mode migration contract

Version: `it7-migration/1`. Owner: product migration operator. Producer: authorized
source installation; consumer: verified target installation. Норматив — этот файл,
основания 00 §5/M3.10, 01 §7 и D29 ULID. SQL/copy adapters только axioma_data.

## Export and verification

Migration разрешена standalone ↔ local server ↔ cloud с той же logical schema,
ULID/org identities. Prepared → source write-frozen/drained → export snapshot →
copy target staging → verified → cutover → ready; fail → rollback/frozen recovery.
Migration approval требует current owner/PDP; target membership/trust не берётся
из user-supplied archive. Проверить schema/sdk lanes, storage/key availability,
target empty/staging namespace и tenant boundaries до copy.

Export согласованного snapshot включает business/reference/content versions,
entries/legs/classified groups/tax facts+trace, immutable IDs, audit и apply journals,
operational inbox/outbox/idempotency states, attachments с hashes и config version.
Manifest фиксирует source org/installation, snapshot head/cutoff, schema/lanes,
counts/digests per entity/file и canonical hash representation (CanonicalJson typed
values, UTC timestamps, int minor/nano). Credentials/private signing keys отдельно
secure provisioning, не архив. Disposable projections могут rebuild, telemetry
ring buffers и reactive health не копируются и не business backup.

Verify canonical source/target hashes, row counts, tenant FK, journal prefixes,
Σdebit=Σcredit и references; rebuild projections и сверить source head/watermark.
Нельзя «импортировать историю» через Ledger.post: это дублирует effects и меняет
frozen versions. Copy сохраняет original identities, sequence/key/snapshots.
Target не выполняет copied external intents до H6/H9 reconciliation.

## Cutover lock and rollback

Durable migration ID/checkpoint вне ephemeral процесса; source write lock/fence
сохраняется после restart, target staging не выдаёт write. Один оператор держит
cutover lock; проверяет отсутствие source commits после cutoff и current authority
перед переключением clients/traffic. No dual write. После verified cutover source
read-only, target sole writer; fence/route receipts фиксируются до unfreeze.

Interruption before cutover: resume same snapshot/checkpoint или discard staging
и вернуть source writes только после проверки отсутствия target writes/external effects.
Failure после target writes: нельзя просто restore старый source и потерять commits;
freeze обе стороны, capture target delta, reconcile и выполнить новый verified
snapshot/cutover. Если proof отсутствует — остаётся frozen, escalation operator.
Mismatch/failed restore → cutover denied. Whole-DB restore может открыть TUF rollback
window: online reconciliation с publisher, air-gap documented limit по regcontent ops.

## Acceptance

Migration operator: crash after copy before verify сохраняет source fenced/target
not-ready; hash mismatch denied cutover; resumed verified copy → one writer.
Crash после target write не допускает возврат к устаревшему source. Measured
RPO/RTO/real cloud↔box drill принадлежат M3.10, здесь не исполнены.
