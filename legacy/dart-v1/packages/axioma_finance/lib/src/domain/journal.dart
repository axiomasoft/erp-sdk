import 'dart:convert';
import 'package:axioma_contracts/axioma_contracts.dart';
import 'package:axioma_data/axioma_data.dart';
import 'package:axioma_utils/axioma_utils.dart';

/// Existing ULID identity, without a new identifier generator.
typedef EntryId = Ulid;

/// Early-bound surrogate of an account version.
typedef AccountVersionId = Ulid;

/// Maximum signed magnitude allowed on a journal line (`±(10^15 - 1)`).
const int maxJournalLineMagnitude = 999999999999999;

/// Maximum lines per journal entry (`line_no BETWEEN 1 AND 9000`).
const int maxJournalLinesPerEntry = 9000;

/// Canonical 10 reconciliation bridge codes for `MGMT <-> RSBU` parity.
const Set<String> canonicalReconBridgeCodes = {
  'IDENTICAL',
  'VAT_EXTRACTION_BRIDGE',
  'TIMING_ACCRUAL_DIFF',
  'VALUATION_POLICY_DIFF',
  'SCOPE_MGMT_ONLY',
  'TAX_NON_DEDUCTIBLE_PERM',
  'CURRENT_PROFIT_TAX',
  'TAX_TEMPORARY_DIFF',
  'INTERCOMPANY_ELIMINATION',
  'PRIOR_PERIOD_RESTATEMENT_84',
};

/// Canonical 9 tax-difference codes on `fin_journal_line.tax_diff_code`.
const Set<String> canonicalTaxDiffCodes = {
  'PERM_ART270_NONDED',
  'PERM_ART264_CAP_EXCESS',
  'PERM_ART54_PRIOR_YEAR_RATE',
  'PERM_ART251_EXEMPT',
  'PERM_ART251_INCOME_EXEMPT_NEG',
  'STRUCT_VAT_EXTRACTION',
  'TEMP_CARRYING_DIFF',
  'TEMP_LOSS_283',
  'RATE_CHANGE_REMEASURE',
};

/// Canonical deferred-tax origin channels.
const Set<String> canonicalPbu18Origins = {'pnl_99', 'oci_83', 'equity_84'};

/// Neutral double-entry direction.
enum PostingSide {
  /// Positive debit amount.
  debit,

  /// Positive credit amount.
  credit;

  /// Exact reversal direction.
  PostingSide get reversed => this == debit ? credit : debit;
}

/// Reversal / storno accounting representation.
enum StornoMode {
  /// Negative amount on the original side and account version (Red Storno).
  redNegative('red_negative'),

  /// Positive amount on the opposite side of the same account version.
  counterEntry('counter_entry');

  const StornoMode(this.wireName);

  /// Persisted wire value on `fin_journal_entry.storno_mode`.
  final String wireName;

  /// Parses wire name back to enum.
  static StornoMode parse(String value) => switch (value) {
    'red_negative' => StornoMode.redNegative,
    'counter_entry' => StornoMode.counterEntry,
    _ => throw ArgumentError.value(value, 'value', 'Unknown storno mode'),
  };
}

/// Whether a storno reverses an entire entry (or its remaining balance) or a
/// partial slice.
enum StornoScope {
  /// Full storno; permitted at most once per `(org_id, book_code, original)`.
  full,

  /// Partial storno; repeatable up to the O(1) `fin_storno_ceiling`.
  partial,
}

/// VAT register sheet kind on `fin_journal_entry.vat_sheet_kind`.
enum VatSheetKind {
  /// Primary VAT book sheet for an open VAT quarter.
  main('main'),

  /// Additional sheet (`additional_sheet`) for filed/closed VAT quarters.
  additionalSheet('additional_sheet');

  const VatSheetKind(this.wireName);

  /// Persisted wire value.
  final String wireName;

  /// Parses persisted wire value.
  static VatSheetKind parse(String value) => switch (value) {
    'main' => VatSheetKind.main,
    'additional_sheet' => VatSheetKind.additionalSheet,
    _ => throw ArgumentError.value(value, 'value', 'Unknown VAT sheet kind'),
  };
}

/// Explicit correspondence pair between a debit leg and a credit leg.
final class CorrPairInput {
  /// Connects leg [debitLineIndex] and leg [creditLineIndex] for
  /// [baseAmountMinor] functional minor units.
  const CorrPairInput({
    required this.debitLineIndex,
    required this.creditLineIndex,
    required this.baseAmountMinor,
    this.isIntraSynthetic = false,
  });

  /// Zero-based index of the debit leg inside `PostRequest.legs`.
  final int debitLineIndex;

  /// Zero-based index of the credit leg inside `PostRequest.legs`.
  final int creditLineIndex;

  /// Signed functional minor-unit amount matched between the pair.
  final int baseAmountMinor;

  /// Marks intra-synthetic reclassifications within the same parent account.
  final bool isIntraSynthetic;

  /// Canonical JSON representation for request hashing.
  Map<String, Object?> toJson() => {
    'debitLineIndex': debitLineIndex,
    'creditLineIndex': creditLineIndex,
    'baseAmountMinor': baseAmountMinor,
    'isIntraSynthetic': isIntraSynthetic,
  };
}

/// Explicit per-line adjustment for partial or custom storno commands.
final class StornoLineAdjustment {
  /// Declares storno magnitudes for one original line [origLineId].
  const StornoLineAdjustment({
    required this.origLineId,
    required this.amountMinor,
    required this.baseAmountMinor,
    this.nuAmountMinor = 0,
    this.qtyMicro = 0,
    this.sideOverride,
    this.accountVersionIdOverride,
    this.currencyOverride,
    this.isSensitiveEntryOverride,
    this.partyIdOverride,
    this.contractIdOverride,
    this.directionIdOverride,
    this.articleIdOverride,
    this.dimensionSetIdOverride,
  });

  /// Original `fin_journal_line.id` being stornoed.
  final String origLineId;

  /// Signed transaction-currency amount (negative for red storno, positive for
  /// counter-entry).
  final int amountMinor;

  /// Signed functional-currency amount.
  final int baseAmountMinor;

  /// Signed tax-accounting amount.
  final int nuAmountMinor;

  /// Signed micro-quantity (`10^6`).
  final int qtyMicro;

  /// Optional explicit side (must obey I3 rules for the selected storno mode).
  final PostingSide? sideOverride;

  /// Optional explicit account version (must match original line per I3).
  final String? accountVersionIdOverride;

  /// Optional explicit currency (must match original line per I3).
  final String? currencyOverride;

  /// Optional explicit sensitivity flag (must match original line per I3).
  final bool? isSensitiveEntryOverride;

  /// Optional explicit party override (must match original line per I3).
  final Object? partyIdOverride;

  /// Optional explicit contract override (must match original line per I3).
  final Object? contractIdOverride;

  /// Optional explicit direction override (must match original line per I3).
  final Object? directionIdOverride;

  /// Optional explicit article override (must match original line per I3).
  final Object? articleIdOverride;

  /// Optional explicit dimension-set override (must match original per I3).
  final Object? dimensionSetIdOverride;

  /// Canonical JSON representation.
  Map<String, Object?> toJson() => {
    'origLineId': origLineId,
    'amountMinor': amountMinor,
    'baseAmountMinor': baseAmountMinor,
    'nuAmountMinor': nuAmountMinor,
    'qtyMicro': qtyMicro,
    if (sideOverride != null) 'sideOverride': sideOverride!.name,
    if (accountVersionIdOverride != null)
      'accountVersionIdOverride': accountVersionIdOverride,
    if (currencyOverride != null) 'currencyOverride': currencyOverride,
    if (isSensitiveEntryOverride != null)
      'isSensitiveEntryOverride': isSensitiveEntryOverride,
  };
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
    this.contractId,
    this.dimensionSetId,
    this.openItemId,
    this.nuAmountMinor = 0,
    this.qtyMicro = 0,
    this.isRedStorno = false,
    this.stornoOfLineId,
    this.reconBridgeCode,
    this.pbu18Origin,
    this.taxDiffCode,
    this.isSensitiveEntry = false,
    Map<String, Object?> ext = const {},
  }) : ext = freezeMap(ext);

  /// Own account lineage resolved on business date.
  final Ulid accountId;

  /// Debit or credit.
  final PostingSide side;

  /// Original-currency amount (positive for normal legs, negative for red
  /// storno adjustments).
  final Money amount;

  /// Optional own analytical article.
  final Ulid? articleId;

  /// Optional own business direction.
  final Ulid? directionId;

  /// Optional own party/person.
  final Ulid? partyId;

  /// Optional contract identifier.
  final String? contractId;

  /// Optional deduplicated `fin_dimension_set.id` for dimensions 5..N.
  final String? dimensionSetId;

  /// Optional dedicated open-item identifier (outside `fin_dimension_set`).
  final String? openItemId;

  /// Signed tax-accounting (`NU`) amount in minor units.
  final int nuAmountMinor;

  /// Signed quantity in micro-units (`10^6`).
  final int qtyMicro;

  /// Whether this leg carries negative red-storno sign polarity.
  final bool isRedStorno;

  /// Optional target line ID when posting a storno leg.
  final String? stornoOfLineId;

  /// Optional line-level reconciliation bridge code.
  final String? reconBridgeCode;

  /// Optional deferred-tax channel (`pnl_99 | oci_83 | equity_84`).
  final String? pbu18Origin;

  /// Optional tax-difference classification code.
  final String? taxDiffCode;

  /// Marks sensitive payroll/confidential entries (homogeneity enforced across
  /// the full journal entry).
  final bool isSensitiveEntry;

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
    if (contractId != null) 'contractId': contractId,
    if (dimensionSetId != null) 'dimensionSetId': dimensionSetId,
    if (openItemId != null) 'openItemId': openItemId,
    if (nuAmountMinor != 0) 'nuAmountMinor': nuAmountMinor,
    if (qtyMicro != 0) 'qtyMicro': qtyMicro,
    if (isRedStorno) 'isRedStorno': isRedStorno,
    if (stornoOfLineId != null) 'stornoOfLineId': stornoOfLineId,
    if (reconBridgeCode != null) 'reconBridgeCode': reconBridgeCode,
    if (pbu18Origin != null) 'pbu18Origin': pbu18Origin,
    if (taxDiffCode != null) 'taxDiffCode': taxDiffCode,
    if (isSensitiveEntry) 'isSensitiveEntry': isSensitiveEntry,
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
    this.bookCode = 'RSBU',
    this.postingGroupId,
    this.entryKind = 'regular',
    this.reconBridgeCode = 'IDENTICAL',
    this.closeRunId,
    this.economicDate,
    this.docSignedOn,
    this.postingPeriod,
    this.taxPeriodNu,
    this.vatPeriod,
    this.vatSheetKind,
    Iterable<CorrPairInput>? corrPairs,
  }) : legs = List.unmodifiable(legs),
       corrPairs = corrPairs == null ? null : List.unmodifiable(corrPairs);

  /// Business date of the accounting entry.
  final BusinessDate occurredOn;

  /// User description, preserved for durable audit.
  final String description;

  /// At least two legs; Ledger validates functional I1a/I1b balance.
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

  /// Accounting book (`'RSBU'`, `'MGMT'`, `'MGMT_ELIM'`, ...).
  final String bookCode;

  /// Cross-book correlation group identifier for `INV-FIN-03`.
  final String? postingGroupId;

  /// Entry classification (`regular`, `month_close`, `year_reformation`,
  /// `settlement_clearing`, `settlement_reclass`, `fx_revaluation`, `storno`).
  final String entryKind;

  /// Reconciliation bridge code (`IDENTICAL`, `PRIOR_PERIOD_RESTATEMENT_84`,
  /// etc.).
  final String reconBridgeCode;

  /// Optional period-close DAG run identifier.
  final String? closeRunId;

  /// Economic event date (5-date vector).
  final BusinessDate? economicDate;

  /// Document signing / receipt date (5-date vector).
  final BusinessDate? docSignedOn;

  /// Explicit `YYYY-MM` posting period; must match `occurredOn.substring(0,7)`.
  final String? postingPeriod;

  /// Target tax-accounting period (`YYYY-Q#` / `YYYY-Y`).
  final String? taxPeriodNu;

  /// Target VAT quarter (`YYYY-Q#`).
  final String? vatPeriod;

  /// VAT sheet kind (`main` or `additional_sheet`).
  final VatSheetKind? vatSheetKind;

  /// Optional explicit debit-credit correspondence pairs.
  final List<CorrPairInput>? corrPairs;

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
    if (bookCode != 'RSBU') 'bookCode': bookCode,
    if (postingGroupId != null) 'postingGroupId': postingGroupId,
    if (entryKind != 'regular') 'entryKind': entryKind,
    if (reconBridgeCode != 'IDENTICAL') 'reconBridgeCode': reconBridgeCode,
    if (closeRunId != null) 'closeRunId': closeRunId,
    if (economicDate != null) 'economicDate': economicDate.toString(),
    if (docSignedOn != null) 'docSignedOn': docSignedOn.toString(),
    if (postingPeriod != null) 'postingPeriod': postingPeriod,
    if (taxPeriodNu != null) 'taxPeriodNu': taxPeriodNu,
    if (vatPeriod != null) 'vatPeriod': vatPeriod,
    if (vatSheetKind != null) 'vatSheetKind': vatSheetKind!.wireName,
    if (corrPairs != null)
      'corrPairs': corrPairs!.map((p) => p.toJson()).toList(),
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
    this.bookCode = 'RSBU',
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

  /// Target accounting book.
  final String bookCode;

  /// Routes through the complete multi-leg Ledger command.
  PostRequest toPost() => PostRequest(
    occurredOn: occurredOn,
    description: description,
    origin: 'manual',
    idempotencyKey: idempotencyKey,
    reason: reason,
    bookCode: bookCode,
    legs: [
      PostLeg(accountId: debit, side: PostingSide.debit, amount: amount),
      PostLeg(accountId: credit, side: PostingSide.credit, amount: amount),
    ],
  );
}

/// Full or partial reversal/storno command preserving original versions.
final class ReverseRequest {
  /// Requires an original entry and a new accounting date/retry key.
  ReverseRequest({
    required this.originalId,
    required this.occurredOn,
    required this.idempotencyKey,
    required this.description,
    this.reason,
    this.stornoMode = StornoMode.counterEntry,
    this.stornoScope = StornoScope.full,
    Iterable<StornoLineAdjustment>? partialLines,
    Iterable<CorrPairInput>? corrPairs,
    this.closeRunId,
    this.taxPeriodNu,
    this.vatPeriod,
    this.vatSheetKind,
  }) : partialLines = partialLines == null
           ? null
           : List.unmodifiable(partialLines),
       corrPairs = corrPairs == null ? null : List.unmodifiable(corrPairs);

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

  /// Storno polarity mode (`counterEntry` default for v1 compatibility;
  /// `redNegative` for negative-side red storno).
  final StornoMode stornoMode;

  /// Full (once per book) or partial (repeatable up to `fin_storno_ceiling`).
  final StornoScope stornoScope;

  /// Optional per-line storno adjustments (required for `StornoScope.partial`).
  final List<StornoLineAdjustment>? partialLines;

  /// Optional explicit debit-credit correspondence pairs for N:M storno
  /// entries.
  final List<CorrPairInput>? corrPairs;

  /// Optional period-close run identifier.
  final String? closeRunId;

  /// Optional NU tax period.
  final String? taxPeriodNu;

  /// Optional VAT period.
  final String? vatPeriod;

  /// Optional VAT sheet kind.
  final VatSheetKind? vatSheetKind;

  /// Canonical reversal request payload.
  Map<String, Object?> toJson() => {
    'kind': 'reverse',
    'original': originalId.toString(),
    'date': occurredOn.toString(),
    'description': description,
    'reason': reason,
    if (stornoMode != StornoMode.counterEntry)
      'stornoMode': stornoMode.wireName,
    if (stornoScope != StornoScope.full) 'stornoScope': stornoScope.name,
    if (partialLines != null)
      'partialLines': partialLines!.map((l) => l.toJson()).toList(),
    if (corrPairs != null)
      'corrPairs': corrPairs!.map((p) => p.toJson()).toList(),
    if (closeRunId != null) 'closeRunId': closeRunId,
    if (taxPeriodNu != null) 'taxPeriodNu': taxPeriodNu,
    if (vatPeriod != null) 'vatPeriod': vatPeriod,
    if (vatSheetKind != null) 'vatSheetKind': vatSheetKind!.wireName,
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

  /// Persisted line identifier.
  String get id => row['id']! as String;

  /// One-based line sequence within the entry.
  int get lineNo => row['line_no']! as int;

  /// Accounting book code.
  String get bookCode => row['book_code'] as String? ?? 'RSBU';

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

  /// Tax-accounting (`NU`) minor units.
  int get nuAmountMinor => row['nu_amount_minor'] as int? ?? 0;

  /// Quantity in micro-units (`10^6`).
  int get qtyMicro => row['qty_micro'] as int? ?? 0;

  /// Frozen FX reference, absent for same currency.
  String? get exchangeRateId => row['exchange_rate_id'] as String?;

  /// Original tax trace reference, retained by reversal.
  String? get taxCalculationId => row['tax_calculation_id'] as String?;

  /// Optional party identifier.
  String? get partyId => row['party_id'] as String?;

  /// Optional contract identifier.
  String? get contractId => row['contract_id'] as String?;

  /// Optional direction identifier.
  String? get directionId => row['direction_id'] as String?;

  /// Optional article identifier.
  String? get articleId => row['article_id'] as String?;

  /// Optional deduplicated dimension-set identifier.
  String? get dimensionSetId => row['dimension_set_id'] as String?;

  /// Optional open-item identifier.
  String? get openItemId => row['open_item_id'] as String?;

  /// Whether this line is a negative red-storno leg.
  bool get isRedStorno => (row['is_red_storno'] as bool?) ?? false;

  /// Optional original line ID targeted by a storno leg.
  String? get stornoOfLineId => row['storno_of_line_id'] as String?;

  /// Optional line-level reconciliation bridge code.
  String? get reconBridgeCode => row['recon_bridge_code'] as String?;

  /// Optional deferred-tax channel.
  String? get pbu18Origin => row['pbu18_origin'] as String?;

  /// Optional tax-difference code.
  String? get taxDiffCode => row['tax_diff_code'] as String?;

  /// Sensitivity flag.
  bool get isSensitiveEntry => (row['is_sensitive_entry'] as bool?) ?? false;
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

  /// Accounting posting period (`YYYY-MM`).
  String get postingPeriod =>
      header['posting_period'] as String? ??
      occurredOn.toString().substring(0, 7);

  /// Book code (`RSBU`, `MGMT`, `MGMT_ELIM`, ...).
  String get bookCode => header['book_code'] as String? ?? 'RSBU';

  /// Cross-book posting group identifier.
  String? get postingGroupId => header['posting_group_id'] as String?;

  /// Entry kind (`regular`, `storno`, `month_close`, ...).
  String get entryKind => header['entry_kind'] as String? ?? 'regular';

  /// Reconciliation bridge code.
  String get reconBridgeCode =>
      header['recon_bridge_code'] as String? ?? 'IDENTICAL';

  /// Storno mode wire value.
  String get stornoMode => header['storno_mode'] as String? ?? 'red_negative';

  /// Storno scope (`full` | `partial`), null for non-storno entries.
  String? get stornoScope => header['storno_scope'] as String?;

  /// Optional period-close run ID.
  String? get closeRunId => header['close_run_id'] as String?;

  /// Optional economic date.
  String? get economicDate => header['economic_date'] as String?;

  /// Optional document signed/received date.
  String? get docSignedOn => header['doc_signed_on'] as String?;

  /// Optional NU tax period.
  String? get taxPeriodNu => header['tax_period_nu'] as String?;

  /// Optional VAT period.
  String? get vatPeriod => header['vat_period'] as String?;

  /// Optional VAT sheet kind.
  String? get vatSheetKind => header['vat_sheet_kind'] as String?;

  /// First classified group position.
  int get firstSequence => header['sequence']! as int;

  /// Last classified group position; balance applies this entry once here.
  int get lastSequence => groups.last['sequence']! as int;

  /// Full or partial reversal linkage, or absent for an original.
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
