part of '../db/axioma_database.dart';

/// Allowed portable setting payloads.
enum SettingType {
  /// UTF-8 string.
  text,

  /// Signed int64.
  integer,

  /// Logical boolean.
  boolean,

  /// String-keyed map of signed int64 values.
  integerMap,
}

/// Immutable declaration; a version mismatch requires an explicit migration.
final class SettingDefinition {
  /// Validates and freezes the default before the repository can open.
  SettingDefinition({
    required this.key,
    required this.type,
    required Object defaultValue,
    this.version = 1,
    this._validate,
  }) : _defaultJson = CanonicalJson.canonicalize(defaultValue) {
    if (key.isEmpty || version < 1) {
      throw ArgumentError('Invalid setting declaration');
    }
    check(defaultValue);
  }

  /// Stable key known to the owning module.
  final String key;

  /// JSON representation.
  final SettingType type;

  /// Declaration revision persisted alongside every value.
  final int version;
  final String _defaultJson;
  final bool Function(Object)? _validate;

  /// Returns a fresh copy; callers cannot modify the declaration's default.
  Object get defaultValue => jsonDecode(_defaultJson)! as Object;

  /// Checks portable JSON types and the owning module's constraints.
  void check(Object value) {
    bool int64(Object? v) =>
        v is int && v >= -0x8000000000000000 && v <= 0x7fffffffffffffff;
    final correct = switch (type) {
      SettingType.text => value is String,
      SettingType.integer => int64(value),
      SettingType.boolean => value is bool,
      SettingType.integerMap =>
        value is Map &&
            value.keys.every((k) => k is String) &&
            value.values.every(int64),
    };
    if (!correct || !(_validate?.call(value) ?? true)) {
      throw ArgumentError('Invalid setting value: $key');
    }
  }
}

/// Installation defaults and explicitly bounded organization overrides.
final class SettingsRepository {
  SettingsRepository._(
    this.database,
    Iterable<SettingDefinition> input,
    this.clock,
    this.ids,
    this.orgId,
  ) {
    for (final definition in input) {
      if (_definitions.containsKey(definition.key)) {
        throw ArgumentError('Duplicate setting key');
      }
      _definitions[definition.key] = definition;
    }
  }

  /// Composed storage owning this repository.
  final AxiomaDatabase database;

  /// UTC clock for persisted changes.
  final Clock clock;

  /// Source of persistent setting identities.
  final UlidGenerator ids;
  final Map<String, SettingDefinition> _definitions = {};

  /// Immutable scope; null permits installation settings only.
  final OrgId? orgId;
  SettingDefinition _definition(String key) =>
      _definitions[key] ?? (throw ArgumentError('Unknown setting key: $key'));
  Future<T> _transaction<T>(Future<T> Function() body) =>
      database.transaction(() async {
        if (orgId != null) await database._db._dialectAdapter.bindOrg(orgId!);
        return body();
      });
  Future<Map<String, Object?>?> _read(String tableName, String key) async {
    final db = database._db;
    final query = db.select(db._table(tableName))
      ..where(
        (t) =>
            t.columnsByName['key']!.equals(key) &
            (tableName == 'org_setting'
                ? t.columnsByName['org_id']!.equals(orgId!.value.toString())
                : const Constant(true)),
      );
    return query.getSingleOrNull();
  }

  /// Resolves org > system > declaration default, validating stored revisions.
  Future<Object> get(String key) {
    final definition = _definition(key);
    return _transaction(() async {
      final row =
          (orgId == null ? null : await _read('org_setting', key)) ??
          await _read('sys_setting', key);
      if (row == null) return definition.defaultValue;
      if (row['declaration_version'] != definition.version ||
          row['value_type'] != definition.type.name) {
        throw StateError('Setting declaration migration required: $key');
      }
      final value = jsonDecode(row['value']! as String) as Object;
      definition.check(value);
      return value;
    });
  }

  /// Writes at the repository's scope, rejecting unknown keys before I/O.
  Future<void> set(String key, Object value) {
    final definition = _definition(key)..check(value);
    final frozen = CanonicalJson.canonicalize(value);
    return _transaction(() async {
      final db = database._db;
      final table = db._table(orgId == null ? 'sys_setting' : 'org_setting');
      await db._dialectAdapter.lockPlugin(
        'setting:${orgId?.value ?? 'global'}:$key',
      );
      final prior = await _read(table.actualTableName, key);
      if (prior != null &&
          (prior['declaration_version'] != definition.version ||
              prior['value_type'] != definition.type.name)) {
        throw StateError('Setting declaration migration required: $key');
      }
      final now = clock.nowUtc().microsecondsSinceEpoch;
      final values = <String, Object?>{
        'id': prior?['id'] ?? ids.next().toString(),
        'created_at': prior?['created_at'] ?? now,
        if (orgId != null) 'org_id': orgId!.value.toString(),
        'key': key,
        'value': frozen,
        'value_type': definition.type.name,
        'declaration_version': definition.version,
        'updated_at': now,
      };
      if (prior == null) {
        await db._dialectAdapter.insert(table, values);
      } else {
        await (db.update(table)..where(
              (t) =>
                  t.columnsByName['id']!.equals(prior['id']!) &
                  (orgId == null
                      ? const Constant(true)
                      : t.columnsByName['org_id']!.equals(
                          orgId!.value.toString(),
                        )),
            ))
            .write(db._dialectAdapter._row(table, values));
      }
    });
  }

  /// Deletes only the scoped override, exposing system/default fallback again.
  Future<void> reset(String key) {
    _definition(key);
    return _transaction(() async {
      final db = database._db;
      final name = orgId == null ? 'sys_setting' : 'org_setting';
      await db._dialectAdapter.lockPlugin(
        'setting:${orgId?.value ?? 'global'}:$key',
      );
      await (db.delete(db._table(name))..where(
            (t) =>
                t.columnsByName['key']!.equals(key) &
                (orgId == null
                    ? const Constant(true)
                    : t.columnsByName['org_id']!.equals(
                        orgId!.value.toString(),
                      )),
          ))
          .go();
    });
  }
}
