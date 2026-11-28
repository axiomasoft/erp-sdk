# Semantic reporting (P5.6)

Give UI and MCP clients the same `SemanticQuery`. Keep the database, registry,
actor resolver and obligation executor in trusted host composition. `ActorContext`
is authenticated independently of request JSON; caller-supplied identity or SQL
fields are rejected.

```dart
final query = database.reporting(
  authz: pdp, // The same Pdp implements Authz and optional QueryAuthz.
  clock: clock,
  ids: ids,
  fulfill: hostReportingPep,
  limits: const ReportingLimits(maxRows: 10000, maxJoinDepth: 8),
);
final request = SemanticRequest.fromJson({
  'metrics': ['revenue'],
  'groupBy': ['account'],
  'filters': [],
  'timeRange': [periodStartMicros, periodEndMicros],
  'asOf': knowledgeMicros,
});
final outcome = await query.run(request, authenticatedActor);
```

`RptSchemaModule` depends on core and sys. The host includes it in schema
composition and assigns an ordinary forward migration when adding it to an
existing deployed database. `database.metrics.register(bundle)` installs reviewed
content atomically, rejects unknown fields and never accepts raw SQL expressions.
A bundle contains `models`, `dimensions` and `metrics`; omitted lists are empty.

Every definition has a ULID `id`, semantic `key`, `owner`, and positive `version`.
A new version keeps its key and owner, advances by one and has a new ID. Existing
versions remain immutable; only their empty successor link can be set. Models,
metrics and dimensions reference immutable IDs rather than implicit current keys.

| Definition | Configurable content |
|---|---|
| Model | `relation`, `resourceType`, `readAbility`, `attributes` (AXF resource path → typed column), `timeColumn`, `knowledgeColumn`, `joins`, `defaultGrouping`, `sensitive`, `statutorySource`, optional `sequenceColumn` metadata |
| Join | `targetModel` ID, `localColumn`, `targetColumn`; target must be unique, tenant equality is mandatory |
| Dimension | `modelId`, `column`, `kind` (`time`/`categorical`), `dataType` (`text`/`int64`/`boolean`), optional `valueAbility` protecting both grouping and filtering |
| Metric | `modelId`, `type`, `expression`, optional AXF `filter`, `grain`, `currencyRole`, `statutorySafe`, `scopeSemantics`, `rowScopedAllowed`, `formatRole`, optional `valueAbility` |

A simple metric expression is `{"op":"sum","column":"base_amount_minor"}`.
Other simple aggregates are `count` (no column), `min`, and `max`. Cumulative
sum/count adds `window: {"dimension":"month","preceding":null}`; an integer
`preceding` bounds the number of **observed** preceding time buckets. This is not
an implicit calendar-duration window. Contribute a calendar model and dimensions
for month, quarter or fiscal year; choose its fiscal-year interval for YTD, and
include fiscal year as a grouping dimension when querying several years.

A ratio uses `expression: {}`, `numerator` and `denominator` metric IDs. A derived
metric uses `{"op":"subtract","left":"<id>","right":"<id>"}`; add and multiply
are also supported. Dependencies must have compatible model, grain and currency
role. Cycles, ambiguous join paths and incompatible combinations reject. Ratios
use exact `{numerator, denominator}` decimal strings (an integral result is an
integer); zero denominator produces null. Currency conversion and rounding policy
are not silently invented. Cumulative expressions are computed from the same
captured grouped result as their explanation, without another fact query.

`timeRange` is half-open event time in UTC microseconds; `asOf` is an inclusive
knowledge cutoff. When asOf is absent, the service captures the host clock.
Ledger-like roots require both time columns. `currencyRole` defaults to functional;
transaction measures require a certified `currency` grouping dimension. Models
marked statutorySource may certify functional metrics; all dependencies of a
statutory metric must also be certified.

Filters use `dimension`, `op`, `value`. Equality/inequality work on the declared
primitive; range comparisons require integer dimensions. Filter literals are
bound parameters. Request `versions` maps metric keys to IDs and
`dimensionVersions` maps selected/filter dimension keys to IDs. Results contain
resolved version pins and the exact asOf for replay. If groupBy is omitted, the
model's defaultGrouping applies; explicit `[]` requests an ungrouped aggregate.

Authorization is not configurable by query arguments. The host PDP issues exact
residual scopes for every relation and protected dimension. `org_wide` metrics
reject restricted access unless `rowScopedAllowed: true`; successful partial
results are marked. Optional metric valueAbility masks unavailable values in
SELECT and propagates masking through dependencies. Sensitive models require
auditRead; missing/failed obligation handlers reject before data release.

The host obligation callback receives `(actor, resolvedRequest, decision, obligations)`.
The resolved request includes the selected metric/dimension version IDs and asOf,
so durable audit or confirmation can bind to the exact report. Return true only
after every obligation is fulfilled; false or an exception prevents delivery.

Results expose semantic names, values, governance and explanation, never SQL.
The append-only rpt_run keeps SQL/bindings and result snapshots for trusted audit.
`database.reportingEnvironment()` captures the actual executor profile for
benchmark provenance; it is a diagnostic, not a query escape hatch.

The host can bind `database.reportingRollup(query: ..., request: ..., actor: ...,
source: ...)`. The ProjectionSource must be the committed append-only change
journal covering **every contributing relation**, including dimension changes,
and read the same database transaction snapshot. It is never a client-supplied
watermark. `ensureReady()` catches up and recomputes the governed result;
`rebuild()` starts from zero and bypasses cached facts. The arbitrary metric graph
is deliberately recomputed rather than updated with unsafe generic delta rules.

Cached reads still go through SemanticQuery, including fresh PDP and obligations.
They require explicit asOf plus matching subject/context, definitions, policy,
masking and journal watermark. Otherwise the service uses direct SQL or rejects.
A host reconnects the source by constructing its builder after reopening storage.
Rollups are disposable and may be deleted without losing authoritative data.
