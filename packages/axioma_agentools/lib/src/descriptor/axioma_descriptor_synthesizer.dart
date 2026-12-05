import 'dart:convert';
import 'dart:typed_data';

import 'package:agentools/agentools.dart' as agt;
import 'package:agentools_mcp_dart/agentools_mcp_dart.dart';
import 'package:axioma_utils/axioma_utils.dart';
import 'package:meta/meta.dart';

/// Bijective canonical <-> plugin MCP name registry preventing aliasing or
/// collision between `plg_<vendor>__<module>__<action>` wire names and
/// registered descriptor metadata.
final class CanonicalToolRegistry {
  /// Regexp enforcing bijective plugin tool wire naming with `__` separator
  /// (`vendor` must NOT contain `_`).
  static final RegExp pluginToolNamePattern = RegExp(
    r'^plg_[a-z][a-z0-9]*__[a-z][a-z0-9]*(?:_[a-z0-9]+)*__[a-z][a-z0-9]*(?:_[a-z0-9]+)*$',
  );

  static final RegExp _wireNameGrammar = RegExp(
    r'^[a-z][a-z0-9]*(_+[a-z0-9]+)+$',
  );

  final Map<String, AxiomaMcpToolRecord> _byCanonical = {};
  final Map<String, String> _wireToCanonical = {};

  /// Registers a synthesized tool record, rejecting duplicate canonical names,
  /// malformed plugin names, or ambiguous wire collisions.
  void register(AxiomaMcpToolRecord record) {
    if (_byCanonical.containsKey(record.canonicalName)) {
      throw StateError(
        'Duplicate canonical tool registration: ${record.canonicalName}',
      );
    }
    if (record.wireName.length > 64 ||
        !_wireNameGrammar.hasMatch(record.wireName)) {
      throw FormatException(
        'Tool wire name must match <=64 char snake_case grammar: '
        '${record.wireName}',
      );
    }
    if (record.isPluginTool &&
        !pluginToolNamePattern.hasMatch(record.wireName)) {
      throw FormatException(
        'Plugin tool wire name must match plg_<vendor>__<module>__<action>: '
        '${record.wireName}',
      );
    }
    final existingCanonical = _wireToCanonical[record.wireName];
    if (existingCanonical != null &&
        existingCanonical != record.canonicalName) {
      throw StateError(
        'Ambiguous wire name collision on ${record.wireName}: '
        '$existingCanonical vs ${record.canonicalName}',
      );
    }
    _byCanonical[record.canonicalName] = record;
    _wireToCanonical[record.wireName] = record.canonicalName;
  }

  /// Resolves a registered wire name back to its canonical descriptor record.
  AxiomaMcpToolRecord? resolveWireName(String wireName) {
    final canonical = _wireToCanonical[wireName];
    return canonical == null ? null : _byCanonical[canonical];
  }

  /// Unmodifiable snapshot of all registered descriptors sorted by canonical
  /// name.
  List<AxiomaMcpToolRecord> get records {
    final keys = _byCanonical.keys.toList()..sort();
    return List.unmodifiable([for (final k in keys) _byCanonical[k]!]);
  }
}

/// Complete synthesized descriptor + computed RFC-8785 `schemaPin` and digests.
@immutable
final class AxiomaMcpToolRecord {
  /// Creates a validated descriptor record.
  const AxiomaMcpToolRecord({
    required this.canonicalName,
    required this.wireName,
    required this.schemaPin,
    required this.descriptorDigest,
    required this.isPluginTool,
    required this.descriptor,
  });

  /// Canonical internal name (`snake_case` accepted by `ToolDescriptor`).
  final String canonicalName;

  /// Exposed MCP wire name (`plg_<vendor>__<module>__<action>` for plugins).
  final String wireName;

  /// RFC 8785 JCS SHA-256 digest of `inputSchema` (`sha256:<hex>`).
  final String schemaPin;

  /// Canonical descriptor digest (`sha-256:<hex>`).
  final String descriptorDigest;

  /// True for third-party / plugin tools.
  final bool isPluginTool;

  /// Schema-validated MCP descriptor payload without `dynamic` types.
  final Map<String, Object?> descriptor;
}

/// Synthesizes strict MCP tool descriptors compliant with
/// `mcp-tool-descriptor.v1.schema.json` and `ForbiddenContextArgumentGuard`.
final class AxiomaDescriptorSynthesizer {
  /// Creates a descriptor synthesizer.
  const AxiomaDescriptorSynthesizer();

  static const Set<String> _validProvenanceModes = {
    'server_resolved',
    'optimistic_assertion',
    'enum_closed',
    'llm_free',
  };

  /// Builds, validates, and digests a complete MCP tool descriptor.
  ///
  /// Enforces:
  /// - 4-line description (`Purpose / Call when / Required arguments /
  ///   Example`)
  /// - `ForbiddenContextArgumentGuard.validateDescriptor`
  /// - `annotations <-> _meta['dev.agentools/action']` `allOf` invariants
  /// - Per-property `x-provenance` (`llm_free`, `server_resolved`, etc.)
  /// - `com.axioma/security` + `com.axioma/schemaPin`
  /// - Deterministic RFC 8785 JCS `schemaPin` computed over final published
  ///   `inputSchema`.
  AxiomaMcpToolRecord synthesize({
    required String canonicalName,
    required String purpose,
    required String callWhen,
    required String requiredArguments,
    required String example,
    required Map<String, Object?> inputSchema,
    required agt.ActionProfile actionProfile,
    required agt.ToolAnnotations annotations,
    required String moduleId,
    required String moduleVersion,
    bool isPluginTool = false,
    String? vendor,
    String? moduleShort,
    String? actionSlug,
    String provenanceMode = 'llm_free',
    String? title,
    bool allowWhenTaintedByUntrustedData = false,
    bool tier3Eligible = false,
    String requiredAbility = 'core.tool.execute',
    String? entityFqn,
    int irRevision = 1,
    String sourceOrigin = 'sdk_module',
  }) {
    if (!_validProvenanceModes.contains(provenanceMode)) {
      throw FormatException('Unsupported x-provenance mode: $provenanceMode');
    }
    if (canonicalName.length > 64 ||
        !CanonicalToolRegistry._wireNameGrammar.hasMatch(canonicalName)) {
      throw FormatException(
        'Invalid canonical tool name (<=64 char snake_case): $canonicalName',
      );
    }
    final wireName = isPluginTool
        ? 'plg_${vendor!}__${moduleShort!}__${actionSlug!}'
        : canonicalName;
    if (wireName.length > 64 ||
        (isPluginTool &&
            !CanonicalToolRegistry.pluginToolNamePattern.hasMatch(wireName))) {
      throw FormatException(
        'Invalid plg_<vendor>__<module>__<action> wireName (<=64 chars, '
        'no _ in vendor): $wireName',
      );
    }

    final cleanPurpose = purpose.replaceAll('\n', ' ').trim();
    final cleanWhen = callWhen.replaceAll('\n', ' ').trim();
    final cleanReq = requiredArguments.replaceAll('\n', ' ').trim();
    final rawExample = example.replaceAll('\n', ' ').trim();
    final cleanExample = rawExample.startsWith('{')
        ? rawExample
        : '{$rawExample}';
    final description =
        'Purpose: $cleanPurpose\n'
        'Call when: $cleanWhen\n'
        'Required arguments: $cleanReq\n'
        'Example: $cleanExample';

    final rawProps = inputSchema['properties'];
    if (rawProps is! Map) {
      throw const FormatException(
        'inputSchema.properties must be an object defining tool parameters',
      );
    }
    final enrichedProperties = <String, Object?>{};
    for (final entry in rawProps.entries) {
      final propName = entry.key.toString();
      final rawPropSchema = entry.value;
      if (rawPropSchema is! Map) {
        throw FormatException('Property schema for $propName must be a Map');
      }
      final propMap = Map<String, Object?>.from(rawPropSchema);
      if (propMap['type'] == 'number') {
        throw FormatException(
          'Float "number" arguments are prohibited ($propName); '
          'use integer minor units',
        );
      }
      final existingProv = propMap['x-provenance'];
      if (existingProv != null &&
          !_validProvenanceModes.contains(existingProv)) {
        throw FormatException(
          'Invalid x-provenance on property $propName: $existingProv',
        );
      }
      propMap['x-provenance'] ??= provenanceMode;
      enrichedProperties[propName] = Map<String, Object?>.unmodifiable(propMap);
    }

    final requiredList = switch (inputSchema['required']) {
      final List<Object?> items => List<String>.unmodifiable(
        items.map((e) => e.toString()),
      ),
      _ => const <String>[],
    };

    // Strip any root x-provenance from inputSchema; x-provenance belongs on
    // individual properties under `properties`.
    final publishedInputSchema = <String, Object?>{
      r'$schema':
          inputSchema[r'$schema'] ??
          'https://json-schema.org/draft/2020-12/schema',
      'type': 'object',
      'additionalProperties': false,
      'required': requiredList,
      'properties': Map<String, Object?>.unmodifiable(enrichedProperties),
    };

    // Compute schemaPin AFTER schema enrichment over canonical RFC 8785 JCS
    // representation of published inputSchema.
    final canonicalSchemaBytes = Rfc8785Jcs.encodeUtf8(publishedInputSchema);
    final schemaPin = 'sha256:${sha256Hex(canonicalSchemaBytes)}';

    final effectiveConfirmation =
        (actionProfile.sideEffect == 'write' ||
            actionProfile.sideEffect == 'irreversible')
        ? 'confirm'
        : (actionProfile.confirmation ?? 'none');
    final effectiveIdempotentCommit = actionProfile.idempotentCommit ?? true;

    final resolvedTitle = _resolveTitle(title, wireName);
    final effectiveTier3 =
        actionProfile.sideEffect != 'irreversible' && tier3Eligible;

    final metaMap = <String, Object?>{
      'dev.agentools/action': Map<String, Object?>.unmodifiable({
        'sideEffect': actionProfile.sideEffect,
        'confirmation': effectiveConfirmation,
        'idempotentCommit': effectiveIdempotentCommit,
      }),
      'com.axioma/security': Map<String, Object?>.unmodifiable({
        'aiForbidden': false,
        'allowWhenTaintedByUntrustedData': allowWhenTaintedByUntrustedData,
        'tier3Eligible': effectiveTier3,
        'requiredAbility': requiredAbility,
        'maxArgsBytes': 262144,
        'maxResultBytes': 1048576,
      }),
      'com.axioma/schemaPin': schemaPin,
      if (entityFqn != null)
        'com.axioma/ir': Map<String, Object?>.unmodifiable({
          'entityFqn': entityFqn,
          'irRevision': irRevision,
          'sourceOrigin': sourceOrigin,
        }),
    };

    final descriptorMap = <String, Object?>{
      'name': wireName,
      'description': description,
      'inputSchema': Map<String, Object?>.unmodifiable(publishedInputSchema),
      'annotations': Map<String, Object?>.unmodifiable({
        'title': resolvedTitle,
        'readOnlyHint': annotations.readOnlyHint,
        'destructiveHint': annotations.destructiveHint,
        'idempotentHint': annotations.idempotentHint,
        'openWorldHint': annotations.openWorldHint,
      }),
      '_meta': Map<String, Object?>.unmodifiable(metaMap),
    };

    // Validate through published AgenTools DTD & Stateless MCP guard.
    ForbiddenContextArgumentGuard.validateDescriptor(descriptorMap);

    final parsed = agt.ToolDescriptor(
      name: canonicalName,
      description: description,
      inputSchema: Map<String, dynamic>.from(publishedInputSchema),
      actionProfile: agt.ActionProfile(
        sideEffect: actionProfile.sideEffect,
        confirmation: effectiveConfirmation,
        idempotentCommit: effectiveIdempotentCommit,
        permissionsHint: actionProfile.permissionsHint,
        contentOrigin: actionProfile.contentOrigin,
        extensionMembers: actionProfile.extensionMembers,
      ),
      annotations: annotations,
      otherMeta: <String, dynamic>{
        'com.axioma/security': metaMap['com.axioma/security'],
        'com.axioma/schemaPin': schemaPin,
        if (entityFqn != null) 'com.axioma/ir': metaMap['com.axioma/ir'],
        'moduleId': moduleId,
        'moduleVersion': moduleVersion,
      },
    );
    final canonicalizer = agt.Canonicalizer();
    final descriptorDigest = parsed.digest(canonicalizer).value;

    return AxiomaMcpToolRecord(
      canonicalName: canonicalName,
      wireName: wireName,
      schemaPin: schemaPin,
      descriptorDigest: descriptorDigest,
      isPluginTool: isPluginTool,
      descriptor: Map<String, Object?>.unmodifiable(descriptorMap),
    );
  }

  static String _resolveTitle(String? explicit, String fallbackName) {
    final base = (explicit ?? fallbackName.replaceAll('__', ' ').replaceAll('_', ' '))
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (base.length < 3) return '$base tool';
    if (base.length > 140) return base.substring(0, 140);
    return base;
  }
}

/// Computes SHA-256 hex digest of an arbitrary UTF-8 string.
String sha256TextHex(String text) =>
    sha256Hex(Uint8List.fromList(utf8.encode(text)));
