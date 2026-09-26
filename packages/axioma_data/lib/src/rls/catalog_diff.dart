import 'dart:convert';
import 'package:postgres/postgres.dart';

/// PostgreSQL normalizes both independently installed schemas. Include RLS
/// flags,
/// roles, USING and WITH CHECK, so weakening enforcement cannot hide in the
/// diff.
Future<String> catalog(Session db, String schema) async {
  final rows = await db.execute(
    Sql.named('''
SELECT c.relname, c.relrowsecurity, c.relforcerowsecurity,
 p.polname, p.polcmd::text, p.polpermissive,
 ARRAY(SELECT CASE WHEN r = 0 THEN 'public' ELSE pg_get_userbyid(r)::text END
       FROM unnest(p.polroles) r ORDER BY 1)::text,
 pg_get_expr(p.polqual,p.polrelid), pg_get_expr(p.polwithcheck,p.polrelid)
FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
LEFT JOIN pg_policy p ON p.polrelid=c.oid
WHERE n.nspname=@schema AND c.relkind='r'
ORDER BY c.relname,p.polname
'''),
    parameters: {'schema': schema},
  );
  return jsonEncode(rows.map((r) => r.toList()).toList());
}

/// Compares normalized flags, roles and both policy predicates.
Future<bool> matchesCatalog(Session db, String expected, String actual) async =>
    await catalog(db, expected) == await catalog(db, actual);
