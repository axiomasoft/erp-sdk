# Finance Ledger v1 — P7.1

`axioma_finance` exports Ledger, immutable PostRequest/PostLeg, SimplePostRequest,
ReverseRequest, JournalEntry/JournalLine, AccountRepository/AccountVersion,
PeriodCloseService, VatCalculator and BalanceProjection. Identities reuse ULID;
Money, Clock, BusinessDate, Authz and Result reuse shared contracts. No country,
tax identity, rate, account code or payer status is compiled into finance.

The host composes FinSchemaModule with core/ref/doc/regc/tax/sys. Fresh installs
and forward `installAt` CreateTable migrations share one catalog; installation
positions belong to the host schema lane. Fin adds immutable headers, positive
legs and classified groups, temporal account attributes, period events and
replaceable balances. Technical header fields `sequence`, `group_count`,
`classification_version`, `request_hash`, `functional_currency`, `exact_emissions`
make retry, replay and complete-prefix validation explicit. They require a
product schema update; AiFina Database_Schema has not been changed here.

A trusted FinanceContext binds one organization, authenticated Subject/current
Authz, obligations, Clock and ULID generator. OrgDataAccess.finance is unavailable
on authorized user facets. Application commands return typed Result and own the
Ledger transaction; calling Ledger inside a caller-owned transaction is rejected
before writes, so success and notification cannot precede the actual commit.
Account setup is a host capability; user account-management PEP must authorize
before calling it. All attribute versions, including initial versions, use the
shared TemporalRepository.supersede; lineage is resolved by occurredOn at post.
Open is inclusive and close is exclusive. Surrogate account versions remain
frozen in journal legs even after attribute supersede.

Post accepts an ordered multi-leg request with positive Money values. The host's
explicit exact-date FX policy selects local rate type/source and rounds a single
checked BigInt division. Original and functional sums are distinct; functional
debit and credit must agree and fit signed int64. Balancing adjustments must be
explicit legs. Entry-level PDP attributes use `state=draft`, functional `currency`
and the debit-side functional `amount_minor`; document PDP receives its own
persisted monetary/state attributes. Unknown/unfulfilled obligations deny.

Idempotency keys are durable and unique within the org, mandatory for ordinary
commands. Only origin=local on a system channel may omit one. A retry rechecks
current write/read rights against persisted attributes, then checks the complete
canonical request hash and returns the original entry. Changed payload conflicts;
content, period and account changes do not force a successful retry to recalculate.

D58/ADR-106: content candidates are pinned in a coherent read-only snapshot before
Ledger takes the org write lock. Under that lock, document header and lines are
checked against the complete stamp, host selection is checked again, and payer
facts catch up through committed head H. An offline resolver checks the pinned
fingerprint/knowledgeAt with a dedicated cache; calculate runs once. Only explicitly
required missing accumulator definitions are initialized to typed zero after
complete-prefix proof. If the same facts metric would represent two distinct
calendar years in one calculation, the frozen v1 facts shape cannot distinguish
them: finance returns ConflictFailure rather than select an arbitrary year. User requests cannot carry tax facts, emissions, watermarks
or authorization flags. Complete emissions capture exact raw amounts before the
existing rounding step; legacy TaxResult.emissions=null means incomplete output.
Tax formulas, factsSnapshot v1 and the ten-field trace hash are unchanged.

One org lock serializes posting, reversal and period changes. The lock order is
ledger then projection. SQLite reserves its writer before reads; PostgreSQL uses a
transaction advisory lock, tenant RLS/composite references, deferred balance
constraints and append guards. Every header, leg, classified range, tax snapshot,
document transition and durable audit shares one transaction. Posted documents and
their lines are immutable; PostgreSQL line edits lock the same parent as Ledger.
A group range is allocated from H+1 in commit order, separately from effective
dates. An empty contribution still emits one group. Source reads fail on gaps,
missing committed groups, identity disagreement and unknown classification version.

Reversal copies original amounts, surrogate versions, FX, analytics/ext and tax
references, flips side and negates saved classified deltas. It never resolves
current rates/accounts/rules. Corrective date determines reversed annual buckets;
one full reversal is allowed per original and reversing a reversal is rejected.
Soft close needs nonempty reason and current fin.period.post_locked ability.
Hard close requires explicit authorized reopen. `reopened_by_id` belongs to the
reopen event and points to the close; organization soft-lock metadata is disposable.

PayerStateRepository catch-up/rebuild consumes the frozen classified source.
BalanceProjection catchUp/rebuild replaces own materialization from zero, grouping
by frozen version, transaction currency and analytics. It checks source and balance
integrity before replacement; read returns the materialized watermark/amounts.
Governed end-user analytics remain on SemanticQuery. Notifications are best effort
after commit; consumers recover from durable prefixes and must tolerate duplicates.
FxRevaluation returns unsupported with no writes; v1.1 remains future scope.

RC1–RC3 in axioma_regcontent provides immutable manifest/envelope/ParsedPack,
explicit ParserLimits, an ArchiveReader named-byte-entry port, schema-backed
payload validation and service/registry contracts. It rejects unsafe/duplicate
paths, symlinks, duplicate JSON keys, unknown fields/operators, incompatible lanes,
wrong hashes/counts and resource excess. Parsing performs no writes and issues no
verification claim. ZIP decoding, TUF verification, applied-state reference checks,
golden execution and production apply belong to P7.6. ParsedPack is not VerifiedPack.
