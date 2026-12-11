import 'package:flutter/material.dart';
import 'package:trina_grid/trina_grid.dart';

import 'grid_contract.dart';

class TrinaLedgerAdapter implements LedgerGridAdapter {
  const TrinaLedgerAdapter();

  @override
  String get backend => 'trina_grid';

  @override
  Widget buildGrid({
    required List<LedgerEntry> entries,
    required GridDensity density,
    required double textScale,
    required bool dark,
    ValueChanged<int>? onActiveRow,
    ValueChanged<Object>? onReady,
  }) => TrinaLedgerGrid(
    entries: entries,
    density: density,
    textScale: textScale,
    dark: dark,
    onActiveRow: onActiveRow,
    onReady: onReady,
  );
}

class TrinaLedgerGrid extends StatefulWidget {
  const TrinaLedgerGrid({
    super.key,
    required this.entries,
    required this.density,
    required this.textScale,
    required this.dark,
    this.onActiveRow,
    this.onReady,
  });

  final List<LedgerEntry> entries;
  final GridDensity density;
  final double textScale;
  final bool dark;
  final ValueChanged<int>? onActiveRow;
  final ValueChanged<Object>? onReady;

  @override
  State<TrinaLedgerGrid> createState() => _TrinaLedgerGridState();
}

class _TrinaLedgerGridState extends State<TrinaLedgerGrid> {
  late List<TrinaRow<LedgerEntry>> rows = _buildRows(widget.entries);

  static List<TrinaRow<LedgerEntry>> _buildRows(List<LedgerEntry> entries) => [
    for (final entry in entries)
      TrinaRow<LedgerEntry>(
        data: entry,
        cells: {
          'document': TrinaCell(value: entry.document),
          'date': TrinaCell(value: entry.dateIso),
          'debit': TrinaCell(value: entry.debitAccount),
          'credit': TrinaCell(value: entry.creditAccount),
          'counterparty': TrinaCell(value: entry.counterparty),
          'amount': TrinaCell(value: entry.amountLabel),
          'status': TrinaCell(value: entry.statusLabel),
        },
      ),
  ];

  @override
  void didUpdateWidget(covariant TrinaLedgerGrid oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.entries, widget.entries)) {
      rows = _buildRows(widget.entries);
    }
  }

  @override
  Widget build(BuildContext context) {
    final foreground = widget.dark
        ? const Color(0xFFF1F5F9)
        : const Color(0xFF1E293B);
    final background = widget.dark ? const Color(0xFF0F172A) : Colors.white;
    final rowHeight = widget.density.rowHeightAt(widget.textScale);
    return TrinaGrid(
      key: ValueKey(
        'trina-${widget.density.name}-${widget.textScale}-${widget.dark}',
      ),
      rows: rows,
      columns: [
        TrinaColumn(
          title: 'Документ',
          field: 'document',
          type: TrinaColumnType.text(),
          width: 210,
          frozen: TrinaColumnFrozen.start,
          readOnly: true,
        ),
        TrinaColumn(
          title: 'Дата',
          field: 'date',
          type: TrinaColumnType.text(),
          width: 140,
          readOnly: true,
        ),
        TrinaColumn(
          title: 'Дебет',
          field: 'debit',
          type: TrinaColumnType.text(),
          width: 120,
          readOnly: true,
        ),
        TrinaColumn(
          title: 'Кредит',
          field: 'credit',
          type: TrinaColumnType.text(),
          width: 120,
          readOnly: true,
        ),
        TrinaColumn(
          title: 'Контрагент',
          field: 'counterparty',
          type: TrinaColumnType.text(),
          width: 200,
          readOnly: true,
        ),
        TrinaColumn(
          title: 'Сумма',
          field: 'amount',
          type: TrinaColumnType.text(),
          width: 235,
          readOnly: true,
          textAlign: TrinaColumnTextAlign.end,
        ),
        TrinaColumn(
          title: 'Статус',
          field: 'status',
          type: TrinaColumnType.text(),
          width: 120,
          readOnly: true,
        ),
      ],
      configuration: TrinaGridConfiguration(
        style: TrinaGridStyleConfig(
          rowHeight: rowHeight,
          columnHeight: rowHeight + 4,
          gridBackgroundColor: background,
          rowColor: background,
          cellTextStyle: TextStyle(
            color: foreground,
            fontSize: widget.density.fontSize,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
          columnTextStyle: TextStyle(
            color: foreground,
            fontSize: widget.density.fontSize,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
      onLoaded: (event) => widget.onReady?.call(event.stateManager),
      onActiveCellChanged: (event) => widget.onActiveRow?.call(event.idx),
    );
  }
}
