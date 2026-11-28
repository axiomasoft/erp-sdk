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
          const TrinaGridAdapter().build(
            CatalogTable(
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
}
