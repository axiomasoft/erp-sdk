import 'dart:convert';
import 'package:axioma_contracts/axioma_contracts.dart';
import 'package:axioma_data/axioma_data.dart';
import 'package:axioma_utils/axioma_utils.dart';

/// Existing ULID identity, without a new identifier generator.
typedef EntryId = Ulid;

/// Early-bound surrogate of an account version.
typedef AccountVersionId = Ulid;

/// Neutral double-entry direction.
enum PostingSide {
  /// Positive debit amount.
  debit,

  /// Positive credit amount.
  credit;

  /// Exact reversal direction.
  PostingSide get reversed => this == debit ? credit : debit;
}

/// Requested leg uses lineage, never caller-selected account/tax versions.
final class PostLeg {
  /// Deep-freezes extension data at the command boundary.
  PostLeg({
    required this.accountId,
    required this.side,
    required this.amount,
    this.articleId,
    this.directionId,
    this.partyId,
    Map<String, Object?> ext = const {},
  }) : ext = freezeMap(ext);

  /// Own account lineage resolved on business date.
  final Ulid accountId;

  /// Debit or credit.
  final PostingSide side;

  /// Positive original-currency amount.
  final Money amount;

  /// Optional own analytical article.
  final Ulid? articleId;

  /// Optional own business direction.
  final Ulid? directionId;

  /// Optional own party/person.
  final Ulid? partyId;

  /// Deep immutable extension attributes.
  final Map<String, Object?> ext;

  /// Canonical request shape, excluding generated IDs and clock.
  Map<String, Object?> toJson() => {
    'accountId': accountId.toString(),
    'side': side.name,
    'amount': amount.amountMinor,
    'currency': amount.currencyCode,
    'articleId': articleId?.toString(),
    'directionId': directionId?.toString(),
    'partyId': partyId?.toString(),
    'ext': ext,
  };
}

/// Immutable user command; trusted tax inputs/deltas are not payload fields.
final class PostRequest {
  /// Copies the complete ordered leg list before any asynchronous work.
  PostRequest({
    required this.occurredOn,
    required this.description,
    required Iterable<PostLeg> legs,
    required this.origin,
    this.idempotencyKey,
    this.documentId,
    this.documentStamp,
    this.reason,
  }) : legs = List.unmodifiable(legs);

  /// Business date of the accounting entry.
  final BusinessDate occurredOn;

  /// User description, preserved for durable audit.
  final String description;

  /// At least two legs; Ledger validates functional balance.
  final List<PostLeg> legs;

  /// Registered source: manual/import/sync/draft_ai/draft_ocr/local.
  final String origin;

  /// Durable repeat identity; required except explicit local commands.
  final String? idempotencyKey;

  /// Optional primary draft document.
  final Ulid? documentId;

  /// Optimistic complete header/lines stamp, required with documentId.
  final String? documentStamp;

  /// Justification for a separately authorized soft-period override.
  final String? reason;

  /// Hash input does not depend on generated storage identities.
  Map<String, Object?> toJson() => {
    'kind': 'post',
    'date': occurredOn.toString(),
    'description': description,
    'legs': legs.map((l) => l.toJson()).toList(),
    'origin': origin,
    'documentId': documentId?.toString(),
    'documentStamp': documentStamp,
    'reason': reason,
  };
}

/// Convenience command retaining the same validation/authorization path.
final class SimplePostRequest {
  /// Declares one debit and one credit lineage for a same-currency amount.
  const SimplePostRequest({
    required this.debit,
    required this.credit,
    required this.amount,
    required this.occurredOn,
    required this.description,
    required this.idempotencyKey,
    this.reason,
  });

  /// Debit lineage.
  final Ulid debit;

  /// Credit lineage.
  final Ulid credit;

  /// Original-currency amount.
  final Money amount;

  /// Business date.
  final BusinessDate occurredOn;

  /// Entry description.
  final String description;

  /// Durable retry key.
  final String idempotencyKey;

  /// Optional period justification.
  final String? reason;

  /// Routes through the complete multi-leg Ledger command.
  PostRequest toPost() => PostRequest(
    occurredOn: occurredOn,
    description: description,
    origin: 'manual',
    idempotencyKey: idempotencyKey,
    reason: reason,
    legs: [
      PostLeg(accountId: debit, side: PostingSide.debit, amount: amount),
      PostLeg(accountId: credit, side: PostingSide.credit, amount: amount),
    ],
  );
}

/// Full reversal command; the user cannot replace original versions/amounts.
final class ReverseRequest {
  /// Requires an original and a new accounting date/retry key.
  const ReverseRequest({
    required this.originalId,
    required this.occurredOn,
    required this.idempotencyKey,
    required this.description,
    this.reason,
  });

  /// Original own entry.
  final EntryId originalId;

  /// Corrective business date determining the reversed metric buckets.
  final BusinessDate occurredOn;

  /// Durable retry identity.
  final String idempotencyKey;

  /// Correction description.
  final String description;

  /// Optional period justification.
  final String? reason;

  /// Canonical full-reversal request.
  Map<String, Object?> toJson() => {
    'kind': 'reverse',
    'original': originalId.toString(),
    'date': occurredOn.toString(),
    'description': description,
    'reason': reason,
  };
}

/// Frozen persisted leg, including original and functional denominations.
final class JournalLine {
  /// Reconstructs primitive fields and deep-freezes JSON extensions.
  JournalLine.fromRow(Map<String, Object?> row)
    : row = Map.unmodifiable(row),
      ext = freezeMap(
        (jsonDecode(row['ext']! as String) as Map).cast<String, Object?>(),
      );

  /// Immutable storage primitives.
  final Map<String, Object?> row;

  /// Immutable analytical extension payload.
  final Map<String, Object?> ext;

  /// Frozen surrogate account version.
  AccountVersionId get accountVersionId =>
      Ulid.parse(row['account_version_id']! as String);

  /// Debit/credit direction.
  PostingSide get side => PostingSide.values.byName(row['side']! as String);

  /// Original-currency amount.
  Money get amount =>
      Money(row['amount_minor']! as int, row['currency']! as String);

  /// Functional currency minor units.
  int get baseAmountMinor => row['base_amount_minor']! as int;

  /// Frozen FX reference, absent for same currency.
  String? get exchangeRateId => row['exchange_rate_id'] as String?;

  /// Original tax trace reference, retained by reversal.
  String? get taxCalculationId => row['tax_calculation_id'] as String?;
}

/// Immutable committed entry, including its complete classified range.
final class JournalEntry {
  /// Does not expose storage mutable lists or decoded JSON containers.
  JournalEntry.fromStored(StoredFinanceEntry stored)
    : header = stored.header,
      lines = List.unmodifiable(stored.lines.map(JournalLine.fromRow)),
      groups = stored.groups;

  /// Header primitives, including sequence and canonical exact emissions.
  final Map<String, Object?> header;

  /// Complete immutable ordered legs.
  final List<JournalLine> lines;

  /// Canonical PayerPosting payloads in commit order.
  final List<Map<String, Object?>> groups;

  /// Committed identity.
  EntryId get id => Ulid.parse(header['id']! as String);

  /// Fixed trusted tenant.
  OrgId get orgId => OrgId(Ulid.parse(header['org_id']! as String));

  /// Accounting business date.
  BusinessDate get occurredOn =>
      BusinessDate.parse(header['occurred_on']! as String);

  /// First classified group position.
  int get firstSequence => header['sequence']! as int;

  /// Last classified group position; balance applies this entry once here.
  int get lastSequence => groups.last['sequence']! as int;

  /// Full reversal linkage, or absent for an original.
  String? get reversalOfId => header['reversal_of_id'] as String?;
}

/// Success is always a persisted journal entry, including idempotent retries.
typedef PostedEntry = JournalEntry;

/// Detaches JSON recursively, rejecting unsupported primitive values.
Map<String, Object?> freezeMap(Map<String, Object?> value) {
  Object? freeze(Object? v) => switch (v) {
    Map() => Map<String, Object?>.unmodifiable(
      v.map((k, x) => MapEntry(k as String, freeze(x))),
    ),
    List() => List<Object?>.unmodifiable(v.map(freeze)),
    _ => v,
  };
  return freeze(jsonDecode(CanonicalJson.canonicalize(value)))!
      as Map<String, Object?>;
}
