import 'package:axioma_contracts/src/context/authz.dart';

/// Host composition seam. The owning data/tax/authz adapters provide these
/// callbacks; consumers share it without importing storage or tax runtimes.
final class HostSemanticServices {
  /// Binds authoritative services, including obligation handling at the owner.
  const HostSemanticServices({
    required this.describe,
    required this.validate,
    required this.run,
    required this.explainTax,
    required this.explainAccess,
  });

  /// Certified semantic catalog.
  final Future<Map<String, Object?>> Function() describe;

  /// Closed request validation against the certified catalog.
  final Future<Map<String, Object?>> Function(
    Map<String, Object?> request,
    Subject subject,
    AuthzContext context,
  )
  validate;

  /// Single governed query path; reject and empty results remain distinct.
  final Future<Map<String, Object?>> Function(
    Map<String, Object?> request,
    Subject subject,
    AuthzContext context,
  )
  run;

  /// Authoritative calculation trace under the initiator's permissions.
  final Future<Map<String, Object?>> Function(
    Map<String, Object?> request,
    Subject subject,
    AuthzContext context,
  )
  explainTax;

  /// Authoritative PDP trace under the initiator's permissions.
  final Future<Map<String, Object?>> Function(
    Map<String, Object?> request,
    Subject subject,
    AuthzContext context,
  )
  explainAccess;
}
