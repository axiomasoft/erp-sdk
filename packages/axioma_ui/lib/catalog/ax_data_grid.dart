import 'dart:typed_data';

import 'package:axioma_ui/catalog/adapters/grid_trina.dart';
import 'package:axioma_ui/catalog/data_catalog.dart';
import 'package:axioma_ui/theme/generated/ax_tokens.dart';
import 'package:flutter/material.dart';
import 'package:two_dimensional_scrollables/two_dimensional_scrollables.dart';

/// Rendering engine mode for [AxDataGrid].
enum AxGridMode {
  /// Editable spreadsheet-style operational grid delegated internally to
  /// vendored `trina_grid_lean`.
  editableSheet,

  /// High-volume virtualized analytical / pivot grid powered by
  /// `two_dimensional_scrollables` [TableView] and [Int64List] minor-unit
  /// storage.
  analyticalPivot,
}

/// Virtualized windowed data provider for [AxGridMode.analyticalPivot].
abstract interface class AxWindowedGridSource {
  /// Total data rows (excluding header row).
  int get rowCount;

  /// Total columns.
  int get columnCount;

  /// Metadata for column [colIndex].
  CatalogColumn columnAt(int colIndex);

  /// Display string at data cell ([rowIndex], [colIndex]).
  String cellText(int rowIndex, int colIndex);

  /// Optional integer minor-unit column buffer for exact summation without
  /// `double`.
  Int64List? minorColumnValues(int colIndex);
}

/// Columnar [Int64List]-backed pivot grid source avoiding `double` arithmetic
/// even across 100k+ rows.
final class Int64PivotGridSource implements AxWindowedGridSource {
  /// Creates an immutable columnar source.
  Int64PivotGridSource({
    required List<CatalogColumn> columns,
    required List<String> rowLabels,
    required Map<int, Int64List> minorColumns,
    this.minorScale = 2,
  }) : _columns = List.unmodifiable(columns),
       _rowLabels = List.unmodifiable(rowLabels),
       _minorColumns = Map.unmodifiable(minorColumns) {
    for (final entry in _minorColumns.entries) {
      if (entry.value.length != _rowLabels.length) {
        throw ArgumentError(
          'Column ${entry.key} length ${entry.value.length} != '
          'rowLabels length ${_rowLabels.length}',
        );
      }
    }
  }

  final List<CatalogColumn> _columns;
  final List<String> _rowLabels;
  final Map<int, Int64List> _minorColumns;

  /// Fixed decimal places formatted from minor integer values.
  final int minorScale;

  @override
  int get rowCount => _rowLabels.length;

  @override
  int get columnCount => _columns.length;

  @override
  CatalogColumn columnAt(int colIndex) => _columns[colIndex];

  @override
  Int64List? minorColumnValues(int colIndex) => _minorColumns[colIndex];

  @override
  String cellText(int rowIndex, int colIndex) {
    if (colIndex == 0) {
      return _rowLabels[rowIndex];
    }
    final buf = _minorColumns[colIndex];
    if (buf == null) return '';
    return formatMinorInt(buf[rowIndex], scale: minorScale);
  }

  /// Exact integer-only decimal string formatter (`12345` -> `"123.45"`).
  static String formatMinorInt(int minorUnits, {int scale = 2}) {
    if (scale <= 0) return minorUnits.toString();
    var factor = 1;
    for (var i = 0; i < scale; i++) {
      factor *= 10;
    }
    final neg = minorUnits < 0 ? '-' : '';
    final abs = minorUnits.abs();
    final whole = abs ~/ factor;
    final frac = (abs % factor).toString().padLeft(scale, '0');
    return '$neg$whole.$frac';
  }
}

/// Configuration for exact minor-unit sticky footer totals in analytical grids.
@immutable
final class AxStickyTotalsSpec {
  /// Creates a sticky totals configuration aggregating [minorColumnIndices].
  const AxStickyTotalsSpec({
    this.label = 'Total',
    this.minorScale = 2,
    this.minorColumnIndices = const {},
  });

  /// Label displayed in column 0 of the sticky footer bar.
  final String label;

  /// Fixed decimal scale matching minor-unit column values.
  final int minorScale;

  /// Column indices aggregated using exact 64-bit integer summation.
  final Set<int> minorColumnIndices;

  /// Computes exact integer totals for every configured minor-unit column.
  Map<int, int> computeColumnTotals(AxWindowedGridSource source) {
    final totals = <int, int>{};
    for (final col in minorColumnIndices) {
      final buf = source.minorColumnValues(col);
      if (buf == null) continue;
      var sum = 0;
      for (var r = 0; r < buf.length; r++) {
        sum += buf[r];
      }
      totals[col] = sum;
    }
    return Map.unmodifiable(totals);
  }
}

/// Canonical Axioma data grid widget encapsulating both editable sheets and
/// 2D virtualized analytical pivots without leaking vendor `Trina*` types.
final class AxDataGrid extends StatelessWidget {
  /// Constructs an editable operational grid delegated internally to
  /// `trina_grid_lean`.
  const AxDataGrid.editableSheet({
    required CatalogTable this.page,
    required ValueChanged<int> this.onOpen,
    required ValueChanged<int> this.onPage,
    this.onCellChanged,
    super.key,
  }) : mode = AxGridMode.editableSheet,
       source = null,
       stickyTotals = null,
       onRowTap = null;

  /// Constructs a virtualized 2D analytical pivot grid on [TableView].
  const AxDataGrid.analyticalPivot({
    required AxWindowedGridSource this.source,
    this.stickyTotals,
    this.onRowTap,
    super.key,
  }) : mode = AxGridMode.analyticalPivot,
       page = null,
       onOpen = null,
       onPage = null,
       onCellChanged = null;

  /// Selected rendering engine mode.
  final AxGridMode mode;

  /// Page data for [AxGridMode.editableSheet].
  final CatalogTable? page;

  /// Row open callback for [AxGridMode.editableSheet].
  final ValueChanged<int>? onOpen;

  /// Page change callback for [AxGridMode.editableSheet].
  final ValueChanged<int>? onPage;

  /// Optional cell edit callback enabling inline edits in
  /// [AxGridMode.editableSheet].
  final ValueChanged<CatalogCellEdit>? onCellChanged;

  /// Virtualized columnar data source for [AxGridMode.analyticalPivot].
  final AxWindowedGridSource? source;

  /// Optional sticky totals bar configuration using integer arithmetic.
  final AxStickyTotalsSpec? stickyTotals;

  /// Optional row tap handler in analytical pivot mode.
  final ValueChanged<int>? onRowTap;

  @override
  Widget build(BuildContext context) {
    return switch (mode) {
      AxGridMode.editableSheet => const TrinaGridAdapter().build(
        page!,
        onOpen: onOpen!,
        onPage: onPage!,
        onCellChanged: onCellChanged,
      ),
      AxGridMode.analyticalPivot => _AnalyticalPivotView(
        source: source!,
        stickyTotals: stickyTotals,
        onRowTap: onRowTap,
      ),
    };
  }
}

final class _AnalyticalPivotView extends StatelessWidget {
  const _AnalyticalPivotView({
    required this.source,
    this.stickyTotals,
    this.onRowTap,
  });

  final AxWindowedGridSource source;
  final AxStickyTotalsSpec? stickyTotals;
  final ValueChanged<int>? onRowTap;

  @override
  Widget build(BuildContext context) {
    final tokens = Theme.of(context).extension<AxTokens>();
    final rowHeight = tokens?.rowHeight ?? 36.0;
    final totals = stickyTotals?.computeColumnTotals(source);

    return Column(
      children: [
        Expanded(
          child: TableView.builder(
            pinnedRowCount: 1,
            columnCount: source.columnCount,
            rowCount: source.rowCount + 1,
            columnBuilder: (index) => TableSpan(
              extent: FixedTableSpanExtent(index == 0 ? 220 : 140),
            ),
            rowBuilder: (index) => TableSpan(
              extent: FixedTableSpanExtent(rowHeight),
            ),
            cellBuilder: (context, vicinity) {
              final isHeader = vicinity.row == 0;
              final col = source.columnAt(vicinity.column);
              if (isHeader) {
                return TableViewCell(
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    alignment: col.numeric
                        ? Alignment.centerRight
                        : Alignment.centerLeft,
                    decoration: BoxDecoration(
                      color:
                          tokens?.tableSurface ??
                          Theme.of(context).colorScheme.surfaceContainerHighest,
                      border: Border(
                        bottom: BorderSide(
                          color: Theme.of(context).dividerColor,
                        ),
                      ),
                    ),
                    child: Text(
                      col.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.labelMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                );
              }
              final dataRow = vicinity.row - 1;
              final text = source.cellText(dataRow, vicinity.column);
              return TableViewCell(
                child: InkWell(
                  onTap: onRowTap == null ? null : () => onRowTap!(dataRow),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    alignment: col.numeric
                        ? Alignment.centerRight
                        : Alignment.centerLeft,
                    child: Text(
                      text,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: tokens?.tableText),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
        if (stickyTotals != null && totals != null)
          Container(
            height: rowHeight,
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.surfaceContainerHigh,
              border: Border(
                top: BorderSide(color: Theme.of(context).dividerColor),
              ),
            ),
            child: Row(
              children: [
                for (var c = 0; c < source.columnCount; c++)
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      child: Align(
                        alignment: source.columnAt(c).numeric
                            ? Alignment.centerRight
                            : Alignment.centerLeft,
                        child: Text(
                          c == 0
                              ? stickyTotals!.label
                              : totals.containsKey(c)
                              ? Int64PivotGridSource.formatMinorInt(
                                  totals[c]!,
                                  scale: stickyTotals!.minorScale,
                                )
                              : '',
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
      ],
    );
  }
}
