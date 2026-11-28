import 'package:axioma_contracts/src/context/locale_context.dart';
import 'package:axioma_contracts/src/events/initiator.dart';
import 'package:axioma_contracts/src/values/org_id.dart';

/// Authenticated subject and locale active for one context scope.
abstract base class Session {
  /// Creates a session implementation.
  const Session();

  /// Whether the entry point authenticated this subject.
  bool get isAuthenticated;

  /// Tenant selected for the session.
  OrgId? get orgId;

  /// Provenance forwarded into command envelopes.
  Initiator get initiator;

  /// Locale and regulatory jurisdiction.
  LocaleContext get locale;
}
