import 'package:axioma_contracts/axioma_contracts.dart';
import 'package:axioma_finance/src/application/context.dart';
import 'package:axioma_finance/src/domain/journal.dart';

/// Four-state accounting book period lock status.
enum PeriodCloseKind {
  /// Standard operational posting allowed.
  open('OPEN', 'open'),

  /// Preliminary month close; requires close run or authorized override.
  softClosed('SOFT_CLOSED', 'soft'),

  /// Statutory close; reopen requires dual-control token and increments epoch.
  hardClosed('HARD_CLOSED', 'hard'),

  /// Irreversible seal after annual financial statements approval.
  bfoApprovedSealed('BFO_APPROVED_SEALED', 'bfo_approved_sealed');

  const PeriodCloseKind(this.lockStatus, this.closeKind);

  /// Wire status stored in `fin_period_lock.lock_status`.
  final String lockStatus;

  /// Legacy event kind stored in `fin_period_close.kind`.
  final String closeKind;

  /// Parses either a `fin_period_lock` status or `fin_period_close.kind`.
  static PeriodCloseKind parse(String value) => switch (value) {
    'OPEN' || 'open' => PeriodCloseKind.open,
    'SOFT_CLOSED' || 'soft' => PeriodCloseKind.softClosed,
    'HARD_CLOSED' || 'hard' => PeriodCloseKind.hardClosed,
    'BFO_APPROVED_SEALED' ||
    'bfo_approved_sealed' => PeriodCloseKind.bfoApprovedSealed,
    _ => throw ArgumentError.value(value, 'value', 'Unknown period close kind'),
  };
}

/// Three-state tax declaration period lock status in `tax_period_lock`.
enum TaxPeriodLockStatus {
  /// Open for primary sheet (`main`) postings.
  open('OPEN'),

  /// Primary declaration filed; adjustments require `additional_sheet`.
  declarationFiled('DECLARATION_FILED'),

  /// Irreversibly sealed after cameral audit completion.
  cameralClosedSealed('CAMERAL_CLOSED_SEALED');

  const TaxPeriodLockStatus(this.wireName);

  /// Persisted wire value in `tax_period_lock.lock_status`.
  final String wireName;

  /// Parses wire status.
  static TaxPeriodLockStatus parse(String value) => switch (value) {
    'OPEN' => TaxPeriodLockStatus.open,
    'DECLARATION_FILED' => TaxPeriodLockStatus.declarationFiled,
    'CAMERAL_CLOSED_SEALED' => TaxPeriodLockStatus.cameralClosedSealed,
    _ => throw ArgumentError.value(
      value,
      'value',
      'Unknown tax period lock status',
    ),
  };
}

/// Classification of a late or corrective source document for deterministic
/// period routing.
enum LateDocumentKind {
  /// Late primary source document received after the economic period closed.
  latePrimary,

  /// Agreed price/volume adjustment (current quarter main sheet, no amendment).
  ukd,

  /// Corrected invoice fixing a past-period error (additional sheet in original
  /// quarter when filed).
  isf,
}

/// Deterministic output of [PeriodCloseService.resolveAdjustmentTarget].
final class AdjustmentTargetResolution {
  /// Captures the exact target accounting period, channel, VAT sheet, and tax
  /// amendment routing.
  const AdjustmentTargetResolution({
    required this.targetPostingPeriod,
    required this.targetBookChannel,
    required this.reconBridgeCode,
    required this.vatTargetPeriod,
    required this.vatSheetKind,
    required this.routeNuToAmendedReturn,
    this.taxDiffCode,
    this.retroRestatementYear,
  });

  /// Target `YYYY-MM` period in the book (`RSBU` / `MGMT`).
  final String targetPostingPeriod;

  /// Target accounting channel: `'regular'`, `'other_pnl'`, or
  /// `'retained_earnings_prior'`.
  final String targetBookChannel;

  /// Canonical reconciliation bridge code (`IDENTICAL`,
  /// `PRIOR_PERIOD_RESTATEMENT_84`, etc.).
  final String reconBridgeCode;

  /// Target VAT period (`YYYY-Q#`), when VAT applies.
  final String? vatTargetPeriod;

  /// Target VAT book sheet kind (`main` or `additionalSheet`).
  final VatSheetKind vatSheetKind;

  /// Whether tax-accounting (`NU`) adjustment must be routed to an amended
  /// prior-period return instead of current taxable base.
  final bool routeNuToAmendedReturn;

  /// Optional `fin_journal_line.tax_diff_code` (e.g.
  /// `'PERM_ART54_PRIOR_YEAR_RATE'`).
  final String? taxDiffCode;

  /// Prior year subject to retrospective comparative restatement (when material
  /// error occurs after `BFO_APPROVED_SEALED`).
  final int? retroRestatementYear;
}

/// An immutable close/reopen event, whose historic field names remain stable.
final class PeriodCloseRecord {
  /// Freezes the stored event primitives.
  PeriodCloseRecord(Map<String, Object?> row) : row = Map.unmodifiable(row);

  /// Original on-disk names; reopened_by_id points from reopen to close.
  final Map<String, Object?> row;

  /// Event identity.
  String get id => row['id']! as String;

  /// Event kind (`soft`, `hard`, or `bfo_approved_sealed`).
  String get kind => row['kind']! as String;
}

/// A close command; kind is a neutral period policy, never a tax identity.
final class CloseRequest {
  /// Declares a soft/hard/bfo_approved_sealed boundary and justification.
  const CloseRequest({
    required this.periodEnd,
    required this.kind,
    required this.reason,
    this.bookCode = 'RSBU',
    this.periodId,
  });

  /// Last blocked business date, inclusive.
  final BusinessDate periodEnd;

  /// `'soft'`, `'hard'`, or `'bfo_approved_sealed'`.
  final String kind;

  /// Required durable close justification.
  final String reason;

  /// Target accounting book for `fin_period_lock`.
  final String bookCode;

  /// Optional explicit `YYYY-MM` period ID (defaults to `periodEnd` month).
  final String? periodId;
}

/// Explicit reopen command, rather than an override flag.
final class ReopenRequest {
  /// Identifies an own currently active close event.
  const ReopenRequest({
    required this.closeId,
    required this.reason,
    this.dualControlReopenToken,
    this.bookCode = 'RSBU',
    this.periodId,
  });

  /// Original close event identity.
  final String closeId;

  /// Required durable justification.
  final String reason;

  /// Dual-control approval token used when reopening `HARD_CLOSED` periods.
  final String? dualControlReopenToken;

  /// Target accounting book for `fin_period_lock`.
  final String bookCode;

  /// Optional explicit `YYYY-MM` period ID.
  final String? periodId;
}

/// Pure close-journal fold validates link targets before applying reopen.
List<Map<String, Object?>> activePeriods(List<Map<String, Object?>> history) {
  final closes = {
    for (final row in history)
      if (row['reopened_by_id'] == null) row['id']! as String: row,
  };
  final reopened = <String>{};
  for (final row in history.where((r) => r['reopened_by_id'] != null)) {
    final target = row['reopened_by_id']! as String;
    if (!closes.containsKey(target) ||
        !reopened.add(target) ||
        closes[target]!['kind'] != row['kind'] ||
        closes[target]!['period_end'] != row['period_end']) {
      throw StateError('Invalid period reopen relation');
    }
  }
  return closes.entries
      .where((e) => !reopened.contains(e.key))
      .map((e) => e.value)
      .toList();
}

/// Atomically checks close state under the already-acquired organization lock,
/// verifying both legacy `fin_period_close` and multidimensional
/// `fin_period_lock` / `tax_period_lock` rows under `FOR SHARE`.
Future<void> checkPeriod(
  FinanceContext context,
  BusinessDate date,
  String? reason, {
  String bookCode = 'RSBU',
  String entryKind = 'regular',
  String? closeRunId,
  String? vatPeriod,
  VatSheetKind? vatSheetKind,
}) async {
  final periodId = date.toString().substring(0, 7);
  final lock = await context.access.finance.periodLock(
    bookCode,
    periodId,
    forShare: true,
  );
  if (lock != null) {
    final status = PeriodCloseKind.parse(lock['lock_status']! as String);
    if (status == PeriodCloseKind.hardClosed ||
        status == PeriodCloseKind.bfoApprovedSealed) {
      throw FinanceRefusal(
        PeriodClosedFailure(
          message: 'ERR_PERIOD_CLOSED: book $bookCode period $periodId is '
              '${status.lockStatus}',
          period: date.toString(),
        ),
      );
    }
    if (status == PeriodCloseKind.softClosed) {
      final allowedCloseOp =
          entryKind == 'month_close' ||
          entryKind == 'year_reformation' ||
          closeRunId != null;
      if (!allowedCloseOp) {
        if (reason == null || reason.trim().isEmpty) {
          throw FinanceRefusal(
            PeriodClosedFailure(
              message:
                  'ERR_PERIOD_SOFT_CLOSED: regular posting into SOFT_CLOSED '
                  'period $periodId ($bookCode) requires close_run_id or '
                  'authorized override reason',
              period: date.toString(),
            ),
          );
        }
        context.authorize(
          'fin.period.post_locked',
          attrs: {'occurred_on': date.toString(), 'book_code': bookCode},
          reason: reason,
        );
      }
    }
  }

  if (vatPeriod != null &&
      (vatSheetKind == null || vatSheetKind == VatSheetKind.main)) {
    final vatLock = await context.access.finance.taxPeriodLock(
      'VAT',
      vatPeriod,
      forShare: true,
    );
    if (vatLock != null) {
      final vatStatus = TaxPeriodLockStatus.parse(
        vatLock['lock_status']! as String,
      );
      if (vatStatus == TaxPeriodLockStatus.declarationFiled ||
          vatStatus == TaxPeriodLockStatus.cameralClosedSealed) {
        throw FinanceRefusal(
          PeriodClosedFailure(
            message:
                'ERR_TAX_PERIOD_MAIN_SHEET_LOCKED: VAT period $vatPeriod is '
                '${vatStatus.wireName}; post via additional_sheet',
            period: vatPeriod,
          ),
        );
      }
    }
  }

  final active = activePeriods(await context.access.finance.periods());
  final blocking = active
      .where((r) => date.toString().compareTo(r['period_end']! as String) <= 0)
      .toList();
  if (blocking.isEmpty) return;
  if (blocking.any(
        (r) => r['kind'] == 'hard' || r['kind'] == 'bfo_approved_sealed',
      ) ||
      reason == null ||
      reason.trim().isEmpty) {
    throw FinanceRefusal(
      PeriodClosedFailure(
        message: 'Accounting period is closed',
        period: date.toString(),
      ),
    );
  }
  context.authorize(
    'fin.period.post_locked',
    attrs: {'occurred_on': date.toString()},
    reason: reason,
  );
}

/// Append-only financial close/reopen service sharing Ledger's org lock.
final class PeriodCloseService {
  /// Installs the same host principal/PDP and storage as Ledger.
  const PeriodCloseService(this.context);

  /// Trusted action and tenant context.
  final FinanceContext context;

  /// Appends a new close, updates `fin_period_lock`, and records durable audit
  /// atomically.
  Future<Result<PeriodCloseRecord>> close(CloseRequest request) =>
      financeResult(
        () => context.access.finance.transaction(() async {
          if (!const {
                'soft',
                'hard',
                'bfo_approved_sealed',
              }.contains(request.kind) ||
              request.reason.trim().isEmpty) {
            throw ArgumentError('Close kind/reason required');
          }
          final d = context.authorize(
            'fin.period.close',
            attrs: {
              'kind': request.kind,
              'period_end': request.periodEnd.toString(),
              'book_code': request.bookCode,
            },
            reason: request.reason,
          );
          final periodId =
              request.periodId ?? request.periodEnd.toString().substring(0, 7);
          final existingLock = await context.access.finance.periodLock(
            request.bookCode,
            periodId,
            forShare: true,
          );
          if (existingLock != null &&
              existingLock['lock_status'] ==
                  PeriodCloseKind.bfoApprovedSealed.lockStatus &&
              request.kind != 'bfo_approved_sealed') {
            throw FinanceRefusal(
              PeriodClosedFailure(
                message:
                    'ERR_PERIOD_BFO_SEALED_IRREVERSIBLE: period $periodId '
                    '(${request.bookCode}) is permanently sealed',
                period: periodId,
              ),
            );
          }
          final row = _row(request.periodEnd.toString(), request.kind, null);
          final active = [
            ...activePeriods(await context.access.finance.periods()),
            row,
          ];
          await context.access.finance.appendPeriod(row, _soft(active));
          final targetKind = PeriodCloseKind.parse(request.kind);
          final now = context.clock.nowUtc().microsecondsSinceEpoch;
          final nextEpoch = existingLock == null
              ? 1
              : (existingLock['lock_epoch']! as int) + 1;
          await context.access.finance.upsertPeriodLock({
            'id': existingLock?['id'] ?? context.ids.next().toString(),
            'created_at': existingLock?['created_at'] ?? now,
            'book_code': request.bookCode,
            'period_id': periodId,
            'lock_status': targetKind.lockStatus,
            'lock_epoch': nextEpoch,
            'dual_control_reopen_token': null,
            'updated_by': context.subject.id,
            'updated_at': now,
          });
          await context.audit(
            'fin.period.close',
            row['id']! as String,
            payload: {...row, 'decision': d.trace.hash()},
            reason: request.reason,
          );
          return PeriodCloseRecord(row);
        }),
      );

  /// Appends a reopen relation; rejects `bfo_approved_sealed` irreversibly.
  Future<Result<PeriodCloseRecord>> reopen(ReopenRequest request) =>
      financeResult(
        () => context.access.finance.transaction(() async {
          if (request.reason.trim().isEmpty) {
            throw ArgumentError('Reopen reason required');
          }
          final d = context.authorize(
            'fin.period.reopen',
            id: request.closeId,
            reason: request.reason,
          );
          final history = await context.access.finance.periods();
          final close = history
              .where(
                (r) =>
                    r['id'] == request.closeId && r['reopened_by_id'] == null,
              )
              .singleOrNull;
          if (close == null) {
            throw FinanceRefusal(
              NotFoundFailure(
                entityType: 'fin.period_close',
                entityId: request.closeId,
              ),
            );
          }
          if (close['kind'] == 'bfo_approved_sealed') {
            throw FinanceRefusal(
              PeriodClosedFailure(
                message:
                    'ERR_PERIOD_BFO_SEALED_IRREVERSIBLE: BFO-approved period '
                    'cannot be reopened',
                period: close['period_end']! as String,
              ),
            );
          }
          final previous = history
              .where((r) => r['reopened_by_id'] == request.closeId)
              .singleOrNull;
          if (previous != null) return PeriodCloseRecord(previous);
          final periodId =
              request.periodId ??
              (close['period_end']! as String).substring(0, 7);
          final existingLock = await context.access.finance.periodLock(
            request.bookCode,
            periodId,
            forShare: true,
          );
          if (existingLock != null &&
              existingLock['lock_status'] ==
                  PeriodCloseKind.bfoApprovedSealed.lockStatus) {
            throw FinanceRefusal(
              PeriodClosedFailure(
                message:
                    'ERR_PERIOD_BFO_SEALED_IRREVERSIBLE: period $periodId '
                    '(${request.bookCode}) is permanently sealed',
                period: periodId,
              ),
            );
          }
          final row = _row(
            close['period_end']! as String,
            close['kind']! as String,
            request.closeId,
          );
          await context.access.finance.appendPeriod(
            row,
            _soft(activePeriods([...history, row])),
          );
          if (existingLock != null) {
            final now = context.clock.nowUtc().microsecondsSinceEpoch;
            await context.access.finance.upsertPeriodLock({
              'id': existingLock['id'],
              'created_at': existingLock['created_at'],
              'book_code': request.bookCode,
              'period_id': periodId,
              'lock_status': PeriodCloseKind.open.lockStatus,
              'lock_epoch': (existingLock['lock_epoch']! as int) + 1,
              'dual_control_reopen_token': request.dualControlReopenToken,
              'updated_by': context.subject.id,
              'updated_at': now,
            });
          }
          await context.audit(
            'fin.period.reopen',
            row['id']! as String,
            payload: {...row, 'decision': d.trace.hash()},
            reason: request.reason,
          );
          return PeriodCloseRecord(row);
        }),
      );

  /// Transitions `fin_period_lock` for `(bookCode, periodId)` monotonically.
  /// Reopening `HARD_CLOSED -> SOFT_CLOSED` requires [dualControlReopenToken],
  /// and `BFO_APPROVED_SEALED` is strictly terminal.
  Future<Result<Map<String, Object?>>> setPeriodLock({
    required String bookCode,
    required String periodId,
    required PeriodCloseKind status,
    required String reason,
    String? dualControlReopenToken,
  }) => financeResult(
    () => context.access.finance.transaction(() async {
      if (bookCode.isEmpty || periodId.length != 7 || reason.trim().isEmpty) {
        throw ArgumentError('Valid bookCode, YYYY-MM periodId, and reason '
            'required');
      }
      context.authorize(
        status == PeriodCloseKind.open || status == PeriodCloseKind.softClosed
            ? 'fin.period.reopen'
            : 'fin.period.close',
        attrs: {
          'book_code': bookCode,
          'period_id': periodId,
          'status': status.lockStatus,
        },
        reason: reason,
      );
      final existing = await context.access.finance.periodLock(
        bookCode,
        periodId,
        forShare: true,
      );
      if (existing != null) {
        final current = PeriodCloseKind.parse(
          existing['lock_status']! as String,
        );
        if (current == PeriodCloseKind.bfoApprovedSealed &&
            status != PeriodCloseKind.bfoApprovedSealed) {
          throw FinanceRefusal(
            PeriodClosedFailure(
              message:
                  'ERR_PERIOD_BFO_SEALED_IRREVERSIBLE: $bookCode/$periodId '
                  'cannot leave BFO_APPROVED_SEALED',
              period: periodId,
            ),
          );
        }
        if (current == PeriodCloseKind.hardClosed &&
            (status == PeriodCloseKind.softClosed ||
                status == PeriodCloseKind.open) &&
            (dualControlReopenToken == null ||
                dualControlReopenToken.trim().isEmpty)) {
          throw FinanceRefusal(
            ValidationFailure(
              code: 'ERR_DUAL_CONTROL_TOKEN_REQUIRED',
              message:
                  'Reopening HARD_CLOSED period requires '
                  'dualControlReopenToken',
            ),
          );
        }
      }
      final now = context.clock.nowUtc().microsecondsSinceEpoch;
      final nextEpoch = existing == null
          ? 1
          : (existing['lock_epoch']! as int) + 1;
      return context.access.finance.upsertPeriodLock({
        'id': existing?['id'] ?? context.ids.next().toString(),
        'created_at': existing?['created_at'] ?? now,
        'book_code': bookCode,
        'period_id': periodId,
        'lock_status': status.lockStatus,
        'lock_epoch': nextEpoch,
        'dual_control_reopen_token': dualControlReopenToken,
        'updated_by': context.subject.id,
        'updated_at': now,
      });
    }),
  );

  /// Updates `tax_period_lock` for `(taxRegime, periodId)`.
  /// `CAMERAL_CLOSED_SEALED` is strictly terminal.
  Future<Result<Map<String, Object?>>> setTaxPeriodLock({
    required String taxRegime,
    required String periodId,
    required TaxPeriodLockStatus status,
    required String reason,
    String? baseSnapshotId,
  }) => financeResult(
    () => context.access.finance.transaction(() async {
      if (taxRegime.isEmpty || periodId.isEmpty || reason.trim().isEmpty) {
        throw ArgumentError('Valid taxRegime, periodId, and reason required');
      }
      context.authorize(
        'fin.period.close',
        attrs: {
          'tax_regime': taxRegime,
          'period_id': periodId,
          'status': status.wireName,
        },
        reason: reason,
      );
      final existing = await context.access.finance.taxPeriodLock(
        taxRegime,
        periodId,
        forShare: true,
      );
      if (existing != null) {
        final current = TaxPeriodLockStatus.parse(
          existing['lock_status']! as String,
        );
        if (current == TaxPeriodLockStatus.cameralClosedSealed &&
            status != TaxPeriodLockStatus.cameralClosedSealed) {
          throw FinanceRefusal(
            PeriodClosedFailure(
              message:
                  'ERR_TAX_PERIOD_SEALED_IRREVERSIBLE: $taxRegime/$periodId '
                  'is CAMERAL_CLOSED_SEALED',
              period: periodId,
            ),
          );
        }
      }
      final now = context.clock.nowUtc().microsecondsSinceEpoch;
      final nextEpoch = existing == null
          ? 1
          : (existing['lock_epoch']! as int) + 1;
      return context.access.finance.upsertTaxPeriodLock({
        'id': existing?['id'] ?? context.ids.next().toString(),
        'created_at': existing?['created_at'] ?? now,
        'tax_regime': taxRegime,
        'period_id': periodId,
        'lock_status': status.wireName,
        'base_snapshot_id': baseSnapshotId ?? existing?['base_snapshot_id'],
        'lock_epoch': nextEpoch,
        'updated_by': context.subject.id,
        'updated_at': now,
      });
    }),
  );

  /// Deterministic late-document, UKD, and ISF adjustment router reading
  /// `fin_period_lock` and `tax_period_lock` under `FOR SHARE`.
  Future<Result<AdjustmentTargetResolution>> resolveAdjustmentTarget({
    required BusinessDate economicDate,
    required String firstOpenPeriod,
    String bookCode = 'RSBU',
    LateDocumentKind documentKind = LateDocumentKind.latePrimary,
    bool isMaterial = false,
    bool isPriorYear = false,
    int? errorYearTaxRateNano,
    int? currentYearTaxRateNano,
    bool errorYearProfitable = true,
    bool currentYearProfitable = true,
    String? originalVatPeriod,
    String? currentVatPeriod,
  }) => financeResult(
    () => context.access.finance.transaction(() async {
      final origPeriod = economicDate.toString().substring(0, 7);
      final lockRow = await context.access.finance.periodLock(
        bookCode,
        origPeriod,
        forShare: true,
      );
      final lockStatus = lockRow == null
          ? PeriodCloseKind.open
          : PeriodCloseKind.parse(lockRow['lock_status']! as String);

      final String targetPostingPeriod;
      final String targetBookChannel;
      final String reconBridgeCode;
      int? retroRestatementYear;

      if (lockStatus == PeriodCloseKind.open) {
        targetPostingPeriod = origPeriod;
        targetBookChannel = 'regular';
        reconBridgeCode = 'IDENTICAL';
      } else if (lockStatus == PeriodCloseKind.bfoApprovedSealed &&
          isPriorYear) {
        targetPostingPeriod = firstOpenPeriod;
        if (isMaterial) {
          targetBookChannel = 'retained_earnings_prior';
          reconBridgeCode = 'PRIOR_PERIOD_RESTATEMENT_84';
          retroRestatementYear = economicDate.year;
        } else {
          targetBookChannel = 'other_pnl';
          reconBridgeCode = 'TIMING_ACCRUAL_DIFF';
        }
      } else {
        targetPostingPeriod = firstOpenPeriod;
        targetBookChannel = isPriorYear && isMaterial
            ? 'retained_earnings_prior'
            : 'regular';
        reconBridgeCode = targetBookChannel == 'retained_earnings_prior'
            ? 'PRIOR_PERIOD_RESTATEMENT_84'
            : 'TIMING_ACCRUAL_DIFF';
      }

      // VAT routing: UKD always goes to current quarter main sheet; ISF goes to
      // additional_sheet in original quarter when that quarter is filed/sealed.
      String? vatTargetPeriod;
      var vatSheetKind = VatSheetKind.main;
      if (documentKind == LateDocumentKind.ukd) {
        vatTargetPeriod = currentVatPeriod ?? originalVatPeriod;
        vatSheetKind = VatSheetKind.main;
      } else if (documentKind == LateDocumentKind.isf &&
          originalVatPeriod != null) {
        final vatLock = await context.access.finance.taxPeriodLock(
          'VAT',
          originalVatPeriod,
          forShare: true,
        );
        final vatStatus = vatLock == null
            ? TaxPeriodLockStatus.open
            : TaxPeriodLockStatus.parse(vatLock['lock_status']! as String);
        vatTargetPeriod = originalVatPeriod;
        vatSheetKind = vatStatus == TaxPeriodLockStatus.open
            ? VatSheetKind.main
            : VatSheetKind.additionalSheet;
      } else {
        vatTargetPeriod = currentVatPeriod ?? originalVatPeriod;
        vatSheetKind = VatSheetKind.main;
      }

      // Prior-year tax-rate / loss-year barrier: reducing current tax base when
      // current rate > error-year rate or either year is a loss is forbidden;
      // route NU delta to amended prior-period return instead.
      var routeNuToAmended = false;
      String? taxDiffCode;
      if (isPriorYear) {
        final rateIncreased =
            errorYearTaxRateNano != null &&
            currentYearTaxRateNano != null &&
            currentYearTaxRateNano > errorYearTaxRateNano;
        if (rateIncreased || !errorYearProfitable || !currentYearProfitable) {
          routeNuToAmended = true;
          taxDiffCode = 'PERM_ART54_PRIOR_YEAR_RATE';
        }
      }

      return AdjustmentTargetResolution(
        targetPostingPeriod: targetPostingPeriod,
        targetBookChannel: targetBookChannel,
        reconBridgeCode: reconBridgeCode,
        vatTargetPeriod: vatTargetPeriod,
        vatSheetKind: vatSheetKind,
        routeNuToAmendedReturn: routeNuToAmended,
        taxDiffCode: taxDiffCode,
        retroRestatementYear: retroRestatementYear,
      );
    }),
  );

  Map<String, Object?> _row(String date, String kind, String? target) => {
    'id': context.ids.next().toString(),
    'created_at': context.clock.nowUtc().microsecondsSinceEpoch,
    'period_end': date,
    'kind': kind,
    'closed_by': context.subject.id,
    'closed_at': context.clock.nowUtc().microsecondsSinceEpoch,
    'reopened_by_id': target,
  };

  String? _soft(List<Map<String, Object?>> rows) {
    final ends =
        rows
            .where((r) => r['kind'] == 'soft')
            .map((r) => r['period_end']! as String)
            .toList()
          ..sort();
    return ends.lastOrNull;
  }
}
