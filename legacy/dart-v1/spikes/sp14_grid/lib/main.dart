import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:trina_grid/trina_grid.dart';

import 'dataviz.dart';
import 'grid_contract.dart';
import 'trina_adapter.dart';

const benchmarkMode = bool.fromEnvironment('SP14_BENCH');
const benchmarkRows = int.fromEnvironment('SP14_ROWS', defaultValue: 100000);
const capturePath = String.fromEnvironment('SP14_CAPTURE_PATH');
const scrollStep = int.fromEnvironment('SP14_SCROLL_STEP', defaultValue: 240);

void main() => runApp(const GridCalibrationApp());

class GridCalibrationApp extends StatelessWidget {
  const GridCalibrationApp({super.key, this.rowCount = benchmarkRows});

  final int rowCount;

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'SP-14 Grid calibration',
    debugShowCheckedModeBanner: false,
    home: CalibrationScreen(rowCount: rowCount),
  );
}

class CalibrationScreen extends StatefulWidget {
  const CalibrationScreen({super.key, required this.rowCount});

  final int rowCount;

  @override
  State<CalibrationScreen> createState() => _CalibrationScreenState();
}

class _CalibrationScreenState extends State<CalibrationScreen> {
  final LedgerGridAdapter adapter = const TrinaLedgerAdapter();
  final GlobalKey captureKey = GlobalKey();
  late final List<LedgerEntry> entries = syntheticLedger(widget.rowCount);
  GridDensity density = GridDensity.values.byName(
    const String.fromEnvironment('SP14_DENSITY', defaultValue: 'compact'),
  );
  bool dark = const bool.fromEnvironment('SP14_CAPTURE_DARK');
  bool pos = const bool.fromEnvironment('SP14_CAPTURE_POS');
  int activeRow = 0;
  bool benchmarkStarted = false;
  final List<FrameTiming> frameTimings = [];

  @override
  void initState() {
    super.initState();
    if (capturePath.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => unawaited(_capture()),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final scale = MediaQuery.textScalerOf(context).scale(1);
    final budget = CompositionBudget(
      navSections: 5,
      navDepth: 2,
      signals: 4,
      dashboardWidgets: 12,
      headerSecondaryActions: 3,
      rowInlineActions: 2,
      modalDepth: 1,
    );
    assert(budget.violations().isEmpty);
    final background = dark ? chartSurfaceDark : const Color(0xFFF8FAFC);
    final foreground = dark ? const Color(0xFFF1F5F9) : const Color(0xFF1E293B);
    return RepaintBoundary(
      key: captureKey,
      child: Theme(
        data: ThemeData(
          useMaterial3: true,
          colorScheme: ColorScheme.fromSeed(
            seedColor: const Color(0xFF2563EB),
            brightness: dark ? Brightness.dark : Brightness.light,
          ),
        ),
        child: Scaffold(
          backgroundColor: background,
          appBar: AppBar(
            title: Text('SP-14 · ${adapter.backend} · ${entries.length} строк'),
            actions: [
              TextButton(
                onPressed: () => setState(() => pos = !pos),
                child: Text(pos ? 'Журнал' : 'POS'),
              ),
              if (!pos)
                DropdownButton<GridDensity>(
                  value: density,
                  items: [
                    for (final value in GridDensity.values)
                      DropdownMenuItem(value: value, child: Text(value.name)),
                  ],
                  onChanged: (value) =>
                      setState(() => density = value ?? density),
                ),
              IconButton(
                tooltip: dark ? 'Светлая тема' : 'Тёмная тема',
                icon: Icon(dark ? Icons.light_mode : Icons.dark_mode),
                onPressed: () => setState(() => dark = !dark),
              ),
            ],
          ),
          body: pos
              ? _posPrototype(foreground)
              : Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.all(8),
                      child: Text(
                        'Строка ${activeRow + 1} · ${density.name}: '
                        '${density.rowHeightAt(scale).toStringAsFixed(0)} px · '
                        'text scale ${scale.toStringAsFixed(2)}',
                        style: TextStyle(color: foreground),
                      ),
                    ),
                    if (!benchmarkMode)
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        child: LedgerRowPreview(
                          entry: entries.first,
                          density: density,
                          textScale: scale,
                        ),
                      ),
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        child: adapter.buildGrid(
                          entries: entries,
                          density: density,
                          textScale: scale,
                          dark: dark,
                          onActiveRow: (index) =>
                              setState(() => activeRow = index),
                          onReady: _onGridReady,
                        ),
                      ),
                    ),
                    if (!benchmarkMode)
                      SizedBox(
                        height: 290,
                        child: CalibrationChart(dark: dark),
                      ),
                  ],
                ),
        ),
      ),
    );
  }

  Future<void> _capture() async {
    await Future<void>.delayed(const Duration(seconds: 2));
    final boundary =
        captureKey.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await boundary.toImage();
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    final file = File(capturePath);
    await file.parent.create(recursive: true);
    await file.writeAsBytes(bytes!.buffer.asUint8List());
    stdout.writeln('SP14_CAPTURE ${file.path}');
    exit(0);
  }

  Widget _posPrototype(Color foreground) => Padding(
    padding: const EdgeInsets.all(16),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('POS · touch · цели ≥48 px', style: TextStyle(color: foreground)),
        const SizedBox(height: 16),
        Expanded(
          child: GridView.count(
            crossAxisCount: 6,
            mainAxisSpacing: 16,
            crossAxisSpacing: 16,
            childAspectRatio: 1.8,
            children: [
              for (var index = 0; index < 24; index++)
                FilledButton(
                  onPressed: () {},
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(0, 56),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ),
                  child: Text('Товар ${index + 1}'),
                ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        SizedBox(
          height: 56,
          child: FilledButton(
            onPressed: () {},
            style: FilledButton.styleFrom(
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(8),
              ),
            ),
            child: const Text('Оплатить'),
          ),
        ),
      ],
    ),
  );

  void _onGridReady(Object manager) {
    if (!benchmarkMode || benchmarkStarted) return;
    benchmarkStarted = true;
    unawaited(_runBenchmark(manager as TrinaGridStateManager));
  }

  Future<void> _runBenchmark(TrinaGridStateManager manager) async {
    await Future<void>.delayed(const Duration(seconds: 2));
    final scroll = manager.scroll.bodyRowsVertical;
    if (scroll == null || !scroll.hasClients) {
      stdout.writeln(
        'SP14_RESULT ${jsonEncode({'error': 'vertical scroll unavailable'})}',
      );
      return;
    }
    void collect(List<FrameTiming> values) => frameTimings.addAll(values);
    SchedulerBinding.instance.addTimingsCallback(collect);
    final watch = Stopwatch()..start();
    final timer = Timer.periodic(const Duration(milliseconds: 16), (_) {
      if (!scroll.hasClients) return;
      final maxOffset = scroll.position.maxScrollExtent;
      final next = scroll.offset + scrollStep;
      scroll.jumpTo(next >= maxOffset ? 0 : next);
    });
    await Future<void>.delayed(const Duration(seconds: 8));
    timer.cancel();
    watch.stop();
    await Future<void>.delayed(const Duration(milliseconds: 500));
    SchedulerBinding.instance.removeTimingsCallback(collect);
    final spans =
        frameTimings
            .map(
              (timing) =>
                  timing.buildDuration.inMicroseconds +
                  timing.rasterDuration.inMicroseconds,
            )
            .toList()
          ..sort();
    final p99 = spans.isEmpty ? 0 : spans[((spans.length - 1) * 0.99).floor()];
    final overBudget = spans.where((micros) => micros > 16667).length;
    stdout.writeln(
      'SP14_RESULT ${jsonEncode({'backend': adapter.backend, 'rows': entries.length, 'density': density.name, 'mode': dark ? 'dark' : 'light', 'elapsed_ms': watch.elapsedMilliseconds, 'timed_frames': spans.length, 'fps': spans.length * 1000 / watch.elapsedMilliseconds, 'p99_build_plus_raster_us': p99, 'over_16_667ms': overBudget, 'rss_bytes': ProcessInfo.currentRss, 'scroll_step_px': scrollStep})}',
    );
    if (benchmarkMode) exit(0);
  }
}
