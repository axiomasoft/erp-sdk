part of '../db/axioma_database.dart';

/// Internal implementation; construction is owned by AxiomaDatabase.
final class DriftTemporalRepository<T extends TemporalRow>
    implements TemporalRepository<T> {
  /// Internal connection adapter, also used for independent-connection tests.
  DriftTemporalRepository(
    this._db,
    this._codec,
    this._clock,
    this._ids,
    this._orgId, {
    this.scopeFilter,
  }) : _table = _db._table(_codec.tableName) {
    if (_table.definition.temporalKey.isEmpty ||
        _table.definition.tenant != (_orgId != null)) {
      throw ArgumentError('Temporal table and organization scope must agree');
    }
  }

  final StorageDatabase _db;
  final _SchemaTable _table;
  final TemporalCodec<T> _codec;
  final Clock _clock;
  final UlidGenerator _ids;
  final OrgId? _orgId;

  /// Internal SQL visibility for mixed global/tenant registry declarations.
  final Expression<bool> Function(Map<String, GeneratedColumn<Object>>)?
  scopeFilter;
  late final _TemporalDialect _hooks = _TemporalDialect(_db);
  List<String> get _keys => _table.definition.temporalKey;
  GeneratedColumn<String> _text(String name) =>
      _table.columnsByName[name]! as GeneratedColumn<String>;
  GeneratedColumn<int> _int(String name) =>
      _table.columnsByName[name]! as GeneratedColumn<int>;
  Expression<bool> get _scope =>
      (_orgId == null
          ? const Constant(true)
          : _text('org_id').equals(_orgId.value.toString())) &
      (scopeFilter?.call(_table.columnsByName) ?? const Constant(true));

  @override
  Future<T> supersede(
    T newVersion, {
    List<String> supersedes = const [],
  }) async {
    // Freeze caller-owned collections before the first await/lock.
    final targets = supersedes.toSet();
    final values = Map<String, Object?>.of(_codec.encode(newVersion));
    final from = newVersion.validFrom;
    final to = newVersion.validTo;
    _validateDate(from);
    if (to != null) _validateDate(to);
    if (targets.length != supersedes.length ||
        newVersion.supersededById != null ||
        newVersion.supersededAt != null) {
      throw ArgumentError('Duplicate targets or retired input version');
    }
    const metadata = {
      'id',
      'valid_from',
      'valid_to',
      'recorded_at',
      'superseded_by_id',
      'superseded_at',
    };
    if (values.keys.any(metadata.contains) ||
        !_table.columnsByName.keys.toSet().containsAll(values.keys)) {
      throw ArgumentError('Codec must encode only declared domain columns');
    }
    final keyParts = <String>[];
    for (final key in _keys) {
      final value = values[key];
      final type = _table.definition.columns
          .firstWhere((c) => c.name == key)
          .type;
      if ((type == StorageType.text && (value is! String || value.isEmpty)) ||
          (type == StorageType.int64 && value is! int)) {
        throw ArgumentError('Invalid temporal key component: $key');
      }
      keyParts.add(value.toString());
    }
    if (_orgId != null && values['org_id'] != _orgId.value.toString()) {
      throw ArgumentError('Version is outside the repository organization');
    }
    try {
      return await _db.transaction(() async {
        await _hooks.acquireKeyLock(_table.actualTableName, keyParts);
        if (_orgId != null) await _db._dialectAdapter.bindOrg(_orgId);
        var keyPredicate = _scope;
        for (final key in _keys) {
          keyPredicate =
              keyPredicate & _table.columnsByName[key]!.equals(values[key]!);
        }
        final active =
            await (_db.select(_table)..where(
                  (_) => keyPredicate & _text('superseded_by_id').isNull(),
                ))
                .get();
        final activeIds = active.map((row) => row['id']).toSet();
        for (final id in targets) {
          if (!activeIds.contains(id)) {
            throw SupersedeTargetNotActive('$id is not active for this key');
          }
        }
        if (to != null && from.compareTo(to) >= 0) {
          throw InvalidInterval('[$from, $to)');
        }
        for (final row in active.where((row) => !targets.contains(row['id']))) {
          final oldTo = row['valid_to'] as String?;
          if ((oldTo == null || from.compareTo(oldTo) < 0) &&
              (to == null ||
                  (row['valid_from']! as String).compareTo(to) < 0)) {
            throw OverlapViolation(
              'Interval overlaps active version ${row['id']}',
            );
          }
        }
        var recordedAt = _clock.nowUtc().toUtc().microsecondsSinceEpoch;
        for (final row in active) {
          final prior = row['recorded_at']! as int;
          if (prior == 0x7fffffffffffffff) {
            throw StateError('Temporal recording instant exhausted');
          }
          if (prior >= recordedAt) recordedAt = prior + 1;
        }
        final id = _ids.next().toString();
        final stored = <String, Object?>{
          ...values,
          'id': id,
          'valid_from': from,
          'valid_to': to,
          'recorded_at': recordedAt,
          'superseded_by_id': null,
          'superseded_at': null,
        };
        await _db._dialectAdapter.insert(_table, stored);
        for (final target in targets) {
          final affected =
              await (_db.update(_table)..where(
                    (_) =>
                        keyPredicate &
                        _text('id').equals(target) &
                        _text('superseded_by_id').isNull(),
                  ))
                  .write(
                    _db._dialectAdapter._row(_table, {
                      'superseded_by_id': id,
                      'superseded_at': recordedAt,
                    }),
                  );
          if (affected != 1) {
            throw ConcurrentSupersede('$target changed under lock');
          }
        }
        // Evaluate deferred EXCLUDE while still inside this call/savepoint.
        await _hooks.checkGuard(_table.actualTableName);
        final persisted = await (_db.select(
          _table,
        )..where((_) => _scope & _text('id').equals(id))).getSingle();
        return _codec.decode(persisted);
      }, requireNew: true);
    } catch (error, stack) {
      final mapped = _hooks.mapGuardError(error, _table.actualTableName);
      if (mapped != null) Error.throwWithStackTrace(mapped, stack);
      rethrow;
    }
  }

  @override
  Future<List<T>> asOf(DateTime validAt, {DateTime? knowledgeAt}) =>
      _asOf(validAt, knowledgeAt: knowledgeAt);

  /// Resolver-local helper, absent from the exported interface.
  Future<List<T>> asOfKey(
    List<Object> keyParts,
    DateTime validAt, {
    DateTime? knowledgeAt,
  }) {
    if (keyParts.length != _keys.length) throw ArgumentError('Wrong key arity');
    return _asOf(validAt, knowledgeAt: knowledgeAt, keyParts: keyParts);
  }

  Future<List<T>> _asOf(
    DateTime validAt, {
    DateTime? knowledgeAt,
    List<Object>? keyParts,
  }) async {
    final day = validAt.toIso8601String().substring(0, 10);
    _validateDate(day);
    Future<List<T>> read() async {
      var predicate =
          _scope &
          _text('valid_from').isSmallerOrEqualValue(day) &
          (_text('valid_to').isNull() |
              _text('valid_to').isBiggerThanValue(day));
      if (knowledgeAt == null) {
        predicate = predicate & _text('superseded_by_id').isNull();
      } else {
        final instant = knowledgeAt.toUtc().microsecondsSinceEpoch;
        predicate =
            predicate &
            _int('recorded_at').isSmallerOrEqualValue(instant) &
            (_int('superseded_at').isNull() |
                _int('superseded_at').isBiggerThanValue(instant));
      }
      if (keyParts != null) {
        for (var i = 0; i < _keys.length; i++) {
          predicate =
              predicate & _table.columnsByName[_keys[i]]!.equals(keyParts[i]);
        }
      }
      final rows =
          await (_db.select(_table)
                ..where((_) => predicate)
                ..orderBy([
                  for (final c in [..._keys, 'valid_from', 'id'])
                    (_) => OrderingTerm(expression: _table.columnsByName[c]!),
                ]))
              .get();
      return rows.map(_codec.decode).toList(growable: false);
    }

    if (_orgId == null) return read();
    return _db.transaction(() async {
      await _db._dialectAdapter.bindOrg(_orgId);
      return read();
    });
  }
}

void _validateDate(String value) {
  final parsed = DateTime.tryParse(value);
  if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value) ||
      parsed == null ||
      parsed.year < 1 ||
      parsed.toIso8601String().substring(0, 10) != value ||
      (parsed.year == 9999 && parsed.month == 12 && parsed.day == 31)) {
    throw ArgumentError.value(
      value,
      'date',
      'Expected a finite ISO calendar date',
    );
  }
}
