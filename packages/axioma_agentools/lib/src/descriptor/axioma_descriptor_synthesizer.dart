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
  /// Regexp enforcing bijective plugin tool wire naming with `__` separator.
  static final RegExp pluginToolNamePattern = RegExp(
    r'^plg_[a-z][a-z0-9_]*__[a-z][a-z0-9_]*__[a-z][a-z0-9_]*$',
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

  /// Builds, validates, and digests a complete MCP tool descriptor.
  ///
  /// Enforces:
  /// - 4-line description (`Purpose / Call when / Required arguments /
  ///   Example`)
  /// - `ForbiddenContextArgumentGuard.validateDescriptor`
  /// - `annotations <-> _meta['dev.agentools/action']` `allOf` invariants
  /// - Valid `x-provenance` (`llm_free`, `server_resolved`, etc.)
  /// - Deterministic RFC 8785 JCS `schemaPin`.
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
  }) {
    final wireName = isPluginTool
        ? 'plg_${vendor!}__${moduleShort!}__${actionSlug!}'
        : canonicalName;
    if (isPluginTool &&
        !CanonicalToolRegistry.pluginToolNamePattern.hasMatch(wireName)) {
      throw FormatException(
        'Invalid plg_<vendor>__<module>__<action> wireName: $wireName',
      );
    }

    final cleanPurpose = purpose.replaceAll('\n', ' ').trim();
    final cleanWhen = callWhen.replaceAll('\n', ' ').trim();
    final cleanReq = requiredArguments.replaceAll('\n', ' ').trim();
    final cleanExample = example.replaceAll('\n', ' ').trim();
    final description =
        'Purpose: $cleanPurpose\n'
        'Call when: $cleanWhen\n'
        'Required arguments: $cleanReq\n'
        'Example: $cleanExample';

    final enrichedSchema = <String, Object?>{
      ...inputSchema,
      'x-provenance': provenanceMode,
    };

    // Compute schemaPin over canonical RFC 8785 JCS input schema.
    final canonicalSchemaBytes = Rfc8785Jcs.encodeUtf8(inputSchema);
    final schemaPin = 'sha256:${sha256Hex(canonicalSchemaBytes)}';

    final descriptorMap = <String, Object?>{
      'name': canonicalName,
      'title': ?title,
      'description': description,
      'inputSchema': enrichedSchema,
      'annotations': {
        'readOnlyHint': annotations.readOnlyHint,
        'destructiveHint': annotations.destructiveHint,
        'idempotentHint': annotations.idempotentHint,
        'openWorldHint': annotations.openWorldHint,
      },
      '_meta': {
        'dev.agentools/action': Map<String, Object?>.from(
          actionProfile.toJson(),
        ),
        'dev.agentools/schemaPin': schemaPin,
        'axioma/provenance': {
          'moduleId': moduleId,
          'moduleVersion': moduleVersion,
          'mode': provenanceMode,
          'wireName': wireName,
        },
      },
    };

    // Validate through published AgenTools DTD & Stateless MCP guard.
    ForbiddenContextArgumentGuard.validateDescriptor(descriptorMap);
    final parsed = agt.ToolDescriptor.fromMap(
      Map<String, dynamic>.from(descriptorMap),
    );
    final canonicalizer = agt.Canonicalizer();
    final descriptorDigest = parsed.digest(canonicalizer).value;

    // Expose `wireName` on the public MCP listing copy if plugin tool.
    final publishedDescriptor = isPluginTool
        ? <String, Object?>{...descriptorMap, 'name': wireName}
        : descriptorMap;

    return AxiomaMcpToolRecord(
      canonicalName: canonicalName,
      wireName: wireName,
      schemaPin: schemaPin,
      descriptorDigest: descriptorDigest,
      isPluginTool: isPluginTool,
      descriptor: Map<String, Object?>.unmodifiable(publishedDescriptor),
    );
  }
}

/// Computes SHA-256 hex digest of an arbitrary UTF-8 string.
String sha256TextHex(String text) =>
    sha256Hex(Uint8List.fromList(utf8.encode(text)));
