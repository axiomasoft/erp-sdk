import 'package:axioma_contracts/axioma_contracts.dart';
import 'package:axioma_data/axioma_data.dart';

/// The playground's composition root binds the actual data-owned query API.
/// UI/MCP receive this one service instance; storage types stay in the host.
HostSemanticServices bindSemanticServices(
  SemanticQuery query, {
  required Future<Map<String, Object?>> Function(
    Map<String, Object?>,
    Subject,
    AuthzContext,
  )
  explainTax,
  required Future<Map<String, Object?>> Function(
    Map<String, Object?>,
    Subject,
    AuthzContext,
  )
  explainAccess,
}) => HostSemanticServices(
  describe: query.describe,
  validate: (args, subject, context) async {
    try {
      final result = await query.validate(
        SemanticRequest.fromJson(args),
        ActorContext(subject, context),
      );
      return {
        'kind': result.allowed ? 'valid' : 'reject',
        if (result.reason != null) 'reason': result.reason,
      };
      // The public wire decoder reports invalid requests with ArgumentError.
      // ignore: avoid_catching_errors
    } on ArgumentError {
      return {'kind': 'reject', 'reason': 'invalid_request'};
    }
  },
  run: (args, subject, context) async {
    try {
      return (await query.run(
        SemanticRequest.fromJson(args),
        ActorContext(subject, context),
      )).toJson();
      // The public wire decoder reports invalid requests with ArgumentError.
      // ignore: avoid_catching_errors
    } on ArgumentError {
      return {'kind': 'reject', 'reason': 'invalid_request'};
    }
  },
  explainTax: explainTax,
  explainAccess: explainAccess,
);
