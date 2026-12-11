import 'package:axioma_contracts/axioma_contracts.dart';
import 'package:axioma_finance/src/application/ledger.dart';
import 'package:axioma_finance/src/domain/journal.dart';
import 'package:axioma_utils/axioma_utils.dart';

/// Input target bucket for [CumulativeTargetPoster].
final class CumulativeTargetBucket<K> {
  /// Declares a target bucket identified by [key] and canonical string [keyId].
  const CumulativeTargetBucket({
    required this.key,
    required this.keyId,
    required this.debitAccountId,
    required this.creditAccountId,
    required this.currentBalanceMinor,
    this.targetMinor,
    this.weight,
    this.articleId,
    this.directionId,
    this.partyId,
    this.contractId,
    this.dimensionSetId,
    this.pbu18Origin,
    this.taxDiffCode,
    this.isSensitiveEntry = false,
  });

  /// Domain key for this cumulative bucket.
  final K key;

  /// Deterministic tie-break key used by `MoneyAllocation.allocateKeyed`.
  final String keyId;

  /// Debit account lineage for positive deltas (and negative red storno legs).
  final Ulid debitAccountId;

  /// Credit account lineage for positive deltas (and negative red storno legs).
  final Ulid creditAccountId;

  /// Current posted cumulative balance in minor units before this run.
  final int currentBalanceMinor;

  /// Direct target balance in minor units (used by per-key posting).
  final int? targetMinor;

  /// Non-negative allocation weight (used by aggregate top-down posting).
  final BigInt? weight;

  /// Optional analytical article.
  final Ulid? articleId;

  /// Optional analytical direction.
  final Ulid? directionId;

  /// Optional analytical party.
  final Ulid? partyId;

  /// Optional contract identifier.
  final String? contractId;

  /// Optional dimension-set identifier.
  final String? dimensionSetId;

  /// Optional deferred-tax channel (`pnl_99 | oci_83 | equity_84`).
  final String? pbu18Origin;

  /// Optional tax-difference code.
  final String? taxDiffCode;

  /// Entry sensitivity flag.
  final bool isSensitiveEntry;
}

/// Planned delta for one key [K] before posting to [Ledger].
final class PlannedTargetDelta<K> {
  /// Captures exact target, prior balance, and computed `delta = target - cur`.
  const PlannedTargetDelta({
    required this.bucket,
    required this.targetMinor,
    required this.currentBalanceMinor,
    required this.deltaMinor,
  });

  /// Source bucket specification.
  final CumulativeTargetBucket<K> bucket;

  /// Resolved target balance in minor units.
  final int targetMinor;

  /// Current posted balance before this delta.
  final int currentBalanceMinor;

  /// Exact signed delta (`targetMinor - currentBalanceMinor`).
  final int deltaMinor;

  /// True when `deltaMinor < 0` and must be emitted as negative Red Storno.
  bool get isRedStorno => deltaMinor < 0;
}

/// Result of executing [CumulativeTargetPoster.postAggregate] or
/// [CumulativeTargetPoster.postTargets].
final class CumulativeTargetPostResult<K> {
  /// Freezes planned deltas and committed journal entries.
  CumulativeTargetPostResult({
    required Iterable<PlannedTargetDelta<K>> deltas,
    required Iterable<PostedEntry> entries,
  }) : deltas = List.unmodifiable(deltas),
       entries = List.unmodifiable(entries);

  /// All non-zero planned deltas in canonical order.
  final List<PlannedTargetDelta<K>> deltas;

  /// Journal entries committed to [Ledger] (positive regular + negative red
  /// storno entries).
  final List<PostedEntry> entries;
}

/// Universal cumulative target poster (`delta = target - currentBalance`).
///
/// Eliminates "delta-of-delta" drift by always reconciling from an exact
/// cumulative target, distributing aggregate targets downward through
/// `MoneyAllocation.allocateKeyed` (Hamilton largest-remainder, exact ints),
/// and automatically emitting negative Red Storno legs whenever `delta < 0`.
final class CumulativeTargetPoster<K> {
  /// Binds this poster to a [Ledger].
  const CumulativeTargetPoster(this.ledger);

  /// Underlying ledger writer.
  final Ledger ledger;

  /// Purely computes exact per-key deltas from an aggregate [aggregateTarget]
  /// distributed downward via `MoneyAllocation.allocateKeyed`.
  List<PlannedTargetDelta<K>> planAggregate({
    required Money aggregateTarget,
    required List<CumulativeTargetBucket<K>> buckets,
  }) {
    if (buckets.isEmpty) return const [];
    final weighted = <({String key, BigInt weight})>[];
    for (final b in buckets) {
      final w = b.weight;
      if (w == null || w < BigInt.zero) {
        throw ArgumentError('Aggregate target buckets require non-negative '
            'BigInt weight');
      }
      weighted.add((key: b.keyId, weight: w));
    }
    final allocated = aggregateTarget.allocateKeyed(weighted);
    final result = <PlannedTargetDelta<K>>[];
    for (final b in buckets) {
      final target = allocated[b.keyId]!.amountMinor;
      final delta = checkedToInt(
        BigInt.from(target) - BigInt.from(b.currentBalanceMinor),
      );
      if (delta != 0) {
        result.add(
          PlannedTargetDelta<K>(
            bucket: b,
            targetMinor: target,
            currentBalanceMinor: b.currentBalanceMinor,
            deltaMinor: delta,
          ),
        );
      }
    }
    return List.unmodifiable(result);
  }

  /// Purely computes exact per-key deltas when each bucket carries its own
  /// explicit `targetMinor`.
  List<PlannedTargetDelta<K>> planTargets(
    List<CumulativeTargetBucket<K>> buckets,
  ) {
    final result = <PlannedTargetDelta<K>>[];
    for (final b in buckets) {
      final target = b.targetMinor;
      if (target == null) {
        throw ArgumentError('Direct target bucket ${b.keyId} missing '
            'targetMinor');
      }
      final delta = checkedToInt(
        BigInt.from(target) - BigInt.from(b.currentBalanceMinor),
      );
      if (delta != 0) {
        result.add(
          PlannedTargetDelta<K>(
            bucket: b,
            targetMinor: target,
            currentBalanceMinor: b.currentBalanceMinor,
            deltaMinor: delta,
          ),
        );
      }
    }
    return List.unmodifiable(result);
  }

  /// Distributes [aggregateTarget] across [buckets] via `allocateKeyed` and
  /// posts positive deltas as regular entries and negative deltas as Red Storno
  /// entries through [Ledger.post].
  Future<Result<CumulativeTargetPostResult<K>>> postAggregate({
    required Money aggregateTarget,
    required List<CumulativeTargetBucket<K>> buckets,
    required BusinessDate occurredOn,
    required String description,
    required String idempotencyKeyPrefix,
    String bookCode = 'RSBU',
    String entryKind = 'month_close',
    String reconBridgeCode = 'IDENTICAL',
    String? closeRunId,
    String? postingGroupId,
    String? reason,
  }) async {
    final planned = planAggregate(
      aggregateTarget: aggregateTarget,
      buckets: buckets,
    );
    return _postPlanned(
      planned: planned,
      currencyCode: aggregateTarget.currencyCode,
      occurredOn: occurredOn,
      description: description,
      idempotencyKeyPrefix: idempotencyKeyPrefix,
      bookCode: bookCode,
      entryKind: entryKind,
      reconBridgeCode: reconBridgeCode,
      closeRunId: closeRunId,
      postingGroupId: postingGroupId,
      reason: reason,
    );
  }

  /// Posts per-key cumulative target deltas through [Ledger.post], emitting
  /// automatic Red Storno entries whenever `target - currentBalance < 0`.
  Future<Result<CumulativeTargetPostResult<K>>> postTargets({
    required String currencyCode,
    required List<CumulativeTargetBucket<K>> buckets,
    required BusinessDate occurredOn,
    required String description,
    required String idempotencyKeyPrefix,
    String bookCode = 'RSBU',
    String entryKind = 'month_close',
    String reconBridgeCode = 'IDENTICAL',
    String? closeRunId,
    String? postingGroupId,
    String? reason,
  }) async {
    final planned = planTargets(buckets);
    return _postPlanned(
      planned: planned,
      currencyCode: currencyCode,
      occurredOn: occurredOn,
      description: description,
      idempotencyKeyPrefix: idempotencyKeyPrefix,
      bookCode: bookCode,
      entryKind: entryKind,
      reconBridgeCode: reconBridgeCode,
      closeRunId: closeRunId,
      postingGroupId: postingGroupId,
      reason: reason,
    );
  }

  Future<Result<CumulativeTargetPostResult<K>>> _postPlanned({
    required List<PlannedTargetDelta<K>> planned,
    required String currencyCode,
    required BusinessDate occurredOn,
    required String description,
    required String idempotencyKeyPrefix,
    required String bookCode,
    required String entryKind,
    required String reconBridgeCode,
    String? closeRunId,
    String? postingGroupId,
    String? reason,
  }) async {
    if (planned.isEmpty) {
      return Result.ok(
        CumulativeTargetPostResult<K>(deltas: const [], entries: const []),
      );
    }
    final positive = planned.where((d) => !d.isRedStorno).toList();
    final negative = planned.where((d) => d.isRedStorno).toList();
    final entries = <PostedEntry>[];

    Future<Result<PostedEntry>> postBatch(
      List<PlannedTargetDelta<K>> batch,
      String suffix,
    ) {
      final legs = <PostLeg>[];
      final pairs = <CorrPairInput>[];
      for (final d in batch) {
        final b = d.bucket;
        final drIdx = legs.length;
        final crIdx = drIdx + 1;
        legs
          ..add(
            PostLeg(
              accountId: b.debitAccountId,
              side: PostingSide.debit,
              amount: Money(d.deltaMinor, currencyCode),
              articleId: b.articleId,
              directionId: b.directionId,
              partyId: b.partyId,
              contractId: b.contractId,
              dimensionSetId: b.dimensionSetId,
              isRedStorno: d.isRedStorno,
              pbu18Origin: b.pbu18Origin,
              taxDiffCode: b.taxDiffCode,
              isSensitiveEntry: b.isSensitiveEntry,
            ),
          )
          ..add(
            PostLeg(
              accountId: b.creditAccountId,
              side: PostingSide.credit,
              amount: Money(d.deltaMinor, currencyCode),
              articleId: b.articleId,
              directionId: b.directionId,
              partyId: b.partyId,
              contractId: b.contractId,
              dimensionSetId: b.dimensionSetId,
              isRedStorno: d.isRedStorno,
              pbu18Origin: b.pbu18Origin,
              taxDiffCode: b.taxDiffCode,
              isSensitiveEntry: b.isSensitiveEntry,
            ),
          );
        pairs.add(
          CorrPairInput(
            debitLineIndex: drIdx,
            creditLineIndex: crIdx,
            baseAmountMinor: d.deltaMinor,
          ),
        );
      }
      return ledger.post(
        PostRequest(
          occurredOn: occurredOn,
          description: description,
          origin: 'manual',
          idempotencyKey: '$idempotencyKeyPrefix:$suffix',
          bookCode: bookCode,
          entryKind: entryKind,
          reconBridgeCode: reconBridgeCode,
          closeRunId: closeRunId,
          postingGroupId: postingGroupId,
          reason: reason,
          legs: legs,
          corrPairs: pairs,
        ),
      );
    }

    if (positive.isNotEmpty) {
      final res = await postBatch(positive, 'pos');
      if (res.isErr) return Result.failure(res.failureOrNull!);
      entries.add(res.getOrThrow());
    }
    if (negative.isNotEmpty) {
      final res = await postBatch(negative, 'red');
      if (res.isErr) return Result.failure(res.failureOrNull!);
      entries.add(res.getOrThrow());
    }
    return Result.ok(
      CumulativeTargetPostResult<K>(deltas: planned, entries: entries),
    );
  }
}
