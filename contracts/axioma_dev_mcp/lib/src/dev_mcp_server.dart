import 'dart:convert';

import 'package:axioma_contracts/axioma_contracts.dart';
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

  /// HTTP status code (`200`, `400`, `405`, `413`).
  final int statusCode;

  /// HTTP response headers (`Mcp-Protocol-Version`, `Content-Type`, etc.).
  final Map<String, String> headers;

  /// JSON response payload.
  final Map<String, Object?> body;
}

/// Resource descriptor exposed over MCP `resources/list` and
/// `resources/templates/list`.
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

  /// Media type (`application/json` or `text/markdown`).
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

  /// Canonical ADR-059 tool name.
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

/// Optional host callback syncing updated IR into source/workspace files
/// without coupling `axioma_dev_mcp` to `axioma_cli`.
typedef DevMcpIrSyncHandler =
    Map<String, Object?> Function(AxiomaIrBundle bundle);

/// Stateless MCP 2026-07-28 local developer server conforming to ADR-059
/// (4 `axioma://*` resources and 10 deterministic Studio/SDK tools; zero
/// dependency on `axioma_cli`).
final class AxiomaDevMcpServer {
  /// Creates a dev MCP server anchored to an initial [AxiomaIrBundle],
  /// optional core catalog metadata, SDK documentation topics, and workspace
  /// diagnostics.
  AxiomaDevMcpServer({
    required this._bundle,
    Map<String, String> sdkDocs = const {},
    List<Map<String, Object?>> coreEntities = const [],
    List<String> extensionSlots = const [
      '#ext_fields',
      '#plugin_tabs',
      'header.actions',
    ],
    Map<String, Object?>? lastPlaygroundError,
    this.onSyncStudioIr,
  }) : _sdkDocs = Map<String, String>.from(sdkDocs),
       _coreEntities = List<Map<String, Object?>>.unmodifiable(coreEntities),
       _extensionSlots = List<String>.unmodifiable(extensionSlots),
       _lastPlaygroundError = lastPlaygroundError == null
           ? null
           : Map<String, Object?>.unmodifiable(lastPlaygroundError);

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

  static const Set<String> _dashNameMethods = {
    'initialize',
    'server/discover',
    'resources/list',
    'resources/templates/list',
    'tools/list',
  };

  /// The 4 normative `axioma://*` resources mandated by ADR-059.
  static const List<DevMcpResource> resources = [
    DevMcpResource(
      uri: 'axioma://sdk/docs/{topic}',
      name: 'sdk_docs',
      description: 'Axioma SDK 2.0 documentation topics by identifier',
      mimeType: 'text/markdown',
    ),
    DevMcpResource(
      uri: 'axioma://core/catalog-and-slots',
      name: 'core_catalog_and_slots',
      description: 'Host core entities and approved AXF extension slots',
      mimeType: 'application/json',
    ),
    DevMcpResource(
      uri: 'axioma://workspace/ir-snapshot',
      name: 'workspace_ir_snapshot',
      description: 'Active AxiomaIR v2.0 canonical bundle snapshot',
      mimeType: 'application/json',
    ),
    DevMcpResource(
      uri: 'axioma://playground/last-error',
      name: 'playground_last_error',
      description: 'Most recent local Studio playground diagnostic error',
      mimeType: 'application/json',
    ),
  ];

  /// The 10 normative developer tools mandated by ADR-059.
  static const List<DevMcpToolDescriptor> tools = [
    DevMcpToolDescriptor(
      name: 'list_core_entities',
      description: 'List host core entities and keys available for references.',
      inputSchema: {
        'type': 'object',
        'additionalProperties': false,
        'properties': {
          'prefix': {'type': 'string'},
        },
      },
    ),
    DevMcpToolDescriptor(
      name: 'inspect_extension_slots',
      description: 'Inspect declared extension slots and bindings.',
      inputSchema: {
        'type': 'object',
        'additionalProperties': false,
        'properties': {
          'route': {'type': 'string'},
        },
      },
    ),
    DevMcpToolDescriptor(
      name: 'scaffold_catalog',
      description: 'Add a CatalogNode and register its UUIDv7 in IrKeyLedger.',
      inputSchema: {
        'type': 'object',
        'additionalProperties': false,
        'required': ['irUid', 'key', 'fields'],
        'properties': {
          'irUid': {'type': 'string'},
          'key': {'type': 'string'},
          'temporalMode': {'type': 'string'},
          'hierarchyMode': {'type': 'string'},
          'codePrefix': {'type': 'string'},
          'codeDigits': {'type': 'integer'},
          'fields': {'type': 'array'},
        },
      },
    ),
    DevMcpToolDescriptor(
      name: 'scaffold_document',
      description:
          'Add a DocumentNode (headers, lineCollections, postingRules) and register UUIDv7 keys.',
      inputSchema: {
        'type': 'object',
        'additionalProperties': false,
        'required': ['irUid', 'key', 'headerFields'],
        'properties': {
          'irUid': {'type': 'string'},
          'key': {'type': 'string'},
          'numeratorPolicy': {'type': 'string'},
          'headerFields': {'type': 'array'},
          'lineCollections': {'type': 'array'},
          'postingRules': {'type': 'array'},
        },
      },
    ),
    DevMcpToolDescriptor(
      name: 'validate_axf_budget',
      description:
          'Verify AXF 2D composition limits (maxNestingDepth<=2, primaryActionCount<=1, allowed slots).',
      inputSchema: {
        'type': 'object',
        'additionalProperties': false,
        'properties': {
          'page': {'type': 'object'},
        },
      },
    ),
    DevMcpToolDescriptor(
      name: 'explain_query_plan',
      description:
          'Compile a fan-out-safe bitemporal SourceQuery DSL plan into deterministic AST.',
      inputSchema: {
        'type': 'object',
        'additionalProperties': false,
        'required': ['sourceName'],
        'properties': {
          'sourceName': {'type': 'string'},
          'columns': {'type': 'array'},
          'validAt': {'type': 'string'},
          'knowledgeAt': {'type': 'string'},
          'childAggregates': {'type': 'array'},
        },
      },
    ),
    DevMcpToolDescriptor(
      name: 'preview_typst_print',
      description:
          'Validate and render a Typst PDF/A print template preview descriptor.',
      inputSchema: {
        'type': 'object',
        'additionalProperties': false,
        'required': ['templateKey', 'typstSourcePath'],
        'properties': {
          'templateKey': {'type': 'string'},
          'typstSourcePath': {'type': 'string'},
          'pdfProfile': {'type': 'string'},
        },
      },
    ),
    DevMcpToolDescriptor(
      name: 'sync_studio_ir',
      description:
          'Validate and apply an updated AxiomaIR v2.0 bundle snapshot via host callback.',
      inputSchema: {
        'type': 'object',
        'additionalProperties': false,
        'properties': {
          'bundle': {'type': 'object'},
        },
      },
    ),
    DevMcpToolDescriptor(
      name: 'run_contract_tests',
      description:
          'Execute deterministic IR & ledger invariant verification across current bundle.',
      inputSchema: {
        'type': 'object',
        'additionalProperties': false,
        'properties': {
          'verifyAttestationHash': {'type': 'boolean'},
        },
      },
    ),
    DevMcpToolDescriptor(
      name: 'verify_release_compat',
      description:
          'Verify additive key compatibility between previous and current AxiomaIR v2.0 bundles.',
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
  final Map<String, String> _sdkDocs;
  final List<Map<String, Object?>> _coreEntities;
  final List<String> _extensionSlots;
  Map<String, Object?>? _lastPlaygroundError;

  /// Optional host sync handler decoupling codegen CLI tools from dev MCP.
  final DevMcpIrSyncHandler? onSyncStudioIr;

  /// Current active IR bundle.
  AxiomaIrBundle get currentBundle => _bundle;

  /// Handles arbitrary HTTP method routing enforcing Stateless MCP
  /// (`POST`-only, `405 Allow: POST` on `GET`/`DELETE`).
  DevMcpHttpResponse handleHttpRequest({
    required String httpMethod,
    required Map<String, String> headers,
    required String bodyJson,
  }) {
    final upper = httpMethod.toUpperCase();
    if (upper != 'POST') {
      return DevMcpHttpResponse(
        statusCode: 405,
        headers: const {
          'allow': 'POST',
          'content-type': 'application/json',
          'mcp-protocol-version': protocolVersion,
        },
        body: {
          'jsonrpc': '2.0',
          'id': null,
          'error': {
            'code': -32600,
            'message': 'Stateless MCP only allows POST ($upper rejected)',
          },
        },
      );
    }
    return handleHttpPost(headers, bodyJson);
  }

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
        -32022,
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
    final rawParams = decoded['params'];
    if (rawParams != null && rawParams is! Map<String, Object?>) {
      return _errorHttp(400, id, -32602, 'JSON-RPC params must be an object');
    }
    final params = rawParams as Map<String, Object?>? ?? const <String, Object?>{};
    if (method is! String) {
      return _errorHttp(400, id, -32600, 'Missing method');
    }

    final mcpMethod = normalizedHeaders['mcp-method'];
    if (mcpMethod != null && mcpMethod != method) {
      return _errorHttp(
        400,
        id,
        -32020,
        'Mcp-Method header mismatch: $mcpMethod != $method',
      );
    }
    final mcpName = normalizedHeaders['mcp-name'];
    if (mcpName != null) {
      if (_dashNameMethods.contains(method) && mcpName != '-') {
        return _errorHttp(
          400,
          id,
          -32020,
          'Mcp-Name header must be "-" for $method',
        );
      }
      if (method == 'tools/call' && mcpName != params['name']) {
        return _errorHttp(
          400,
          id,
          -32020,
          'Mcp-Name header mismatch for tools/call: $mcpName',
        );
      }
      if (method == 'resources/read' && mcpName != params['uri']) {
        return _errorHttp(
          400,
          id,
          -32020,
          'Mcp-Name header mismatch for resources/read: $mcpName',
        );
      }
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
      'server/discover' => _okHttp(id, {
        'protocolVersion': protocolVersion,
        'serverInfo': {'name': 'axioma_dev_mcp', 'version': '0.1.0'},
        'resources': [for (final r in resources) r.toJson()],
        'tools': [for (final t in tools) t.toJson()],
      }),
      'resources/list' => _okHttp(id, {
        'resources': [for (final r in resources) r.toJson()],
      }),
      'resources/templates/list' => _okHttp(id, {
        'resourceTemplates': [
          {
            'uriTemplate': 'axioma://sdk/docs/{topic}',
            'name': 'sdk_docs',
            'description': 'Axioma SDK 2.0 documentation topics by identifier',
            'mimeType': 'text/markdown',
          },
        ],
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
    if (uri is! String) {
      return _errorHttp(400, id, -32602, 'Missing resource URI');
    }
    if (uri.startsWith('axioma://sdk/docs/')) {
      final topic = uri.substring('axioma://sdk/docs/'.length);
      final markdown = _sdkDocs[topic];
      if (markdown == null) {
        return _errorHttp(400, id, -32602, 'Unknown SDK docs topic: $topic');
      }
      return _okHttp(id, {
        'contents': [
          {
            'uri': uri,
            'mimeType': 'text/markdown',
            'text': markdown,
          },
        ],
      });
    }

    final Object? payload = switch (uri) {
      'axioma://core/catalog-and-slots' => {
        'coreEntities': _coreEntities,
        'extensionSlots': _extensionSlots,
      },
      'axioma://workspace/ir-snapshot' => _bundle.toJson(),
      'axioma://playground/last-error' =>
        _lastPlaygroundError ?? const {'status': 'clean', 'error': null},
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
    if (name is! String) {
      return _errorHttp(400, id, -32602, 'Tool name must be a string');
    }
    final rawArgs = params['arguments'];
    if (rawArgs != null && rawArgs is! Map<String, Object?>) {
      return _errorHttp(400, id, -32602, 'Tool arguments must be an object');
    }
    final args = rawArgs as Map<String, Object?>? ?? const {};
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
        'list_core_entities' => _toolListCoreEntities(args),
        'inspect_extension_slots' => _toolInspectExtensionSlots(args),
        'scaffold_catalog' => _toolScaffoldCatalog(args),
        'scaffold_document' => _toolScaffoldDocument(args),
        'validate_axf_budget' => _toolValidateAxfBudget(args),
        'explain_query_plan' => _toolExplainQueryPlan(args),
        'preview_typst_print' => _toolPreviewTypstPrint(args),
        'sync_studio_ir' => _toolSyncStudioIr(args),
        'run_contract_tests' => _toolRunContractTests(args),
        'verify_release_compat' => _toolVerifyReleaseCompat(args),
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
    } on Object catch (error) {
      _lastPlaygroundError = {'tool': name, 'error': error.toString()};
      return _okHttp(id, {
        'content': [
          {'type': 'text', 'text': error.toString()},
        ],
        'isError': true,
      });
    }
  }

  Map<String, Object?> _toolListCoreEntities(Map<String, Object?> args) {
    final prefix = args['prefix'] as String?;
    final entities = [
      for (final e in _coreEntities)
        if (prefix == null ||
            (e['name'] as String? ?? '').startsWith(prefix))
          e,
    ];
    return {'entities': entities, 'count': entities.length};
  }

  Map<String, Object?> _toolInspectExtensionSlots(Map<String, Object?> args) {
    final route = args['route'] as String?;
    final pages = [
      for (final p in _bundle.pages)
        if (route == null || p.route == route) p.toJson(),
    ];
    return {'extensionSlots': _extensionSlots, 'pages': pages};
  }

  Map<String, Object?> _toolScaffoldCatalog(Map<String, Object?> args) {
    final irUid = args['irUid']! as String;
    final key = args['key']! as String;
    final rawFields = args['fields']! as List<Object?>;
    final fields = [
      for (final f in rawFields)
        IrFieldSpec.fromJson(f! as Map<String, Object?>),
    ];
    final catalog = CatalogNode(
      irUid: irUid,
      key: key,
      temporalMode: args['temporalMode'] is String
          ? CatalogTemporalMode.fromWire(args['temporalMode']! as String)
          : CatalogTemporalMode.none,
      hierarchyMode: args['hierarchyMode'] is String
          ? CatalogHierarchyMode.fromWire(args['hierarchyMode']! as String)
          : CatalogHierarchyMode.flat,
      codePolicy: CodePolicySpec(
        prefix: args['codePrefix'] as String? ?? 'CAT-',
        digits: args['codeDigits'] as int? ?? 5,
      ),
      fields: fields,
    );
    var ledger = _bundle.keyLedger.upsert(
      irUid: catalog.irUid,
      kind: IrKind.catalog,
      symbol: catalog.key,
    );
    for (final f in fields) {
      ledger = ledger.upsert(
        irUid: f.irUid,
        kind: IrKind.field,
        symbol: f.key,
        parentUid: catalog.irUid,
      );
    }
    _bundle = _rebuildWith(
      keyLedger: ledger,
      catalogs: [..._bundle.catalogs, catalog],
    );
    return {'addedIrUid': catalog.irUid, 'key': catalog.key};
  }

  Map<String, Object?> _toolScaffoldDocument(Map<String, Object?> args) {
    final irUid = args['irUid']! as String;
    final key = args['key']! as String;
    final headerFields = [
      for (final f in args['headerFields']! as List<Object?>)
        IrFieldSpec.fromJson(f! as Map<String, Object?>),
    ];
    final lineCollections = [
      for (final lc in (args['lineCollections'] as List<Object?>? ?? const []))
        LineCollectionSpec.fromJson(lc! as Map<String, Object?>),
    ];
    final postingRules = [
      for (final r in (args['postingRules'] as List<Object?>? ?? const []))
        DeclarativePostingRule.fromJson(r! as Map<String, Object?>),
    ];
    final doc = DocumentNode(
      irUid: irUid,
      key: key,
      numeratorPolicy:
          args['numeratorPolicy'] as String? ?? 'late_bound_gapless_year',
      headerFields: headerFields,
      lineCollections: lineCollections,
      postingRules: postingRules,
    );
    var ledger = _bundle.keyLedger.upsert(
      irUid: doc.irUid,
      kind: IrKind.document,
      symbol: doc.key,
    );
    for (final f in headerFields) {
      ledger = ledger.upsert(
        irUid: f.irUid,
        kind: IrKind.field,
        symbol: f.key,
        parentUid: doc.irUid,
      );
    }
    for (final lc in lineCollections) {
      ledger = ledger.upsert(
        irUid: lc.irUid,
        kind: IrKind.lineCollection,
        symbol: lc.key,
        parentUid: doc.irUid,
      );
      for (final f in lc.fields) {
        ledger = ledger.upsert(
          irUid: f.irUid,
          kind: IrKind.field,
          symbol: f.key,
          parentUid: lc.irUid,
        );
      }
    }
    for (var i = 0; i < postingRules.length; i++) {
      final r = postingRules[i];
      ledger = ledger.upsert(
        irUid: r.irUid,
        kind: IrKind.postingRule,
        symbol: 'rule_${i + 1}_${r.bookCode}',
        parentUid: doc.irUid,
      );
    }
    _bundle = _rebuildWith(
      keyLedger: ledger,
      documents: [..._bundle.documents, doc],
    );
    return {'addedIrUid': doc.irUid, 'key': doc.key};
  }

  Map<String, Object?> _toolValidateAxfBudget(Map<String, Object?> args) {
    final pageArg = args['page'];
    if (pageArg is Map<String, Object?>) {
      final page = PageNode.fromJson(pageArg);
      return {'valid': true, 'route': page.route};
    }
    for (final p in _bundle.pages) {
      PageNode.fromJson(p.toJson());
    }
    return {'valid': true, 'pageCount': _bundle.pages.length};
  }

  Map<String, Object?> _toolExplainQueryPlan(Map<String, Object?> args) {
    var query = SourceQuery.fromHeader<Map<String, Object?>>(
      args['sourceName']! as String,
    );
    final cols = args['columns'] as List<Object?>?;
    if (cols != null) {
      query = query.selectColumns(cols.cast<String>());
    }
    final validAtStr = args['validAt'] as String?;
    final knowledgeAtStr = args['knowledgeAt'] as String?;
    if (validAtStr != null) {
      query = query.asOf(
        BusinessDate.parse(validAtStr),
        knowledgeAt: knowledgeAtStr != null
            ? DateTime.parse(knowledgeAtStr).toUtc()
            : null,
      );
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

  Map<String, Object?> _toolPreviewTypstPrint(Map<String, Object?> args) {
    final spec = PrintTemplateSpec(
      key: args['templateKey']! as String,
      typstSourcePath: args['typstSourcePath']! as String,
      pdfProfile: args['pdfProfile'] as String? ?? 'PDF_A_2U',
    );
    return {'previewReady': true, 'template': spec.toJson()};
  }

  Map<String, Object?> _toolSyncStudioIr(Map<String, Object?> args) {
    final bundleMap = args['bundle'];
    final target = bundleMap is Map<String, Object?>
        ? (AxiomaIrBundle.fromJson(bundleMap)..validate())
        : (_bundle..validate());
    final hookResult = onSyncStudioIr?.call(target);
    if (hookResult != null &&
        (hookResult['synced'] == false ||
            hookResult['applied'] == false ||
            hookResult['ok'] == false)) {
      throw StateError(
        'Host rejected sync_studio_ir: ${hookResult['error'] ?? hookResult}',
      );
    }
    _bundle = target;
    return {
      'synced': true,
      'moduleKey': target.moduleKey,
      'bundleAstSha256': target.publishGates.attestation.bundleAstSha256,
      if (hookResult != null) 'hostSync': hookResult,
    };
  }

  Map<String, Object?> _toolRunContractTests(Map<String, Object?> args) {
    final verifyHash = args['verifyAttestationHash'] as bool? ?? true;
    _bundle.validate(verifyAttestationHash: verifyHash);
    return {
      'passed': true,
      'moduleKey': _bundle.moduleKey,
      'nodeCount': _bundle.allNodes.length,
    };
  }

  Map<String, Object?> _toolVerifyReleaseCompat(Map<String, Object?> args) {
    final prev = AxiomaIrBundle.fromJson(
      args['previousBundle']! as Map<String, Object?>,
    );
    final breaking = <String>[];
    for (final entry in prev.keyLedger.entries.entries) {
      final cur = _bundle.keyLedger.entries[entry.key];
      if (cur == null) {
        breaking.add('Missing ledger irUid: ${entry.key}');
      } else if (cur.kind != entry.value.kind) {
        breaking.add(
          'Kind changed for ${entry.key}: ${entry.value.kind.wireValue} -> '
          '${cur.kind.wireValue}',
        );
      } else if (entry.value.state == IrKeyState.retiredTombstone &&
          cur.state != IrKeyState.retiredTombstone) {
        breaking.add('Unretired tombstone ${entry.key}');
      }
    }
    return {'compatible': breaking.isEmpty, 'breakingChanges': breaking};
  }

  AxiomaIrBundle _rebuildWith({
    IrKeyLedger? keyLedger,
    List<CatalogNode>? catalogs,
    List<DocumentNode>? documents,
  }) => AxiomaIrBundle.withComputedAttestation(
    moduleKey: _bundle.moduleKey,
    version: _bundle.version,
    title: _bundle.title,
    storageTier: _bundle.storageTier,
    keyLedger: keyLedger ?? _bundle.keyLedger,
    verifiedAt: _bundle.publishGates.attestation.verifiedAt,
    verifierId: _bundle.publishGates.attestation.verifierId,
    catalogs: catalogs ?? _bundle.catalogs,
    documents: documents ?? _bundle.documents,
    accumulationRegisters: _bundle.accumulationRegisters,
    infoRegisters: _bundle.infoRegisters,
    calculationRegisters: _bundle.calculationRegisters,
    reports: _bundle.reports,
    roles: _bundle.roles,
    pages: _bundle.pages,
    scenarios: _bundle.scenarios,
  )..validate(verifyAttestationHash: true);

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
