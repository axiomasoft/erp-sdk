import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sp14_grid/dataviz.dart';
import 'package:sp14_grid/grid_contract.dart';
import 'package:sp14_grid/main.dart';
import 'package:sp14_grid/trina_adapter.dart';
import 'package:trina_grid/trina_grid.dart';

void main() {
  test('100k ledger rows are deterministic and money stays in minor units', () {
    final entries = syntheticLedger(100000);
    expect(entries.length, 100000);
    expect(entries.first.document, 'AX-000001');
    expect(entries.first.amountMinor, -137);
    expect(entries.first.amountLabel, '−1,37 ₽ · сторно');
    expect(entries.last.document, 'AX-100000');
  });

  test(
    'density values and text-scale keep a fixed non-clipping row height',
    () {
      expect(GridDensity.comfortable.rowHeight, 40);
      expect(GridDensity.compact.rowHeight, 32);
      expect(GridDensity.dense.rowHeight, 28);
      expect(GridDensity.touch.rowHeight, 48);
      expect(GridDensity.touch.controlHeight, greaterThanOrEqualTo(48));
      expect(GridDensity.dense.rowHeightAt(1.3), greaterThanOrEqualTo(40));
      expect(GridDensity.dense.rowHeightAt(2), greaterThanOrEqualTo(52));
    },
  );

  test('composition limits fail at the canonical caps', () {
    const accepted = CompositionBudget(
      navSections: 9,
      navDepth: 2,
      signals: 7,
      dashboardWidgets: 24,
      headerSecondaryActions: 4,
      rowInlineActions: 3,
      modalDepth: 1,
    );
    expect(accepted.violations(), isEmpty);
    const rejected = CompositionBudget(
      navSections: 10,
      navDepth: 3,
      signals: 8,
      dashboardWidgets: 25,
      headerSecondaryActions: 5,
      rowInlineActions: 4,
      modalDepth: 2,
    );
    expect(rejected.violations(), hasLength(7));
  });

  test('dark chart colors clear 3:1 and every series has a noncolor cue', () {
    for (final series in chartSeries) {
      expect(
        contrastRatio(series.dark, chartSurfaceDark),
        greaterThanOrEqualTo(3),
      );
      expect(series.marker, isNotEmpty);
      expect(series.label, isNotEmpty);
    }
    for (final color in [...sequentialDark, ...divergingDark]) {
      expect(contrastRatio(color, chartSurfaceDark), greaterThanOrEqualTo(3));
    }
    expect(
      chartSeries.map((s) => s.marker).toSet(),
      hasLength(chartSeries.length),
    );
  });

  testWidgets(
    'OSS adapter preserves ledger columns and keyboard row navigation',
    (tester) async {
      tester.view.physicalSize = const Size(1000, 700);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      TrinaGridStateManager? manager;
      const LedgerGridAdapter adapter = TrinaLedgerAdapter();
      final entries = syntheticLedger(20);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: adapter.buildGrid(
              entries: entries,
              density: GridDensity.compact,
              textScale: 1,
              dark: false,
              onReady: (value) => manager = value as TrinaGridStateManager,
            ),
          ),
        ),
      );
      await tester.pump();
      expect(adapter.backend, 'trina_grid');
      final grid = tester.widget<TrinaGrid>(find.byType(TrinaGrid));
      expect(grid.columns.map((column) => column.field), [
        'document',
        'date',
        'debit',
        'credit',
        'counterparty',
        'amount',
        'status',
      ]);
      expect(grid.rows, hasLength(entries.length));
      expect(grid.rows.first.cells['amount']?.value, entries.first.amountLabel);
      expect(grid.configuration.style.rowHeight, GridDensity.compact.rowHeight);
      expect(manager, isNotNull);
      manager!.setCurrentCell(manager!.rows.first.cells['document'], 0);
      manager!.gridFocusNode.requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      expect(manager!.currentRowIdx, 1);
    },
  );

  testWidgets('chart offers a text table with the same values', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(child: CalibrationChart(dark: true)),
        ),
      ),
    );
    await tester.tap(find.text('Показать таблицей'));
    await tester.pump();
    expect(find.text('● Выручка'), findsOneWidget);
    expect(find.text('8'), findsOneWidget);
  });

  testWidgets('POS targets and dark mode switch at runtime', (tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(const GridCalibrationApp(rowCount: 20));
    await tester.pump();
    await tester.tap(find.text('POS'));
    await tester.pump();
    expect(find.text('POS · touch · цели ≥48 px'), findsOneWidget);
    expect(
      tester.getSize(find.byType(FilledButton).first).height,
      greaterThanOrEqualTo(48),
    );
    await tester.tap(find.byTooltip('Тёмная тема'));
    await tester.pump();
    expect(find.byTooltip('Светлая тема'), findsOneWidget);
  });

  testWidgets(
    'dense journal at 130% text scale matches golden without clipping',
    (tester) async {
      tester.view.physicalSize = const Size(900, 460);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      const goldenKey = Key('scaled-journal');
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: MediaQuery(
              data: MediaQueryData(textScaler: TextScaler.linear(1.3)),
              child: RepaintBoundary(
                key: goldenKey,
                child: _ScaledGridFixture(),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('−1,37 ₽ · сторно'), findsOneWidget);
      await expectLater(
        find.byKey(goldenKey),
        matchesGoldenFile('goldens/text_scale_130.png'),
      );
    },
  );
}

class _ScaledGridFixture extends StatelessWidget {
  const _ScaledGridFixture();

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: Colors.white,
    child: LedgerRowPreview(
      entry: syntheticLedger(1).single,
      density: GridDensity.dense,
      textScale: 1.3,
    ),
  );
}
