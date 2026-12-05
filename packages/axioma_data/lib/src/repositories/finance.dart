part of '../db/axioma_database.dart';

/// Immutable portable financial readback; JSON stays canonical on disk.
final class StoredFinanceEntry {
  /// Detaches header/legs/groups from mutable storage containers.
  StoredFinanceEntry(
    Map<String, Object?> header,
    Iterable<Map<String, Object?>> lines,
    Iterable<Map<String, Object?>> groups,
  ) : header = Map.unmodifiable(header),
      lines = List.unmodifiable(lines.map(Map<String, Object?>.unmodifiable)),
      groups = List.unmodifiable(groups.map(Map<String, Object?>.unmodifiable));

  /// Append-only header.
  final Map<String, Object?> header;

  /// Legs in original order.
  final List<Map<String, Object?>> lines;

  /// Complete classified group range.
  final List<Map<String, Object?>> groups;
}

/// Trusted financial storage with fixed tables and an immutable tenant.
final class FinanceStorage implements ProjectionSource {
  FinanceStorage._(this._access);
  final OrgDataAccess _access;
  StorageDatabase get _db => _access.database._db;

  /// Organization permanently bound to this host capability.
  OrgId get orgId => _access.orgId;

  /// Whether this capability is executing inside a caller-owned transaction.
  bool get inTransaction {
    // Drift provides transaction identity through the resolved engine.
    // ignore: invalid_use_of_internal_member
    return !identical(_db.resolvedEngine, _db);
  }

  Expression<bool> _own(_SchemaTable t) =>
      t.columnsByName['org_id']!.equals(orgId.value.toString());
  void _scope(OrgId org) {
    if (org != orgId) throw ArgumentError('Foreign journal scope');
  }

  /// Serializes ledger writers and period changes before projection locks.
  Future<T> transaction<T>(
    Future<T> Function() body,
  ) => _access.transaction(() async {
    if (_db.executor.dialect == SqlDialect.sqlite) {
      // Reserve the writer before any snapshot read to avoid an upgrade race.
      await _db.customStatement(
        'UPDATE core_organization SET '
        'period_locked_until=period_locked_until WHERE '
        'id=?',
        [orgId.value.toString()],
      );
    } else {
      await _db._dialectAdapter.lockPlugin('ledger:${orgId.value}');
    }
    return body();
  });
  Future<List<Map<String, Object?>>> _rows(
    String name, {
    String? field,
    Object? value,
    String? order,
  }) => _access.transaction(() async {
    final q = _db.select(_db._table(name))
      ..where(
        (t) =>
            _own(t) &
            (field == null
                ? const Constant(true)
                : t.columnsByName[field]!.equals(value!)),
      );
    if (order != null) {
      q.orderBy([(t) => OrderingTerm(expression: t.columnsByName[order]!)]);
    }
    return q.get();
  });

  /// Reads one own entry; absent and foreign identities are indistinguishable.
  Future<StoredFinanceEntry?> entry(String id) => _readEntry('id', id);

  /// Reads the persistent idempotency identity.
  Future<StoredFinanceEntry?> byKey(String key) =>
      _readEntry('idempotency_key', key);

  /// Finds the single full reversal of an own original.
  Future<StoredFinanceEntry?> reversalOf(String id) => fullReversalOf(id);

  /// Finds the single full reversal of an own original (optionally scoped by
  /// [bookCode]).
  Future<StoredFinanceEntry?> fullReversalOf(
    String id, {
    String? bookCode,
  }) => _access.transaction(() async {
    final headers = await _rows(
      'fin_journal_entry',
      field: 'reversal_of_id',
      value: id,
    );
    final full = headers.where((h) {
      final scope = h['storno_scope'] as String?;
      final matchesScope = scope == null || scope == 'full';
      final matchesBook = bookCode == null || h['book_code'] == bookCode;
      return matchesScope && matchesBook;
    }).toList();
    if (full.isEmpty) return null;
    final h = full.single;
    return StoredFinanceEntry(
      h,
      await _rows(
        'fin_journal_line',
        field: 'entry_id',
        value: h['id'],
        order: 'line_no',
      ),
      await _rows(
        'fin_posting_group',
        field: 'entry_id',
        value: h['id'],
        order: 'sequence',
      ),
    );
  });

  /// Reads all storno entries (partial and full) targeting [originalId].
  Future<List<StoredFinanceEntry>> stornosOf(
    String originalId, {
    String? bookCode,
  }) => _access.transaction(() async {
    final headers = await _rows(
      'fin_journal_entry',
      field: 'reversal_of_id',
      value: originalId,
      order: 'sequence',
    );
    final result = <StoredFinanceEntry>[];
    for (final h in headers) {
      if (bookCode != null && h['book_code'] != bookCode) continue;
      result.add(
        StoredFinanceEntry(
          h,
          await _rows(
            'fin_journal_line',
            field: 'entry_id',
            value: h['id'],
            order: 'line_no',
          ),
          await _rows(
            'fin_posting_group',
            field: 'entry_id',
            value: h['id'],
            order: 'sequence',
          ),
        ),
      );
    }
    return List.unmodifiable(result);
  });

  /// Reads all own entries belonging to [postingGroupId].
  Future<List<StoredFinanceEntry>> entriesByPostingGroup(
    String postingGroupId,
  ) => _access.transaction(() async {
    final headers = await _rows(
      'fin_journal_entry',
      field: 'posting_group_id',
      value: postingGroupId,
      order: 'sequence',
    );
    return List.unmodifiable([
      for (final h in headers)
        StoredFinanceEntry(
          h,
          await _rows(
            'fin_journal_line',
            field: 'entry_id',
            value: h['id'],
            order: 'line_no',
          ),
          await _rows(
            'fin_posting_group',
            field: 'entry_id',
            value: h['id'],
            order: 'sequence',
          ),
        ),
    ]);
  });

  /// Deduplicates and lexicographically sorts [keys] before acquiring
  /// transaction-scoped locks (`pg_advisory_xact_lock` on PG; writer lock on
  /// SQLite) to prevent cross-key deadlocks in multi-party clearing.
  Future<void> lockOrderedKeys(Iterable<String> keys) =>
      _DriftWorkPersistence(_access).lockOrderedKeys(keys);

  /// Looks up an own account lineage by account [code].
  Future<Map<String, Object?>?> accountByCode(String code) async =>
      (await _rows('fin_account', field: 'code', value: code)).singleOrNull;

  /// Reads an own account version by its surrogate [id].
  Future<Map<String, Object?>?> accountVersionById(String id) async =>
      (await _rows('fin_account_version', field: 'id', value: id)).singleOrNull;

  /// Reads an own journal line by its [id].
  Future<Map<String, Object?>?> journalLine(String id) async =>
      (await _rows('fin_journal_line', field: 'id', value: id)).singleOrNull;

  /// Reads the O(1) storno ceiling counter for [origLineId].
  Future<Map<String, Object?>?> stornoCeiling(String origLineId) async =>
      (await _rows(
        'fin_storno_ceiling',
        field: 'orig_line_id',
        value: origLineId,
      )).singleOrNull;

  /// Reads explicit correspondence pairs recorded for [entryId].
  Future<List<Map<String, Object?>>> corrPairs(String entryId) =>
      _rows('fin_journal_corr_pair', field: 'entry_id', value: entryId);

  /// Reads a `fin_period_lock` row, taking `FOR SHARE` on PostgreSQL when
  /// [forShare] is `true`.
  Future<Map<String, Object?>?> periodLock(
    String bookCode,
    String periodId, {
    bool forShare = false,
  }) => _access.transaction(() async {
    if (!_db._catalog.containsKey('fin_period_lock')) return null;
    if (_db.executor.dialect == SqlDialect.postgres) {
      final suffix = forShare ? ' FOR SHARE' : '';
      final rows = await _db
          .customSelect(
            'SELECT * FROM "fin_period_lock" '
            r'WHERE org_id = $1 AND book_code = $2 AND period_id = $3'
            '$suffix',
            variables: [
              Variable<String>(orgId.value.toString()),
              Variable<String>(bookCode),
              Variable<String>(periodId),
            ],
          )
          .get();
      return rows.isEmpty ? null : Map.unmodifiable(rows.single.data);
    }
    final rows = await _rows(
      'fin_period_lock',
      field: 'period_id',
      value: periodId,
    );
    final match = rows.where((r) => r['book_code'] == bookCode).singleOrNull;
    return match == null ? null : Map.unmodifiable(match);
  });

  /// Inserts or updates a `fin_period_lock` row inside the current org lock.
  Future<Map<String, Object?>> upsertPeriodLock(Map<String, Object?> row) =>
      transaction(() async {
        final validated = _validate('fin_period_lock', row);
        final bookCode = validated['book_code']! as String;
        final periodId = validated['period_id']! as String;
        final existing = await periodLock(bookCode, periodId);
        if (existing == null) {
          await _insert('fin_period_lock', validated);
          return Map.unmodifiable(validated);
        }
        final t = _db._table('fin_period_lock');
        final patch = Map<String, Object?>.of(validated)
          ..remove('id')
          ..remove('created_at')
          ..remove('org_id')
          ..remove('book_code')
          ..remove('period_id');
        await (_db.update(t)..where(
              (tbl) =>
                  _own(tbl) &
                  tbl.columnsByName['book_code']!.equals(bookCode) &
                  tbl.columnsByName['period_id']!.equals(periodId),
            ))
            .write(_db._dialectAdapter._row(t, patch));
        return (await periodLock(bookCode, periodId))!;
      });

  /// Reads a `tax_period_lock` row, taking `FOR SHARE` on PostgreSQL when
  /// [forShare] is `true`.
  Future<Map<String, Object?>?> taxPeriodLock(
    String taxRegime,
    String periodId, {
    bool forShare = false,
  }) => _access.transaction(() async {
    if (!_db._catalog.containsKey('tax_period_lock')) return null;
    if (_db.executor.dialect == SqlDialect.postgres) {
      final suffix = forShare ? ' FOR SHARE' : '';
      final rows = await _db
          .customSelect(
            'SELECT * FROM "tax_period_lock" '
            r'WHERE org_id = $1 AND tax_regime = $2 AND period_id = $3'
            '$suffix',
            variables: [
              Variable<String>(orgId.value.toString()),
              Variable<String>(taxRegime),
              Variable<String>(periodId),
            ],
          )
          .get();
      return rows.isEmpty ? null : Map.unmodifiable(rows.single.data);
    }
    final rows = await _rows(
      'tax_period_lock',
      field: 'period_id',
      value: periodId,
    );
    final match = rows.where((r) => r['tax_regime'] == taxRegime).singleOrNull;
    return match == null ? null : Map.unmodifiable(match);
  });

  /// Inserts or updates a `tax_period_lock` row inside the current org lock.
  Future<Map<String, Object?>> upsertTaxPeriodLock(Map<String, Object?> row) =>
      transaction(() async {
        final validated = _validate('tax_period_lock', row);
        final regime = validated['tax_regime']! as String;
        final periodId = validated['period_id']! as String;
        final existing = await taxPeriodLock(regime, periodId);
        if (existing == null) {
          await _insert('tax_period_lock', validated);
          return Map.unmodifiable(validated);
        }
        final t = _db._table('tax_period_lock');
        final patch = Map<String, Object?>.of(validated)
          ..remove('id')
          ..remove('created_at')
          ..remove('org_id')
          ..remove('tax_regime')
          ..remove('period_id');
        await (_db.update(t)..where(
              (tbl) =>
                  _own(tbl) &
                  tbl.columnsByName['tax_regime']!.equals(regime) &
                  tbl.columnsByName['period_id']!.equals(periodId),
            ))
            .write(_db._dialectAdapter._row(t, patch));
        return (await taxPeriodLock(regime, periodId))!;
      });

  /// Looks up a deduplicated `fin_dimension_set` by its canonical digest.
  Future<Map<String, Object?>?> dimensionSetByHash(String blake3Hex) async =>
      (await _rows(
        'fin_dimension_set',
        field: 'canonical_blake3_hex',
        value: blake3Hex,
      )).singleOrNull;

  /// Inserts a deduplicated `fin_dimension_set` and its entries atomically.
  Future<void> createDimensionSet(
    Map<String, Object?> setRow,
    List<Map<String, Object?>> entries,
  ) => transaction(() async {
    await _insert('fin_dimension_set', setRow);
    for (final e in entries) {
      await _insert('fin_dimension_set_entry', e);
    }
  });

  /// Reads one `fin_open_item` by [id].
  Future<Map<String, Object?>?> openItem(String id) async =>
      (await _rows('fin_open_item', field: 'id', value: id)).singleOrNull;

  /// Lists own `fin_open_item` rows filtered by optional selectors.
  Future<List<Map<String, Object?>>> openItems({
    String? entryId,
    String? partyId,
    String? contractId,
    String? status,
  }) => _access.transaction(() async {
    if (!_db._catalog.containsKey('fin_open_item')) return const [];
    final q = _db.select(_db._table('fin_open_item'))
      ..where((t) {
        var pred = _own(t);
        if (entryId != null) {
          pred = pred & t.columnsByName['entry_id']!.equals(entryId);
        }
        if (partyId != null) {
          pred = pred & t.columnsByName['party_id']!.equals(partyId);
        }
        if (contractId != null) {
          pred = pred & t.columnsByName['contract_id']!.equals(contractId);
        }
        if (status != null) {
          pred = pred & t.columnsByName['status']!.equals(status);
        }
        return pred;
      })
      ..orderBy([
        (t) => OrderingTerm(expression: t.columnsByName['economic_date']!),
      ]);
    return List.unmodifiable(
      (await q.get()).map(Map<String, Object?>.unmodifiable),
    );
  });

  /// Creates a new `fin_open_item` row.
  Future<void> createOpenItem(Map<String, Object?> row) =>
      transaction(() => _insert('fin_open_item', row));

  /// Updates open balances / status of an existing `fin_open_item`.
  Future<void> updateOpenItem(String id, Map<String, Object?> values) =>
      transaction(() async {
        final patch = _validate('fin_open_item', values)..remove('org_id');
        final t = _db._table('fin_open_item');
        final updated =
            await (_db.update(t)..where(
                  (tbl) => _own(tbl) & tbl.columnsByName['id']!.equals(id),
                ))
                .write(_db._dialectAdapter._row(t, patch));
        if (updated != 1) throw StateError('Open item not found: $id');
      });

  /// Looks up a settlement batch by idempotency key.
  Future<Map<String, Object?>?> settlementBatchByKey(String key) async =>
      (await _rows(
        'fin_settlement_batch',
        field: 'idempotency_key',
        value: key,
      )).singleOrNull;

  /// Reads a settlement batch by [id].
  Future<Map<String, Object?>?> settlementBatch(String id) async =>
      (await _rows(
        'fin_settlement_batch',
        field: 'id',
        value: id,
      )).singleOrNull;

  /// Looks up an UNALLOCATION batch reversing [reversedBatchId], if any.
  Future<Map<String, Object?>?> settlementBatchByReversedId(
    String reversedBatchId,
  ) async =>
      (await _rows(
        'fin_settlement_batch',
        field: 'reversed_batch_id',
        value: reversedBatchId,
      )).singleOrNull;

  /// Reads all legs belonging to [batchId].
  Future<List<Map<String, Object?>>> settlementLegs(String batchId) =>
      _rows('fin_settlement_leg', field: 'batch_id', value: batchId);

  /// Reads all settlement legs applied to [openItemId].
  Future<List<Map<String, Object?>>> settlementLegsForOpenItem(
    String openItemId,
  ) => _rows('fin_settlement_leg', field: 'open_item_id', value: openItemId);

  /// Appends an immutable N-ary settlement batch and its signed legs.
  Future<void> appendSettlementBatch(
    Map<String, Object?> batch,
    List<Map<String, Object?>> legs,
  ) => transaction(() async {
    await _insert('fin_settlement_batch', batch);
    for (final leg in legs) {
      await _insert('fin_settlement_leg', leg);
    }
  });

  /// Persists an FX revaluation audit snapshot in `fin_fx_revaluation`.
  Future<void> appendFxRevaluation(Map<String, Object?> row) =>
      transaction(() => _insert('fin_fx_revaluation', row));

  /// Reads own `fin_fx_revaluation` history.
  Future<List<Map<String, Object?>>> fxRevaluations() =>
      _rows('fin_fx_revaluation', order: 'created_at');
  Future<StoredFinanceEntry?> _readEntry(String field, String value) =>
      _access.transaction(() async {
        final h = await _rows('fin_journal_entry', field: field, value: value);
        if (h.isEmpty) return null;
        return StoredFinanceEntry(
          h.single,
          await _rows(
            'fin_journal_line',
            field: 'entry_id',
            value: h.single['id'],
            order: 'line_no',
          ),
          await _rows(
            'fin_posting_group',
            field: 'entry_id',
            value: h.single['id'],
            order: 'sequence',
          ),
        );
      });

  /// Organization attributes used for functional currency and soft lock.
  Future<Map<String, Object?>> organization() => _access.transaction(() async {
    final q = _db.select(_db._table('core_organization'))
      ..where((t) => t.columnsByName['id']!.equals(orgId.value.toString()));
    return Map.unmodifiable((await q.get()).single);
  });

  /// Own account lineage for lifecycle and currency validation.
  Future<Map<String, Object?>?> account(String id) async =>
      (await _rows('fin_account', field: 'id', value: id)).singleOrNull;

  /// Active lineage version at business date; ambiguous content fails closed.
  Future<Map<String, Object?>?> accountVersion(String id, String date) async {
    final rows = await _rows(
      'fin_account_version',
      field: 'account_id',
      value: id,
    );
    final matches = rows
        .where(
          (r) =>
              r['superseded_by_id'] == null &&
              (r['valid_from']! as String).compareTo(date) <= 0 &&
              (r['valid_to'] == null ||
                  (r['valid_to']! as String).compareTo(date) > 0),
        )
        .toList();
    if (matches.length > 1) throw StateError('Ambiguous account version');
    return matches.singleOrNull;
  }

  /// Locks the own draft header; line writers lock the same parent in SQL.
  Future<void> lockDocument(String id) => _access.transaction(() async {
    if (_db.executor.dialect == SqlDialect.postgres) {
      await _db
          .customSelect(
            r'SELECT id FROM doc_document WHERE org_id=$1 AND id=$2 FOR UPDATE',
            variables: [
              Variable<String>(orgId.value.toString()),
              Variable<String>(id),
            ],
          )
          .get();
    }
  });

  /// Own document header for facts and CAS.
  Future<Map<String, Object?>?> document(String id) async =>
      (await _rows('doc_document', field: 'id', value: id)).singleOrNull;

  /// Own document monetary facts in deterministic input order.
  Future<List<Map<String, Object?>>> documentLines(String id) =>
      _rows('doc_line', field: 'document_id', value: id, order: 'line_no');

  /// Hash of the complete draft header and lines, before generated posting
  /// fields.
  Future<String?> documentStamp(String id) async {
    final row = await document(id);
    return row == null
        ? null
        : sha256Hex(
            Uint8List.fromList(
              utf8.encode(
                CanonicalJson.canonicalize({
                  'header': row,
                  'lines': await documentLines(id),
                }),
              ),
            ),
          );
  }

  /// Frozen currency denomination from reference content.
  Future<Map<String, Object?>?> currency(
    String code,
  ) async => (await (_db.select(
    _db._table('ref_currency'),
  )..where((t) => t.columnsByName['code']!.equals(code))).get()).singleOrNull;

  /// Exact business-date, explicit type/source selection; never a network
  /// lookup.
  Future<Map<String, Object?>?> exchangeRate({
    required String from,
    required String to,
    required int date,
    required String type,
    required String source,
  }) async {
    final q = _db.select(_db._table('ref_exchange_rate'))
      ..where(
        (t) =>
            t.columnsByName['currency_from']!.equals(from) &
            t.columnsByName['currency_to']!.equals(to) &
            t.columnsByName['rate_date']!.equals(date) &
            t.columnsByName['rate_type']!.equals(type) &
            t.columnsByName['source']!.equals(source),
      );
    return (await q.get()).singleOrNull;
  }

  /// Complete immutable close/reopen history.
  Future<List<Map<String, Object?>>> periods() =>
      _rows('fin_period_close', order: 'closed_at');
  Map<String, Object?> _validate(String name, Map<String, Object?> values) {
    final row = Map<String, Object?>.of(values);
    if (row.containsKey('org_id') && row['org_id'] != orgId.value.toString()) {
      throw ArgumentError('Foreign finance payload');
    }
    if (!row.keys.every(_db._table(name).columnsByName.containsKey)) {
      throw ArgumentError('Unknown finance field');
    }
    row['org_id'] = orgId.value.toString();
    return row;
  }

  Future<void> _insert(String name, Map<String, Object?> row) =>
      _db._dialectAdapter.insert(_db._table(name), _validate(name, row));

  /// Appends a complete balanced header/legs/group range atomically.
  Future<void> append({
    required Map<String, Object?> header,
    required List<Map<String, Object?>> lines,
    required List<Map<String, Object?>> groups,
    List<Map<String, Object?>> corrPairs = const [],
  }) => transaction(() async {
    final entryTable = _db._table('fin_journal_entry');
    final headerCopy = Map<String, Object?>.of(header);
    if (entryTable.columnsByName.containsKey('posting_period') &&
        !headerCopy.containsKey('posting_period') &&
        headerCopy['occurred_on'] is String) {
      final occurred = headerCopy['occurred_on']! as String;
      if (occurred.length >= 7) {
        headerCopy['posting_period'] = occurred.substring(0, 7);
      }
    }
    if (entryTable.columnsByName.containsKey('book_code') &&
        !headerCopy.containsKey('book_code')) {
      headerCopy['book_code'] = 'RSBU';
    }
    if (entryTable.columnsByName.containsKey('entry_kind') &&
        !headerCopy.containsKey('entry_kind')) {
      headerCopy['entry_kind'] = headerCopy['reversal_of_id'] != null
          ? 'storno'
          : 'regular';
    }
    if (entryTable.columnsByName.containsKey('recon_bridge_code') &&
        !headerCopy.containsKey('recon_bridge_code')) {
      headerCopy['recon_bridge_code'] = 'IDENTICAL';
    }
    if (entryTable.columnsByName.containsKey('storno_mode') &&
        !headerCopy.containsKey('storno_mode')) {
      headerCopy['storno_mode'] = 'red_negative';
    }
    final h = _validate('fin_journal_entry', headerCopy);
    if (lines.length < 2 ||
        groups.isEmpty ||
        h['group_count'] != groups.length ||
        h['classification_version'] != 1) {
      throw ArgumentError('Incomplete financial entry');
    }
    final lineTable = _db._table('fin_journal_line');
    final hasExtended = lineTable.columnsByName.containsKey('is_red_storno');
    const maxMag = 999999999999999;
    var balDebit = BigInt.zero;
    var balCredit = BigInt.zero;
    var offDebit = BigInt.zero;
    var offCredit = BigInt.zero;
    final normalizedLines = <Map<String, Object?>>[];
    for (final (i, rawRow) in lines.indexed) {
      final copy = Map<String, Object?>.of(rawRow);
      if (hasExtended) {
        copy
          ..putIfAbsent('book_code', () => h['book_code'] ?? 'RSBU')
          ..putIfAbsent('nu_amount_minor', () => 0)
          ..putIfAbsent('qty_micro', () => 0)
          ..putIfAbsent('is_red_storno', () => false)
          ..putIfAbsent('is_sensitive_entry', () => false);
      }
      final row = _validate('fin_journal_line', copy);
      final expectedLineNo = hasExtended ? i + 1 : i;
      if (row['entry_id'] != h['id'] || row['line_no'] != expectedLineNo) {
        throw ArgumentError('Invalid financial leg');
      }
      final amt = row['amount_minor'];
      final baseVal = row['base_amount_minor'];
      if (amt is! int || baseVal is! int) {
        throw ArgumentError('Invalid financial leg');
      }
      if (hasExtended) {
        final isRed = row['is_red_storno'] == true;
        final nuVal = row['nu_amount_minor']! as int;
        final qtyVal = row['qty_micro']! as int;
        if (amt.abs() > maxMag ||
            baseVal.abs() > maxMag ||
            nuVal.abs() > maxMag ||
            qtyVal.abs() > maxMag) {
          throw ArgumentError('Financial leg exceeds magnitude bound');
        }
        if (isRed) {
          if (amt > 0 ||
              baseVal > 0 ||
              nuVal > 0 ||
              qtyVal > 0 ||
              (amt == 0 && baseVal == 0 && nuVal == 0 && qtyVal == 0)) {
            throw ArgumentError('Invalid red storno leg polarity');
          }
        } else {
          if (amt < 0 ||
              baseVal < 0 ||
              nuVal < 0 ||
              qtyVal < 0 ||
              (amt == 0 && baseVal == 0 && nuVal == 0 && qtyVal == 0)) {
            throw ArgumentError('Invalid financial leg polarity');
          }
        }
      } else {
        if (amt <= 0 || baseVal <= 0) {
          throw ArgumentError('Invalid financial leg');
        }
      }
      checkedToInt(BigInt.from(amt));
      final base = BigInt.from(baseVal);
      var accountClass = 'balance';
      if (hasExtended &&
          row['account_version_id'] is String &&
          _db._catalog.containsKey('fin_account_version')) {
        final av = await accountVersionById(
          row['account_version_id']! as String,
        );
        if (av != null && av['account_class'] is String) {
          accountClass = av['account_class']! as String;
        }
      }
      if (row['side'] == 'debit') {
        if (accountClass == 'off_balance') {
          offDebit += base;
        } else {
          balDebit += base;
        }
      } else if (row['side'] == 'credit') {
        if (accountClass == 'off_balance') {
          offCredit += base;
        } else {
          balCredit += base;
        }
      } else {
        throw ArgumentError('Invalid side');
      }
      normalizedLines.add(row);
    }
    if (balDebit != balCredit) {
      throw ArgumentError('ERR_I1A_BALANCE_MISMATCH: Unbalanced balance legs');
    }
    if (offDebit != offCredit) {
      throw ArgumentError(
        'ERR_I1B_OFFBALANCE_MISMATCH: Unbalanced off-balance legs',
      );
    }
    checkedToInt(balDebit);
    checkedToInt(balCredit);
    checkedToInt(offDebit);
    checkedToInt(offCredit);
    final previous = await head(orgId);
    if (h['sequence'] != previous + 1) {
      throw StateError('Non-contiguous entry range');
    }
    for (final (i, row) in groups.indexed) {
      _validate('fin_posting_group', row);
      checkedToInt(BigInt.from(previous) + BigInt.from(i + 1));
      if (row['entry_id'] != h['id'] || row['sequence'] != previous + i + 1) {
        throw ArgumentError('Invalid posting range');
      }
      final payload = jsonDecode(row['payload']! as String) as Map;
      if (payload['orgId'] != orgId.value.toString() ||
          payload['effectiveDate'] != row['effective_date']) {
        throw ArgumentError('Posting identity mismatch');
      }
    }
    await _insert('fin_journal_entry', h);
    for (final row in normalizedLines) {
      await _insert('fin_journal_line', row);
    }
    for (final row in groups) {
      await _insert('fin_posting_group', row);
    }
    if (corrPairs.isNotEmpty &&
        _db._catalog.containsKey('fin_journal_corr_pair')) {
      for (final pair in corrPairs) {
        await _insert('fin_journal_corr_pair', pair);
      }
    }
    if (_db._catalog.containsKey('fin_entry_seal')) {
      await _insert('fin_entry_seal', {
        'id': h['id'],
        'created_at': h['created_at'],
        'entry_id': h['id'],
        'book_code': h['book_code'] ?? 'RSBU',
        'sealed_at': h['posted_at'],
      });
    }
  });

  /// Creates only a new account lineage; version changes use supersede().
  Future<void> createAccount(Map<String, Object?> row) =>
      transaction(() => _insert('fin_account', row));

  /// Appends a period event and updates the disposable organization soft lock.
  Future<void> appendPeriod(Map<String, Object?> row, String? softLock) =>
      transaction(() async {
        await _insert('fin_period_close', row);
        final t = _db._table('core_organization');
        await (_db.update(t)..where(
              (t) => t.columnsByName['id']!.equals(orgId.value.toString()),
            ))
            .write(
              _db._dialectAdapter._row(t, {
                'period_locked_until': softLock == null
                    ? null
                    : DateTime.parse(
                        '${softLock}T00:00:00Z',
                      ).millisecondsSinceEpoch,
              }),
            );
      });

  /// CAS the complete draft to posted after checking its header/line stamp.
  Future<void> postDocument({
    required String id,
    required String expectedStamp,
    required int at,
    required String actor,
    required int taxMinor,
    String? calculationId,
  }) => transaction(() async {
    await lockDocument(id);
    final row = await document(id);
    if (row == null ||
        row['status'] != 'draft' ||
        await documentStamp(id) != expectedStamp) {
      throw StateError('Stale document');
    }
    if (calculationId != null &&
        await _access.taxCalculations.read(calculationId) == null) {
      throw ArgumentError('Foreign calculation');
    }
    final t = _db._table('doc_document');
    final changed =
        await (_db.update(t)..where(
              (t) =>
                  _own(t) &
                  t.columnsByName['id']!.equals(id) &
                  t.columnsByName['status']!.equals('draft'),
            ))
            .write(
              _db._dialectAdapter._row(t, {
                'status': 'posted',
                'posted_at': at,
                'posted_by': actor,
                'total_tax_minor': taxMinor,
                'tax_calculation_id': calculationId,
              }),
            );
    if (changed != 1) throw StateError('Stale document');
  });

  /// Durable audit within the financial write transaction.
  Future<void> appendAudit(Map<String, Object?> row) =>
      _access.transaction(() => _insert('sys_audit_record', row));
  @override
  Future<int> head(OrgId org) => _access.transaction(() async {
    _scope(org);
    final q = _db.select(_db._table('fin_journal_entry'))
      ..where(_own)
      ..orderBy([
        (t) => OrderingTerm(
          expression: t.columnsByName['sequence']!,
          mode: OrderingMode.desc,
        ),
      ])
      ..limit(1);
    final latest = (await q.get()).singleOrNull;
    if (latest == null) return 0;
    await _checkGroups(latest);
    return checkedToInt(
      BigInt.from(latest['sequence']! as int) +
          BigInt.from(latest['group_count']! as int) -
          BigInt.one,
    );
  });

  Future<void> _checkGroups(Map<String, Object?> header) async {
    if (header['classification_version'] != 1) {
      throw StateError('Unknown classification version');
    }
    final groups = await _rows(
      'fin_posting_group',
      field: 'entry_id',
      value: header['id'],
      order: 'sequence',
    );
    if (groups.isEmpty || groups.length != header['group_count']) {
      throw StateError('Incomplete classified entries');
    }
    for (final (i, g) in groups.indexed) {
      if (g['sequence'] != (header['sequence']! as int) + i) {
        throw StateError('Classified range gap');
      }
    }
  }

  @override
  Future<List<ProjectionEvent>> read(
    OrgId org, {
    required int after,
    required int through,
  }) => _access.transaction(() async {
    _scope(org);
    if (after < 0 || through < after) {
      throw ArgumentError('Invalid journal range');
    }
    final q = _db.select(_db._table('fin_posting_group'))
      ..where(
        (t) =>
            _own(t) &
            (t.columnsByName['sequence']! as GeneratedColumn<int>)
                .isBiggerThanValue(after) &
            (t.columnsByName['sequence']! as GeneratedColumn<int>)
                .isSmallerOrEqualValue(through),
      )
      ..orderBy([
        (t) => OrderingTerm(expression: t.columnsByName['sequence']!),
      ]);
    final tail = await q.get();
    if (tail.length != through - after) {
      throw StateError('Incomplete journal prefix');
    }
    final events = <ProjectionEvent>[];
    final checkedEntries = <String>{};
    for (final (i, row) in tail.indexed) {
      if (row['sequence'] != after + i + 1) throw StateError('Journal gap');
      final h = (await _rows(
        'fin_journal_entry',
        field: 'id',
        value: row['entry_id'],
      )).single;
      if (checkedEntries.add(h['id']! as String)) await _checkGroups(h);
      final payload = (jsonDecode(row['payload']! as String) as Map)
          .cast<String, Object?>();
      if (payload['orgId'] != orgId.value.toString() ||
          payload['effectiveDate'] != row['effective_date']) {
        throw StateError('Classified identity mismatch');
      }
      events.add(ProjectionEvent(row['sequence']! as int, payload));
    }
    return events;
  });

  /// Complete own entries for balance rebuild, in committed range order.
  Future<List<StoredFinanceEntry>> journal() async {
    final headers = await _rows('fin_journal_entry', order: 'sequence');
    return [for (final h in headers) (await entry(h['id']! as String))!];
  }

  /// Replaces only the own-org disposable balance materialization.
  Future<void> replaceBalances(List<Map<String, Object?>> rows) =>
      transaction(() async {
        final t = _db._table('fin_balance_projection');
        final frozen = [
          for (final r in rows) _validate('fin_balance_projection', r),
        ];
        await (_db.delete(t)..where(_own)).go();
        for (final r in frozen) {
          await _insert('fin_balance_projection', r);
        }
      });

  /// Trusted own-org projection read; end-user analytics use SemanticQuery.
  Future<List<Map<String, Object?>>> balances() =>
      _rows('fin_balance_projection');
}
