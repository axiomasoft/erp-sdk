import 'dart:convert';
import 'package:drift/drift.dart';

/// PoC only: explicit dialect DDL and queries go through Drift on both engines.
/// No public ERP SDK API is introduced.
class I18nDatabase extends GeneratedDatabase {
  I18nDatabase(super.executor);

  bool get isPg => executor.dialect == SqlDialect.postgres;
  String get collation => isPg ? '"C"' : 'BINARY';
  String param(int n) => isPg ? '\$$n' : '?$n';
  @override
  int get schemaVersion => 1;
  @override
  Iterable<TableInfo<Table, Object?>> get allTables => const [];
  @override
  List<DatabaseSchemaEntity> get allSchemaEntities => const [];

  Future<void> initialize() async {
    await customStatement('''CREATE TABLE catalog (
      org_id TEXT NOT NULL, id TEXT NOT NULL,
      name_i18n ${isPg ? 'JSONB' : 'TEXT'} NOT NULL,
      default_language TEXT NOT NULL,
      PRIMARY KEY (org_id, id))''');
    // Stand-in for a bearing table: append migration must leave it untouched.
    await customStatement('''CREATE TABLE journal_sentinel (
      org_id TEXT NOT NULL, id TEXT NOT NULL, base_amount_minor BIGINT NOT NULL,
      PRIMARY KEY (org_id, id))''');
    await customStatement(
      "INSERT INTO journal_sentinel VALUES ('a', 'entry', 9007199254740993)",
    );
  }

  /// Validation at the content boundary, before either engine coerces JSON.
  static Map<String, String> validateMap(Object? value) {
    if (value is! Map<String, dynamic> || value.isEmpty) {
      throw const FormatException('Expected a nonempty locale map');
    }
    final result = <String, String>{};
    for (final entry in value.entries) {
      validateLocale(entry.key);
      final key = entry.key.toLowerCase();
      if (result.containsKey(key)) {
        throw const FormatException('Duplicate case-insensitive locale key');
      }
      if (entry.value is! String ||
          (entry.value as String).trim().isEmpty ||
          (entry.value as String).contains('\u0000')) {
        throw const FormatException('Translations must be nonempty text');
      }
      result[key] = entry.value as String;
    }
    return result;
  }

  /// Deliberately limited PoC language-tag grammar, not a full BCP 47 parser.
  static void validateLocale(String locale) {
    if (!RegExp(r'^[a-z]{2,3}(-[A-Za-z0-9]{2,8})*$').hasMatch(locale)) {
      throw const FormatException('Unsupported locale tag');
    }
  }

  Future<void> insert(
    String org,
    String id,
    Object? map, {
    String defaultLanguage = 'ru',
  }) async {
    final encoded = jsonEncode(validateMap(map));
    validateLocale(defaultLanguage);
    await customStatement(
      'INSERT INTO catalog (org_id,id,name_i18n,default_language) VALUES '
      '(${param(1)},${param(2)},'
      '${isPg ? 'CAST(${param(3)} AS JSONB)' : param(3)},${param(4)})',
      [org, id, encoded, defaultLanguage.toLowerCase()],
    );
  }

  /// Canon §4.2: UI language -> originating package's default -> ru.
  /// Format locale and jurisdiction are independent and never SQL inputs.
  /// The package manifest default is projected into each catalog row so the
  /// expression remains row-local and indexable for mixed-package catalogs.
  String expression(String language) {
    validateLocale(language);
    language = language.toLowerCase();
    return isPg
        ? "COALESCE(name_i18n ->> '$language', name_i18n ->> default_language, name_i18n ->> 'ru')"
        : "COALESCE(json_extract(name_i18n, '\$.\"$language\"'), "
              "json_extract(name_i18n, '\$.\"' || default_language || '\"'), "
              "json_extract(name_i18n, '\$.ru'))";
  }

  String column(String language) {
    validateLocale(language);
    return 'name_${language.replaceAll('-', '_').toLowerCase()}';
  }

  String index(String profile) => 'catalog_${column(profile)}_idx';

  Future<void> addLanguage(String language) async {
    final projection = expression(language);
    final name = column(language);
    await transaction(() async {
      if (!isPg) {
        await customStatement(
          'ALTER TABLE catalog ADD COLUMN $name TEXT '
          'COLLATE BINARY GENERATED ALWAYS AS ($projection) VIRTUAL',
        );
      }
      await customStatement(
        'CREATE INDEX ${index(language)} ON catalog '
        '(org_id, (${isPg ? projection : name}) COLLATE $collation, '
        'id COLLATE $collation)',
      );
    });
  }

  String query(String language, {bool indexed = false, bool search = false}) {
    final value = !isPg && indexed ? column(language) : expression(language);
    return 'SELECT id, $value AS label FROM catalog WHERE org_id = ${param(1)} '
        '${search ? 'AND $value COLLATE $collation = ${param(2)} ' : ''}'
        'ORDER BY $value COLLATE $collation NULLS LAST, '
        'id COLLATE $collation LIMIT ${param(search ? 3 : 2)}';
  }

  Future<List<Map<String, Object?>>> rows(
    String language, {
    bool indexed = false,
    String org = 'a',
    String? equals,
    int limit = 10000,
  }) async => (await customSelect(
    query(language, indexed: indexed, search: equals != null),
    variables: [
      Variable<String>(org),
      if (equals != null) Variable<String>(equals),
      Variable<int>(limit),
    ],
  ).get()).map((row) => row.data).toList();

  Future<List<Map<String, Object?>>> explain(
    String language, {
    bool indexed = false,
    String? equals,
  }) async => (await customSelect(
    '${isPg ? 'EXPLAIN (FORMAT JSON)' : 'EXPLAIN QUERY PLAN'} '
    '${query(language, indexed: indexed, search: equals != null)}',
    variables: [
      const Variable<String>('a'),
      if (equals != null) Variable<String>(equals),
      const Variable<int>(50),
    ],
  ).get()).map((row) => row.data).toList();
}
