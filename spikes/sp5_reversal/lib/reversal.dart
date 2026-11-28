/// A posting side; amounts remain positive minor units on both sides.
enum Side {
  /// Increases a debit balance.
  debit,

  /// Increases a credit balance.
  credit,
}

/// One immutable leg, bound to the account version used at posting time.
final class JournalLine {
  /// Creates a leg tied to its original version and dimensions.
  const JournalLine({
    required this.side,
    required this.accountVersionId,
    required this.baseAmountMinor,
    this.taxCalculationId,
    this.articleId,
    this.directionId,
    this.partyId,
  });

  /// Debit or credit.
  final Side side;

  /// Account version at original posting time.
  final String accountVersionId;

  /// Amount in the organization's functional currency minor units.
  final int baseAmountMinor;

  /// Tax calculation trace of the original leg, if any.
  final String? taxCalculationId;

  /// Original article dimension.
  final String? articleId;

  /// Original direction dimension.
  final String? directionId;

  /// Original party dimension.
  final String? partyId;

  /// Returns the equal opposite leg with all version keys unchanged.
  JournalLine reversed() => JournalLine(
    side: side == Side.debit ? Side.credit : Side.debit,
    accountVersionId: accountVersionId,
    baseAmountMinor: baseAmountMinor,
    taxCalculationId: taxCalculationId,
    articleId: articleId,
    directionId: directionId,
    partyId: partyId,
  );
}

/// Append-only journal value.
/// Production persistence and validation belong to Ledger.
final class JournalEntry {
  /// Creates an entry header and its legs.
  const JournalEntry({
    required this.id,
    required this.orgId,
    required this.lines,
    this.reversalOfId,
  });

  /// Unique entry identifier.
  final String id;

  /// Tenant that owns the posting.
  final String orgId;

  /// Frozen legs of the posting.
  final List<JournalLine> lines;

  /// Original entry identifier for a reversal.
  final String? reversalOfId;
}

/// Constructs a new posting with the exact dimensions of the original legs.
abstract final class Reversal {
  /// Builds a new posting linked to [original].
  static JournalEntry of(JournalEntry original, {required String id}) {
    if (id == original.id) {
      throw ArgumentError.value(id, 'id', 'Reversal needs a distinct id');
    }
    return JournalEntry(
      id: id,
      orgId: original.orgId,
      reversalOfId: original.id,
      lines: List.unmodifiable(original.lines.map((line) => line.reversed())),
    );
  }
}

/// Minimal fin_balance_projection analogue.
/// Keys include frozen versions and dimensions.
Map<(String, String, String?, String?, String?, String?), int> contributions(
  Iterable<JournalEntry> entries,
) {
  final result = <(String, String, String?, String?, String?, String?), int>{};
  for (final entry in entries) {
    for (final line in entry.lines) {
      final key = (
        entry.orgId,
        line.accountVersionId,
        line.taxCalculationId,
        line.articleId,
        line.directionId,
        line.partyId,
      );
      final amount = line.side == Side.debit
          ? line.baseAmountMinor
          : -line.baseAmountMinor;
      result.update(key, (value) => value + amount, ifAbsent: () => amount);
    }
  }
  return result;
}
