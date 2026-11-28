import 'dart:convert';

String canonicalJson(Object? value) => jsonEncode(_canonical(value));

Object? _canonical(Object? value) {
  if (value is Map<String, dynamic>) {
    final keys = value.keys.toList()..sort();
    return {for (final key in keys) key: _canonical(value[key])};
  }
  if (value is List) return value.map(_canonical).toList();
  return value;
}

/// Calendar dates stay ISO dates; instants are UTC epoch microseconds.
class TemporalRow {
  const TemporalRow({
    this.id = '',
    required this.ruleKey,
    required this.jurisdictionId,
    required this.validFrom,
    this.validTo,
    this.recordedAt = 0,
    this.supersededById,
    this.supersededAt,
    this.payload = '{}',
    this.ext = '{}',
  });

  final String id, ruleKey, jurisdictionId, validFrom;
  final String? validTo, supersededById;
  final int recordedAt;
  final int? supersededAt;
  final String payload, ext;

  factory TemporalRow.fromMap(Map<String, dynamic> row) => TemporalRow(
    id: row['id'] as String,
    ruleKey: row['rule_key'] as String,
    jurisdictionId: row['jurisdiction_id'] as String,
    validFrom: row['valid_from'] as String,
    validTo: row['valid_to'] as String?,
    recordedAt: row['recorded_at'] as int,
    supersededById: row['superseded_by_id'] as String?,
    supersededAt: row['superseded_at'] as int?,
    payload: row['payload'] as String,
    ext: row['ext'] as String,
  );

  Map<String, Object?> toMap() => {
    'id': id,
    'rule_key': ruleKey,
    'jurisdiction_id': jurisdictionId,
    'valid_from': validFrom,
    'valid_to': validTo,
    'recorded_at': recordedAt,
    'superseded_by_id': supersededById,
    'superseded_at': supersededAt,
    'payload': payload,
    'ext': ext,
  };
}

sealed class TemporalException implements Exception {
  const TemporalException();
}

class SupersedeTargetNotActive extends TemporalException {
  const SupersedeTargetNotActive();
}

class InvalidInterval extends TemporalException {
  const InvalidInterval();
}

class OverlapViolation extends TemporalException {
  const OverlapViolation();
}
