import 'package:axioma_ui/catalog/data_catalog.dart';
import 'package:axioma_ui/theme/generated/ax_tokens.dart';
import 'package:flutter/material.dart';
import 'package:trina_grid_lean/trina_grid_lean.dart';

/// Vendor types remain entirely inside this adapter.
final class TrinaGridAdapter implements AxGridAdapter {
  /// Creates a trina grid adapter from host inputs.
  const TrinaGridAdapter();
  @override
  Widget build(
    CatalogTable page, {
    required ValueChanged<int> onOpen,
    required ValueChanged<int> onPage,
  }) => _Table(page, onOpen, onPage);
}

final class _Table extends StatelessWidget {
  const _Table(this.page, this.onOpen, this.onPage);
  final CatalogTable page;
  final ValueChanged<int> onOpen;
  final ValueChanged<int> onPage;
  @override
  Widget build(BuildContext context) {
    final tokens = Theme.of(context).extension<AxTokens>()!;
    return Column(
      children: [
        Expanded(
          child: TrinaGrid(
            // TrinaGrid initializes its rows and columns once per state.
            key: ObjectKey(page),
            columns: [
              for (final c in page.columns)
                TrinaColumn(
                  title: c.label,
                  field: c.key,
                  type: TrinaColumnType.text(),
                  readOnly: true,
                  textAlign: c.numeric
                      ? TrinaColumnTextAlign.end
                      : TrinaColumnTextAlign.start,
                ),
            ],
            rows: [
              for (final row in page.rows)
                TrinaRow(
                  cells: {
                    for (final c in page.columns)
                      c.key: TrinaCell(value: row[c.key] ?? ''),
                  },
                ),
            ],
            onRowDoubleTap: (event) => onOpen(page.offset + event.rowIdx),
            configuration: TrinaGridConfiguration(
              style: TrinaGridStyleConfig(
                rowHeight: tokens.rowHeight,
                columnHeight: tokens.rowHeight,
                gridBackgroundColor: tokens.tableSurface,
                cellTextStyle: TextStyle(color: tokens.tableText),
                columnTextStyle: TextStyle(color: tokens.tableText),
              ),
            ),
          ),
        ),
        Row(
          children: [
            Text(
              MaterialLocalizations.of(context).pageRowsInfoTitle(
                page.rows.isEmpty ? 0 : page.offset + 1,
                page.offset + page.rows.length,
                page.totalRows,
                false,
              ),
            ),
            IconButton(
              tooltip: MaterialLocalizations.of(context).previousPageTooltip,
              onPressed: page.offset == 0
                  ? null
                  : () => onPage(
                      (page.offset - page.rows.length).clamp(0, page.totalRows),
                    ),
              icon: const Icon(Icons.chevron_left),
            ),
            IconButton(
              tooltip: MaterialLocalizations.of(context).nextPageTooltip,
              onPressed: page.offset + page.rows.length >= page.totalRows
                  ? null
                  : () => onPage(page.offset + page.rows.length),
              icon: const Icon(Icons.chevron_right),
            ),
          ],
        ),
      ],
    );
  }
}
