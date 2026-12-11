import 'package:axioma_authz/axioma_authz.dart';

/// Compiles a reviewed deployment manifest using the production source binder.
/// Sources contain role/grant conditions and already selected applicable
/// policies.
String compileRlsManifest(Map<String, Object?> manifest) {
  final schema = manifest['schema']! as String;
  final role = manifest['role']! as String;
  final access = <String, Map<String, List<CompiledSource>>>{};
  for (final raw in manifest['subjects']! as List) {
    final entry = raw as Map;
    final subject = Subject(
      entry['id']! as String,
      entry['org']! as String,
      const [],
    );
    final abilities = <String, List<CompiledSource>>{};
    for (final rawAbility in entry['abilities']! as List) {
      final a = rawAbility as Map;
      final ability = Ability(a['key']! as String, a['type']! as String);
      abilities[ability.key] = compileSources(subject, ability, [
        for (final rawSource in a['sources']! as List)
          SourceEntry(
            (rawSource as Map)['id']! as String,
            rawSource['role']! as String,
            [
              for (final condition in rawSource['conditions']! as List)
                AxfExpr.fromJson(Map<String, Object?>.from(condition as Map)),
            ],
          ),
      ], const []);
    }
    access['${subject.orgId}/${subject.id}'] = abilities;
  }
  return '${compileRls(schema, access, appRole: role).join(';\n')};\n';
}
