import 'dart:convert';
import 'package:axioma_contracts/axioma_contracts.dart';
import 'package:axioma_data/axioma_data.dart';
import 'package:axioma_finance/src/application/context.dart';
import 'package:axioma_finance/src/application/fx.dart';
import 'package:axioma_finance/src/application/period_close.dart';
import 'package:axioma_finance/src/application/vat_facade.dart';
import 'package:axioma_finance/src/domain/account.dart';
import 'package:axioma_finance/src/domain/journal.dart';
import 'package:axioma_tax/axioma_tax.dart';
import 'package:axioma_utils/axioma_utils.dart';
import 'package:decimal/decimal.dart';

/// Sole application writer of balanced immutable financial entries.
final class Ledger {
  /// Uses trusted host-bound context; notifications execute only after commit.
  Ledger({required this.context, this.tax, this.fxPolicy, this.onCommitted})
    : storage = context.access.finance,
      payer = PayerStateRepository(
        database: context.access.database,
        orgId: context.access.orgId,
        source: context.access.finance,
        clock: context.clock,
        ids: context.ids,
      );

  /// Existing authenticated principal/PDP and local storage infrastructure.
  final FinanceContext context;

  /// Fixed tenant financial storage.
  final FinanceStorage storage;

  /// Exact disposable payer fold over this Ledger's committed source.
  final PayerStateRepository payer;

  /// Optional host-composed tax selector/content snapshot, absent for tax-free
  /// hosts.
  final VatCalculator? tax;

  /// Explicit host FX rounding/type/source policy.
  final FxPolicy? fxPolicy;

  /// Best-effort EventBus signal; failure cannot undo a durable commit.
  final Future<void> Function(PostedEntry entry)? onCommitted;

  /// Two-leg convenience routes through the same post path.
  Future<Result<PostedEntry>> postSimple(SimplePostRequest request) =>
      post(request.toPost());

  /// Posts a single-sided off-balance operation by automatically pairing it
  /// with the technical off-balance bridge account `'000.OB'` so invariant I1b
  /// (`Σ Dr(off_balance) == Σ Cr(off_balance)`) holds strictly.
  Future<Result<PostedEntry>> postSingleOffBalance({
    required Ulid accountId,
    required PostingSide side,
    required Money amount,
    required BusinessDate occurredOn,
    required String description,
    required String idempotencyKey,
    String bookCode = 'RSBU',
    String origin = 'manual',
    int nuAmountMinor = 0,
    int qtyMicro = 0,
    Ulid? articleId,
    Ulid? directionId,
    Ulid? partyId,
    String? contractId,
    String? dimensionSetId,
    String? openItemId,
    bool isSensitiveEntry = false,
    bool isRedStorno = false,
    String? reason,
    Map<String, Object?> ext = const {},
  }) => financeResult(() async {
    _commandBoundary();
    final target = await storage.account(accountId.toString());
    if (target == null) {
      throw FinanceRefusal(
        NotFoundFailure(
          entityType: 'fin.account',
          entityId: accountId.toString(),
        ),
      );
    }
    final version = await storage.accountVersion(
      accountId.toString(),
      occurredOn.toString(),
    );
    if (version == null) {
      throw ArgumentError('Account version absent at business date');
    }
    final accountClass = version['account_class'] as String? ?? 'balance';
    if (accountClass != 'off_balance') {
      throw FinanceRefusal(
        ValidationFailure(
          code: 'ERR_I1B_OFFBALANCE_MISMATCH',
          message:
              'postSingleOffBalance requires an off_balance account, '
              'got $accountClass',
        ),
      );
    }
    final bridgeAccountId = await AccountRepository(
      access: context.access,
      clock: context.clock,
      ids: context.ids,
    ).ensureOffBalanceBridge(currency: amount.currencyCode);
    final req = PostRequest(
      occurredOn: occurredOn,
      description: description,
      origin: origin,
      idempotencyKey: idempotencyKey,
      bookCode: bookCode,
      reason: reason,
      legs: [
        PostLeg(
          accountId: accountId,
          side: side,
          amount: amount,
          nuAmountMinor: nuAmountMinor,
          qtyMicro: qtyMicro,
          articleId: articleId,
          directionId: directionId,
          partyId: partyId,
          contractId: contractId,
          dimensionSetId: dimensionSetId,
          openItemId: openItemId,
          isSensitiveEntry: isSensitiveEntry,
          isRedStorno: isRedStorno,
          ext: ext,
        ),
        PostLeg(
          accountId: bridgeAccountId,
          side: side.reversed,
          amount: amount,
          nuAmountMinor: nuAmountMinor,
          qtyMicro: qtyMicro,
          articleId: articleId,
          directionId: directionId,
          partyId: partyId,
          contractId: contractId,
          dimensionSetId: dimensionSetId,
          isSensitiveEntry: isSensitiveEntry,
          isRedStorno: isRedStorno,
          ext: ext,
        ),
      ],
    );
    return (await post(req)).getOrThrow();
  });

  /// Checks current rights, stamps versions and atomically saves every effect.
  Future<Result<PostedEntry>> post(
    PostRequest request,
  ) => financeResult(() async {
    _commandBoundary();
    _validate(request);
    final requestHash = hashJson(request.toJson());
    // Successful retries must not require current content/document
    // applicability.
    final retry = await storage.transaction(() async {
      final existing = await _retry(
        request.idempotencyKey,
        requestHash,
        action: 'fin.entry.post',
        reason: request.reason,
      );
      return existing;
    });
    if (retry != null) return retry;
    final prepared = await tax?.prepare(request, storage);
    final entry = await storage.transaction(() async {
      final retry = await _retry(
        request.idempotencyKey,
        requestHash,
        action: 'fin.entry.post',
        reason: request.reason,
      );
      if (retry != null) return retry;
      await checkPeriod(
        context,
        request.occurredOn,
        request.reason,
        bookCode: request.bookCode,
        entryKind: request.entryKind,
        closeRunId: request.closeRunId,
        vatPeriod: request.vatPeriod,
        vatSheetKind: request.vatSheetKind,
      );
      Map<String, Object?>? doc;
      if (request.documentId != null) {
        await storage.lockDocument(request.documentId.toString());
        doc = await storage.document(request.documentId.toString());
        if (doc == null) {
          throw FinanceRefusal(
            NotFoundFailure(
              entityType: 'doc.document',
              entityId: request.documentId.toString(),
            ),
          );
        }
        context.authorize(
          'doc.document.post',
          id: request.documentId.toString(),
          attrs: {
            ...doc,
            'state': doc['status'],
            'amount_minor': doc['total_minor'],
          },
          reason: request.reason,
        );
        if (doc['status'] != 'draft' ||
            await storage.documentStamp(request.documentId.toString()) !=
                request.documentStamp) {
          throw FinanceRefusal(ConflictFailure(message: 'Stale document'));
        }
      }
      final org = await storage.organization();
      final functional = org['functional_currency']! as String;
      final currency = await storage.currency(functional);
      if (currency == null) throw ArgumentError('Functional currency absent');
      final exponent = currency['minor_exponent']! as int;
      if (exponent < 0 || exponent > 18) {
        throw ArgumentError('Invalid currency exponent');
      }
      final factor = checkedToInt(BigInt.from(10).pow(exponent));
      final at = context.clock.nowUtc().microsecondsSinceEpoch;
      final id = context.ids.next().toString();
      final postingPeriod = request.occurredOn.toString().substring(0, 7);
      if (request.postingPeriod != null &&
          request.postingPeriod != postingPeriod) {
        throw FinanceRefusal(
          ValidationFailure(
            code: 'ERR_POSTING_PERIOD_MISMATCH',
            message:
                'posting_period ${request.postingPeriod} does not match '
                'occurred_on $postingPeriod',
          ),
        );
      }

      // Enforce entry-wide sensitivity homogeneity (`ERR_SENSITIVE_ASYMMETRY`).
      final hasSensitive = request.legs.any((l) => l.isSensitiveEntry);
      final hasNonSensitive = request.legs.any((l) => !l.isSensitiveEntry);
      if (hasSensitive && hasNonSensitive) {
        throw FinanceRefusal(
          ValidationFailure(
            code: 'ERR_SENSITIVE_ASYMMETRY',
            message:
                'ERR_SENSITIVE_ASYMMETRY: entry mixes sensitive and '
                'non-sensitive legs',
          ),
        );
      }

      final legs = <Map<String, Object?>>[];
      final legClasses = <String>[];
      for (final (i, leg) in request.legs.indexed) {
        final account = await storage.account(leg.accountId.toString());
        if (account == null) {
          throw FinanceRefusal(
            NotFoundFailure(
              entityType: 'fin.account',
              entityId: leg.accountId.toString(),
            ),
          );
        }
        final date = request.occurredOn.toString();
        if (date.compareTo(account['opened_on']! as String) < 0 ||
            (account['closed_on'] != null &&
                date.compareTo(account['closed_on']! as String) >= 0)) {
          throw ArgumentError('Account lifecycle excludes business date');
        }
        if (account['currency'] != leg.amount.currencyCode) {
          throw ArgumentError('Account currency mismatch');
        }
        final version = await storage.accountVersion(
          leg.accountId.toString(),
          date,
        );
        if (version == null) {
          throw ArgumentError('Account version absent at business date');
        }
        if (version['is_postable'] == false) {
          throw FinanceRefusal(
            ValidationFailure(
              code: 'synthetic_account_posting',
              message:
                  'SYNTHETIC_ACCOUNT_POSTING: account ${account['code']} is '
                  'non-postable',
            ),
          );
        }
        final accountClass = version['account_class'] as String? ?? 'balance';
        legClasses.add(accountClass);

        final int baseAmountMinor;
        final String? rateId;
        if (leg.amount.amountMinor < 0) {
          final absConv = await FxConverter(storage, fxPolicy).convert(
            Money(-leg.amount.amountMinor, leg.amount.currencyCode),
            functional,
            request.occurredOn,
          );
          baseAmountMinor = -absConv.baseAmountMinor;
          rateId = absConv.rateId;
        } else {
          final conversion = await FxConverter(
            storage,
            fxPolicy,
          ).convert(leg.amount, functional, request.occurredOn);
          baseAmountMinor = conversion.baseAmountMinor;
          rateId = conversion.rateId;
        }

        legs.add({
          'id': context.ids.next().toString(),
          'created_at': at,
          'entry_id': id,
          'book_code': request.bookCode,
          'line_no': i + 1,
          'side': leg.side.name,
          'account_version_id': version['id'],
          'amount_minor': leg.amount.amountMinor,
          'currency': leg.amount.currencyCode,
          'base_amount_minor': baseAmountMinor,
          'nu_amount_minor': leg.nuAmountMinor,
          'qty_micro': leg.qtyMicro,
          'exchange_rate_id': rateId,
          'article_id': leg.articleId?.toString(),
          'direction_id': leg.directionId?.toString(),
          'party_id': leg.partyId?.toString(),
          'contract_id': leg.contractId,
          'dimension_set_id': leg.dimensionSetId,
          'open_item_id': leg.openItemId,
          'tax_calculation_id': null,
          'is_red_storno': leg.isRedStorno,
          'storno_of_line_id': leg.stornoOfLineId,
          'recon_bridge_code': leg.reconBridgeCode,
          'pbu18_origin': leg.pbu18Origin,
          'tax_diff_code': leg.taxDiffCode,
          'is_sensitive_entry': leg.isSensitiveEntry,
          'ext': CanonicalJson.canonicalize(leg.ext),
        });
      }
      final debitTurnover = _dualBalance(legs, legClasses);
      final corrPairs = _buildCorrPairs(
        entryId: id,
        at: at,
        legs: legs,
        legClasses: legClasses,
        requested: request.corrPairs,
        expectedDebitTurnover: debitTurnover,
      );

      // INV-FIN-03 cross-book reconciliation bridge enforcement.
      if (request.postingGroupId != null) {
        final peers = await storage.entriesByPostingGroup(
          request.postingGroupId!,
        );
        for (final peer in peers) {
          if (peer.header['book_code'] == request.bookCode) continue;
          final peerDr = peer.lines
              .where((l) => l['side'] == 'debit')
              .fold<BigInt>(
                BigInt.zero,
                (s, l) => s + BigInt.from(l['base_amount_minor']! as int),
              );
          if (peerDr != debitTurnover &&
              (request.reconBridgeCode == 'IDENTICAL' ||
                  request.reconBridgeCode == 'VAT_EXTRACTION_BRIDGE')) {
            throw FinanceRefusal(
              ValidationFailure(
                code: 'ERR_RECON_BRIDGE_VIOLATION',
                message:
                    'ERR_RECON_BRIDGE_VIOLATION: cross-book impact mismatch '
                    'requires explicit non-identical recon_bridge_code',
              ),
            );
          }
        }
      }

      final decision = context.authorize(
        'fin.entry.post',
        reason: request.reason,
        attrs: {
          'origin': request.origin,
          'occurred_on': request.occurredOn.toString(),
          'book_code': request.bookCode,
          'state': 'draft',
          'currency': functional,
          'amount_minor': checkedToInt(debitTurnover),
          'functional_currency': functional,
          'document_id': request.documentId?.toString(),
        },
      );
      final head = await storage.head(storage.orgId);
      final state = await payer.catchUp();
      if (state.watermark != head) {
        throw FinanceRefusal(
          ConflictFailure(message: 'Stale payer-state coverage'),
        );
      }
      FinanceTaxCalculation? calculation;
      if (prepared != null) {
        calculation = await tax!.calculatePrepared(
          prepared: prepared,
          request: request,
          storage: storage,
          state: state,
          head: head,
          currency: functional,
          factor: factor,
        );
        if (doc != null) {
          final sum = calculation.facts.lines.fold(
            BigInt.zero,
            (s, l) => s + BigInt.from(l.amount.amountMinor),
          );
          if (doc['currency'] != functional ||
              checkedToInt(sum) != doc['total_minor']) {
            throw ArgumentError(
              'Tax facts do not match the document monetary snapshot',
            );
          }
        }
      }
      String? taxId;
      var taxMinor = 0;
      if (calculation != null) {
        taxMinor = checkedToInt(
          calculation.result.amountsPerTax.values.fold(
            BigInt.zero,
            (s, m) => s + BigInt.from(m.amountMinor),
          ),
        );
        if (calculation.result.trace.steps.isNotEmpty) {
          taxId =
              await TaxCalculationRepository(
                storage: context.access.taxCalculations,
                clock: context.clock,
                ids: context.ids,
              ).save(
                facts: calculation.facts,
                result: calculation.result,
                documentId: request.documentId?.toString(),
              );
          for (final leg in legs) {
            leg['tax_calculation_id'] = taxId;
          }
        }
      }
      final postings =
          calculation?.postings ??
          [
            PayerPosting(
              position: checkedToInt(BigInt.from(head) + BigInt.one),
              orgId: context.subject.orgId,
              effectiveDate: request.occurredOn,
              deltas: [],
            ),
          ];
      final groups = [
        for (final p in postings)
          {
            'id': context.ids.next().toString(),
            'created_at': at,
            'entry_id': id,
            'sequence': p.position,
            'effective_date': p.effectiveDate.toString(),
            'payload': CanonicalJson.canonicalize(p.toJson()),
          },
      ];
      final header = {
        'id': id,
        'created_at': at,
        'document_id': request.documentId?.toString(),
        'occurred_on': request.occurredOn.toString(),
        'posting_period': postingPeriod,
        'economic_date': (request.economicDate ?? request.occurredOn)
            .toString(),
        'doc_signed_on': request.docSignedOn?.toString(),
        'tax_period_nu': request.taxPeriodNu,
        'vat_period': request.vatPeriod,
        'vat_sheet_kind': request.vatSheetKind?.wireName,
        'book_code': request.bookCode,
        'posting_group_id': request.postingGroupId,
        'entry_kind': request.entryKind,
        'recon_bridge_code': request.reconBridgeCode,
        'storno_mode': StornoMode.redNegative.wireName,
        'storno_scope': null,
        'close_run_id': request.closeRunId,
        'posted_at': at,
        'description': request.description,
        'reversal_of_id': null,
        'origin': request.origin,
        'posted_by': context.subject.id,
        'idempotency_key': request.idempotencyKey,
        'sequence': postings.first.position,
        'group_count': postings.length,
        'request_hash': requestHash,
        'functional_currency': functional,
        'classification_version': 1,
        'exact_emissions': CanonicalJson.canonicalize(
          calculation?.result.emissions?.map((e) => e.toJson()).toList() ?? [],
        ),
      };
      await storage.append(
        header: header,
        lines: legs,
        groups: groups,
        corrPairs: corrPairs,
      );
      if (doc != null) {
        await storage.postDocument(
          id: request.documentId.toString(),
          expectedStamp: request.documentStamp!,
          at: at,
          actor: context.subject.id,
          taxMinor: taxMinor,
          calculationId: taxId,
        );
      }
      await context.audit(
        'fin.entry.post',
        id,
        payload: {
          'request': request.toJson(),
          'decision': decision.trace.hash(),
          'firstSequence': postings.first.position,
          'lastSequence': postings.last.position,
        },
        reason: request.reason,
      );
      return JournalEntry.fromStored((await storage.entry(id))!);
    });
    await _notify(entry);
    return entry;
  });

  /// Full or partial version-bound storno enforcing invariant I3, O(1)
  /// `fin_storno_ceiling`, analytic/sensitivity identity, and unallocation
  /// guard.
  Future<Result<PostedEntry>> reverse(
    ReverseRequest request,
  ) => financeResult(() async {
    _commandBoundary();
    if (request.idempotencyKey.isEmpty || request.description.trim().isEmpty) {
      throw ArgumentError('Reversal key/description required');
    }
    if (request.stornoScope == StornoScope.partial &&
        (request.partialLines == null || request.partialLines!.isEmpty)) {
      throw ArgumentError('Partial storno requires explicit partialLines');
    }
    final hash = hashJson(request.toJson());
    final entry = await storage.transaction(() async {
      final retry = await _retry(
        request.idempotencyKey,
        hash,
        action: 'fin.entry.reverse',
        reason: request.reason,
      );
      if (retry != null) return retry;
      final original = await storage.entry(request.originalId.toString());
      if (original == null) {
        throw FinanceRefusal(
          NotFoundFailure(
            entityType: 'fin.entry',
            entityId: request.originalId.toString(),
          ),
        );
      }
      final origBook = original.header['book_code'] as String? ?? 'RSBU';
      final decision = context.authorize(
        'fin.entry.reverse',
        id: request.originalId.toString(),
        attrs: {
          ..._entryAttrs(JournalEntry.fromStored(original)),
          'state': 'posted',
        },
        reason: request.reason,
      );
      if (original.header['reversal_of_id'] != null) {
        throw FinanceRefusal(
          ConflictFailure(
            message: 'Original is already a reversal and cannot be reversed',
          ),
        );
      }
      if (await storage.fullReversalOf(
            request.originalId.toString(),
            bookCode: origBook,
          ) !=
          null) {
        throw FinanceRefusal(
          ConflictFailure(message: 'Original already has a full storno'),
        );
      }

      // Guard: refuse storno of an entry with allocated/settled open items
      // until UNALLOCATION has restored full open balances.
      final linkedOpenItems = await storage.openItems(
        entryId: request.originalId.toString(),
      );
      for (final item in linkedOpenItems) {
        final origAmt = item['orig_amount_minor']! as int;
        final openAmt = item['open_amount_minor']! as int;
        final origBu = item['orig_bu_base_minor']! as int;
        final openBu = item['open_bu_base_minor']! as int;
        final origNu = item['orig_nu_base_minor']! as int;
        final openNu = item['open_nu_base_minor']! as int;
        final origVat = item['orig_vat_minor']! as int;
        final openVat = item['open_vat_minor']! as int;
        if (openAmt < origAmt ||
            openBu < origBu ||
            openNu < origNu ||
            openVat < origVat) {
          throw FinanceRefusal(
            ConflictFailure(
              message:
                  'ERR_STORNO_REQUIRES_UNALLOCATION: open item ${item['id']} '
                  'has active allocations; unallocate before storno',
            ),
          );
        }
      }

      await checkPeriod(
        context,
        request.occurredOn,
        request.reason,
        bookCode: origBook,
        entryKind: 'storno',
        closeRunId: request.closeRunId,
        vatPeriod: request.vatPeriod,
        vatSheetKind: request.vatSheetKind,
      );

      final at = context.clock.nowUtc().microsecondsSinceEpoch;
      final id = context.ids.next().toString();
      final postingPeriod = request.occurredOn.toString().substring(0, 7);
      final origLinesById = {
        for (final row in original.lines) row['id']! as String: row,
      };
      final isRed = request.stornoMode == StornoMode.redNegative;

      final legs = <Map<String, Object?>>[];
      final legClasses = <String>[];

      if (request.partialLines != null) {
        final batchLineTotals = <String, ({int a, int b, int n, int q})>{};

        for (final (i, adj) in request.partialLines!.indexed) {
          final orig = origLinesById[adj.origLineId];
          if (orig == null) {
            throw FinanceRefusal(
              ValidationFailure(
                code: 'I3_STORNO_HEADER_LINE_MISMATCH',
                message:
                    'I3_STORNO_HEADER_LINE_MISMATCH: line ${adj.origLineId} '
                    'does not belong to original ${request.originalId}',
              ),
            );
          }
          final origSide = PostingSide.values.byName(orig['side']! as String);
          final targetSide =
              adj.sideOverride ?? (isRed ? origSide : origSide.reversed);
          final targetAv =
              adj.accountVersionIdOverride ??
              orig['account_version_id']! as String;
          final targetCurrency =
              adj.currencyOverride ?? orig['currency']! as String;
          final targetSensitive =
              adj.isSensitiveEntryOverride ??
              ((orig['is_sensitive_entry'] as bool?) ?? false);
          final targetParty = adj.partyIdOverride ?? orig['party_id'];
          final targetContract = adj.contractIdOverride ?? orig['contract_id'];
          final targetDir = adj.directionIdOverride ?? orig['direction_id'];
          final targetArticle = adj.articleIdOverride ?? orig['article_id'];
          final targetDim =
              adj.dimensionSetIdOverride ?? orig['dimension_set_id'];

          // I3 analytic & sensitivity identity check.
          if (targetCurrency != orig['currency'] ||
              targetSensitive !=
                  ((orig['is_sensitive_entry'] as bool?) ?? false) ||
              targetParty != orig['party_id'] ||
              targetContract != orig['contract_id'] ||
              targetDir != orig['direction_id'] ||
              targetArticle != orig['article_id'] ||
              targetDim != orig['dimension_set_id']) {
            throw FinanceRefusal(
              ValidationFailure(
                code: 'I3_STORNO_ANALYTIC_MUTATION',
                message:
                    'I3_STORNO_ANALYTIC_MUTATION: storno cannot alter '
                    'currency, sensitivity, or analytics of ${adj.origLineId}',
              ),
            );
          }

          // I3 side & account-version rules.
          if (isRed) {
            if (targetSide != origSide ||
                targetAv != orig['account_version_id']) {
              throw FinanceRefusal(
                ValidationFailure(
                  code: 'I3_RED_STORNO_SIDE_MUTATION',
                  message:
                      'I3_RED_STORNO_SIDE_MUTATION: red storno must retain '
                      'side and account_version_id',
                ),
              );
            }
            if (adj.amountMinor > 0 ||
                adj.baseAmountMinor > 0 ||
                adj.nuAmountMinor > 0 ||
                adj.qtyMicro > 0 ||
                (adj.amountMinor == 0 &&
                    adj.baseAmountMinor == 0 &&
                    adj.nuAmountMinor == 0 &&
                    adj.qtyMicro == 0)) {
              throw FinanceRefusal(
                ValidationFailure(
                  code: 'I3_RED_STORNO_POLARITY',
                  message: 'Red storno magnitudes must be <= 0 with at least '
                      'one < 0',
                ),
              );
            }
          } else {
            if (targetSide == origSide ||
                targetAv != orig['account_version_id']) {
              throw FinanceRefusal(
                ValidationFailure(
                  code: 'I3_COUNTER_ENTRY_SIDE_VIOLATION',
                  message:
                      'I3_COUNTER_ENTRY_SIDE_VIOLATION: counter_entry must use '
                      'opposite side on the exact same account_version_id',
                ),
              );
            }
            if (adj.amountMinor < 0 ||
                adj.baseAmountMinor < 0 ||
                adj.nuAmountMinor < 0 ||
                adj.qtyMicro < 0 ||
                (adj.amountMinor == 0 &&
                    adj.baseAmountMinor == 0 &&
                    adj.nuAmountMinor == 0 &&
                    adj.qtyMicro == 0)) {
              throw FinanceRefusal(
                ValidationFailure(
                  code: 'I3_COUNTER_ENTRY_POLARITY',
                  message: 'Counter-entry magnitudes must be >= 0 with at '
                      'least one > 0',
                ),
              );
            }
          }

          // O(1) 4-column ceiling check (`fin_storno_ceiling`).
          final prevCeiling = await storage.stornoCeiling(adj.origLineId);
          final prevBatch = batchLineTotals[adj.origLineId];
          final cumAmt =
              (prevCeiling?['cum_amount_minor'] as int? ?? 0) +
              (prevBatch?.a ?? 0) +
              adj.amountMinor.abs();
          final cumBase =
              (prevCeiling?['cum_base_minor'] as int? ?? 0) +
              (prevBatch?.b ?? 0) +
              adj.baseAmountMinor.abs();
          final cumNu =
              (prevCeiling?['cum_nu_minor'] as int? ?? 0) +
              (prevBatch?.n ?? 0) +
              adj.nuAmountMinor.abs();
          final cumQty =
              (prevCeiling?['cum_qty_micro'] as int? ?? 0) +
              (prevBatch?.q ?? 0) +
              adj.qtyMicro.abs();
          final origAmtAbs = (orig['amount_minor']! as int).abs();
          final origBaseAbs = (orig['base_amount_minor']! as int).abs();
          final origNuAbs = ((orig['nu_amount_minor'] as int?) ?? 0).abs();
          final origQtyAbs = ((orig['qty_micro'] as int?) ?? 0).abs();
          if (cumAmt > origAmtAbs ||
              cumBase > origBaseAbs ||
              cumNu > origNuAbs ||
              cumQty > origQtyAbs) {
            throw FinanceRefusal(
              ValidationFailure(
                code: 'I3_STORNO_OVERFLOW',
                message:
                    'I3_STORNO_OVERFLOW: cumulative storno exceeds original '
                    'line ${adj.origLineId}',
              ),
            );
          }
          batchLineTotals[adj.origLineId] = (
            a: (prevBatch?.a ?? 0) + adj.amountMinor.abs(),
            b: (prevBatch?.b ?? 0) + adj.baseAmountMinor.abs(),
            n: (prevBatch?.n ?? 0) + adj.nuAmountMinor.abs(),
            q: (prevBatch?.q ?? 0) + adj.qtyMicro.abs(),
          );

          final av = await storage.accountVersionById(targetAv);
          legClasses.add(av?['account_class'] as String? ?? 'balance');
          legs.add({
            ...orig,
            'id': context.ids.next().toString(),
            'created_at': at,
            'entry_id': id,
            'book_code': origBook,
            'line_no': i + 1,
            'side': targetSide.name,
            'account_version_id': targetAv,
            'amount_minor': adj.amountMinor,
            'base_amount_minor': adj.baseAmountMinor,
            'nu_amount_minor': adj.nuAmountMinor,
            'qty_micro': adj.qtyMicro,
            'currency': targetCurrency,
            'party_id': targetParty,
            'contract_id': targetContract,
            'direction_id': targetDir,
            'article_id': targetArticle,
            'dimension_set_id': targetDim,
            'is_sensitive_entry': targetSensitive,
            'is_red_storno': isRed,
            'storno_of_line_id': adj.origLineId,
          });
        }
        if (request.stornoScope == StornoScope.full) {
          for (final orig in original.lines) {
            final origId = orig['id']! as String;
            final prevCeiling = await storage.stornoCeiling(origId);
            final batch = batchLineTotals[origId];
            final finalAmt =
                (prevCeiling?['cum_amount_minor'] as int? ?? 0) +
                (batch?.a ?? 0);
            final finalBase =
                (prevCeiling?['cum_base_minor'] as int? ?? 0) +
                (batch?.b ?? 0);
            final finalNu =
                (prevCeiling?['cum_nu_minor'] as int? ?? 0) + (batch?.n ?? 0);
            final finalQty =
                (prevCeiling?['cum_qty_micro'] as int? ?? 0) + (batch?.q ?? 0);
            if (finalAmt != (orig['amount_minor']! as int).abs() ||
                finalBase != (orig['base_amount_minor']! as int).abs() ||
                finalNu != ((orig['nu_amount_minor'] as int?) ?? 0).abs() ||
                finalQty != ((orig['qty_micro'] as int?) ?? 0).abs()) {
              throw FinanceRefusal(
                ValidationFailure(
                  code: 'ERR_FULL_STORNO_INCOMPLETE',
                  message:
                      'ERR_FULL_STORNO_INCOMPLETE: full storno leaves '
                      'remaining amount/base/nu/qty on original line $origId',
                ),
              );
            }
          }
        }
      } else {
        // Automatic full storno of all remaining unstornoed amounts.
        var lineNo = 0;
        for (final row in original.lines) {
          final origId = row['id']! as String;
          final ceiling = await storage.stornoCeiling(origId);
          final remAmt =
              (row['amount_minor']! as int).abs() -
              (ceiling?['cum_amount_minor'] as int? ?? 0);
          final remBase =
              (row['base_amount_minor']! as int).abs() -
              (ceiling?['cum_base_minor'] as int? ?? 0);
          final remNu =
              ((row['nu_amount_minor'] as int?) ?? 0).abs() -
              (ceiling?['cum_nu_minor'] as int? ?? 0);
          final remQty =
              ((row['qty_micro'] as int?) ?? 0).abs() -
              (ceiling?['cum_qty_micro'] as int? ?? 0);
          if (remAmt == 0 && remBase == 0 && remNu == 0 && remQty == 0) {
            continue;
          }
          lineNo++;
          final av = await storage.accountVersionById(
            row['account_version_id']! as String,
          );
          legClasses.add(av?['account_class'] as String? ?? 'balance');
          final origSide = PostingSide.values.byName(row['side']! as String);
          legs.add({
            ...row,
            'id': context.ids.next().toString(),
            'created_at': at,
            'entry_id': id,
            'book_code': origBook,
            'line_no': lineNo,
            'side': isRed ? origSide.name : origSide.reversed.name,
            'amount_minor': isRed ? -remAmt : remAmt,
            'base_amount_minor': isRed ? -remBase : remBase,
            'nu_amount_minor': isRed ? -remNu : remNu,
            'qty_micro': isRed ? -remQty : remQty,
            'is_red_storno': isRed,
            'storno_of_line_id': origId,
          });
        }
        if (legs.length < 2) {
          throw FinanceRefusal(
            ConflictFailure(
              message: 'Original entry has no remaining balance to storno',
            ),
          );
        }
      }

      final debitTurnover = _dualBalance(legs, legClasses);
      var effectiveCorrPairs = request.corrPairs;
      if (effectiveCorrPairs == null && request.partialLines == null) {
        final origPairs = await storage.corrPairs(
          request.originalId.toString(),
        );
        if (origPairs.isNotEmpty) {
          final indexByOrigLine = <String, int>{
            for (var i = 0; i < legs.length; i++)
              if (legs[i]['storno_of_line_id'] case final String origId)
                origId: i,
          };
          final allFullMirror = legs.every((leg) {
            final orig = origLinesById[leg['storno_of_line_id']];
            if (orig == null) return false;
            return (leg['base_amount_minor']! as int).abs() ==
                (orig['base_amount_minor']! as int).abs();
          });
          if (allFullMirror &&
              origPairs.every(
                (p) =>
                    indexByOrigLine.containsKey(p['debit_line_id']) &&
                    indexByOrigLine.containsKey(p['credit_line_id']),
              )) {
            effectiveCorrPairs = [
              for (final p in origPairs)
                CorrPairInput(
                  debitLineIndex: isRed
                      ? indexByOrigLine[p['debit_line_id']! as String]!
                      : indexByOrigLine[p['credit_line_id']! as String]!,
                  creditLineIndex: isRed
                      ? indexByOrigLine[p['credit_line_id']! as String]!
                      : indexByOrigLine[p['debit_line_id']! as String]!,
                  baseAmountMinor: isRed
                      ? -(p['base_amount_minor']! as int)
                      : (p['base_amount_minor']! as int),
                  isIntraSynthetic:
                      (p['is_intra_synthetic'] == true) ||
                      (p['is_intra_synthetic'] == 1),
                ),
            ];
          }
        }
      }
      final corrPairs = _buildCorrPairs(
        entryId: id,
        at: at,
        legs: legs,
        legClasses: legClasses,
        requested: effectiveCorrPairs,
        expectedDebitTurnover: debitTurnover,
      );

      final head = await storage.head(storage.orgId);
      final state = await payer.catchUp();
      if (state.watermark != head) {
        throw FinanceRefusal(ConflictFailure(message: 'Stale reversal source'));
      }
      final deltas = <PayerMetricDelta>[];
      if (request.stornoScope == StornoScope.full &&
          request.partialLines == null) {
        for (final row in original.groups) {
          final p = PayerPosting.fromJson(
            row['sequence']! as int,
            (jsonDecode(row['payload']! as String) as Map)
                .cast<String, Object?>(),
          );
          if (p.orgId != context.subject.orgId) {
            throw ArgumentError('Foreign reversal source');
          }
          for (final d in p.deltas) {
            deltas.add(
              d.rawDecimal != null
                  ? PayerMetricDelta.raw(
                      metricKey: d.metricKey,
                      partyId: d.partyId,
                      rawDecimal: (-Decimal.parse(d.rawDecimal!)).toString(),
                    )
                  : PayerMetricDelta(
                      metricKey: d.metricKey,
                      partyId: d.partyId,
                      valueMinor: checkedToInt(-BigInt.from(d.valueMinor!)),
                    ),
            );
          }
        }
      }
      final p = PayerPosting(
        position: checkedToInt(BigInt.from(head) + BigInt.one),
        orgId: context.subject.orgId,
        effectiveDate: request.occurredOn,
        deltas: deltas,
      );
      final header = {
        ...original.header,
        'id': id,
        'created_at': at,
        'document_id': null,
        'occurred_on': request.occurredOn.toString(),
        'posting_period': postingPeriod,
        'tax_period_nu':
            request.taxPeriodNu ?? original.header['tax_period_nu'],
        'vat_period': request.vatPeriod ?? original.header['vat_period'],
        'vat_sheet_kind':
            request.vatSheetKind?.wireName ?? original.header['vat_sheet_kind'],
        'book_code': origBook,
        'entry_kind': 'storno',
        'storno_mode': request.stornoMode.wireName,
        'storno_scope': request.stornoScope.name,
        'close_run_id': request.closeRunId,
        'posted_at': at,
        'description': request.description,
        'reversal_of_id': request.originalId.toString(),
        'posted_by': context.subject.id,
        'idempotency_key': request.idempotencyKey,
        'sequence': p.position,
        'group_count': 1,
        'request_hash': hash,
      };
      await storage.append(
        header: header,
        lines: legs,
        groups: [
          {
            'id': context.ids.next().toString(),
            'created_at': at,
            'entry_id': id,
            'sequence': p.position,
            'effective_date': p.effectiveDate.toString(),
            'payload': CanonicalJson.canonicalize(p.toJson()),
          },
        ],
        corrPairs: corrPairs,
      );
      await context.audit(
        'fin.entry.reverse',
        id,
        payload: {
          'original': request.originalId.toString(),
          'stornoMode': request.stornoMode.wireName,
          'stornoScope': request.stornoScope.name,
          'decision': decision.trace.hash(),
        },
        reason: request.reason,
      );
      return JournalEntry.fromStored((await storage.entry(id))!);
    });
    await _notify(entry);
    return entry;
  });

  Future<PostedEntry?> _retry(
    String? key,
    String hash, {
    required String action,
    String? reason,
  }) async {
    if (key == null) return null;
    final prior = await storage.byKey(key);
    if (prior == null) return null;
    final entry = JournalEntry.fromStored(prior);
    context.authorize(
      action,
      id: action == 'fin.entry.reverse'
          ? prior.header['reversal_of_id'] as String?
          : null,
      attrs: {
        ..._entryAttrs(entry),
        'state': action == 'fin.entry.reverse' ? 'posted' : 'draft',
      },
      reason: reason,
    );
    context.authorize(
      'fin.entry.read',
      id: entry.id.toString(),
      attrs: {..._entryAttrs(entry), 'state': 'posted'},
    );
    if (prior.header['request_hash'] != hash) {
      throw FinanceRefusal(
        ConflictFailure(message: 'Idempotency key payload mismatch'),
      );
    }
    return entry;
  }

  void _commandBoundary() {
    if (storage.inTransaction) {
      throw ArgumentError('Ledger must own its command transaction');
    }
  }

  void _validate(PostRequest r) {
    if (r.legs.length < 2 ||
        r.legs.length > maxJournalLinesPerEntry ||
        r.description.trim().isEmpty ||
        r.bookCode.trim().isEmpty ||
        !canonicalReconBridgeCodes.contains(r.reconBridgeCode) ||
        !const {
          'manual',
          'import',
          'sync',
          'draft_ai',
          'draft_ocr',
          'local',
        }.contains(r.origin) ||
        r.idempotencyKey == '' ||
        (r.idempotencyKey == null &&
            (r.origin != 'local' ||
                context.authzContext.channel != 'system')) ||
        (r.documentId == null) != (r.documentStamp == null)) {
      throw ArgumentError('Invalid post command');
    }
    for (final leg in r.legs) {
      if (leg.taxDiffCode != null &&
          !canonicalTaxDiffCodes.contains(leg.taxDiffCode)) {
        throw ArgumentError('Invalid tax_diff_code: ${leg.taxDiffCode}');
      }
      if (leg.pbu18Origin != null &&
          !canonicalPbu18Origins.contains(leg.pbu18Origin)) {
        throw ArgumentError('Invalid pbu18_origin: ${leg.pbu18Origin}');
      }
      if (leg.amount.amountMinor.abs() > maxJournalLineMagnitude ||
          leg.nuAmountMinor.abs() > maxJournalLineMagnitude ||
          leg.qtyMicro.abs() > maxJournalLineMagnitude) {
        throw ArgumentError('Leg magnitude exceeds 10^15 - 1 limit');
      }
      if (leg.isRedStorno) {
        if (leg.amount.amountMinor > 0 ||
            leg.nuAmountMinor > 0 ||
            leg.qtyMicro > 0 ||
            (leg.amount.amountMinor == 0 &&
                leg.nuAmountMinor == 0 &&
                leg.qtyMicro == 0)) {
          throw ArgumentError('Invalid red storno leg amounts');
        }
      } else {
        if (leg.amount.amountMinor <= 0) {
          throw ArgumentError('Invalid post command');
        }
      }
    }
  }

  BigInt _dualBalance(
    List<Map<String, Object?>> legs,
    List<String> legClasses,
  ) {
    var balDr = BigInt.zero;
    var balCr = BigInt.zero;
    var offDr = BigInt.zero;
    var offCr = BigInt.zero;
    for (var i = 0; i < legs.length; i++) {
      final row = legs[i];
      final cls = legClasses[i];
      final base = BigInt.from(row['base_amount_minor']! as int);
      if (row['side'] == 'debit') {
        if (cls == 'off_balance') {
          offDr += base;
        } else {
          balDr += base;
        }
      } else {
        if (cls == 'off_balance') {
          offCr += base;
        } else {
          balCr += base;
        }
      }
    }
    checkedToInt(balDr);
    checkedToInt(balCr);
    checkedToInt(offDr);
    checkedToInt(offCr);
    if (balDr != balCr) {
      throw FinanceRefusal(
        ValidationFailure(
          code: 'ERR_I1A_BALANCE_MISMATCH',
          message:
              'ERR_I1A_BALANCE_MISMATCH: balance Dr=$balDr != Cr=$balCr',
        ),
      );
    }
    if (offDr != offCr) {
      throw FinanceRefusal(
        ValidationFailure(
          code: 'ERR_I1B_OFFBALANCE_MISMATCH',
          message:
              'ERR_I1B_OFFBALANCE_MISMATCH: off-balance Dr=$offDr != Cr=$offCr',
        ),
      );
    }
    final totalDr = balDr + offDr;
    checkedToInt(totalDr);
    return totalDr;
  }

  List<Map<String, Object?>> _buildCorrPairs({
    required String entryId,
    required int at,
    required List<Map<String, Object?>> legs,
    required List<String> legClasses,
    required List<CorrPairInput>? requested,
    required BigInt expectedDebitTurnover,
  }) {
    final pairs = <Map<String, Object?>>[];
    if (requested != null) {
      var sum = BigInt.zero;
      final debitAlloc = <int, BigInt>{};
      final creditAlloc = <int, BigInt>{};
      for (final p in requested) {
        if (p.debitLineIndex < 0 ||
            p.debitLineIndex >= legs.length ||
            p.creditLineIndex < 0 ||
            p.creditLineIndex >= legs.length) {
          throw FinanceRefusal(
            ValidationFailure(
              code: 'ERR_CORR_PAIR_INDEX_INVALID',
              message: 'Correspondence pair index out of range',
            ),
          );
        }
        final dr = legs[p.debitLineIndex];
        final cr = legs[p.creditLineIndex];
        if (dr['side'] != 'debit' || cr['side'] != 'credit') {
          throw FinanceRefusal(
            ValidationFailure(
              code: 'ERR_CORR_PAIR_SIDE_MISMATCH',
              message: 'Correspondence pair must link debit -> credit',
            ),
          );
        }
        if (legClasses[p.debitLineIndex] != legClasses[p.creditLineIndex]) {
          throw FinanceRefusal(
            ValidationFailure(
              code: 'ERR_CORR_PAIR_CLASS_MISMATCH',
              message: 'Correspondence pair cannot mix balance and off_balance',
            ),
          );
        }
        final drBase = dr['base_amount_minor']! as int;
        final crBase = cr['base_amount_minor']! as int;
        if (p.baseAmountMinor == 0 ||
            (drBase > 0 && p.baseAmountMinor < 0) ||
            (drBase < 0 && p.baseAmountMinor > 0) ||
            (crBase > 0 && p.baseAmountMinor < 0) ||
            (crBase < 0 && p.baseAmountMinor > 0)) {
          throw FinanceRefusal(
            ValidationFailure(
              code: 'ERR_CORR_PAIR_SIGN_MISMATCH',
              message:
                  'Correspondence pair amount must be non-zero and match '
                  'debit/credit leg sign',
            ),
          );
        }
        final amt = BigInt.from(p.baseAmountMinor);
        sum += amt;
        debitAlloc.update(
          p.debitLineIndex,
          (v) => v + amt,
          ifAbsent: () => amt,
        );
        creditAlloc.update(
          p.creditLineIndex,
          (v) => v + amt,
          ifAbsent: () => amt,
        );
        pairs.add({
          'id': context.ids.next().toString(),
          'created_at': at,
          'entry_id': entryId,
          'debit_line_id': dr['id'],
          'credit_line_id': cr['id'],
          'base_amount_minor': p.baseAmountMinor,
          'is_intra_synthetic': p.isIntraSynthetic,
        });
      }
      if (sum != expectedDebitTurnover) {
        throw FinanceRefusal(
          ValidationFailure(
            code: 'ERR_CORR_PAIR_SUM_MISMATCH',
            message:
                'ERR_CORR_PAIR_SUM_MISMATCH: corr_pair sum $sum != debit '
                'turnover $expectedDebitTurnover',
          ),
        );
      }
      for (var i = 0; i < legs.length; i++) {
        final expected = BigInt.from(legs[i]['base_amount_minor']! as int);
        final actual = legs[i]['side'] == 'debit'
            ? (debitAlloc[i] ?? BigInt.zero)
            : (creditAlloc[i] ?? BigInt.zero);
        if (actual != expected) {
          throw FinanceRefusal(
            ValidationFailure(
              code: 'ERR_CORR_PAIR_LINE_MISMATCH',
              message:
                  'ERR_CORR_PAIR_LINE_MISMATCH: line $i (${legs[i]['side']}) '
                  'allocated $actual != leg base $expected',
            ),
          );
        }
      }
      return pairs;
    }

    // Auto-pairing is strictly limited to unambiguous 1:1, 1:M, or N:1 shapes
    // per account class (`balance` and `off_balance`). Ambiguous N:M entries
    // require explicit `corrPairs`.
    for (final cls in const ['balance', 'off_balance']) {
      final debits = <(String id, BigInt amt)>[];
      final credits = <(String id, BigInt amt)>[];
      for (var i = 0; i < legs.length; i++) {
        if (legClasses[i] != cls) continue;
        final row = legs[i];
        final amt = BigInt.from(row['base_amount_minor']! as int);
        if (amt == BigInt.zero) continue;
        if (row['side'] == 'debit') {
          debits.add((row['id']! as String, amt));
        } else {
          credits.add((row['id']! as String, amt));
        }
      }
      if (debits.isEmpty || credits.isEmpty) continue;
      if (debits.length > 1 && credits.length > 1) {
        throw FinanceRefusal(
          ValidationFailure(
            code: 'ERR_CORR_PAIR_REQUIRED_FOR_NM',
            message:
                'ERR_CORR_PAIR_REQUIRED_FOR_NM: explicit corrPairs required '
                'for ${debits.length}x${credits.length} $cls entry',
          ),
        );
      }
      final signPositive = debits.first.$2 > BigInt.zero;
      final uniformSign =
          debits.every((d) => (d.$2 > BigInt.zero) == signPositive) &&
          credits.every((c) => (c.$2 > BigInt.zero) == signPositive);
      if (!uniformSign) continue;
      if (debits.length == 1) {
        for (final credit in credits) {
          pairs.add({
            'id': context.ids.next().toString(),
            'created_at': at,
            'entry_id': entryId,
            'debit_line_id': debits.single.$1,
            'credit_line_id': credit.$1,
            'base_amount_minor': checkedToInt(credit.$2),
            'is_intra_synthetic': false,
          });
        }
      } else {
        for (final debit in debits) {
          pairs.add({
            'id': context.ids.next().toString(),
            'created_at': at,
            'entry_id': entryId,
            'debit_line_id': debit.$1,
            'credit_line_id': credits.single.$1,
            'base_amount_minor': checkedToInt(debit.$2),
            'is_intra_synthetic': false,
          });
        }
      }
    }
    return pairs;
  }

  Map<String, Object?> _entryAttrs(JournalEntry entry) => {
    'state': 'draft',
    'currency': entry.header['functional_currency'],
    'origin': entry.header['origin'],
    'occurred_on': entry.occurredOn.toString(),
    'amount_minor': checkedToInt(
      entry.lines
          .where((l) => l.side == PostingSide.debit)
          .fold(BigInt.zero, (sum, l) => sum + BigInt.from(l.baseAmountMinor)),
    ),
  };

  Future<void> _notify(PostedEntry entry) async {
    try {
      await onCommitted?.call(entry);
    } on Object {
      // The durable journal is the recovery source, not notification success.
    }
  }
}
