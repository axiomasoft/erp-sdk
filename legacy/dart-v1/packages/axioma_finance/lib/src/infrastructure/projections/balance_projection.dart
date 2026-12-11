import 'package:axioma_data/axioma_data.dart';
import 'package:axioma_utils/axioma_utils.dart';

/// Disposable own-org balances over frozen version/currency/analytical grains.
final class BalanceProjection {
  /// Uses the Ledger organization lock and existing clock/identity providers.
  const BalanceProjection({
    required this.storage,
    required this.clock,
    required this.ids,
  });

  /// Trusted tenant materialization/source capability.
  final FinanceStorage storage;

  /// Disposable metadata timestamp source.
  final Clock clock;

  /// Disposable row identities.
  final UlidGenerator ids;

  /// Full atomic fold starts from zero; malformed source aborts replacement.
  Future<void> rebuild() => storage.transaction(() async {
    final head = await storage.head(storage.orgId);
    await storage.read(
      storage.orgId,
      after: 0,
      through: head,
    ); // completeness/version proof
    final balances = <String, Map<String, Object?>>{};
    for (final entry in await storage.journal()) {
      var debit = BigInt.zero;
      var credit = BigInt.zero;
      for (final line in entry.lines) {
        final amount = BigInt.from(line['base_amount_minor']! as int);
        final amtMinor = line['amount_minor']! as int;
        final nuMinor = (line['nu_amount_minor'] as int?) ?? 0;
        final qtyMicro = (line['qty_micro'] as int?) ?? 0;
        final isRed =
            line['is_red_storno'] == true || line['is_red_storno'] == 1;
        if (isRed) {
          if (amount > BigInt.zero ||
              amtMinor > 0 ||
              nuMinor > 0 ||
              qtyMicro > 0 ||
              (amount == BigInt.zero &&
                  amtMinor == 0 &&
                  nuMinor == 0 &&
                  qtyMicro == 0)) {
            throw StateError('Invalid committed leg');
          }
        } else if (amount < BigInt.zero ||
            amtMinor < 0 ||
            nuMinor < 0 ||
            qtyMicro < 0 ||
            (amount == BigInt.zero &&
                amtMinor == 0 &&
                nuMinor == 0 &&
                qtyMicro == 0)) {
          throw StateError('Invalid committed leg');
        }
        if (line['side'] == 'debit') {
          debit += amount;
        } else if (line['side'] == 'credit') {
          credit += amount;
        } else {
          throw StateError('Invalid committed side');
        }
      }
      if (entry.lines.length < 2 || debit != credit) {
        throw StateError('Unbalanced committed entry');
      }
      checkedToInt(debit);
      checkedToInt(credit);
      for (final line in entry.lines) {
        final bookCode =
            (line['book_code'] as String?) ??
            (entry.header['book_code'] as String?) ??
            'RSBU';
        final analytics = CanonicalJson.canonicalize({
          'article_id': line['article_id'],
          'direction_id': line['direction_id'],
          'party_id': line['party_id'],
          'ext': line['ext'],
        });
        final key = CanonicalJson.canonicalize([
          bookCode,
          line['account_version_id'],
          line['currency'],
          analytics,
        ]);
        final row = balances.putIfAbsent(
          key,
          () => {
            'id': ids.next().toString(),
            'created_at': clock.nowUtc().microsecondsSinceEpoch,
            'book_code': bookCode,
            'account_version_id': line['account_version_id'],
            'currency': line['currency'],
            'analytics': analytics,
            'as_of': entry.header['occurred_on'],
            'balance_minor': 0,
            'base_balance_minor': 0,
            'watermark': head,
          },
        );
        final sign = line['side'] == 'debit' ? BigInt.one : -BigInt.one;
        row['balance_minor'] = checkedToInt(
          BigInt.from(row['balance_minor']! as int) +
              sign * BigInt.from(line['amount_minor']! as int),
        );
        row['base_balance_minor'] = checkedToInt(
          BigInt.from(row['base_balance_minor']! as int) +
              sign * BigInt.from(line['base_amount_minor']! as int),
        );
        if ((row['as_of']! as String).compareTo(
              entry.header['occurred_on']! as String,
            ) <
            0) {
          row['as_of'] = entry.header['occurred_on'];
        }
      }
    }
    await storage.replaceBalances(balances.values.toList());
  });

  /// Catches up by atomically rebuilding the complete frozen grain set.
  Future<void> catchUp() => rebuild();

  /// Reads only own-org materialized balances; UI uses governed SemanticQuery.
  Future<List<Map<String, Object?>>> read() => storage.balances();
}
