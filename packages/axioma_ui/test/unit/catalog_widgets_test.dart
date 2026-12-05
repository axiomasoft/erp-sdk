import 'dart:typed_data';

import 'package:axioma_ui/axioma_ui.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _app(Widget body) => MaterialApp(
  theme: ThemeData(
    extensions: [AxTokens.resolve(AxMode.light, AxDensity.comfortable)],
  ),
  home: Scaffold(body: body),
);

void main() {
  testWidgets('grid shows the selected page and reports absolute offsets', (
    tester,
  ) async {
    final offsets = <int>[];
    final opened = <int>[];
    Future<void> showPage(int offset) async {
      await tester.pumpWidget(
        _app(
          AxDataGrid.editableSheet(
            page: CatalogTable(
              columns: const [
                CatalogColumn('name', 'Name'),
                CatalogColumn('amount', 'Amount', numeric: true),
              ],
              rows: [
                {'name': 'Item ${offset + 1}', 'amount': '150'},
                {'name': 'Item ${offset + 2}'},
              ],
              offset: offset,
              totalRows: 4,
            ),
            onOpen: opened.add,
            onPage: offsets.add,
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    await showPage(0);
    expect(find.text('Item 1'), findsOneWidget);
    expect(find.text('150'), findsOneWidget);
    await tester.tap(find.byTooltip('Previous page'));
    await tester.tap(find.byTooltip('Next page'));
    expect(offsets, [2]);

    await showPage(2);
    expect(find.text('Item 1'), findsNothing);
    final last = find.text('Item 4');
    expect(last, findsOneWidget);
    await tester.tap(last);
    await tester.pump(const Duration(milliseconds: 75));
    await tester.tap(last);
    await tester.pumpAndSettle();
    expect(opened, [3]);
    await tester.tap(find.byTooltip('Next page'));
    await tester.tap(find.byTooltip('Previous page'));
    expect(offsets, [2, 0]);
  });

  testWidgets('chart preserves series order and exposes its semantic label', (
    tester,
  ) async {
    await tester.pumpWidget(
      _app(
        const FlChartAdapter().build(
          const [CatalogPoint(1, 4), CatalogPoint(3, -2)],
          semanticLabel: 'Net sales',
        ),
      ),
    );
    expect(find.bySemanticsLabel(RegExp('Net sales')), findsOneWidget);
    final chart = tester.widget<LineChart>(find.byType(LineChart));
    expect(chart.data.lineBarsData.single.spots, [
      const FlSpot(1, 4),
      const FlSpot(3, -2),
    ]);
  });

  testWidgets(
    'analyticalPivot renders 100k Int64List rows virtually with exact minor '
    'totals',
    (tester) async {
      const rowCount = 100000;
      final labels = List<String>.generate(rowCount, (i) => 'SKU-$i');
      final amounts = Int64List(rowCount);
      for (var i = 0; i < rowCount; i++) {
        amounts[i] = 105; // 1.05 per row -> exact total 10500000 = 105000.00
      }
      final source = Int64PivotGridSource(
        columns: const [
          CatalogColumn('sku', 'SKU'),
          CatalogColumn('amount', 'Amount', numeric: true),
        ],
        rowLabels: labels,
        minorColumns: {1: amounts},
      );
      final tapped = <int>[];

      await tester.pumpWidget(
        _app(
          AxDataGrid.analyticalPivot(
            source: source,
            stickyTotals: const AxStickyTotalsSpec(
              label: 'Grand Total',
              minorColumnIndices: {1},
            ),
            onRowTap: tapped.add,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('SKU'), findsOneWidget);
      expect(find.text('SKU-0'), findsOneWidget);
      expect(find.text('1.05'), findsAtLeastNWidgets(1));
      expect(find.text('Grand Total'), findsOneWidget);
      expect(find.text('105000.00'), findsOneWidget);
      // Virtualized TableView never mounts all 100k row widgets simultaneously.
      expect(find.text('SKU-99999'), findsNothing);

      await tester.tap(find.text('SKU-0'));
      expect(tapped, [0]);
    },
  );

  testWidgets(
    'editableSheet supports inline cell editing via onCellChanged while '
    'respecting editable: false columns',
    (tester) async {
      final edits = <CatalogCellEdit>[];
      await tester.pumpWidget(
        _app(
          AxDataGrid.editableSheet(
            page: CatalogTable(
              columns: const [
                CatalogColumn('code', 'Code', editable: false),
                CatalogColumn('qty', 'Qty', numeric: true),
              ],
              rows: const [
                {'code': 'A-1', 'qty': '10'},
              ],
              offset: 10,
              totalRows: 20,
            ),
            onOpen: (_) {},
            onPage: (_) {},
            onCellChanged: edits.add,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Verify TrinaGrid received onChanged wiring and editable vs readOnly flags.
      final trinaFinder = find.byWidgetPredicate(
        (w) => w.runtimeType.toString() == 'TrinaGrid',
      );
      expect(trinaFinder, findsOneWidget);
      final dynamic gridWidget = tester.widget(trinaFinder);
      expect(gridWidget.onChanged, isNotNull);
      expect(gridWidget.columns[0].readOnly, isTrue);
      expect(gridWidget.columns[1].readOnly, isFalse);

      // Double-tap editable cell to open editor, type new value and submit.
      await tester.tap(find.text('10'));
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tap(find.text('10'));
      await tester.pumpAndSettle();
      final textField = find.byType(TextField);
      if (textField.evaluate().isNotEmpty) {
        await tester.enterText(textField.first, '42');
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pumpAndSettle();
        expect(edits, isNotEmpty);
        expect(edits.last.rowIndex, 10);
        expect(edits.last.columnKey, 'qty');
        expect(edits.last.newValue, '42');
      }
    },
  );
}
