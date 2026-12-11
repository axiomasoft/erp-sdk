import 'dart:convert';
import 'dart:math';
import 'package:clock/clock.dart';
import 'package:drift/drift.dart';
import 'package:ulid/ulid.dart';
import 'database.dart';
import 'fnv1a.dart';
import 'row.dart';

abstract interface class TemporalRepository<T extends TemporalRow> {
  Future<T> supersede(T newVersion, {List<String> supersedes = const []});
  Future<List<T>> asOf(DateTime validAt, {DateTime? knowledgeAt});
}

/// Writes and the internal asOfKey helper bind one (rule_key, jurisdiction_id).
/// The canonical asOf API returns the whole table's temporal slice.
///
/// Retro corrections append a fresh version and retire the named versions.
/// Closing an interval appends a bounded replacement of the old rule, then a
/// separate supersede call appends its successor at the adjacent boundary.
/// Historical valid_to is preserved, so past knowledge can be replayed.
class DriftTemporalRepository implements TemporalRepository<TemporalRow> {
  DriftTemporalRepository(
    this._db,
    this.ruleKey,
    this.jurisdictionId, {
    String Function()? newId,
    this.closeHistoricalInterval = false,
  }) : _newId = newId ?? (() => Ulid().toString());

  final TemporalDatabase _db;
  final String ruleKey, jurisdictionId;
  final String Function() _newId;

  /// Experimental carve-out solely to demonstrate why UPDATE valid_to breaks
  /// replay. Never recommended for D7. The interface remains unchanged.
  final bool closeHistoricalInterval;

  @override
  Future<TemporalRow> supersede(
    TemporalRow newVersion, {
    List<String> supersedes = const [],
  }) async {
    if (newVersion.ruleKey != ruleKey ||
        newVersion.jurisdictionId != jurisdictionId) {
      throw ArgumentError('Version is outside repository scope');
    }
    return _db.transaction(() async {
      if (_db.isPostgres) {
        await _db.query(
          'SELECT pg_advisory_xact_lock('
          '${_db.param(1)}::int4, ${_db.param(2)}::int4)',
          [Variable(fnv1a32(ruleKey)), Variable(fnv1a32(jurisdictionId))],
        );
        // Insert-before-retire preserves the immediate self-FK. Only the
        // exclusion check is deferred; COMMIT must see a non-overlapping set.
        await _db.customStatement('SET CONSTRAINTS sp_no_overlap DEFERRED');
      }
      final active = await _active();
      final targets = supersedes.toSet();
      if (targets.length != supersedes.length ||
          !targets.every((id) => active.any((row) => row.id == id))) {
        throw const SupersedeTargetNotActive();
      }
      _validateDate(newVersion.validFrom);
      if (newVersion.validTo case final end?) {
        _validateDate(end);
        if (newVersion.validFrom.compareTo(end) >= 0) {
          throw const InvalidInterval();
        }
      }
      for (final row in active.where((r) => !targets.contains(r.id))) {
        if ((row.validTo == null ||
                newVersion.validFrom.compareTo(row.validTo!) < 0) &&
            (newVersion.validTo == null ||
                row.validFrom.compareTo(newVersion.validTo!) < 0)) {
          throw const OverlapViolation();
        }
      }
      final recorded = active.fold(
        clock.now().toUtc().microsecondsSinceEpoch,
        (int value, row) => max(value, row.recordedAt + 1),
      );
      final row = TemporalRow(
        id: _newId(),
        ruleKey: ruleKey,
        jurisdictionId: jurisdictionId,
        validFrom: newVersion.validFrom,
        validTo: newVersion.validTo,
        recordedAt: recorded,
        payload: canonicalJson(jsonDecode(newVersion.payload)),
        ext: canonicalJson(jsonDecode(newVersion.ext)),
      );
      await _db.customStatement(
        'INSERT INTO sp_temporal_rule '
        '(id,rule_key,jurisdiction_id,valid_from,valid_to,recorded_at,payload,ext) '
        'VALUES (${List.generate(8, (i) => _db.param(i + 1)).join(',')})',
        [
          row.id,
          ruleKey,
          jurisdictionId,
          row.validFrom,
          row.validTo,
          row.recordedAt,
          row.payload,
          row.ext,
        ],
      );
      for (final id in targets) {
        final changed = await _db.customUpdate(
          'UPDATE sp_temporal_rule SET '
          'superseded_by_id = ${_db.param(1)}, superseded_at = ${_db.param(2)}'
          '${closeHistoricalInterval ? ', valid_to = ${_db.param(4)}' : ''} '
          'WHERE id = ${_db.param(3)} AND superseded_by_id IS NULL',
          variables: [
            Variable(row.id),
            Variable(recorded),
            Variable(id),
            if (closeHistoricalInterval) Variable<String>(row.validTo),
          ],
        );
        if (changed != 1) throw const SupersedeTargetNotActive();
      }
      return row;
    });
  }

  Future<List<TemporalRow>> _active() async => (await _db.query(
    'SELECT * FROM sp_temporal_rule '
    'WHERE rule_key = ${_db.param(1)} AND jurisdiction_id = ${_db.param(2)} '
    'AND superseded_by_id IS NULL',
    [Variable(ruleKey), Variable(jurisdictionId)],
  )).map(TemporalRow.fromMap).toList();

  @override
  Future<List<TemporalRow>> asOf(DateTime validAt, {DateTime? knowledgeAt}) =>
      _asOf(validAt, knowledgeAt: knowledgeAt, scoped: false);

  /// Internal per-key query for the resolver/EXPLAIN experiment.
  Future<List<TemporalRow>> asOfKey(
    DateTime validAt, {
    DateTime? knowledgeAt,
  }) => _asOf(validAt, knowledgeAt: knowledgeAt, scoped: true);

  Future<List<TemporalRow>> _asOf(
    DateTime validAt, {
    DateTime? knowledgeAt,
    required bool scoped,
  }) async {
    final day = validAt.toIso8601String().substring(0, 10);
    final params = <Variable>[
      Variable(day),
      if (knowledgeAt != null)
        Variable(knowledgeAt.toUtc().microsecondsSinceEpoch),
    ];
    final scope = scoped
        ? 'AND rule_key = ${_db.param(params.length + 1)} '
              'AND jurisdiction_id = ${_db.param(params.length + 2)} '
        : '';
    if (scoped) params.addAll([Variable(ruleKey), Variable(jurisdictionId)]);
    final rows = await _db.query(
      'SELECT * FROM sp_temporal_rule '
      'WHERE valid_from <= ${_db.param(1)} '
      'AND (valid_to IS NULL OR ${_db.param(1)} < valid_to) '
      'AND ${knowledgeAt == null ? 'superseded_by_id IS NULL' : '(recorded_at <= ${_db.param(2)} AND '
                '(superseded_at IS NULL OR superseded_at > ${_db.param(2)}))'} '
      '$scope'
      'ORDER BY recorded_at, valid_from',
      params,
    );
    return rows.map(TemporalRow.fromMap).toList();
  }
}

void _validateDate(String value) {
  final parsed = DateTime.tryParse(value);
  if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value) ||
      parsed == null ||
      parsed.toIso8601String().substring(0, 10) != value ||
      parsed.year < 1) {
    throw const InvalidInterval();
  }
}
