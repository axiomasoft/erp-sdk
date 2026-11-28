import 'package:axioma_contracts/axioma_contracts.dart';

/// Immutable core implementation of the session facet.
final class SessionImpl extends Session {
  /// Creates an authenticated or anonymous session.
  const SessionImpl({
    required this.isAuthenticated,
    required this.initiator,
    required this.locale,
    this.orgId,
  });

  @override
  final bool isAuthenticated;

  @override
  final OrgId? orgId;

  @override
  final Initiator initiator;

  @override
  final LocaleContext locale;
}
