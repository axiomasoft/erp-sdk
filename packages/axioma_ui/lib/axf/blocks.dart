import 'package:axioma_ui/catalog/data_catalog.dart';

/// Finite semantic blocks; authored markup and vendor widgets are absent.
enum AxfBlockKind {
  /// A certified value and its comparison binding.
  signal('signal-card'),

  /// A compact certified metric.
  kpi('kpi-tile'),

  /// An authoritative anomaly and comparison.
  anomaly('anomaly-card'),

  /// A guided decision for an empty view.
  empty('empty-state'),

  /// A business message and next step.
  error('business-error'),

  /// Status, localized ETA and operation history.
  asynchronous('async-status'),

  /// Authoritative what/why/check explanation.
  narrative('narrative'),

  /// A governed chart series with an accessible label.
  chart('chart');

  const AxfBlockKind(this.nodeName);

  /// Stable AXF vocabulary name.
  final String nodeName;
}

/// Declarative binding reference; only the host resolves authoritative values.
final class AxfBlock {
  /// Detaches and freezes metadata from the module declaration.
  AxfBlock(this.kind, this.id, Map<String, Object?> binding)
    : binding = _freeze(binding)! as Map<String, Object?>;

  /// Finite semantic rendering kind.
  final AxfBlockKind kind;

  /// Opaque node ID, used by the host binding catalog.
  final String id;

  /// Data references and locale maps, never executable render callbacks.
  final Map<String, Object?> binding;
}

Object? _freeze(Object? input) {
  var nodes = 0;
  Object? copy(Object? value, int depth) {
    if (++nodes > 10000 || depth > 32) {
      throw const FormatException('Block metadata budget');
    }
    if (value is Map<String, Object?>) {
      return Map<String, Object?>.unmodifiable(
        value.map((k, v) => MapEntry(k, copy(v, depth + 1))),
      );
    }
    if (value is List<Object?>) {
      return List<Object?>.unmodifiable(value.map((v) => copy(v, depth + 1)));
    }
    if (value == null ||
        value is String ||
        value is bool ||
        value is num && value.isFinite) {
      return value;
    }
    throw const FormatException('Block metadata must be data');
  }

  return copy(input, 0);
}

/// Host-resolved, already localized and access-filtered presentation values.
sealed class AxfBlockData {
  const AxfBlockData();
}

/// Certified signal values; strings are formatted by the governed host catalog.
final class AxfSignalData extends AxfBlockData {
  /// Requires the comparison alongside the value.
  const AxfSignalData({
    required this.label,
    required this.value,
    required this.comparison,
  });

  /// Localized metric label.
  final String label;

  /// Already formatted authoritative value.
  final String value;

  /// Already formatted target/prior/trend comparison.
  final String comparison;
}

/// Guided empty/error decision, with an explicitly registered next action.
final class AxfGuidanceData extends AxfBlockData {
  /// Binds business text and the next step supplied by the host.
  const AxfGuidanceData({
    required this.title,
    required this.message,
    required this.nextStep,
    required this.action,
  });

  /// Localized decision title.
  final String title;

  /// Localized business message; no stack trace.
  final String message;

  /// Localized next-step label.
  final String nextStep;

  /// Stable AXF action ID; an unregistered action remains disabled.
  final String action;
}

/// Explicit async progress rather than an unbounded spinner.
final class AxfAsyncData extends AxfBlockData {
  /// Freezes the host operation history alongside its localized ETA.
  AxfAsyncData({
    required this.status,
    required this.eta,
    required Iterable<String> history,
  }) : history = List.unmodifiable(history);

  /// Localized operation status.
  final String status;

  /// Localized ETA, formatted by the product.
  final String eta;

  /// Immutable localized history entries.
  final List<String> history;
}

/// Structured explanation assembled from authoritative traces by the host.
final class AxfNarrativeData extends AxfBlockData {
  /// Requires what, why and check sections together.
  const AxfNarrativeData({
    required this.what,
    required this.why,
    required this.check,
  });

  /// What the authoritative result says.
  final String what;

  /// Why, derived from its source traces.
  final String why;

  /// The next source entry or decision to verify.
  final String check;
}

/// Governed chart input behind the vendor-independent catalog facade.
final class AxfSeriesData extends AxfBlockData {
  /// Detaches the series and its host-localized accessible label.
  AxfSeriesData({required this.label, required Iterable<CatalogPoint> points})
    : points = List.unmodifiable(points);

  /// Accessible host-localized description.
  final String label;

  /// Authoritative series points.
  final List<CatalogPoint> points;
}
