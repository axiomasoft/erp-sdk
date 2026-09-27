import 'dart:convert';
import 'package:axioma_contracts/axioma_contracts.dart';
import 'package:axioma_data/axioma_data.dart';
import 'package:axioma_finance/src/application/context.dart';
import 'package:axioma_finance/src/application/fx.dart';
import 'package:axioma_finance/src/application/period_close.dart';
import 'package:axioma_finance/src/application/vat_facade.dart';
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
      await checkPeriod(context, request.occurredOn, request.reason);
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
      final legs = <Map<String, Object?>>[];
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
        final conversion = await FxConverter(
          storage,
          fxPolicy,
        ).convert(leg.amount, functional, request.occurredOn);
        legs.add({
          'id': context.ids.next().toString(),
          'created_at': at,
          'entry_id': id,
          'line_no': i,
          'side': leg.side.name,
          'account_version_id': version['id'],
          'amount_minor': leg.amount.amountMinor,
          'currency': leg.amount.currencyCode,
          'base_amount_minor': conversion.baseAmountMinor,
          'exchange_rate_id': conversion.rateId,
          'article_id': leg.articleId?.toString(),
          'direction_id': leg.directionId?.toString(),
          'party_id': leg.partyId?.toString(),
          'tax_calculation_id': null,
          'ext': CanonicalJson.canonicalize(leg.ext),
        });
      }
      _balance(legs);
      final decision = context.authorize(
        'fin.entry.post',
        reason: request.reason,
        attrs: {
          'origin': request.origin,
          'occurred_on': request.occurredOn.toString(),
          'state': 'draft',
          'currency': functional,
          'amount_minor': checkedToInt(
            legs
                .where((l) => l['side'] == 'debit')
                .fold(
                  BigInt.zero,
                  (s, l) => s + BigInt.from(l['base_amount_minor']! as int),
                ),
          ),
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
      await storage.append(header: header, lines: legs, groups: groups);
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

  /// Full version-bound reversal; no current account/FX/tax recalculation.
  Future<Result<PostedEntry>> reverse(
    ReverseRequest request,
  ) => financeResult(() async {
    _commandBoundary();
    if (request.idempotencyKey.isEmpty || request.description.trim().isEmpty) {
      throw ArgumentError('Reversal key/description required');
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
      final decision = context.authorize(
        'fin.entry.reverse',
        id: request.originalId.toString(),
        attrs: {
          ..._entryAttrs(JournalEntry.fromStored(original)),
          'state': 'posted',
        },
        reason: request.reason,
      );
      if (original.header['reversal_of_id'] != null ||
          await storage.reversalOf(request.originalId.toString()) != null) {
        throw FinanceRefusal(
          ConflictFailure(
            message: 'Original is already reversed or is itself a reversal',
          ),
        );
      }
      await checkPeriod(context, request.occurredOn, request.reason);
      final at = context.clock.nowUtc().microsecondsSinceEpoch;
      final id = context.ids.next().toString();
      final legs = [
        for (final row in original.lines)
          {
            ...row,
            'id': context.ids.next().toString(),
            'created_at': at,
            'entry_id': id,
            'side': row['side'] == 'debit' ? 'credit' : 'debit',
          },
      ];
      final head = await storage.head(storage.orgId);
      final state = await payer.catchUp();
      if (state.watermark != head) {
        throw FinanceRefusal(ConflictFailure(message: 'Stale reversal source'));
      }
      final deltas = <PayerMetricDelta>[];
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
      );
      await context.audit(
        'fin.entry.reverse',
        id,
        payload: {
          'original': request.originalId.toString(),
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
        r.description.trim().isEmpty ||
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
        (r.documentId == null) != (r.documentStamp == null) ||
        r.legs.any((l) => l.amount.amountMinor <= 0)) {
      throw ArgumentError('Invalid post command');
    }
  }

  void _balance(List<Map<String, Object?>> legs) {
    var debit = BigInt.zero;
    var credit = BigInt.zero;
    for (final row in legs) {
      if (row['side'] == 'debit') {
        debit += BigInt.from(row['base_amount_minor']! as int);
      } else {
        credit += BigInt.from(row['base_amount_minor']! as int);
      }
    }
    checkedToInt(debit);
    checkedToInt(credit);
    if (debit != credit) throw ArgumentError('Unbalanced functional amounts');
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
