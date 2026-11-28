part of '../db/axioma_database.dart';

/// Internal dynamic TableInfo adapter for domain-owned typed declarations.
final class _SchemaTable extends Table
    with TableInfo<_SchemaTable, Map<String, Object?>> {
  _SchemaTable(this.attachedDatabase, this.definition, [this._alias]);
  @override
  final StorageDatabase attachedDatabase;
  final SchemaTable definition;
  final String? _alias;
  @override
  String get actualTableName => definition.name;
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  late final List<GeneratedColumn<Object>> $columns = [
    for (final c in definition.columns)
      switch (c.type) {
        StorageType.text => GeneratedColumn<String>(
          c.name,
          aliasedName,
          c.nullable,
          type: DriftSqlType.string,
          requiredDuringInsert: !c.nullable && c.defaultValue == null,
          defaultValue: c.defaultValue == null
              ? null
              : Constant<String>(c.defaultValue! as String),
        ),
        StorageType.int64 => GeneratedColumn<int>(
          c.name,
          aliasedName,
          c.nullable,
          type: DriftSqlType.int,
          requiredDuringInsert: !c.nullable && c.defaultValue == null,
          defaultValue: c.defaultValue == null
              ? null
              : Constant<int>(c.defaultValue! as int),
        ),
        StorageType.boolean => GeneratedColumn<bool>(
          c.name,
          aliasedName,
          c.nullable,
          type: DriftSqlType.bool,
          requiredDuringInsert: !c.nullable && c.defaultValue == null,
          defaultValue: c.defaultValue == null
              ? null
              : Constant<bool>(c.defaultValue! as bool),
        ),
        StorageType.blob => GeneratedColumn<Uint8List>(
          c.name,
          aliasedName,
          c.nullable,
          type: DriftSqlType.blob,
          requiredDuringInsert: !c.nullable,
        ),
      },
    ..._ExtDialect(attachedDatabase).columns(this),
  ];
  @override
  Set<GeneratedColumn<Object>> get $primaryKey => {
    for (final key in definition.primaryKey) columnsByName[key]!,
  };
  @override
  List<String> get customConstraints =>
      attachedDatabase._dialectAdapter.constraints(definition);
  @override
  bool get dontWriteConstraints => false;
  @override
  Map<String, Object?> map(Map<String, Object?> data, {String? tablePrefix}) =>
      {
        for (final c in $columns)
          c.$name: attachedDatabase.typeMapping.read(
            c.type,
            data['${tablePrefix == null ? '' : '$tablePrefix.'}${c.$name}'],
          ),
      };
  @override
  _SchemaTable createAlias(String alias) =>
      _SchemaTable(attachedDatabase, definition, alias);
}
