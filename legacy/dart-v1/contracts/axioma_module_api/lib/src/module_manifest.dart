import 'dart:convert';

import 'package:pub_semver/pub_semver.dart';
import 'package:yaml/yaml.dart' as yaml;

/// Immutable declaration parsed from the normative document 03 §2.1.
/// Owned by axioma_module_api; JSON/YAML transports share this validator.
final class PluginManifest {
  PluginManifest._(this.document);

  /// Deeply immutable manifest document.
  final Map<String, Object?> document;

  /// Globally unique module namespace.
  String get key => document['plugin_key']! as String;

  /// Independent manifest compatibility lane.
  int get manifestVersion => document['manifestVersion']! as int;

  /// Module SemVer.
  Version get version => Version.parse(document['version']! as String);

  /// Per-product SDK constraints.
  Map<String, Object?> get host => document['host']! as Map<String, Object?>;

  /// Enabled product targets.
  List<Object?> get targets => document['targets']! as List<Object?>;

  /// Supported deployment profiles.
  List<Object?> get profiles => document['profiles']! as List<Object?>;

  /// Explicit permission declarations; absent permissions grant nothing.
  Map<String, Object?> get permissions =>
      document['permissions'] as Map<String, Object?>? ?? const {};

  /// Declarative contributions grouped by their host-owned extension point.
  Map<String, Object?> get contributes =>
      document['contributes'] as Map<String, Object?>? ?? const {};

  /// Custom fields declared in the schema section.
  List<Object?> get fields =>
      (document['schema'] as Map<String, Object?>?)?['ext_fields']
          as List<Object?>? ??
      const [];
}

/// Parses JSON or decoded YAML and rejects fields outside document 03 §2.1.
final class ModuleManifestParser {
  /// Parses the canonical manifest.yaml transport.
  PluginManifest loadYaml(String source) => load(yaml.loadYaml(source));

  /// Parses a JSON transport without adding a second manifest syntax.
  PluginManifest loadJson(String source) => load(jsonDecode(source));

  /// Validates a decoded manifest. Unknown fields fail closed at every level.
  PluginManifest load(Object? source) {
    final doc = _map(source, 'manifest');
    _closed(doc, {
      'manifestVersion',
      'plugin_key',
      'name',
      'version',
      'publisher',
      'host',
      'targets',
      'profiles',
      'permissions',
      'schema',
      'contributes',
      'l10n',
      'dependencies',
    });
    if (doc['manifestVersion'] is! int ||
        (doc['manifestVersion']! as int) < 1) {
      throw const FormatException('manifestVersion must be a positive integer');
    }
    final key = _string(doc['plugin_key']);
    if (!RegExp(r'^plg_[a-z][a-z0-9_]*$').hasMatch(key)) {
      throw const FormatException('Invalid plugin_key');
    }
    Version.parse(_string(doc['version']));
    _string(doc['publisher']);
    _labels(doc['name']);
    final host = _map(doc['host'], 'host');
    if (host.isEmpty) throw const FormatException('Empty host');
    for (final entry in host.entries) {
      if (!{'aifina', 'airesto'}.contains(entry.key)) {
        throw const FormatException('Unknown host product');
      }
      VersionConstraint.parse(_string(entry.value));
    }
    final targets = _strings(doc['targets']);
    if (targets.isEmpty || targets.any((t) => !host.containsKey(t))) {
      throw const FormatException('Targets must have host constraints');
    }
    final profiles = _strings(doc['profiles']);
    if (profiles.isEmpty ||
        profiles.any(
          (p) => !{'standalone', 'localServer', 'cloud'}.contains(p),
        )) {
      throw const FormatException('Invalid profiles');
    }
    final permissions = _map(doc['permissions'] ?? const {}, 'permissions');
    _closed(permissions, {
      'entities',
      'reads',
      'writes_via_commands',
      'events',
      'tools',
      'network',
    });
    for (final field in ['entities', 'reads', 'writes_via_commands', 'tools']) {
      final values = _strings(permissions[field] ?? const []);
      if (field == 'entities' && values.any((v) => !v.startsWith('${key}_'))) {
        throw const FormatException('Foreign entity namespace');
      }
      if (field == 'tools' && values.any((v) => !v.startsWith('$key.'))) {
        throw const FormatException('Foreign tool namespace');
      }
    }
    final events = _map(permissions['events'] ?? const {}, 'events');
    _closed(events, {'subscribe', 'emit'});
    _strings(events['subscribe'] ?? const []);
    if (_strings(
      events['emit'] ?? const [],
    ).any((v) => !v.startsWith('$key.'))) {
      throw const FormatException('Foreign event namespace');
    }
    final network = _map(permissions['network'] ?? const {}, 'network');
    _closed(network, {'allowedDomains'});
    _strings(network['allowedDomains'] ?? const []);
    final schema = _map(doc['schema'] ?? const {}, 'schema');
    _closed(schema, {'tables_prefix', 'migrations', 'ext_fields'});
    if (schema.isNotEmpty) {
      if (schema['tables_prefix'] != '${key}_') {
        throw const FormatException('Foreign table prefix');
      }
      _string(schema['migrations']);
    }
    _list(schema['ext_fields'] ?? const []).forEach(_field);
    final contributions = _map(doc['contributes'] ?? const {}, 'contributes');
    _closed(contributions, _contributionFields.keys.toSet());
    final ids = <String>{};
    for (final entry in contributions.entries) {
      for (final value in _list(entry.value)) {
        final c = _map(value, entry.key);
        _closed(c, {
          ..._contributionFields[entry.key]!,
          if (entry.key != 'fields') ...{'requiresCapability', 'targetClass'},
        });
        if (c.containsKey('requiresCapability')) {
          _string(c['requiresCapability']);
        }
        if (c.containsKey('targetClass') &&
            !_targets[entry.key]!.contains(c['targetClass'])) {
          throw const FormatException('Invalid contribution target class');
        }
        if (entry.key == 'fields') {
          _field(c);
          continue;
        }
        final id = _string(c['id']);
        if (!id.startsWith('$key.') || id.length == key.length + 1) {
          throw const FormatException('Foreign contribution namespace');
        }
        if (!ids.add(id)) {
          throw const FormatException('Duplicate contribution id');
        }
        for (final field in _requiredFields[entry.key] ?? const <String>[]) {
          _string(c[field]);
        }
        if (c.containsKey('label')) _labels(c['label']);
        if (c.containsKey('title')) _labels(c['title']);
        if (c.containsKey('mcpTool')) {
          final tool = _map(c['mcpTool'], 'mcpTool');
          _closed(tool, {'tier'});
          if (tool['tier'] is! int ||
              (tool['tier']! as int) < 0 ||
              (tool['tier']! as int) > 3) {
            throw const FormatException('Invalid MCP tier');
          }
        }
        if (c.containsKey('size')) {
          final size = _map(c['size'], 'size');
          _closed(size, {'colSpan', 'rowSpan'});
          if (size.isEmpty || size.values.any((v) => v is! int || v < 1)) {
            throw const FormatException('Invalid widget size');
          }
        }
        if (c.containsKey('exportFormats')) _strings(c['exportFormats']);
        if (c.containsKey('sequence') && c['sequence'] is! int) {
          throw const FormatException('Invalid menu sequence');
        }
      }
    }
    if (doc.containsKey('l10n')) {
      final l10n = _map(doc['l10n'], 'l10n');
      _closed(l10n, {'default', 'supported', 'dir'});
      if (!_strings(l10n['supported']).contains(_string(l10n['default']))) {
        throw const FormatException('Default locale is not supported');
      }
      _string(l10n['dir']);
    }
    if (doc.containsKey('dependencies')) {
      for (final constraint in _map(
        doc['dependencies'],
        'dependencies',
      ).values) {
        VersionConstraint.parse(_string(constraint));
      }
    }
    return PluginManifest._(_freeze(doc)! as Map<String, Object?>);
  }
}

const _targets = <String, Set<String>>{
  'screens': {'screen'},
  'menu': {'nav'},
  'slots': {'tab', 'section', 'field'},
  'dashboardWidgets': {'dashboard-grid'},
  'reports': {'report'},
  'commands': {'command', 'command-palette'},
};

const _contributionFields = <String, Set<String>>{
  'screens': {'id', 'axf', 'entity'},
  'menu': {'id', 'label', 'parent', 'screen', 'sequence', 'permission'},
  'slots': {'id', 'target', 'kind', 'title', 'axf', 'visibleIf'},
  'fields': {
    'entity',
    'field_key',
    'value_type',
    'ref_entity',
    'indexed',
    'label',
  },
  'dashboardWidgets': {
    'id',
    'size',
    'dataSource',
    'refresh',
    'axf',
    'widgetType',
  },
  'reports': {'id', 'report_key', 'paramsAxf', 'exportFormats'},
  'commands': {'id', 'permission', 'params', 'mcpTool'},
};
const _requiredFields = <String, List<String>>{
  'screens': ['axf', 'entity'],
  'menu': ['parent', 'screen', 'permission'],
  'slots': ['target', 'kind', 'axf'],
  'dashboardWidgets': ['dataSource'],
  'reports': ['report_key', 'paramsAxf'],
  'commands': ['permission', 'params'],
};
Map<String, Object?> _map(Object? value, String name) {
  if (value is! Map || value.keys.any((k) => k is! String)) {
    throw FormatException('$name must be an object');
  }
  return value.cast<String, Object?>();
}

void _closed(Map<String, Object?> value, Set<String> allowed) {
  final unknown = value.keys.where((k) => !allowed.contains(k));
  if (unknown.isNotEmpty) {
    throw FormatException('Unknown fields: ${unknown.join(', ')}');
  }
}

String _string(Object? value) {
  if (value is! String || value.trim().isEmpty) {
    throw const FormatException('Expected nonempty string');
  }
  return value;
}

List<Object?> _list(Object? value) {
  if (value is! List) throw const FormatException('Expected list');
  return value.cast<Object?>();
}

List<String> _strings(Object? value) {
  final values = _list(value).map(_string).toList();
  if (values.toSet().length != values.length) {
    throw const FormatException('Duplicate list member');
  }
  return values;
}

void _labels(Object? value) {
  final labels = _map(value, 'labels');
  if (labels.isEmpty) throw const FormatException('Empty labels');
  labels.values.forEach(_string);
}

void _field(Object? value) {
  final field = _map(value, 'field');
  _closed(field, _contributionFields['fields']!);
  for (final key in ['entity', 'field_key', 'value_type']) {
    _string(field[key]);
  }
  if (field.containsKey('ref_entity')) _string(field['ref_entity']);
  if (field.containsKey('indexed') && field['indexed'] is! bool) {
    throw const FormatException('Invalid indexed flag');
  }
  if (field.containsKey('label')) _labels(field['label']);
}

Object? _freeze(Object? value) {
  if (value is Map) {
    return Map<String, Object?>.unmodifiable(
      value.cast<String, Object?>().map((k, v) => MapEntry(k, _freeze(v))),
    );
  }
  if (value is List) return List<Object?>.unmodifiable(value.map(_freeze));
  if (value == null || value is String || value is num || value is bool) {
    return value;
  }
  throw const FormatException('Non-JSON manifest value');
}

/// Closed extension point vocabulary, independent of any widget vendor.
enum ModuleContributionKind {
  /// Declarative screen definitions.
  screens,

  /// Navigation contributions.
  menu,

  /// Immutable placement lists grouped by stable slot ID.
  slots,

  /// Merged entity, extension, AXF and user-overlay field metadata.
  fields,

  /// References to dashboard artifacts.
  dashboardWidgets,

  /// Certified report contributions.
  reports,

  /// Command references available to this compiled screen.
  commands,
}

/// Typed view over a deeply immutable, validated manifest contribution.
final class ModuleContribution {
  ModuleContribution._(this.kind, this.document);

  /// Validated declaration discriminator.
  final ModuleContributionKind kind;

  /// Deeply immutable validated transport document.
  final Map<String, Object?> document;

  /// Stable identifier used for registration and deterministic ordering.
  String? get id => document['id'] as String?;

  /// Optional structural capability or organization entitlement.
  String? get requiredCapability => document['requiresCapability'] as String?;

  /// Host surface class; never an arbitrary widget or placement path.
  String get targetClass =>
      document['targetClass'] as String? ??
      switch (kind) {
        ModuleContributionKind.screens => 'screen',
        ModuleContributionKind.menu => 'nav',
        ModuleContributionKind.slots => switch (document['kind']) {
          'tab' => 'tab',
          _ => 'section',
        },
        ModuleContributionKind.fields => 'field',
        ModuleContributionKind.dashboardWidgets => 'dashboard-grid',
        ModuleContributionKind.reports => 'report',
        ModuleContributionKind.commands => 'command',
      };

  /// Declared autonomy tier; absent means no MCP projection.
  int? get mcpTier =>
      (document['mcpTool'] as Map<String, Object?>?)?['tier'] as int?;

  /// Ability checked at the action boundary.
  String? get permission => document['permission'] as String?;
}

/// Typed contributions preserve the immutable transport for existing consumers.
extension PluginManifestContributions on PluginManifest {
  /// Typed immutable views of the declared extension points.
  List<ModuleContribution> get contributions => List.unmodifiable([
    for (final entry in contributes.entries)
      for (final raw in entry.value! as List<Object?>)
        ModuleContribution._(
          ModuleContributionKind.values.byName(entry.key),
          raw! as Map<String, Object?>,
        ),
  ]);
}
