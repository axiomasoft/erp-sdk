import 'package:flutter/material.dart';

enum GridDensity {
  comfortable(rowHeight: 40, controlHeight: 40, padding: 16, fontSize: 14),
  compact(rowHeight: 32, controlHeight: 36, padding: 12, fontSize: 13),
  dense(rowHeight: 28, controlHeight: 32, padding: 8, fontSize: 13),
  touch(rowHeight: 48, controlHeight: 48, padding: 16, fontSize: 14);

  const GridDensity({
    required this.rowHeight,
    required this.controlHeight,
    required this.padding,
    required this.fontSize,
  });

  final double rowHeight;
  final double controlHeight;
  final double padding;
  final double fontSize;

  /// A fixed row remains tall enough when OS text scaling enlarges glyphs.
  double rowHeightAt(double textScale) {
    final base = textScale >= 1.3
        ? GridDensity.comfortable.rowHeight
        : rowHeight;
    final textHeight = (fontSize * textScale * 2).ceilToDouble();
    return base > textHeight ? base : textHeight;
  }
}

class LedgerEntry {
  const LedgerEntry({
    required this.id,
    required this.document,
    required this.dateIso,
    required this.amountMinor,
    required this.storno,
  });

  final int id;
  final String document;
  final String dateIso;
  final int amountMinor;
  final bool storno;

  String get debitAccount => storno ? '90.01' : '51';
  String get creditAccount => storno ? '51' : '62.01';
  String get counterparty => 'Контрагент ${(id % 240) + 1}';
  String get statusLabel => storno ? 'Сторно' : 'Проведено';

  String get amountLabel {
    final abs = amountMinor.abs();
    final rubles = abs ~/ 100;
    final kopecks = (abs % 100).toString().padLeft(2, '0');
    final signed = amountMinor < 0 ? '−' : '+';
    return '$signed$rubles,$kopecks ₽${storno ? ' · сторно' : ''}';
  }
}

List<LedgerEntry> syntheticLedger(int count) => List.generate(count, (index) {
  final day = (index % 28) + 1;
  final storno = index % 97 == 0;
  final amount = (index % 10000 + 1) * 137;
  return LedgerEntry(
    id: index,
    document: 'AX-${(index + 1).toString().padLeft(6, '0')}',
    dateIso: '2026-09-${day.toString().padLeft(2, '0')}',
    amountMinor: storno ? -amount : amount,
    storno: storno,
  );
}, growable: false);

/// The prototype's grid seam: no backend type or variable row-height escapes.
abstract interface class LedgerGridAdapter {
  String get backend;

  Widget buildGrid({
    required List<LedgerEntry> entries,
    required GridDensity density,
    required double textScale,
    required bool dark,
    ValueChanged<int>? onActiveRow,
    ValueChanged<Object>? onReady,
  });
}

class CompositionBudget {
  const CompositionBudget({
    required this.navSections,
    required this.navDepth,
    required this.signals,
    required this.dashboardWidgets,
    required this.headerSecondaryActions,
    required this.rowInlineActions,
    required this.modalDepth,
  });

  final int navSections;
  final int navDepth;
  final int signals;
  final int dashboardWidgets;
  final int headerSecondaryActions;
  final int rowInlineActions;
  final int modalDepth;

  List<String> violations({int signalLimit = 7, int navLimit = 9}) => [
    if (navSections > navLimit) 'nav sections > $navLimit',
    if (navDepth > 2) 'nav depth > 2',
    if (signals > signalLimit) 'signals > $signalLimit',
    if (dashboardWidgets > 24) 'dashboard widgets > 24',
    if (headerSecondaryActions > 4) 'header actions > 4',
    if (rowInlineActions > 3) 'row actions > 3',
    if (modalDepth > 1) 'modal stack > 1',
  ];
}

/// Stable text-scale fixture shown above the virtualized backend grid.
class LedgerRowPreview extends StatelessWidget {
  const LedgerRowPreview({
    super.key,
    required this.entry,
    required this.density,
    required this.textScale,
  });

  final LedgerEntry entry;
  final GridDensity density;
  final double textScale;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: density.rowHeightAt(textScale),
    child: Row(
      children: [
        Expanded(child: Text(entry.document)),
        Expanded(child: Text(entry.dateIso)),
        Expanded(
          child: Semantics(
            label: entry.amountLabel,
            child: Text(entry.amountLabel, textAlign: TextAlign.end),
          ),
        ),
      ],
    ),
  );
}
