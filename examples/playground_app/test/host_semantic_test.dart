import 'package:axioma_contracts/axioma_contracts.dart';
import 'package:axioma_data/axioma_data.dart';
import 'package:axioma_mcp/axioma_mcp.dart';
import 'package:axioma_ui/axioma_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:playground_app/playground_app.dart';

import 'support/host.dart';
import 'support/semantic_fixture.dart';

final class Query implements SemanticQuery {
  int calls = 0;
  bool denied = false;
  final List<Map<String, Object?>> requests = [];
  @override
  Future<Map<String, Object?>> describe() async => {
    'metrics': [
      {'key': 'total'},
    ],
  };
  @override
  Future<SemanticValidation> validate(
    SemanticRequest request,
    ActorContext actor,
  ) async => SemanticValidation(denied ? 'metric_access_denied' : null);
  @override
  Future<SemanticOutcome> run(
    SemanticRequest request,
    ActorContext actor,
  ) async {
    calls++;
    requests.add(request.toJson());
    return SemanticReject(denied ? 'metric_access_denied' : 'no_content');
  }
}

void main() {
  test(
    'SQLite semantic result and PDP denial are identical through human and MCP',
    () async {
      final fixture = await SemanticFixture.open();
      addTearDown(fixture.close);
      final h = HostFixture();
      final services = bindSemanticServices(
        fixture.query,
        explainTax: (_, _, _) async => {'trace': 'tax'},
        explainAccess: (_, _, _) async => {'trace': 'pdp'},
      );
      final human = SemanticCatalogClient(services);
      h.registry.registerTool(
        HostTool(
          name: 'query',
          permission: 'read',
          tier: ToolTier.readOnly,
          schema: const {
            'type': 'object',
            'additionalProperties': false,
            'properties': <String, Object?>{
              'metrics': <String, Object?>{
                'type': 'array',
                'items': <String, Object?>{'type': 'string'},
              },
              'timeRange': <String, Object?>{
                'type': 'array',
                'items': <String, Object?>{'type': 'integer'},
              },
            },
            'required': ['metrics', 'timeRange'],
          },
          resolveTarget: h.tool().resolveTarget,
          read: (args, a) => services.run(args, a.subject, a.context),
        ),
      );
      const request = <String, Object?>{
        'metrics': ['total'],
        'timeRange': [0, 1],
      };
      for (final allowed in [true, false]) {
        if (!allowed) fixture.pdp.putSubject(Subject(uid(2), uid(1), const []));
        final drill = await human.run(
          request,
          h.current.subject,
          AuthzContext(),
        );
        final mcp = await h.registry.invoke(
          'query',
          request,
          correlationId: 'turn',
          stepId: 'query',
        );
        expect(mcp.value, drill);
        expect(drill['kind'], allowed ? 'result' : 'reject');
        if (allowed) {
          expect((drill['rows']! as List).single, containsPair('total', 400));
        } else {
          expect(drill.containsKey('rows'), false);
        }
      }
    },
  );

  test(
    'human and MCP share actual SemanticRequest decoding '
    'and identical rejection',
    () async {
      final h = HostFixture();
      final query = Query();
      final services = bindSemanticServices(
        query,
        explainTax: (_, _, _) async => {'trace': 'tax'},
        explainAccess: (_, _, _) async => {'trace': 'pdp'},
      );
      final human = SemanticCatalogClient(services);
      const querySchema = <String, Object?>{
        'type': 'object',
        'additionalProperties': false,
        'properties': <String, Object?>{
          'metrics': <String, Object?>{
            'type': 'array',
            'items': <String, Object?>{'type': 'string'},
          },
          'timeRange': <String, Object?>{
            'type': 'array',
            'items': <String, Object?>{'type': 'integer'},
          },
        },
        'required': ['metrics', 'timeRange'],
      };
      h.registry.registerTool(
        HostTool(
          name: 'run_query',
          permission: 'read',
          tier: ToolTier.readOnly,
          schema: querySchema,
          resolveTarget: h.tool().resolveTarget,
          read: (args, a) => services.run(args, a.subject, a.context),
        ),
      );
      const request = <String, Object?>{
        'metrics': ['total'],
        'timeRange': [0, 1],
      };
      for (final denied in [false, true]) {
        query.denied = denied;
        final drill = await human.run(
          request,
          h.current.subject,
          AuthzContext(),
        );
        final tool = await h.registry.invoke(
          'run_query',
          request,
          correlationId: 'turn',
          stepId: 'query',
        );
        expect(tool.value, drill);
        expect(drill['kind'], 'reject');
        expect(drill.containsKey('rows'), false);
        expect(query.requests.last, query.requests[query.requests.length - 2]);
      }
      expect(query.calls, 4);
    },
  );
}
