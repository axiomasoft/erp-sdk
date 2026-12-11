/// Стабильные машинные коды: одна таксономия на REST (RFC 9457 `type`),
/// MCP-ошибки и UI. Переименование кода = breaking контракта всех поверхностей.
abstract final class FailureCodes {
  /// Input violates business validation.
  static const validation = 'validation_failed';

  /// Requested entity does not exist.
  static const notFound = 'not_found';

  /// Actor lacks permission.
  static const permission = 'permission_denied';

  /// Posting period is closed.
  static const periodClosed = 'period_closed';

  /// Version or state conflict.
  static const conflict = 'conflict';

  /// Content pack was rejected.
  static const contentPackRejected = 'content_pack_rejected';

  /// Plugin is incompatible with its host.
  static const pluginIncompatible = 'plugin_incompatible';

  /// Infrastructure operation failed.
  static const infra = 'infra_failure';

  /// All canonical failure category codes.
  static const List<String> all = [
    validation,
    notFound,
    permission,
    periodClosed,
    conflict,
    contentPackRejected,
    pluginIncompatible,
    infra,
  ];
}
