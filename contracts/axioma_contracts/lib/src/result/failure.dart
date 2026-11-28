import 'package:axioma_contracts/src/result/failure_codes.dart';
import 'package:meta/meta.dart';

/// §7.3. Корень sealed → exhaustive switch по категориям.
/// Ветви `base` (не final) → уточнение подклассами в пакетах ядра/плагинах = minor.
/// Новая ветвь КОРНЯ ломает exhaustive switch потребителей = major.
sealed class Failure {
  /// Base constructor for the sealed business diagnostic.
  const Failure({
    required this.code,
    required this.message,
    this.details = const {},
  });

  /// Stable category code or an explicit validation refusal code (D46).
  final String code;

  /// Диагностика для разработчика (EN). Локализация — на UI-слое по [code].
  final String message;

  /// JSON-сериализуемые детали (уходят в RFC 9457 / MCP как есть).
  final Map<String, Object?> details;

  @override
  String toString() => 'Failure($code): $message';
}

/// Input rejected by validation.
base class ValidationFailure extends Failure {
  /// Creates this business failure with its structured diagnostic.
  ValidationFailure({
    super.message = 'Validation failed',
    super.code = FailureCodes.validation,
    this.violations = const [],
    super.details,
  });

  /// Per-field validation diagnostics.
  final List<FieldViolation> violations;
}

/// Validation rule violated by one field.
@immutable
final class FieldViolation {
  /// Identifies the violated field rule.
  const FieldViolation({required this.field, required this.rule, this.message});

  /// Field path within the request.
  final String field; // путь: 'lines[2].amount'
  /// Stable machine-readable validation rule.
  final String rule; // машинный код правила: 'required', 'positive_money'
  /// Diagnostic message for developers.
  final String? message;
}

/// Requested entity is absent.
base class NotFoundFailure extends Failure {
  /// Creates this business failure with its structured diagnostic.
  NotFoundFailure({
    required this.entityType,
    required this.entityId,
    super.details,
  }) : super(
         code: FailureCodes.notFound,
         message: '$entityType $entityId not found',
       );

  /// Domain type of the missing entity.
  final String entityType; // 'fin.journal_entry'
  /// Identifier of the missing entity.
  final String entityId; // ULID
}

/// Authorization denied the operation.
base class PermissionFailure extends Failure {
  /// Creates this business failure with its structured diagnostic.
  PermissionFailure({
    required super.message,
    this.action,
    this.resource,
    super.details,
  }) : super(code: FailureCodes.permission);

  /// Denied action, when available.
  final String? action;

  /// Denied resource, when available.
  final String? resource;
}

/// Business period no longer accepts changes.
base class PeriodClosedFailure extends Failure {
  /// Creates this business failure with its structured diagnostic.
  PeriodClosedFailure({
    required super.message,
    required this.period,
    super.details,
  }) : super(code: FailureCodes.periodClosed);

  /// Closed business period in ISO notation.
  final String period; // ISO: '2026-06'
}

/// Operation conflicts with current state.
base class ConflictFailure extends Failure {
  /// Creates this business failure with its structured diagnostic.
  ConflictFailure({
    required super.message,
    this.expectedVersion,
    this.actualVersion,
    super.details,
  }) : super(code: FailureCodes.conflict);

  /// Version expected by the caller.
  final Object? expectedVersion;

  /// Version currently stored.
  final Object? actualVersion;
}

/// Regulatory content pack could not be accepted.
base class ContentPackRejected extends Failure {
  /// Creates this business failure with its structured diagnostic.
  ContentPackRejected({
    required super.message,
    required this.packId,
    this.reasonCode,
    super.details,
  }) : super(code: FailureCodes.contentPackRejected);

  /// Rejected content pack identifier.
  final String packId;

  /// More specific machine-readable rejection reason.
  final String? reasonCode; // 'signature_invalid' | 'lane_incompatible' | …
}

/// Plugin host contract is incompatible.
base class PluginIncompatible extends Failure {
  /// Creates this business failure with its structured diagnostic.
  PluginIncompatible({
    required super.message,
    required this.pluginKey,
    this.requiredHost,
    super.details,
  }) : super(code: FailureCodes.pluginIncompatible);

  /// Incompatible module key.
  final String pluginKey;

  /// Required host version range.
  final String? requiredHost; // диапазон host из манифеста (engines-паттерн)
}

/// Infrastructure diagnostic at the application boundary.
base class InfraFailure extends Failure {
  /// Creates this business failure with its structured diagnostic.
  InfraFailure({
    required super.message,
    required this.retryable,
    this.cause,
    super.details,
  }) : super(code: FailureCodes.infra);

  /// Whether retry may succeed without changing input.
  final bool retryable; // §7.3: обязателен
  /// Original infrastructure exception; never serialized externally.
  final Object? cause; // исходное исключение; НЕ сериализуется наружу
}
