import 'package:axioma_contracts/axioma_contracts.dart';
import 'package:flutter/widgets.dart';

/// A semantic table cell, already localized and masked by the query boundary.
final class CatalogColumn {
  /// Creates a catalog column from host inputs.
  const CatalogColumn(
    this.key,
    this.label, {
    this.numeric = false,
    this.editable = true,
  });

  /// Stable lookup key.
  final String key;

  /// Localized display label supplied by the host.
  final String label;

  /// Right-align already formatted numeric values.
  final bool numeric;

  /// Whether cell editing is allowed when `onCellChanged` is wired.
  final bool editable;
}

/// Deterministic cell edit event emitted by editable sheet adapters.
@immutable
final class CatalogCellEdit {
  /// Creates an edit event describing a cell value change.
  const CatalogCellEdit({
    required this.rowIndex,
    required this.columnKey,
    required this.newValue,
    this.oldValue,
  });

  /// Zero-based global row index (`page.offset + localRowIndex`).
  final int rowIndex;

  /// Column key matching [CatalogColumn.key].
  final String columnKey;

  /// Committed string cell value.
  final String newValue;

  /// Previous string cell value when known.
  final String? oldValue;
}

/// Validated page of a governed result; vendor types cannot escape.
final class CatalogTable {
  /// Creates a catalog table from host inputs.
  CatalogTable({
    required Iterable<CatalogColumn> columns,
    required Iterable<Map<String, String>> rows,
    required this.offset,
    required this.totalRows,
  }) : columns = List.unmodifiable(columns),
       rows = List.unmodifiable(
         rows.map(Map<String, String>.unmodifiable),
       ) {
    if (offset < 0 ||
        totalRows < offset + this.rows.length ||
        this.columns.map((c) => c.key).toSet().length != this.columns.length ||
        this.rows.any(
          (r) => r.keys.any((k) => !this.columns.any((c) => c.key == k)),
        )) {
      throw ArgumentError('Table page');
    }
  }

  /// Ordered semantic columns, without vendor types.
  final List<CatalogColumn> columns;

  /// Immutable page of already masked and localized cells.
  final List<Map<String, String>> rows;

  /// Zero-based offset of this page in the governed result.
  final int offset;

  /// Total result count used for host pagination.
  final int totalRows;
}

/// One numeric point from an authoritative series.
final class CatalogPoint {
  /// Creates a catalog point from host inputs.
  const CatalogPoint(this.x, this.y);

  /// Horizontal coordinate in a host-approved chart series.
  final double x;

  /// Vertical coordinate in a host-approved chart series.
  final double y;
}

/// Vendor-independent rendering seam for a governed table page.
// Vendor adapters expose one rendering operation through the catalog facade.
// ignore: one_member_abstracts
abstract interface class AxGridAdapter {
  /// Renders the semantic input through this vendor-isolated adapter.
  Widget build(
    CatalogTable page, {
    required ValueChanged<int> onOpen,
    required ValueChanged<int> onPage,
    ValueChanged<CatalogCellEdit>? onCellChanged,
  });
}

/// Vendor-independent rendering seam for a semantic chart series.
// A chart facade keeps the vendor widget vocabulary private.
// ignore: one_member_abstracts
abstract interface class AxChartAdapter {
  /// Renders the semantic input through this vendor-isolated adapter.
  Widget build(List<CatalogPoint> points, {required String semanticLabel});
}

/// Explicit CSV and injected OS-print capabilities.
abstract interface class AxExportAdapter {
  /// Exports safe RFC 4180 cells with spreadsheet formula neutralization.
  String csv(CatalogTable page);

  /// Delegates the selected page to the injected platform print operation.
  Future<void> print(CatalogTable page);
}

/// Thin human-drill facade over the same services registered as MCP tools.
final class SemanticCatalogClient {
  /// Creates a semantic catalog client from host inputs.
  const SemanticCatalogClient(this.services);

  /// The same host service instance used by MCP.
  final HostSemanticServices services;

  /// Reads the shared certified semantic catalog.
  Future<Map<String, Object?>> describe() => services.describe();

  /// Validates the request under the current authenticated actor.
  Future<Map<String, Object?>> validate(
    Map<String, Object?> request,
    Subject subject,
    AuthzContext context,
  ) => services.validate(request, subject, context);

  /// Invokes the same governed query callback as MCP and preserves explicit
  /// rejections.
  Future<Map<String, Object?>> run(
    Map<String, Object?> request,
    Subject subject,
    AuthzContext context,
  ) => services.run(request, subject, context);
}
