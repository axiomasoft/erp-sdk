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
  Future<StoredFinanceEntry?> reversalOf(String id) =>
      _readEntry('reversal_of_id', id);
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
  }) => transaction(() async {
    final h = _validate('fin_journal_entry', header);
    if (lines.length < 2 ||
        groups.isEmpty ||
        h['group_count'] != groups.length ||
        h['classification_version'] != 1) {
      throw ArgumentError('Incomplete financial entry');
    }
    var debit = BigInt.zero;
    var credit = BigInt.zero;
    for (final (i, row) in lines.indexed) {
      _validate('fin_journal_line', row);
      if (row['entry_id'] != h['id'] ||
          row['line_no'] != i ||
          row['amount_minor'] is! int ||
          (row['amount_minor']! as int) <= 0 ||
          row['base_amount_minor'] is! int ||
          (row['base_amount_minor']! as int) <= 0) {
        throw ArgumentError('Invalid financial leg');
      }
      checkedToInt(BigInt.from(row['amount_minor']! as int));
      final base = BigInt.from(row['base_amount_minor']! as int);
      if (row['side'] == 'debit') {
        debit += base;
      } else if (row['side'] == 'credit') {
        credit += base;
      } else {
        throw ArgumentError('Invalid side');
      }
    }
    if (debit != credit) throw ArgumentError('Unbalanced financial entry');
    checkedToInt(debit);
    checkedToInt(credit);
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
    for (final row in lines) {
      await _insert('fin_journal_line', row);
    }
    for (final row in groups) {
      await _insert('fin_posting_group', row);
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
