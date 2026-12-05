import 'package:axioma_contracts/axioma_contracts.dart';
import 'package:axioma_data/axioma_data.dart';
import 'package:axioma_finance/src/application/context.dart';
import 'package:axioma_utils/axioma_utils.dart';

/// Canonical open-item kinds on `fin_open_item.item_kind`.
enum OpenItemKind {
  /// Customer receivable invoice.
  arInvoice('AR_INVOICE'),

  /// Customer prepayment / advance received.
  arAdvance('AR_ADVANCE'),

  /// Supplier payable bill.
  apBill('AP_BILL'),

  /// Supplier prepayment / advance paid.
  apAdvance('AP_ADVANCE'),

  /// Customer credit memo.
  arCreditMemo('AR_CREDIT_MEMO'),

  /// Supplier debit memo.
  apDebitMemo('AP_DEBIT_MEMO'),

  /// Customer overpayment.
  arOverpayment('AR_OVERPAYMENT'),

  /// Supplier overpayment.
  apOverpayment('AP_OVERPAYMENT');

  const OpenItemKind(this.wireName);

  /// Persisted wire value.
  final String wireName;
}

/// Append-only settlement batch kind on `fin_settlement_batch.batch_kind`.
enum SettlementBatchKind {
  /// Bilateral clearing of open items.
  clearing('CLEARING'),

  /// Multilateral netting across parties/contracts (e.g. Art. 410 GK RF).
  tripartiteNetting('TRIPARTITE_NETTING'),

  /// Price/volume adjustment settlement delta.
  ukdAdjustment('UKD_ADJUSTMENT'),

  /// Full reversal of an earlier settlement batch before storno.
  unallocation('UNALLOCATION'),

  /// Bad-debt / uncollectible write-off clearing.
  writeOff('WRITE_OFF');

  const SettlementBatchKind(this.wireName);

  /// Persisted wire value.
  final String wireName;
}

/// Append-only zero-reposting settlement mode on
/// `fin_settlement_batch.settlement_mode`.
enum SettlementMode {
  /// Payment directly settles an already-open obligation (`d_inv <= d_pay`).
  directOnPay('direct_on_pay'),

  /// Clearing entry settles a prior advance against an invoice
  /// (`d_adv < d_inv`).
  clearingEntry('clearing_entry'),

  /// Retroactive reclassification when an earlier invoice arrives after an
  /// advance (`d_inv <= d_adv`) without reposting prior documents.
  retroReclass('retro_reclass'),

  /// Multilateral / tripartite netting across distinct `(party, contract)`
  /// pairs under canonically sorted multi-locks.
  tripartite410gk('tripartite_410gk'),

  /// Unallocation reversing prior clearing legs to allow storno.
  unallocationStorno('unallocation_storno');

  const SettlementMode(this.wireName);

  /// Persisted wire value.
  final String wireName;
}

/// Leg role inside an N-ary `fin_settlement_batch`.
enum SettlementLegRole {
  /// Obligation side being reduced (e.g. receivable / payable invoice).
  debitObligation('DEBIT_OBLIGATION'),

  /// Settlement credit side being consumed (e.g. advance / payment / memo).
  creditSettlement('CREDIT_SETTLEMENT');

  const SettlementLegRole(this.wireName);

  /// Persisted wire value.
  final String wireName;
}

/// Request to open a tracked `fin_open_item` linked to a posted journal line.
final class OpenItemRequest {
  /// Declares the 4-component initial open balances of a ledger position.
  const OpenItemRequest({
    required this.itemKind,
    required this.entryId,
    required this.lineId,
    required this.accountVersionId,
    required this.currency,
    required this.economicDate,
    required this.origAmountMinor,
    required this.origBuBaseMinor,
    required this.origNuBaseMinor,
    required this.origVatMinor,
    this.partyId,
    this.contractId,
    this.agencyPrincipalPartyId,
    this.fxSettlementMode = 'STANDARD',
    this.vatRateCode,
  });

  /// Position kind.
  final OpenItemKind itemKind;

  /// Owning journal entry ID.
  final String entryId;

  /// Owning journal line ID.
  final String lineId;

  /// Account version ID.
  final String accountVersionId;

  /// Counterparty ID.
  final String? partyId;

  /// Contract ID.
  final String? contractId;

  /// Agency principal party ID; non-null positions cannot be netted with
  /// own-account positions or with a different principal.
  final String? agencyPrincipalPartyId;

  /// Transaction currency code.
  final String currency;

  /// Economic event date.
  final BusinessDate economicDate;

  /// FX settlement mode (`STANDARD`, `UE_CONTRACT_RATE`, etc.).
  final String fxSettlementMode;

  /// Optional VAT rate code.
  final String? vatRateCode;

  /// Original transaction-currency gross amount.
  final int origAmountMinor;

  /// Original functional-currency BU base amount.
  final int origBuBaseMinor;

  /// Original functional-currency NU base amount.
  final int origNuBaseMinor;

  /// Original VAT minor amount.
  final int origVatMinor;
}

/// One leg target inside a [SettlementBatchRequest].
final class SettlementLegInput {
  /// Specifies [openItemId], [legRole], and positive gross [clearAmountMinor]
  /// to clear from the open item via the telescopic 4-component formula.
  const SettlementLegInput({
    required this.openItemId,
    required this.legRole,
    required this.clearAmountMinor,
  });

  /// Target `fin_open_item.id`.
  final String openItemId;

  /// Obligation or settlement side.
  final SettlementLegRole legRole;

  /// Positive gross transaction-currency minor units to clear.
  final int clearAmountMinor;
}

/// Command to execute an N-ary append-only settlement batch.
final class SettlementBatchRequest {
  /// Freezes all legs before acquiring canonical `(party_id, contract_id)`
  /// locks.
  SettlementBatchRequest({
    required this.batchKind,
    required this.settlementMode,
    required this.effectiveDate,
    required Iterable<SettlementLegInput> legs,
    required this.idempotencyKey,
    this.journalEntryId,
    this.reason,
    this.roundingMode = RoundingMode.halfUp,
  }) : legs = List.unmodifiable(legs);

  /// Settlement batch kind.
  final SettlementBatchKind batchKind;

  /// Clearing / netting mode.
  final SettlementMode settlementMode;

  /// Effective business date.
  final BusinessDate effectiveDate;

  /// N-ary legs participating in this clearing batch.
  final List<SettlementLegInput> legs;

  /// Durable idempotency identity.
  final String idempotencyKey;

  /// Optional linked clearing / reclass journal entry ID.
  final String? journalEntryId;

  /// Optional justification.
  final String? reason;

  /// Exact integer rounding mode for partial telescopic proportions.
  final RoundingMode roundingMode;
}

/// Exact 4-component telescopic clearing vector computed in `BigInt`.
final class TelescopicClearVector {
  /// All 4 components are exact signed integers (`0` floating-point drift).
  const TelescopicClearVector({
    required this.clearAmountMinor,
    required this.clearBuBaseMinor,
    required this.clearNuBaseMinor,
    required this.clearVatMinor,
    required this.closesItem,
  });

  /// Cleared transaction-currency amount.
  final int clearAmountMinor;

  /// Cleared functional BU base amount.
  final int clearBuBaseMinor;

  /// Cleared functional NU base amount.
  final int clearNuBaseMinor;

  /// Cleared VAT amount.
  final int clearVatMinor;

  /// True when `clearAmountMinor == openAmountMinor` (all 4 balances become 0).
  final bool closesItem;
}

/// Committed immutable N-ary settlement batch with its signed legs.
final class SettlementBatchResult {
  /// Freezes persisted batch header and legs.
  SettlementBatchResult({
    required Map<String, Object?> batch,
    required Iterable<Map<String, Object?>> legs,
  }) : batch = Map.unmodifiable(batch),
       legs = List.unmodifiable(legs.map(Map<String, Object?>.unmodifiable));

  /// Persisted `fin_settlement_batch` row.
  final Map<String, Object?> batch;

  /// Persisted `fin_settlement_leg` rows.
  final List<Map<String, Object?>> legs;

  /// Batch identifier.
  String get id => batch['id']! as String;
}

/// Universal N-ary open-item clearing engine (`fin_open_item` + WORM
/// `fin_settlement_batch` / `fin_settlement_leg`) with zero reposting,
/// deadlock-free C-order `(party_id, contract_id)` multi-locks, agency
/// isolation, and 4-component telescopic exact clearing.
final class SettlementAllocationEngine {
  /// Binds this engine to the trusted [FinanceContext].
  const SettlementAllocationEngine(this.context);

  /// Trusted tenant, authz, clock, and ULID context.
  final FinanceContext context;

  FinanceStorage get _storage => context.access.finance;

  /// Pure telescopic 4-component proportion formula in `BigInt`:
  ///
  /// When `clearGrossMinor == openAmountMinor`, returns the exact remaining
  /// tuple `(openAmountMinor, openBuBaseMinor, openNuBaseMinor, openVatMinor)`
  /// without division so zero residual minor units ("eternal kopecks") can
  /// remain. Otherwise computes `divRounded(open_x * clearGrossMinor,
  /// openAmountMinor, roundingMode)` for each component.
  static TelescopicClearVector computeTelescopicClear({
    required int openAmountMinor,
    required int openBuBaseMinor,
    required int openNuBaseMinor,
    required int openVatMinor,
    required int clearGrossMinor,
    RoundingMode roundingMode = RoundingMode.halfUp,
  }) {
    if (openAmountMinor <= 0) {
      throw ArgumentError('Open item amount must be positive');
    }
    if (clearGrossMinor <= 0 || clearGrossMinor > openAmountMinor) {
      throw ArgumentError(
        'clearGrossMinor ($clearGrossMinor) must be in 1..$openAmountMinor',
      );
    }
    if (clearGrossMinor == openAmountMinor) {
      return TelescopicClearVector(
        clearAmountMinor: openAmountMinor,
        clearBuBaseMinor: openBuBaseMinor,
        clearNuBaseMinor: openNuBaseMinor,
        clearVatMinor: openVatMinor,
        closesItem: true,
      );
    }
    final clearBig = BigInt.from(clearGrossMinor);
    final openBig = BigInt.from(openAmountMinor);
    final bu = checkedToInt(
      divRounded(
        BigInt.from(openBuBaseMinor) * clearBig,
        openBig,
        roundingMode,
      ),
    );
    final nu = checkedToInt(
      divRounded(
        BigInt.from(openNuBaseMinor) * clearBig,
        openBig,
        roundingMode,
      ),
    );
    final vat = checkedToInt(
      divRounded(BigInt.from(openVatMinor) * clearBig, openBig, roundingMode),
    );
    return TelescopicClearVector(
      clearAmountMinor: clearGrossMinor,
      clearBuBaseMinor: bu,
      clearNuBaseMinor: nu,
      clearVatMinor: vat,
      closesItem: false,
    );
  }

  /// Creates a new `fin_open_item` in `OPEN` state.
  Future<Result<Map<String, Object?>>> openItem(OpenItemRequest request) =>
      financeResult(() async {
        if (request.origAmountMinor <= 0 ||
            request.origBuBaseMinor < 0 ||
            request.origNuBaseMinor < 0 ||
            request.origVatMinor < 0) {
          throw ArgumentError('Invalid open-item initial balances');
        }
        return _storage.transaction(() async {
          final now = context.clock.nowUtc().microsecondsSinceEpoch;
          final id = context.ids.next().toString();
          final row = <String, Object?>{
            'id': id,
            'created_at': now,
            'item_kind': request.itemKind.wireName,
            'entry_id': request.entryId,
            'line_id': request.lineId,
            'account_version_id': request.accountVersionId,
            'party_id': request.partyId,
            'contract_id': request.contractId,
            'agency_principal_party_id': request.agencyPrincipalPartyId,
            'currency': request.currency,
            'economic_date': request.economicDate.toString(),
            'fx_settlement_mode': request.fxSettlementMode,
            'vat_rate_code': request.vatRateCode,
            'orig_amount_minor': request.origAmountMinor,
            'orig_bu_base_minor': request.origBuBaseMinor,
            'orig_nu_base_minor': request.origNuBaseMinor,
            'orig_vat_minor': request.origVatMinor,
            'open_amount_minor': request.origAmountMinor,
            'open_bu_base_minor': request.origBuBaseMinor,
            'open_nu_base_minor': request.origNuBaseMinor,
            'open_vat_minor': request.origVatMinor,
            'status': 'OPEN',
            'updated_at': now,
          };
          await _storage.createOpenItem(row);
          return (await _storage.openItem(id))!;
        });
      });

  /// Executes an N-ary clearing / netting batch atomically under canonically
  /// sorted `(party_id, contract_id)` locks (`lockOrderedKeys`).
  Future<Result<SettlementBatchResult>> settle(
    SettlementBatchRequest request,
  ) => financeResult(() async {
    if (request.idempotencyKey.trim().isEmpty || request.legs.isEmpty) {
      throw ArgumentError('Settlement idempotencyKey and legs required');
    }
    if (request.batchKind == SettlementBatchKind.unallocation) {
      throw ArgumentError('Use unallocate() for UNALLOCATION batches');
    }
    return _storage.transaction(() async {
      final existing = await _storage.settlementBatchByKey(
        request.idempotencyKey,
      );
      if (existing != null) {
        return SettlementBatchResult(
          batch: existing,
          legs: await _storage.settlementLegs(existing['id']! as String),
        );
      }

      // First read target items to collect canonical `(party_id, contract_id)`
      // lock keys, then acquire sorted locks before re-reading balances.
      final lockKeys = <String>{};
      for (final leg in request.legs) {
        final preview = await _storage.openItem(leg.openItemId);
        if (preview == null) {
          throw FinanceRefusal(
            NotFoundFailure(
              entityType: 'fin.open_item',
              entityId: leg.openItemId,
            ),
          );
        }
        lockKeys.add(
          _pairLockKey(
            preview['party_id'] as String?,
            preview['contract_id'] as String?,
          ),
        );
      }
      await _storage.lockOrderedKeys(lockKeys);

      // Reload every open item under the sorted locks and validate invariants.
      final itemsById = <String, Map<String, Object?>>{};
      String? batchCurrency;
      String? batchAgencyPrincipal;
      var hasAgencyPrincipal = false;
      var debitTotal = BigInt.zero;
      var creditTotal = BigInt.zero;
      final seenOpenItemIds = <String>{};

      for (final leg in request.legs) {
        if (leg.clearAmountMinor <= 0) {
          throw ArgumentError('Settlement leg clearAmountMinor must be > 0');
        }
        if (!seenOpenItemIds.add(leg.openItemId)) {
          throw FinanceRefusal(
            ValidationFailure(
              code: 'ERR_SETTLEMENT_DUPLICATE_OPEN_ITEM',
              message:
                  'ERR_SETTLEMENT_DUPLICATE_OPEN_ITEM: open item '
                  '${leg.openItemId} cannot appear multiple times in one batch',
            ),
          );
        }
        final item = itemsById[leg.openItemId] ??
            await _storage.openItem(leg.openItemId);
        if (item == null) {
          throw FinanceRefusal(
            NotFoundFailure(
              entityType: 'fin.open_item',
              entityId: leg.openItemId,
            ),
          );
        }
        itemsById[leg.openItemId] = item;
        final itemKind = item['item_kind']! as String;
        final expectedRole = _expectedRoleForItemKind(itemKind);
        if (leg.legRole != expectedRole) {
          throw FinanceRefusal(
            ValidationFailure(
              code: 'ERR_SETTLEMENT_ROLE_KIND_MISMATCH',
              message:
                  'ERR_SETTLEMENT_ROLE_KIND_MISMATCH: item ${leg.openItemId} '
                  '($itemKind) requires role ${expectedRole.wireName}, got '
                  '${leg.legRole.wireName}',
            ),
          );
        }
        if (item['status'] != 'OPEN') {
          throw FinanceRefusal(
            ConflictFailure(
              message: 'Open item ${leg.openItemId} is not OPEN',
            ),
          );
        }
        final cur = item['currency']! as String;
        if (batchCurrency == null) {
          batchCurrency = cur;
        } else if (batchCurrency != cur) {
          throw FinanceRefusal(
            ValidationFailure(
              code: 'ERR_SETTLEMENT_CURRENCY_MISMATCH',
              message: 'Cannot settle mixed currencies $batchCurrency / $cur',
            ),
          );
        }
        // Agency isolation: positions belonging to an agency principal cannot
        // be netted against own-account items or another principal.
        final principal = item['agency_principal_party_id'] as String?;
        if (!hasAgencyPrincipal) {
          batchAgencyPrincipal = principal;
          hasAgencyPrincipal = true;
        } else if (batchAgencyPrincipal != principal) {
          throw FinanceRefusal(
            ValidationFailure(
              code: 'ERR_AGENCY_OWN_NETTING_FORBIDDEN',
              message:
                  'ERR_AGENCY_OWN_NETTING_FORBIDDEN: cannot net positions '
                  'with different agency_principal_party_id',
            ),
          );
        }
        if (leg.legRole == SettlementLegRole.debitObligation) {
          debitTotal += BigInt.from(leg.clearAmountMinor);
        } else {
          creditTotal += BigInt.from(leg.clearAmountMinor);
        }
      }

      if (request.batchKind != SettlementBatchKind.writeOff &&
          request.batchKind != SettlementBatchKind.ukdAdjustment) {
        if (debitTotal != creditTotal || debitTotal <= BigInt.zero) {
          throw FinanceRefusal(
            ValidationFailure(
              code: 'ERR_SETTLEMENT_UNBALANCED',
              message:
                  'Settlement batch debit obligation ($debitTotal) must equal '
                  'credit settlement ($creditTotal)',
            ),
          );
        }
      }

      // Compute telescopic 4-component deltas sequentially per open item.
      final workingState = <String, ({int amt, int bu, int nu, int vat})>{
        for (final entry in itemsById.entries)
          entry.key: (
            amt: entry.value['open_amount_minor']! as int,
            bu: entry.value['open_bu_base_minor']! as int,
            nu: entry.value['open_nu_base_minor']! as int,
            vat: entry.value['open_vat_minor']! as int,
          ),
      };

      final now = context.clock.nowUtc().microsecondsSinceEpoch;
      final batchId = context.ids.next().toString();
      final batchRow = <String, Object?>{
        'id': batchId,
        'created_at': now,
        'batch_kind': request.batchKind.wireName,
        'settlement_mode': request.settlementMode.wireName,
        'effective_date': request.effectiveDate.toString(),
        'journal_entry_id': request.journalEntryId,
        'reversed_batch_id': null,
        'idempotency_key': request.idempotencyKey,
        'posted_by': context.subject.id,
        'reason': request.reason,
      };

      final legRows = <Map<String, Object?>>[];
      for (final leg in request.legs) {
        final cur = workingState[leg.openItemId]!;
        if (leg.clearAmountMinor > cur.amt) {
          throw FinanceRefusal(
            ConflictFailure(
              message:
                  'ERR_SETTLEMENT_OVERCLEAR: settlement exceeds remaining '
                  'open balance on ${leg.openItemId}: '
                  '${leg.clearAmountMinor} > ${cur.amt}',
            ),
          );
        }
        final vec = computeTelescopicClear(
          openAmountMinor: cur.amt,
          openBuBaseMinor: cur.bu,
          openNuBaseMinor: cur.nu,
          openVatMinor: cur.vat,
          clearGrossMinor: leg.clearAmountMinor,
          roundingMode: request.roundingMode,
        );
        workingState[leg.openItemId] = (
          amt: cur.amt - vec.clearAmountMinor,
          bu: cur.bu - vec.clearBuBaseMinor,
          nu: cur.nu - vec.clearNuBaseMinor,
          vat: cur.vat - vec.clearVatMinor,
        );
        legRows.add({
          'id': context.ids.next().toString(),
          'created_at': now,
          'batch_id': batchId,
          'open_item_id': leg.openItemId,
          'leg_role': leg.legRole.wireName,
          'delta_amount_minor': -vec.clearAmountMinor,
          'delta_bu_base_minor': -vec.clearBuBaseMinor,
          'delta_nu_base_minor': -vec.clearNuBaseMinor,
          'delta_vat_minor': -vec.clearVatMinor,
        });
      }

      await _storage.appendSettlementBatch(batchRow, legRows);
      for (final entry in workingState.entries) {
        final rem = entry.value;
        final isCleared =
            rem.amt == 0 && rem.bu == 0 && rem.nu == 0 && rem.vat == 0;
        final newStatus = isCleared
            ? (request.batchKind == SettlementBatchKind.writeOff
                  ? 'WRITTEN_OFF'
                  : 'CLEARED')
            : 'OPEN';
        await _storage.updateOpenItem(entry.key, {
          'open_amount_minor': rem.amt,
          'open_bu_base_minor': rem.bu,
          'open_nu_base_minor': rem.nu,
          'open_vat_minor': rem.vat,
          'status': newStatus,
          'updated_at': now,
        });
      }

      return SettlementBatchResult(
        batch: (await _storage.settlementBatch(batchId))!,
        legs: await _storage.settlementLegs(batchId),
      );
    });
  });

  /// Reverses a previous settlement batch via an append-only `UNALLOCATION`
  /// batch, restoring all 4 open-item components so the source journal entry
  /// may subsequently be stornoed.
  Future<Result<SettlementBatchResult>> unallocate({
    required String batchId,
    required BusinessDate effectiveDate,
    required String idempotencyKey,
    required String reason,
    String? journalEntryId,
  }) => financeResult(() async {
    if (idempotencyKey.trim().isEmpty || reason.trim().isEmpty) {
      throw ArgumentError('Unallocation idempotencyKey and reason required');
    }
    return _storage.transaction(() async {
      final existing = await _storage.settlementBatchByKey(idempotencyKey);
      if (existing != null) {
        return SettlementBatchResult(
          batch: existing,
          legs: await _storage.settlementLegs(existing['id']! as String),
        );
      }
      final originalBatch = await _storage.settlementBatch(batchId);
      if (originalBatch == null) {
        throw FinanceRefusal(
          NotFoundFailure(
            entityType: 'fin.settlement_batch',
            entityId: batchId,
          ),
        );
      }
      if (originalBatch['batch_kind'] ==
          SettlementBatchKind.unallocation.wireName) {
        throw FinanceRefusal(
          ConflictFailure(message: 'Cannot unallocate an UNALLOCATION batch'),
        );
      }
      final origLegs = await _storage.settlementLegs(batchId);
      final lockKeys = <String>{};
      for (final leg in origLegs) {
        final item = (await _storage.openItem(leg['open_item_id']! as String))!;
        lockKeys.add(
          _pairLockKey(
            item['party_id'] as String?,
            item['contract_id'] as String?,
          ),
        );
      }
      await _storage.lockOrderedKeys(lockKeys);
      final alreadyReversed = await _storage.settlementBatchByReversedId(
        batchId,
      );
      if (alreadyReversed != null) {
        throw FinanceRefusal(
          ConflictFailure(
            message:
                'ERR_SETTLEMENT_ALREADY_UNALLOCATED: batch $batchId was '
                'already reversed by ${alreadyReversed['id']}',
          ),
        );
      }

      final now = context.clock.nowUtc().microsecondsSinceEpoch;
      final newBatchId = context.ids.next().toString();
      final newBatchRow = <String, Object?>{
        'id': newBatchId,
        'created_at': now,
        'batch_kind': SettlementBatchKind.unallocation.wireName,
        'settlement_mode': SettlementMode.unallocationStorno.wireName,
        'effective_date': effectiveDate.toString(),
        'journal_entry_id': journalEntryId,
        'reversed_batch_id': batchId,
        'idempotency_key': idempotencyKey,
        'posted_by': context.subject.id,
        'reason': reason,
      };
      final reverseLegs = <Map<String, Object?>>[];
      final deltaByItem = <String, ({int amt, int bu, int nu, int vat})>{};

      for (final leg in origLegs) {
        final itemId = leg['open_item_id']! as String;
        final revAmt = -(leg['delta_amount_minor']! as int);
        final revBu = -(leg['delta_bu_base_minor']! as int);
        final revNu = -(leg['delta_nu_base_minor']! as int);
        final revVat = -(leg['delta_vat_minor']! as int);
        reverseLegs.add({
          'id': context.ids.next().toString(),
          'created_at': now,
          'batch_id': newBatchId,
          'open_item_id': itemId,
          'leg_role': leg['leg_role'],
          'delta_amount_minor': revAmt,
          'delta_bu_base_minor': revBu,
          'delta_nu_base_minor': revNu,
          'delta_vat_minor': revVat,
        });
        final prev = deltaByItem[itemId];
        deltaByItem[itemId] = (
          amt: (prev?.amt ?? 0) + revAmt,
          bu: (prev?.bu ?? 0) + revBu,
          nu: (prev?.nu ?? 0) + revNu,
          vat: (prev?.vat ?? 0) + revVat,
        );
      }

      await _storage.appendSettlementBatch(newBatchRow, reverseLegs);
      for (final entry in deltaByItem.entries) {
        final item = (await _storage.openItem(entry.key))!;
        final newAmt = (item['open_amount_minor']! as int) + entry.value.amt;
        final newBu = (item['open_bu_base_minor']! as int) + entry.value.bu;
        final newNu = (item['open_nu_base_minor']! as int) + entry.value.nu;
        final newVat = (item['open_vat_minor']! as int) + entry.value.vat;
        final origAmt = item['orig_amount_minor']! as int;
        if (newAmt < 0 || newAmt > origAmt) {
          throw FinanceRefusal(
            ConflictFailure(
              message: 'Unallocation exceeds original open-item amount',
            ),
          );
        }
        final isCleared =
            newAmt == 0 && newBu == 0 && newNu == 0 && newVat == 0;
        await _storage.updateOpenItem(entry.key, {
          'open_amount_minor': newAmt,
          'open_bu_base_minor': newBu,
          'open_nu_base_minor': newNu,
          'open_vat_minor': newVat,
          'status': isCleared ? 'CLEARED' : 'OPEN',
          'updated_at': now,
        });
      }

      return SettlementBatchResult(
        batch: (await _storage.settlementBatch(newBatchId))!,
        legs: await _storage.settlementLegs(newBatchId),
      );
    });
  });

  String _pairLockKey(String? partyId, String? contractId) =>
      'settle:${context.access.orgId.value}:${partyId ?? '_'}:'
      '${contractId ?? '_'}';

  SettlementLegRole _expectedRoleForItemKind(String itemKind) =>
      switch (itemKind) {
        'AR_INVOICE' ||
        'AP_ADVANCE' ||
        'AP_DEBIT_MEMO' ||
        'AP_OVERPAYMENT' => SettlementLegRole.debitObligation,
        'AR_ADVANCE' ||
        'AR_CREDIT_MEMO' ||
        'AR_OVERPAYMENT' ||
        'AP_BILL' => SettlementLegRole.creditSettlement,
        _ => throw FinanceRefusal(
          ValidationFailure(
            code: 'ERR_SETTLEMENT_UNKNOWN_ITEM_KIND',
            message: 'Unknown open item kind: $itemKind',
          ),
        ),
      };
}
