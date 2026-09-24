// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'database.dart';

// ignore_for_file: type=lint
class $SpTemporalRulesTable extends SpTemporalRules
    with TableInfo<$SpTemporalRulesTable, SpTemporalRule> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $SpTemporalRulesTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _validFromMeta = const VerificationMeta(
    'validFrom',
  );
  @override
  late final GeneratedColumn<String> validFrom = GeneratedColumn<String>(
    'valid_from',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _validToMeta = const VerificationMeta(
    'validTo',
  );
  @override
  late final GeneratedColumn<String> validTo = GeneratedColumn<String>(
    'valid_to',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _recordedAtMeta = const VerificationMeta(
    'recordedAt',
  );
  @override
  late final GeneratedColumn<int> recordedAt = GeneratedColumn<int>(
    'recorded_at',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _supersededByIdMeta = const VerificationMeta(
    'supersededById',
  );
  @override
  late final GeneratedColumn<String> supersededById = GeneratedColumn<String>(
    'superseded_by_id',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _supersededAtMeta = const VerificationMeta(
    'supersededAt',
  );
  @override
  late final GeneratedColumn<int> supersededAt = GeneratedColumn<int>(
    'superseded_at',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _ruleKeyMeta = const VerificationMeta(
    'ruleKey',
  );
  @override
  late final GeneratedColumn<String> ruleKey = GeneratedColumn<String>(
    'rule_key',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _jurisdictionIdMeta = const VerificationMeta(
    'jurisdictionId',
  );
  @override
  late final GeneratedColumn<String> jurisdictionId = GeneratedColumn<String>(
    'jurisdiction_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _payloadMeta = const VerificationMeta(
    'payload',
  );
  @override
  late final GeneratedColumn<String> payload = GeneratedColumn<String>(
    'payload',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _extMeta = const VerificationMeta('ext');
  @override
  late final GeneratedColumn<String> ext = GeneratedColumn<String>(
    'ext',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant('{}'),
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    validFrom,
    validTo,
    recordedAt,
    supersededById,
    supersededAt,
    ruleKey,
    jurisdictionId,
    payload,
    ext,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'sp_temporal_rule';
  @override
  VerificationContext validateIntegrity(
    Insertable<SpTemporalRule> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('valid_from')) {
      context.handle(
        _validFromMeta,
        validFrom.isAcceptableOrUnknown(data['valid_from']!, _validFromMeta),
      );
    } else if (isInserting) {
      context.missing(_validFromMeta);
    }
    if (data.containsKey('valid_to')) {
      context.handle(
        _validToMeta,
        validTo.isAcceptableOrUnknown(data['valid_to']!, _validToMeta),
      );
    }
    if (data.containsKey('recorded_at')) {
      context.handle(
        _recordedAtMeta,
        recordedAt.isAcceptableOrUnknown(data['recorded_at']!, _recordedAtMeta),
      );
    } else if (isInserting) {
      context.missing(_recordedAtMeta);
    }
    if (data.containsKey('superseded_by_id')) {
      context.handle(
        _supersededByIdMeta,
        supersededById.isAcceptableOrUnknown(
          data['superseded_by_id']!,
          _supersededByIdMeta,
        ),
      );
    }
    if (data.containsKey('superseded_at')) {
      context.handle(
        _supersededAtMeta,
        supersededAt.isAcceptableOrUnknown(
          data['superseded_at']!,
          _supersededAtMeta,
        ),
      );
    }
    if (data.containsKey('rule_key')) {
      context.handle(
        _ruleKeyMeta,
        ruleKey.isAcceptableOrUnknown(data['rule_key']!, _ruleKeyMeta),
      );
    } else if (isInserting) {
      context.missing(_ruleKeyMeta);
    }
    if (data.containsKey('jurisdiction_id')) {
      context.handle(
        _jurisdictionIdMeta,
        jurisdictionId.isAcceptableOrUnknown(
          data['jurisdiction_id']!,
          _jurisdictionIdMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_jurisdictionIdMeta);
    }
    if (data.containsKey('payload')) {
      context.handle(
        _payloadMeta,
        payload.isAcceptableOrUnknown(data['payload']!, _payloadMeta),
      );
    } else if (isInserting) {
      context.missing(_payloadMeta);
    }
    if (data.containsKey('ext')) {
      context.handle(
        _extMeta,
        ext.isAcceptableOrUnknown(data['ext']!, _extMeta),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  SpTemporalRule map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return SpTemporalRule(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}id'],
      )!,
      validFrom: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}valid_from'],
      )!,
      validTo: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}valid_to'],
      ),
      recordedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}recorded_at'],
      )!,
      supersededById: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}superseded_by_id'],
      ),
      supersededAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}superseded_at'],
      ),
      ruleKey: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}rule_key'],
      )!,
      jurisdictionId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}jurisdiction_id'],
      )!,
      payload: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}payload'],
      )!,
      ext: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}ext'],
      )!,
    );
  }

  @override
  $SpTemporalRulesTable createAlias(String alias) {
    return $SpTemporalRulesTable(attachedDatabase, alias);
  }
}

class SpTemporalRule extends DataClass implements Insertable<SpTemporalRule> {
  final String id;
  final String validFrom;
  final String? validTo;
  final int recordedAt;
  final String? supersededById;
  final int? supersededAt;
  final String ruleKey;
  final String jurisdictionId;
  final String payload;
  final String ext;
  const SpTemporalRule({
    required this.id,
    required this.validFrom,
    this.validTo,
    required this.recordedAt,
    this.supersededById,
    this.supersededAt,
    required this.ruleKey,
    required this.jurisdictionId,
    required this.payload,
    required this.ext,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['valid_from'] = Variable<String>(validFrom);
    if (!nullToAbsent || validTo != null) {
      map['valid_to'] = Variable<String>(validTo);
    }
    map['recorded_at'] = Variable<int>(recordedAt);
    if (!nullToAbsent || supersededById != null) {
      map['superseded_by_id'] = Variable<String>(supersededById);
    }
    if (!nullToAbsent || supersededAt != null) {
      map['superseded_at'] = Variable<int>(supersededAt);
    }
    map['rule_key'] = Variable<String>(ruleKey);
    map['jurisdiction_id'] = Variable<String>(jurisdictionId);
    map['payload'] = Variable<String>(payload);
    map['ext'] = Variable<String>(ext);
    return map;
  }

  SpTemporalRulesCompanion toCompanion(bool nullToAbsent) {
    return SpTemporalRulesCompanion(
      id: Value(id),
      validFrom: Value(validFrom),
      validTo: validTo == null && nullToAbsent
          ? const Value.absent()
          : Value(validTo),
      recordedAt: Value(recordedAt),
      supersededById: supersededById == null && nullToAbsent
          ? const Value.absent()
          : Value(supersededById),
      supersededAt: supersededAt == null && nullToAbsent
          ? const Value.absent()
          : Value(supersededAt),
      ruleKey: Value(ruleKey),
      jurisdictionId: Value(jurisdictionId),
      payload: Value(payload),
      ext: Value(ext),
    );
  }

  factory SpTemporalRule.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return SpTemporalRule(
      id: serializer.fromJson<String>(json['id']),
      validFrom: serializer.fromJson<String>(json['validFrom']),
      validTo: serializer.fromJson<String?>(json['validTo']),
      recordedAt: serializer.fromJson<int>(json['recordedAt']),
      supersededById: serializer.fromJson<String?>(json['supersededById']),
      supersededAt: serializer.fromJson<int?>(json['supersededAt']),
      ruleKey: serializer.fromJson<String>(json['ruleKey']),
      jurisdictionId: serializer.fromJson<String>(json['jurisdictionId']),
      payload: serializer.fromJson<String>(json['payload']),
      ext: serializer.fromJson<String>(json['ext']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'validFrom': serializer.toJson<String>(validFrom),
      'validTo': serializer.toJson<String?>(validTo),
      'recordedAt': serializer.toJson<int>(recordedAt),
      'supersededById': serializer.toJson<String?>(supersededById),
      'supersededAt': serializer.toJson<int?>(supersededAt),
      'ruleKey': serializer.toJson<String>(ruleKey),
      'jurisdictionId': serializer.toJson<String>(jurisdictionId),
      'payload': serializer.toJson<String>(payload),
      'ext': serializer.toJson<String>(ext),
    };
  }

  SpTemporalRule copyWith({
    String? id,
    String? validFrom,
    Value<String?> validTo = const Value.absent(),
    int? recordedAt,
    Value<String?> supersededById = const Value.absent(),
    Value<int?> supersededAt = const Value.absent(),
    String? ruleKey,
    String? jurisdictionId,
    String? payload,
    String? ext,
  }) => SpTemporalRule(
    id: id ?? this.id,
    validFrom: validFrom ?? this.validFrom,
    validTo: validTo.present ? validTo.value : this.validTo,
    recordedAt: recordedAt ?? this.recordedAt,
    supersededById: supersededById.present
        ? supersededById.value
        : this.supersededById,
    supersededAt: supersededAt.present ? supersededAt.value : this.supersededAt,
    ruleKey: ruleKey ?? this.ruleKey,
    jurisdictionId: jurisdictionId ?? this.jurisdictionId,
    payload: payload ?? this.payload,
    ext: ext ?? this.ext,
  );
  SpTemporalRule copyWithCompanion(SpTemporalRulesCompanion data) {
    return SpTemporalRule(
      id: data.id.present ? data.id.value : this.id,
      validFrom: data.validFrom.present ? data.validFrom.value : this.validFrom,
      validTo: data.validTo.present ? data.validTo.value : this.validTo,
      recordedAt: data.recordedAt.present
          ? data.recordedAt.value
          : this.recordedAt,
      supersededById: data.supersededById.present
          ? data.supersededById.value
          : this.supersededById,
      supersededAt: data.supersededAt.present
          ? data.supersededAt.value
          : this.supersededAt,
      ruleKey: data.ruleKey.present ? data.ruleKey.value : this.ruleKey,
      jurisdictionId: data.jurisdictionId.present
          ? data.jurisdictionId.value
          : this.jurisdictionId,
      payload: data.payload.present ? data.payload.value : this.payload,
      ext: data.ext.present ? data.ext.value : this.ext,
    );
  }

  @override
  String toString() {
    return (StringBuffer('SpTemporalRule(')
          ..write('id: $id, ')
          ..write('validFrom: $validFrom, ')
          ..write('validTo: $validTo, ')
          ..write('recordedAt: $recordedAt, ')
          ..write('supersededById: $supersededById, ')
          ..write('supersededAt: $supersededAt, ')
          ..write('ruleKey: $ruleKey, ')
          ..write('jurisdictionId: $jurisdictionId, ')
          ..write('payload: $payload, ')
          ..write('ext: $ext')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    id,
    validFrom,
    validTo,
    recordedAt,
    supersededById,
    supersededAt,
    ruleKey,
    jurisdictionId,
    payload,
    ext,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is SpTemporalRule &&
          other.id == this.id &&
          other.validFrom == this.validFrom &&
          other.validTo == this.validTo &&
          other.recordedAt == this.recordedAt &&
          other.supersededById == this.supersededById &&
          other.supersededAt == this.supersededAt &&
          other.ruleKey == this.ruleKey &&
          other.jurisdictionId == this.jurisdictionId &&
          other.payload == this.payload &&
          other.ext == this.ext);
}

class SpTemporalRulesCompanion extends UpdateCompanion<SpTemporalRule> {
  final Value<String> id;
  final Value<String> validFrom;
  final Value<String?> validTo;
  final Value<int> recordedAt;
  final Value<String?> supersededById;
  final Value<int?> supersededAt;
  final Value<String> ruleKey;
  final Value<String> jurisdictionId;
  final Value<String> payload;
  final Value<String> ext;
  final Value<int> rowid;
  const SpTemporalRulesCompanion({
    this.id = const Value.absent(),
    this.validFrom = const Value.absent(),
    this.validTo = const Value.absent(),
    this.recordedAt = const Value.absent(),
    this.supersededById = const Value.absent(),
    this.supersededAt = const Value.absent(),
    this.ruleKey = const Value.absent(),
    this.jurisdictionId = const Value.absent(),
    this.payload = const Value.absent(),
    this.ext = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  SpTemporalRulesCompanion.insert({
    required String id,
    required String validFrom,
    this.validTo = const Value.absent(),
    required int recordedAt,
    this.supersededById = const Value.absent(),
    this.supersededAt = const Value.absent(),
    required String ruleKey,
    required String jurisdictionId,
    required String payload,
    this.ext = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       validFrom = Value(validFrom),
       recordedAt = Value(recordedAt),
       ruleKey = Value(ruleKey),
       jurisdictionId = Value(jurisdictionId),
       payload = Value(payload);
  static Insertable<SpTemporalRule> custom({
    Expression<String>? id,
    Expression<String>? validFrom,
    Expression<String>? validTo,
    Expression<int>? recordedAt,
    Expression<String>? supersededById,
    Expression<int>? supersededAt,
    Expression<String>? ruleKey,
    Expression<String>? jurisdictionId,
    Expression<String>? payload,
    Expression<String>? ext,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (validFrom != null) 'valid_from': validFrom,
      if (validTo != null) 'valid_to': validTo,
      if (recordedAt != null) 'recorded_at': recordedAt,
      if (supersededById != null) 'superseded_by_id': supersededById,
      if (supersededAt != null) 'superseded_at': supersededAt,
      if (ruleKey != null) 'rule_key': ruleKey,
      if (jurisdictionId != null) 'jurisdiction_id': jurisdictionId,
      if (payload != null) 'payload': payload,
      if (ext != null) 'ext': ext,
      if (rowid != null) 'rowid': rowid,
    });
  }

  SpTemporalRulesCompanion copyWith({
    Value<String>? id,
    Value<String>? validFrom,
    Value<String?>? validTo,
    Value<int>? recordedAt,
    Value<String?>? supersededById,
    Value<int?>? supersededAt,
    Value<String>? ruleKey,
    Value<String>? jurisdictionId,
    Value<String>? payload,
    Value<String>? ext,
    Value<int>? rowid,
  }) {
    return SpTemporalRulesCompanion(
      id: id ?? this.id,
      validFrom: validFrom ?? this.validFrom,
      validTo: validTo ?? this.validTo,
      recordedAt: recordedAt ?? this.recordedAt,
      supersededById: supersededById ?? this.supersededById,
      supersededAt: supersededAt ?? this.supersededAt,
      ruleKey: ruleKey ?? this.ruleKey,
      jurisdictionId: jurisdictionId ?? this.jurisdictionId,
      payload: payload ?? this.payload,
      ext: ext ?? this.ext,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (validFrom.present) {
      map['valid_from'] = Variable<String>(validFrom.value);
    }
    if (validTo.present) {
      map['valid_to'] = Variable<String>(validTo.value);
    }
    if (recordedAt.present) {
      map['recorded_at'] = Variable<int>(recordedAt.value);
    }
    if (supersededById.present) {
      map['superseded_by_id'] = Variable<String>(supersededById.value);
    }
    if (supersededAt.present) {
      map['superseded_at'] = Variable<int>(supersededAt.value);
    }
    if (ruleKey.present) {
      map['rule_key'] = Variable<String>(ruleKey.value);
    }
    if (jurisdictionId.present) {
      map['jurisdiction_id'] = Variable<String>(jurisdictionId.value);
    }
    if (payload.present) {
      map['payload'] = Variable<String>(payload.value);
    }
    if (ext.present) {
      map['ext'] = Variable<String>(ext.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('SpTemporalRulesCompanion(')
          ..write('id: $id, ')
          ..write('validFrom: $validFrom, ')
          ..write('validTo: $validTo, ')
          ..write('recordedAt: $recordedAt, ')
          ..write('supersededById: $supersededById, ')
          ..write('supersededAt: $supersededAt, ')
          ..write('ruleKey: $ruleKey, ')
          ..write('jurisdictionId: $jurisdictionId, ')
          ..write('payload: $payload, ')
          ..write('ext: $ext, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

abstract class _$TemporalDatabase extends GeneratedDatabase {
  _$TemporalDatabase(QueryExecutor e) : super(e);
  $TemporalDatabaseManager get managers => $TemporalDatabaseManager(this);
  late final $SpTemporalRulesTable spTemporalRules = $SpTemporalRulesTable(
    this,
  );
  @override
  Iterable<TableInfo<Table, Object?>> get allTables =>
      allSchemaEntities.whereType<TableInfo<Table, Object?>>();
  @override
  List<DatabaseSchemaEntity> get allSchemaEntities => [spTemporalRules];
}

typedef $$SpTemporalRulesTableCreateCompanionBuilder =
    SpTemporalRulesCompanion Function({
      required String id,
      required String validFrom,
      Value<String?> validTo,
      required int recordedAt,
      Value<String?> supersededById,
      Value<int?> supersededAt,
      required String ruleKey,
      required String jurisdictionId,
      required String payload,
      Value<String> ext,
      Value<int> rowid,
    });
typedef $$SpTemporalRulesTableUpdateCompanionBuilder =
    SpTemporalRulesCompanion Function({
      Value<String> id,
      Value<String> validFrom,
      Value<String?> validTo,
      Value<int> recordedAt,
      Value<String?> supersededById,
      Value<int?> supersededAt,
      Value<String> ruleKey,
      Value<String> jurisdictionId,
      Value<String> payload,
      Value<String> ext,
      Value<int> rowid,
    });

class $$SpTemporalRulesTableFilterComposer
    extends Composer<_$TemporalDatabase, $SpTemporalRulesTable> {
  $$SpTemporalRulesTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get validFrom => $composableBuilder(
    column: $table.validFrom,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get validTo => $composableBuilder(
    column: $table.validTo,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get recordedAt => $composableBuilder(
    column: $table.recordedAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get supersededById => $composableBuilder(
    column: $table.supersededById,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get supersededAt => $composableBuilder(
    column: $table.supersededAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get ruleKey => $composableBuilder(
    column: $table.ruleKey,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get jurisdictionId => $composableBuilder(
    column: $table.jurisdictionId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get payload => $composableBuilder(
    column: $table.payload,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get ext => $composableBuilder(
    column: $table.ext,
    builder: (column) => ColumnFilters(column),
  );
}

class $$SpTemporalRulesTableOrderingComposer
    extends Composer<_$TemporalDatabase, $SpTemporalRulesTable> {
  $$SpTemporalRulesTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get validFrom => $composableBuilder(
    column: $table.validFrom,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get validTo => $composableBuilder(
    column: $table.validTo,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get recordedAt => $composableBuilder(
    column: $table.recordedAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get supersededById => $composableBuilder(
    column: $table.supersededById,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get supersededAt => $composableBuilder(
    column: $table.supersededAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get ruleKey => $composableBuilder(
    column: $table.ruleKey,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get jurisdictionId => $composableBuilder(
    column: $table.jurisdictionId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get payload => $composableBuilder(
    column: $table.payload,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get ext => $composableBuilder(
    column: $table.ext,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$SpTemporalRulesTableAnnotationComposer
    extends Composer<_$TemporalDatabase, $SpTemporalRulesTable> {
  $$SpTemporalRulesTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get validFrom =>
      $composableBuilder(column: $table.validFrom, builder: (column) => column);

  GeneratedColumn<String> get validTo =>
      $composableBuilder(column: $table.validTo, builder: (column) => column);

  GeneratedColumn<int> get recordedAt => $composableBuilder(
    column: $table.recordedAt,
    builder: (column) => column,
  );

  GeneratedColumn<String> get supersededById => $composableBuilder(
    column: $table.supersededById,
    builder: (column) => column,
  );

  GeneratedColumn<int> get supersededAt => $composableBuilder(
    column: $table.supersededAt,
    builder: (column) => column,
  );

  GeneratedColumn<String> get ruleKey =>
      $composableBuilder(column: $table.ruleKey, builder: (column) => column);

  GeneratedColumn<String> get jurisdictionId => $composableBuilder(
    column: $table.jurisdictionId,
    builder: (column) => column,
  );

  GeneratedColumn<String> get payload =>
      $composableBuilder(column: $table.payload, builder: (column) => column);

  GeneratedColumn<String> get ext =>
      $composableBuilder(column: $table.ext, builder: (column) => column);
}

class $$SpTemporalRulesTableTableManager
    extends
        RootTableManager<
          _$TemporalDatabase,
          $SpTemporalRulesTable,
          SpTemporalRule,
          $$SpTemporalRulesTableFilterComposer,
          $$SpTemporalRulesTableOrderingComposer,
          $$SpTemporalRulesTableAnnotationComposer,
          $$SpTemporalRulesTableCreateCompanionBuilder,
          $$SpTemporalRulesTableUpdateCompanionBuilder,
          (
            SpTemporalRule,
            BaseReferences<
              _$TemporalDatabase,
              $SpTemporalRulesTable,
              SpTemporalRule
            >,
          ),
          SpTemporalRule,
          PrefetchHooks Function()
        > {
  $$SpTemporalRulesTableTableManager(
    _$TemporalDatabase db,
    $SpTemporalRulesTable table,
  ) : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$SpTemporalRulesTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$SpTemporalRulesTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$SpTemporalRulesTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> id = const Value.absent(),
                Value<String> validFrom = const Value.absent(),
                Value<String?> validTo = const Value.absent(),
                Value<int> recordedAt = const Value.absent(),
                Value<String?> supersededById = const Value.absent(),
                Value<int?> supersededAt = const Value.absent(),
                Value<String> ruleKey = const Value.absent(),
                Value<String> jurisdictionId = const Value.absent(),
                Value<String> payload = const Value.absent(),
                Value<String> ext = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => SpTemporalRulesCompanion(
                id: id,
                validFrom: validFrom,
                validTo: validTo,
                recordedAt: recordedAt,
                supersededById: supersededById,
                supersededAt: supersededAt,
                ruleKey: ruleKey,
                jurisdictionId: jurisdictionId,
                payload: payload,
                ext: ext,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String id,
                required String validFrom,
                Value<String?> validTo = const Value.absent(),
                required int recordedAt,
                Value<String?> supersededById = const Value.absent(),
                Value<int?> supersededAt = const Value.absent(),
                required String ruleKey,
                required String jurisdictionId,
                required String payload,
                Value<String> ext = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => SpTemporalRulesCompanion.insert(
                id: id,
                validFrom: validFrom,
                validTo: validTo,
                recordedAt: recordedAt,
                supersededById: supersededById,
                supersededAt: supersededAt,
                ruleKey: ruleKey,
                jurisdictionId: jurisdictionId,
                payload: payload,
                ext: ext,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map((e) => (e.readTable(table), BaseReferences(db, table, e)))
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$SpTemporalRulesTableProcessedTableManager =
    ProcessedTableManager<
      _$TemporalDatabase,
      $SpTemporalRulesTable,
      SpTemporalRule,
      $$SpTemporalRulesTableFilterComposer,
      $$SpTemporalRulesTableOrderingComposer,
      $$SpTemporalRulesTableAnnotationComposer,
      $$SpTemporalRulesTableCreateCompanionBuilder,
      $$SpTemporalRulesTableUpdateCompanionBuilder,
      (
        SpTemporalRule,
        BaseReferences<
          _$TemporalDatabase,
          $SpTemporalRulesTable,
          SpTemporalRule
        >,
      ),
      SpTemporalRule,
      PrefetchHooks Function()
    >;

class $TemporalDatabaseManager {
  final _$TemporalDatabase _db;
  $TemporalDatabaseManager(this._db);
  $$SpTemporalRulesTableTableManager get spTemporalRules =>
      $$SpTemporalRulesTableTableManager(_db, _db.spTemporalRules);
}
