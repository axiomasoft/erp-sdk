import 'dart:convert';

import 'package:axioma_cli/axioma_cli.dart';
import 'package:axioma_ir/axioma_ir.dart';
import 'package:axioma_query_dsl/axioma_query_dsl.dart';
import 'package:meta/meta.dart';

/// Stateless HTTP response returned by [AxiomaDevMcpServer].
@immutable
final class DevMcpHttpResponse {
  /// Creates an HTTP response tuple.
  const DevMcpHttpResponse({
    required this.statusCode,
    required this.headers,
    required this.body,
  });

  /// HTTP status code (`200`, `400`, `413`).
  final int statusCode;

  /// HTTP response headers (`Mcp-Protocol-Version`, `Content-Type`).
  final Map<String, String> headers;

  /// JSON response payload.
  final Map<String, Object?> body;
}

/// Resource descriptor exposed over MCP `resources/list`.
@immutable
final class DevMcpResource {
  /// Creates a resource entry.
  const DevMcpResource({
    required this.uri,
    required this.name,
    required this.description,
    required this.mimeType,
  });

  /// Resource URI (`axioma://*`).
  final String uri;

  /// Short resource name.
  final String name;

  /// Human/AI description.
  final String description;

  /// Media type (`application/json`).
  final String mimeType;

  /// Serializes to MCP protocol wire format.
  Map<String, Object?> toJson() => {
    'uri': uri,
    'name': name,
    'description': description,
    'mimeType': mimeType,
  };
}

/// Deterministic developer tool descriptor exposed over MCP `tools/list`.
@immutable
final class DevMcpToolDescriptor {
  /// Creates a developer MCP tool descriptor.
  const DevMcpToolDescriptor({
    required this.name,
    required this.description,
    required this.inputSchema,
  });

  /// Canonical tool name.
  final String name;

  /// Tool purpose documentation.
  final String description;

  /// Strict JSON Schema (`additionalProperties: false`).
  final Map<String, Object?> inputSchema;

  /// Serializes to MCP `tools/list` entry.
  Map<String, Object?> toJson() => {
    'name': name,
    'description': description,
    'inputSchema': inputSchema,
  };
}

/// Stateless MCP 2026-07-28 developer server backed by AxiomaIR v2.0,
/// [StudioAstPatcher], and [SourceQuery].
final class AxiomaDevMcpServer {
  /// Creates a dev MCP server anchored to an initial [AxiomaIrBundle] and
  /// source files.
  AxiomaDevMcpServer({
    required this._bundle,
    Map<String, String> dartSources = const {},
    Map<String, Object?> moduleManifest = const {},
    Map<String, Object?> workspaceGraph = const {},
    this._astPatcher = const StudioAstPatcher(),
  }) : _dartSources = Map<String, String>.from(dartSources),
       _moduleManifest = Map<String, Object?>.unmodifiable(moduleManifest),
       _workspaceGraph = Map<String, Object?>.unmodifiable(workspaceGraph);

  /// Supported stateless MCP protocol revision.
  static const String protocolVersion = '2026-07-28';

  /// Default stateless payload cap (256 KiB).
  static const int maxPayloadBytes = 256 * 1024;

  static const Set<String> _forbiddenContextArgs = {
    'orgid',
    'org_id',
    'tenantid',
    'tenant_id',
    'actorid',
    'actor_id',
    'userid',
    'user_id',
    'subjectid',
    'subject_id',
    'principal',
    'sessionid',
    'session_id',
    'bearertoken',
    'bearer_token',
  };

  /// The 4 normative `axioma://*` resources exposed by [AxiomaDevMcpServer].
  static const List<DevMcpResource> resources = [
    DevMcpResource(
      uri: 'axioma://ir/bundle',
      name: 'ir_bundle',
      description: 'Active AxiomaIR v2.0 canonical bundle',
      mimeType: 'application/json',
    ),
    DevMcpResource(
      uri: 'axioma://ir/keys',
      name: 'ir_keys',
      description: 'AxiomaIR v2.0 IrKeyLedger ULID-to-physical mappings',
      mimeType: 'application/json',
    ),
    DevMcpResource(
      uri: 'axioma://module/manifest',
      name: 'module_manifest',
      description: 'Parsed module manifest metadata and declared targets',
      mimeType: 'application/json',
    ),
    DevMcpResource(
      uri: 'axioma://workspace/graph',
      name: 'workspace_graph',
      description: 'Module dependency and workspace architecture summary',
      mimeType: 'application/json',
    ),
  ];

  /// The 10 deterministic developer tools exposed over MCP.
  static const List<DevMcpToolDescriptor> tools = [
    DevMcpToolDescriptor(
      name: 'ir.inspect',
      description: 'Inspect current AxiomaIR v2.0 nodes and ledger entries.',
      inputSchema: {
        'type': 'object',
        'additionalProperties': false,
        'properties': {
          'kind': {'type': 'string'},
        },
      },
    ),
    DevMcpToolDescriptor(
      name: 'ir.validate',
      description: 'Validate AxiomaIR v2.0 bundle and Tarjan cycle invariants.',
      inputSchema: {
        'type': 'object',
        'additionalProperties': false,
        'properties': {
          'bundle': {'type': 'object'},
        },
      },
    ),
    DevMcpToolDescriptor(
      name: 'ir.allocate_key',
      description: 'Allocate an immutable ULID->plg_<short>_<uid8> key entry.',
      inputSchema: {
        'type': 'object',
        'additionalProperties': false,
        'required': ['ulid', 'kind', 'logicalName'],
        'properties': {
          'ulid': {'type': 'string'},
          'kind': {'type': 'string'},
          'logicalName': {'type': 'string'},
        },
      },
    ),
    DevMcpToolDescriptor(
      name: 'ir.add_node',
      description: 'Add a Catalog/Document/Register IR node and register key.',
      inputSchema: {
        'type': 'object',
        'additionalProperties': false,
        'required': ['node'],
        'properties': {
          'node': {'type': 'object'},
        },
      },
    ),
    DevMcpToolDescriptor(
      name: 'ir.add_posting_rule',
      description: 'Attach a declarative posting rule to a DocumentNode.',
      inputSchema: {
        'type': 'object',
        'additionalProperties': false,
        'required': ['documentUlid', 'rule'],
        'properties': {
          'documentUlid': {'type': 'string'},
          'rule': {'type': 'object'},
        },
      },
    ),
    DevMcpToolDescriptor(
      name: 'ast.preview_patch',
      description: 'Preview a StudioAstPatcher edit without mutating sources.',
      inputSchema: {
        'type': 'object',
        'additionalProperties': false,
        'required': ['filePath', 'targetClass', 'fieldEntryCode'],
        'properties': {
          'filePath': {'type': 'string'},
          'targetClass': {'type': 'string'},
          'fieldEntryCode': {'type': 'string'},
        },
      },
    ),
    DevMcpToolDescriptor(
      name: 'ast.apply_patch',
      description: 'Apply an analyzer-verified AST patch to a source file.',
      inputSchema: {
        'type': 'object',
        'additionalProperties': false,
        'required': ['filePath', 'targetClass', 'fieldEntryCode'],
        'properties': {
          'filePath': {'type': 'string'},
          'targetClass': {'type': 'string'},
          'fieldEntryCode': {'type': 'string'},
        },
      },
    ),
    DevMcpToolDescriptor(
      name: 'query.compile_dsl',
      description: 'Compile a fan-out-safe SourceQuery DSL AST plan.',
      inputSchema: {
        'type': 'object',
        'additionalProperties': false,
        'required': ['sourceName'],
        'properties': {
          'sourceName': {'type': 'string'},
          'columns': {'type': 'array'},
          'asOfUtc': {'type': 'string'},
          'childAggregates': {'type': 'array'},
        },
      },
    ),
    DevMcpToolDescriptor(
      name: 'module.validate',
      description: 'Validate module bundle and return summary diagnostics.',
      inputSchema: {
        'type': 'object',
        'additionalProperties': false,
        'properties': <String, Object?>{},
      },
    ),
    DevMcpToolDescriptor(
      name: 'module.diff_schema',
      description: 'Diff two AxiomaIR v2.0 bundles for table/column changes.',
      inputSchema: {
        'type': 'object',
        'additionalProperties': false,
        'required': ['previousBundle'],
        'properties': {
          'previousBundle': {'type': 'object'},
        },
      },
    ),
  ];

  AxiomaIrBundle _bundle;
  final Map<String, String> _dartSources;
  final Map<String, Object?> _moduleManifest;
  final Map<String, Object?> _workspaceGraph;
  final StudioAstPatcher _astPatcher;

  /// Current active IR bundle.
  AxiomaIrBundle get currentBundle => _bundle;

  /// Current in-memory source map.
  Map<String, String> get dartSources => Map.unmodifiable(_dartSources);

  /// Handles an MCP HTTP POST (`2026-07-28` stateless enforcement).
  DevMcpHttpResponse handleHttpPost(
    Map<String, String> headers,
    String bodyJson,
  ) {
    final normalizedHeaders = {
      for (final e in headers.entries) e.key.toLowerCase(): e.value,
    };
    if (normalizedHeaders.containsKey('mcp-session-id')) {
      return _errorHttp(
        400,
        null,
        -32600,
        'Stateless MCP profile forbids Mcp-Session-Id header',
      );
    }
    final requestedProto = normalizedHeaders['mcp-protocol-version'];
    if (requestedProto != null && requestedProto != protocolVersion) {
      return _errorHttp(
        400,
        null,
        -32600,
        'Unsupported Mcp-Protocol-Version: $requestedProto',
      );
    }
    final byteLen = utf8.encode(bodyJson).length;
    if (byteLen > maxPayloadBytes) {
      return _errorHttp(
        413,
        null,
        -32600,
        'Payload exceeds $maxPayloadBytes bytes',
      );
    }

    final Object? decoded;
    try {
      decoded = jsonDecode(bodyJson);
    } on FormatException {
      return _errorHttp(400, null, -32700, 'Malformed JSON-RPC request');
    }
    if (decoded is! Map<String, Object?>) {
      return _errorHttp(400, null, -32600, 'JSON-RPC body must be an object');
    }

    final id = decoded['id'];
    final method = decoded['method'];
    final params =
        decoded['params'] as Map<String, Object?>? ?? const <String, Object?>{};
    if (method is! String) {
      return _errorHttp(400, id, -32600, 'Missing method');
    }

    return switch (method) {
      'initialize' => _okHttp(id, {
        'protocolVersion': protocolVersion,
        'capabilities': {
          'resources': {'listChanged': false},
          'tools': {'listChanged': false},
        },
        'serverInfo': {'name': 'axioma_dev_mcp', 'version': '0.1.0'},
      }),
      'resources/list' => _okHttp(id, {
        'resources': [for (final r in resources) r.toJson()],
      }),
      'resources/read' => _handleReadResource(id, params),
      'tools/list' => _okHttp(id, {
        'tools': [for (final t in tools) t.toJson()],
      }),
      'tools/call' => _handleCallTool(id, params),
      _ => _errorHttp(400, id, -32601, 'Unknown MCP method: $method'),
    };
  }

  DevMcpHttpResponse _handleReadResource(
    Object? id,
    Map<String, Object?> params,
  ) {
    final uri = params['uri'];
    final payload = switch (uri) {
      'axioma://ir/bundle' => _bundle.toJson(),
      'axioma://ir/keys' => _bundle.ledger.toJson(),
      'axioma://module/manifest' => _moduleManifest,
      'axioma://workspace/graph' => _workspaceGraph,
      _ => null,
    };
    if (payload == null) {
      return _errorHttp(400, id, -32602, 'Unknown resource URI: $uri');
    }
    return _okHttp(id, {
      'contents': [
        {
          'uri': uri,
          'mimeType': 'application/json',
          'text': jsonEncode(payload),
        },
      ],
    });
  }

  DevMcpHttpResponse _handleCallTool(
    Object? id,
    Map<String, Object?> params,
  ) {
    final name = params['name'];
    final args = params['arguments'] as Map<String, Object?>? ?? const {};
    for (final key in args.keys) {
      if (_forbiddenContextArgs.contains(key.toLowerCase())) {
        return _errorHttp(
          400,
          id,
          -32602,
          'Forbidden context argument rejected by guard: $key',
        );
      }
    }

    try {
      final result = switch (name) {
        'ir.inspect' => _toolIrInspect(args),
        'ir.validate' => _toolIrValidate(args),
        'ir.allocate_key' => _toolIrAllocateKey(args),
        'ir.add_node' => _toolIrAddNode(args),
        'ir.add_posting_rule' => _toolIrAddPostingRule(args),
        'ast.preview_patch' => _toolAstPatch(args, apply: false),
        'ast.apply_patch' => _toolAstPatch(args, apply: true),
        'query.compile_dsl' => _toolCompileDsl(args),
        'module.validate' => _toolModuleValidate(),
        'module.diff_schema' => _toolDiffSchema(args),
        _ => null,
      };
      if (result == null) {
        return _errorHttp(400, id, -32601, 'Unknown dev tool: $name');
      }
      return _okHttp(id, {
        'content': [
          {'type': 'text', 'text': jsonEncode(result)},
        ],
        'structuredContent': result,
        'isError': false,
      });
    } on Exception catch (error) {
      return _okHttp(id, {
        'content': [
          {'type': 'text', 'text': error.toString()},
        ],
        'isError': true,
      });
    }
  }

  Map<String, Object?> _toolIrInspect(Map<String, Object?> args) {
    final kindFilter = args['kind'] as String?;
    final nodes = [
      for (final node in _bundle.nodes)
        if (kindFilter == null || node.kind.wireValue == kindFilter)
          node.toJson(),
    ];
    return {
      'moduleId': _bundle.moduleId,
      'nodeCount': nodes.length,
      'nodes': nodes,
      'ledgerEntries': _bundle.ledger.entries.length,
    };
  }

  Map<String, Object?> _toolIrValidate(Map<String, Object?> args) {
    final target =
        (args['bundle'] is Map<String, Object?>
              ? AxiomaIrBundle.fromJson(args['bundle']! as Map<String, Object?>)
              : _bundle)
          ..validate();
    return {'valid': true, 'nodeCount': target.nodes.length};
  }

  Map<String, Object?> _toolIrAllocateKey(Map<String, Object?> args) {
    final updatedLedger = _bundle.ledger.upsert(
      ulid: args['ulid']! as String,
      moduleShort: _bundle.moduleShort,
      kind: IrKind.fromWire(args['kind']! as String),
      logicalName: args['logicalName']! as String,
    );
    _bundle = AxiomaIrBundle(
      moduleId: _bundle.moduleId,
      moduleShort: _bundle.moduleShort,
      moduleVersion: _bundle.moduleVersion,
      ledger: updatedLedger,
      nodes: _bundle.nodes,
      publishGates: _bundle.publishGates,
    );
    return updatedLedger.entries[args['ulid']! as String]!.toJson();
  }

  Map<String, Object?> _toolIrAddNode(Map<String, Object?> args) {
    final node = AxiomaIrNode.fromJson(args['node']! as Map<String, Object?>);
    final updatedLedger = _bundle.ledger.upsert(
      ulid: node.ulid,
      moduleShort: _bundle.moduleShort,
      kind: node.kind,
      logicalName: node.logicalName,
    );
    final next = AxiomaIrBundle(
      moduleId: _bundle.moduleId,
      moduleShort: _bundle.moduleShort,
      moduleVersion: _bundle.moduleVersion,
      ledger: updatedLedger,
      nodes: [..._bundle.nodes, node],
      publishGates: _bundle.publishGates,
    )..validate();
    _bundle = next;
    return {
      'addedUlid': node.ulid,
      'physicalKey': updatedLedger.entries[node.ulid]!.key,
    };
  }

  Map<String, Object?> _toolIrAddPostingRule(Map<String, Object?> args) {
    final docUlid = args['documentUlid']! as String;
    final rule = DeclarativePostingRule.fromJson(
      args['rule']! as Map<String, Object?>,
    );
    final updatedNodes = <AxiomaIrNode>[];
    var found = false;
    for (final node in _bundle.nodes) {
      if (node.ulid == docUlid && node is DocumentNode) {
        found = true;
        updatedNodes.add(
          DocumentNode(
            ulid: node.ulid,
            logicalName: node.logicalName,
            fields: node.fields,
            lines: node.lines,
            postingRules: [...node.postingRules, rule],
            proCodeHook: node.proCodeHook,
            storageTier: node.storageTier,
          ),
        );
      } else {
        updatedNodes.add(node);
      }
    }
    if (!found) {
      throw IrValidationException('DocumentNode not found: $docUlid');
    }
    final next = AxiomaIrBundle(
      moduleId: _bundle.moduleId,
      moduleShort: _bundle.moduleShort,
      moduleVersion: _bundle.moduleVersion,
      ledger: _bundle.ledger,
      nodes: updatedNodes,
      publishGates: _bundle.publishGates,
    )..validate();
    _bundle = next;
    return {'documentUlid': docUlid, 'ruleId': rule.ruleId};
  }

  Map<String, Object?> _toolAstPatch(
    Map<String, Object?> args, {
    required bool apply,
  }) {
    final filePath = args['filePath']! as String;
    final source = _dartSources[filePath];
    if (source == null) {
      throw AstPatchException('Source file not registered: $filePath');
    }
    final patch = _astPatcher.upsertFieldGetterEntry(
      source: source,
      targetClass: args['targetClass']! as String,
      fieldEntryCode: args['fieldEntryCode']! as String,
    );
    if (apply && patch.changed) {
      _dartSources[filePath] = patch.patchedSource;
    }
    return {
      'applied': apply && patch.changed,
      'changed': patch.changed,
      'discoveredClasses': patch.discoveredClasses,
      'patchedSource': patch.patchedSource,
    };
  }

  Map<String, Object?> _toolCompileDsl(Map<String, Object?> args) {
    var query = SourceQuery.fromHeader<Map<String, Object?>>(
      args['sourceName']! as String,
    );
    final cols = args['columns'] as List<Object?>?;
    if (cols != null) {
      query = query.selectColumns(cols.cast<String>());
    }
    final asOf = args['asOfUtc'] as String?;
    if (asOf != null) {
      query = query.asOf(DateTime.parse(asOf).toUtc());
    }
    final childAggs = args['childAggregates'] as List<Object?>? ?? const [];
    for (final raw in childAggs.cast<Map<String, Object?>>()) {
      query = query.withChildAggregates(
        childCollection: raw['childCollection']! as String,
        foreignKeyField: raw['foreignKeyField']! as String,
        sourceField: raw['sourceField']! as String,
        alias: raw['alias']! as String,
        op: ChildAggregateOp.values.firstWhere(
          (o) => o.name == raw['op'] || o.sqlKeyword == (raw['op'] as String?),
        ),
      );
    }
    return query.buildAst().toJson();
  }

  Map<String, Object?> _toolModuleValidate() {
    _bundle.validate();
    return {
      'valid': true,
      'moduleId': _bundle.moduleId,
      'nodeCount': _bundle.nodes.length,
    };
  }

  Map<String, Object?> _toolDiffSchema(Map<String, Object?> args) {
    final prev = AxiomaIrBundle.fromJson(
      args['previousBundle']! as Map<String, Object?>,
    );
    final prevKeys = prev.ledger.entries.keys.toSet();
    final curKeys = _bundle.ledger.entries.keys.toSet();
    return {
      'addedUlids': curKeys.difference(prevKeys).toList()..sort(),
      'removedUlids': prevKeys.difference(curKeys).toList()..sort(),
    };
  }

  DevMcpHttpResponse _okHttp(Object? id, Map<String, Object?> result) =>
      DevMcpHttpResponse(
        statusCode: 200,
        headers: const {
          'content-type': 'application/json',
          'mcp-protocol-version': protocolVersion,
        },
        body: {'jsonrpc': '2.0', 'id': id, 'result': result},
      );

  DevMcpHttpResponse _errorHttp(
    int statusCode,
    Object? id,
    int code,
    String message,
  ) => DevMcpHttpResponse(
    statusCode: statusCode,
    headers: const {
      'content-type': 'application/json',
      'mcp-protocol-version': protocolVersion,
    },
    body: {
      'jsonrpc': '2.0',
      'id': id,
      'error': {'code': code, 'message': message},
    },
  );
}
