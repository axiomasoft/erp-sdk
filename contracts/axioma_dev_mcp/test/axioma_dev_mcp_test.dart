import 'dart:convert';

import 'package:axioma_dev_mcp/axioma_dev_mcp.dart';
import 'package:axioma_ir/axioma_ir.dart';
import 'package:test/test.dart';

void main() {
  const uidWh = '01963a90-1100-7000-8000-000000000001';
  const uidWhCode = '01963a90-1100-7000-8000-000000000002';
  const uidDoc = '01963a90-1100-7000-8000-000000000003';
  const uidDocNo = '01963a90-1100-7000-8000-000000000004';
  const uidLines = '01963a90-1100-7000-8000-000000000005';
  const uidQty = '01963a90-1100-7000-8000-000000000006';

  AxiomaDevMcpServer createServer() {
    final ledger = IrKeyLedger.empty()
        .upsert(irUid: uidWh, kind: IrKind.catalog, symbol: 'warehouse')
        .upsert(
          irUid: uidWhCode,
          kind: IrKind.field,
          symbol: 'code',
          parentUid: uidWh,
        );
    final bundle = AxiomaIrBundle.withComputedAttestation(
      moduleKey: 'acme.inv',
      version: '0.1.0',
      title: 'Inventory Sample',
      keyLedger: ledger,
      verifiedAt: DateTime.utc(2026, 7, 28, 12),
      catalogs: [
        CatalogNode(
          irUid: uidWh,
          key: 'warehouse',
          codePolicy: CodePolicySpec(prefix: 'WH-', digits: 5),
          fields: [
            IrFieldSpec(
              irUid: uidWhCode,
              key: 'code',
              kind: IrFieldType.text,
              indexed: true,
            ),
          ],
        ),
      ],
    );

    return AxiomaDevMcpServer(
      bundle: bundle,
      sdkDocs: const {'overview': '# Axioma SDK 2.0\nDeclarative IR modules.'},
      coreEntities: const [
        {'name': 'core_party', 'kind': 'core_entity'},
      ],
    );
  }

  test(
    'enforces Stateless MCP 2026-07-28 HTTP 405, header match, and forbidden '
    'context guards',
    () {
      final server = createServer();

      final getRejected = server.handleHttpRequest(
        httpMethod: 'GET',
        headers: const {'Mcp-Protocol-Version': '2026-07-28'},
        bodyJson: '',
      );
      expect(getRejected.statusCode, 405);
      expect(getRejected.headers['allow'], 'POST');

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
            'name': 'list_core_entities',
            'arguments': {'orgId': 'tenant-1'},
          },
        }),
      );
      expect(ctxDenied.statusCode, 400);
    },
  );

  test(
    'exposes exact ADR-059 4 resources and executes all 10 deterministic tools',
    () {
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
      expect(
        resourcesList.map((r) => (r! as Map<String, Object?>)['uri']),
        const [
          'axioma://sdk/docs/{topic}',
          'axioma://core/catalog-and-slots',
          'axioma://workspace/ir-snapshot',
          'axioma://playground/last-error',
        ],
      );

      for (final uri in [
        'axioma://sdk/docs/overview',
        'axioma://core/catalog-and-slots',
        'axioma://workspace/ir-snapshot',
        'axioma://playground/last-error',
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
      expect(
        toolsList.map((t) => (t! as Map<String, Object?>)['name']),
        const [
          'list_core_entities',
          'inspect_extension_slots',
          'scaffold_catalog',
          'scaffold_document',
          'validate_axf_budget',
          'explain_query_plan',
          'preview_typst_print',
          'sync_studio_ir',
          'run_contract_tests',
          'verify_release_compat',
        ],
      );

      final initialSnapshot = server.currentBundle.toJson();

      final scaffoldDoc = server.handleHttpPost(
        const {'Mcp-Protocol-Version': '2026-07-28'},
        jsonEncode({
          'jsonrpc': '2.0',
          'id': 4,
          'method': 'tools/call',
          'params': {
            'name': 'scaffold_document',
            'arguments': {
              'irUid': uidDoc,
              'key': 'goods_receipt',
              'headerFields': [
                {
                  'irUid': uidDocNo,
                  'key': 'doc_no',
                  'kind': 'text',
                  'required': true,
                  'readOnly': false,
                  'indexed': true,
                  'isSensitive': false,
                },
              ],
              'lineCollections': [
                {
                  'irUid': uidLines,
                  'key': 'lines',
                  'maxRows': 100,
                  'fields': [
                    {
                      'irUid': uidQty,
                      'key': 'qty_scaled11',
                      'kind': 'qty_scaled11',
                      'required': true,
                      'readOnly': false,
                      'indexed': false,
                      'isSensitive': false,
                    },
                  ],
                },
              ],
            },
          },
        }),
      );
      expect(
        (scaffoldDoc.body['result']! as Map<String, Object?>)['isError'],
        isFalse,
      );

      final dsl = server.handleHttpPost(
        const {'Mcp-Protocol-Version': '2026-07-28'},
        jsonEncode({
          'jsonrpc': '2.0',
          'id': 5,
          'method': 'tools/call',
          'params': {
            'name': 'explain_query_plan',
            'arguments': {
              'sourceName': 'goods_receipt',
              'columns': ['id'],
              'validAt': '2026-07-28',
              'childAggregates': [
                {
                  'childCollection': 'lines',
                  'foreignKeyField': 'doc_id',
                  'sourceField': 'qty_scaled11',
                  'alias': 'total_qty',
                  'op': 'SUM',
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

      final contracts = server.handleHttpPost(
        const {'Mcp-Protocol-Version': '2026-07-28'},
        jsonEncode({
          'jsonrpc': '2.0',
          'id': 6,
          'method': 'tools/call',
          'params': {'name': 'run_contract_tests', 'arguments': const {}},
        }),
      );
      expect(
        ((contracts.body['result']! as Map<String, Object?>)['structuredContent']!
            as Map<String, Object?>)['passed'],
        isTrue,
      );

      final compat = server.handleHttpPost(
        const {'Mcp-Protocol-Version': '2026-07-28'},
        jsonEncode({
          'jsonrpc': '2.0',
          'id': 7,
          'method': 'tools/call',
          'params': {
            'name': 'verify_release_compat',
            'arguments': {'previousBundle': initialSnapshot},
          },
        }),
      );
      expect(
        ((compat.body['result']! as Map<String, Object?>)['structuredContent']!
            as Map<String, Object?>)['compatible'],
        isTrue,
      );
    },
  );

  test(
    'sync_studio_ir does not update _bundle or ir-snapshot when '
    'onSyncStudioIr fails',
    () {
      final base = createServer();
      final originalBundle = base.currentBundle;
      final failingServer = AxiomaDevMcpServer(
        bundle: originalBundle,
        onSyncStudioIr: (_) => throw StateError('Host disk write failed'),
      );

      final updatedBundle = AxiomaIrBundle.withComputedAttestation(
        moduleKey: originalBundle.moduleKey,
        version: '0.2.0',
        title: 'Should Not Stick',
        keyLedger: originalBundle.keyLedger,
        verifiedAt: DateTime.utc(2026, 7, 29, 12),
        catalogs: originalBundle.catalogs,
      );

      final syncRes = failingServer.handleHttpPost(
        const {'Mcp-Protocol-Version': '2026-07-28'},
        jsonEncode({
          'jsonrpc': '2.0',
          'id': 99,
          'method': 'tools/call',
          'params': {
            'name': 'sync_studio_ir',
            'arguments': {'bundle': updatedBundle.toJson()},
          },
        }),
      );
      expect(
        (syncRes.body['result']! as Map<String, Object?>)['isError'],
        isTrue,
      );

      final snapshot = failingServer.handleHttpPost(
        const {'Mcp-Protocol-Version': '2026-07-28'},
        jsonEncode({
          'jsonrpc': '2.0',
          'id': 100,
          'method': 'resources/read',
          'params': {'uri': 'axioma://workspace/ir-snapshot'},
        }),
      );
      final text =
          (((snapshot.body['result']! as Map<String, Object?>)['contents']!
                      as List<Object?>)
                  .single!
              as Map<String, Object?>)['text']!
              as String;
      final snapshotJson = jsonDecode(text) as Map<String, Object?>;
      expect(snapshotJson['version'], '0.1.0');
      expect(failingServer.currentBundle.version, '0.1.0');
    },
  );
}
