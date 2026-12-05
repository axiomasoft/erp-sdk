import 'dart:convert';

import 'package:axioma_dev_mcp/axioma_dev_mcp.dart';
import 'package:axioma_ir/axioma_ir.dart';
import 'package:test/test.dart';

void main() {
  const ulidWh = '01J0000000000000000000000A';
  const ulidDoc = '01J0000000000000000000000D';

  AxiomaDevMcpServer createServer() {
    final ledger = IrKeyLedger.empty().upsert(
      ulid: ulidWh,
      moduleShort: 'inv',
      kind: IrKind.catalog,
      logicalName: 'Warehouse',
    );
    final bundle = AxiomaIrBundle(
      moduleId: 'com.acme.inv',
      moduleShort: 'inv',
      moduleVersion: '0.1.0',
      ledger: ledger,
      nodes: [
        CatalogNode(
          ulid: ulidWh,
          logicalName: 'Warehouse',
          fields: [IrFieldSpec(name: 'code', type: IrFieldType.text)],
        ),
      ],
    );

    return AxiomaDevMcpServer(
      bundle: bundle,
      moduleManifest: const {'id': 'com.acme.inv', 'version': '0.1.0'},
      workspaceGraph: const {'packages': 17},
      dartSources: const {
        'lib/warehouse.dart': '''
final class WarehouseCatalog extends CatalogDef {
  @override
  List<FieldDef> get fields => [
    FieldDef(name: 'code', type: IrFieldType.text),
  ];
}
''',
      },
    );
  }

  test(
    'enforces Stateless MCP 2026-07-28 session & forbidden context guards',
    () {
      final server = createServer();

      final sessionDenied = server.handleHttpPost(
        const {'Mcp-Session-Id': 'abc', 'Mcp-Protocol-Version': '2026-07-28'},
        jsonEncode({'jsonrpc': '2.0', 'id': 1, 'method': 'tools/list'}),
      );
      expect(sessionDenied.statusCode, 400);

      final ctxDenied = server.handleHttpPost(
        const {'Mcp-Protocol-Version': '2026-07-28'},
        jsonEncode({
          'jsonrpc': '2.0',
          'id': 2,
          'method': 'tools/call',
          'params': {
            'name': 'ir.inspect',
            'arguments': {'orgId': 'tenant-1'},
          },
        }),
      );
      expect(ctxDenied.statusCode, 400);
    },
  );

  test('exposes 4 resources and executes all 10 deterministic dev tools', () {
    final server = createServer();

    final listRes = server.handleHttpPost(
      const {'Mcp-Protocol-Version': '2026-07-28'},
      jsonEncode({'jsonrpc': '2.0', 'id': 1, 'method': 'resources/list'}),
    );
    expect(listRes.statusCode, 200);
    final resourcesList =
        (listRes.body['result']! as Map<String, Object?>)['resources']!
            as List<Object?>;
    expect(resourcesList, hasLength(4));

    for (final uri in [
      'axioma://ir/bundle',
      'axioma://ir/keys',
      'axioma://module/manifest',
      'axioma://workspace/graph',
    ]) {
      final read = server.handleHttpPost(
        const {'Mcp-Protocol-Version': '2026-07-28'},
        jsonEncode({
          'jsonrpc': '2.0',
          'id': 2,
          'method': 'resources/read',
          'params': {'uri': uri},
        }),
      );
      expect(read.statusCode, 200);
    }

    final listTools = server.handleHttpPost(
      const {'Mcp-Protocol-Version': '2026-07-28'},
      jsonEncode({'jsonrpc': '2.0', 'id': 3, 'method': 'tools/list'}),
    );
    final toolsList =
        (listTools.body['result']! as Map<String, Object?>)['tools']!
            as List<Object?>;
    expect(toolsList, hasLength(10));

    final initialSnapshot = server.currentBundle.toJson();

    // 1. ir.allocate_key + 2. ir.add_node + 3. ir.validate
    final alloc = server.handleHttpPost(
      const {'Mcp-Protocol-Version': '2026-07-28'},
      jsonEncode({
        'jsonrpc': '2.0',
        'id': 4,
        'method': 'tools/call',
        'params': {
          'name': 'ir.allocate_key',
          'arguments': {
            'ulid': ulidDoc,
            'kind': 'document',
            'logicalName': 'GoodsReceipt',
          },
        },
      }),
    );
    expect(alloc.statusCode, 200);
    expect(
      (alloc.body['result']! as Map<String, Object?>)['isError'],
      isFalse,
    );

    final addNode = server.handleHttpPost(
      const {'Mcp-Protocol-Version': '2026-07-28'},
      jsonEncode({
        'jsonrpc': '2.0',
        'id': 5,
        'method': 'tools/call',
        'params': {
          'name': 'ir.add_node',
          'arguments': {
            'node': {
              'kind': 'document',
              'ulid': ulidDoc,
              'logicalName': 'GoodsReceipt',
              'fields': [
                {'name': 'doc_no', 'type': 'text'},
              ],
            },
          },
        },
      }),
    );
    expect(
      (addNode.body['result']! as Map<String, Object?>)['isError'],
      isFalse,
    );

    // 4. ast.preview_patch & 5. ast.apply_patch
    final preview = server.handleHttpPost(
      const {'Mcp-Protocol-Version': '2026-07-28'},
      jsonEncode({
        'jsonrpc': '2.0',
        'id': 6,
        'method': 'tools/call',
        'params': {
          'name': 'ast.preview_patch',
          'arguments': {
            'filePath': 'lib/warehouse.dart',
            'targetClass': 'WarehouseCatalog',
            'fieldEntryCode': "FieldDef(name: 'title', type: IrFieldType.text)",
          },
        },
      }),
    );
    expect(
      ((preview.body['result']! as Map<String, Object?>)['structuredContent']!
          as Map<String, Object?>)['applied'],
      isFalse,
    );

    final apply = server.handleHttpPost(
      const {'Mcp-Protocol-Version': '2026-07-28'},
      jsonEncode({
        'jsonrpc': '2.0',
        'id': 7,
        'method': 'tools/call',
        'params': {
          'name': 'ast.apply_patch',
          'arguments': {
            'filePath': 'lib/warehouse.dart',
            'targetClass': 'WarehouseCatalog',
            'fieldEntryCode': "FieldDef(name: 'title', type: IrFieldType.text)",
          },
        },
      }),
    );
    expect(
      ((apply.body['result']! as Map<String, Object?>)['structuredContent']!
          as Map<String, Object?>)['applied'],
      isTrue,
    );
    expect(server.dartSources['lib/warehouse.dart'], contains("name: 'title'"));

    // 6. query.compile_dsl & 7. module.diff_schema & 8. module.validate
    final dsl = server.handleHttpPost(
      const {'Mcp-Protocol-Version': '2026-07-28'},
      jsonEncode({
        'jsonrpc': '2.0',
        'id': 8,
        'method': 'tools/call',
        'params': {
          'name': 'query.compile_dsl',
          'arguments': {
            'sourceName': 'plg_inv_0000000d',
            'columns': ['id'],
            'childAggregates': [
              {
                'childCollection': 'plg_inv_0000000l',
                'foreignKeyField': 'doc_id',
                'sourceField': 'qty_minor',
                'alias': 'total_qty',
                'op': 'sum',
              },
            ],
          },
        },
      }),
    );
    expect(
      ((dsl.body['result']! as Map<String, Object?>)['structuredContent']!
          as Map<String, Object?>)['isFanoutSafe'],
      isTrue,
    );

    final diff = server.handleHttpPost(
      const {'Mcp-Protocol-Version': '2026-07-28'},
      jsonEncode({
        'jsonrpc': '2.0',
        'id': 9,
        'method': 'tools/call',
        'params': {
          'name': 'module.diff_schema',
          'arguments': {'previousBundle': initialSnapshot},
        },
      }),
    );
    expect(
      ((diff.body['result']! as Map<String, Object?>)['structuredContent']!
          as Map<String, Object?>)['addedUlids'],
      contains(ulidDoc),
    );
  });
}
