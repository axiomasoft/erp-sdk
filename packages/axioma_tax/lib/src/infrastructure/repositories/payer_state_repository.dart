import 'package:axioma_contracts/axioma_contracts.dart' show OrgId;
import 'package:axioma_data/axioma_data.dart';
import 'package:axioma_tax/src/application/payer_state.dart';
import 'package:axioma_utils/axioma_utils.dart';

/// Atomically persists the exact fold, checkpoint and materialized tax rows.
/// The host source must classify all committed postings into metric deltas,
/// including emission postings. Source data is never rewritten by this class.
final class PayerStateRepository implements PayerStateProjector {
  /// Uses the existing tenant projection locking and full-rebuild machinery.
  PayerStateRepository({
    required AxiomaDatabase database,
    required OrgId orgId,
    required ProjectionSource source,
    required this.clock,
    required this.ids,
  }) : storage = database.forOrganization(orgId).taxPayerStates {
    final org = orgId.value.toString();
    _projection = database.projection(
      orgId: orgId,
      key: TaxPayerStateStorage.projectionKey,
      version: 1,
      source: _PositionedSource(source),
      initial: () => PayerState.empty(org).toJson(),
      reduce: (state, event) {
        final before = PayerState.fromJson(
          (state! as Map).cast<String, Object?>(),
        );
        final envelope = (event! as Map).cast<String, Object?>();
        final posting = PayerPosting.fromJson(
          envelope['position']! as int,
          (envelope['payload']! as Map).cast<String, Object?>(),
        );
        return before.applyPosting(posting).toJson();
      },
      clock: clock,
      ids: ids,
    );
  }

  /// Fixed tenant storage capability.
  final TaxPayerStateStorage storage;

  /// Infrastructure clock for disposable row metadata only.
  final Clock clock;

  /// Infrastructure identities, excluded from fold equality.
  final UlidGenerator ids;
  late final ProjectionBuilder _projection;

  @override
  Future<PayerState> catchUp() => _build(rebuild: false);

  @override
  Future<PayerState> rebuild() => _build(rebuild: true);

  Future<PayerState> _build({required bool rebuild}) =>
      storage.transaction(() async {
        final snapshot = await (rebuild
            ? _projection.rebuild()
            : _projection.ensureReady());
        final state = PayerState.fromJson(
          (snapshot.state! as Map).cast<String, Object?>(),
        );
        if (state.orgId != storage.orgId.value.toString() ||
            state.watermark != snapshot.watermark) {
          throw StateError('Payer-state checkpoint identity mismatch');
        }
        final prior = {
          for (final row in await storage.read())
            CanonicalJson.canonicalize([
              row['period_year'],
              row['party_id'],
              row['metric_key'],
            ]): row,
        };
        final now = clock.nowUtc().microsecondsSinceEpoch;
        await storage.replace([
          for (final key in state.metrics.keys.toList()..sort())
            _row(state.metrics[key]!, prior[key], now, rebuilt: rebuild),
        ]);
        return state;
      });

  Map<String, Object?> _row(
    PayerMetricState metric,
    Map<String, Object?>? prior,
    int now, {
    required bool rebuilt,
  }) => {
    'id': prior?['id'] ?? ids.next().toString(),
    'created_at': prior?['created_at'] ?? now,
    'org_id': storage.orgId.value.toString(),
    'party_id': metric.partyId,
    'metric_key': metric.metricKey,
    'period_year': metric.periodYear,
    'as_of': metric.asOf.toString(),
    'value_minor': metric.valueMinor,
    'value_nano': null,
    'raw_decimal': metric.rawDecimal,
    'source_watermark': metric.sourceWatermark,
    'rebuilt_at': rebuilt ? now : prior?['rebuilt_at'] ?? now,
  };
}

// Generic ProjectionBuilder deliberately gives reducers payloads only. Bind the
// authoritative source position outside that payload to prevent position
// spoofing.
final class _PositionedSource implements ProjectionSource {
  _PositionedSource(this.source);
  final ProjectionSource source;
  @override
  Future<int> head(OrgId orgId) => source.head(orgId);
  @override
  Future<List<ProjectionEvent>> read(
    OrgId orgId, {
    required int after,
    required int through,
  }) async => [
    for (final event in await source.read(
      orgId,
      after: after,
      through: through,
    ))
      ProjectionEvent(event.sequence, {
        'position': event.sequence,
        'payload': event.payload,
      }),
  ];
}
