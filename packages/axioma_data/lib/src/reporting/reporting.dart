import 'dart:convert';

import 'package:axioma_contracts/axioma_contracts.dart';
import 'package:axioma_data/src/projections/projection_source.dart';
import 'package:axioma_data/src/reporting/reporting_persistence.dart';
import 'package:axioma_data/src/schema/ddl_policy.dart';
import 'package:axioma_data/src/schema/schema_module.dart';
import 'package:axioma_utils/axioma_utils.dart';

part 'metric_registry.dart';
part 'query_compiler.dart';
part 'rollup_builder.dart';
part 'semantic_query.dart';
part 'sql_compiler.dart';

/// Internal registry factory. SQL capability never appears in a public member.
MetricRegistry createMetricRegistry(ReportingPersistence store) =>
    MetricRegistry._(store);

/// Internal governed query composition, preserving a small public query API.
SemanticQuery createSemanticQuery(
  ReportingPersistence store,
  QueryAuthz authz,
  Clock clock,
  UlidGenerator ids,
  ReportingObligations? fulfill,
  ReportingLimits limits,
) => _SemanticQuery(store, authz, clock, ids, fulfill, limits);

/// Internal materialization factory; rejects a query from another database.
RollupBuilder createRollupBuilder(
  ReportingPersistence store,
  SemanticQuery query,
  SemanticRequest request,
  ActorContext actor,
  ProjectionSource source,
) {
  if (query is! _SemanticQuery ||
      !identical(query._store.identity, store.identity)) {
    throw ArgumentError('Query belongs to another database');
  }
  return RollupBuilder._(store, query, request, actor, source);
}
