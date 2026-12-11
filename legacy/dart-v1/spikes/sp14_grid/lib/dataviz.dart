import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';

class ChartSeries {
  const ChartSeries(this.label, this.marker, this.value, this.light, this.dark);

  final String label;
  final String marker;
  final double value;
  final Color light;
  final Color dark;

  Color color(bool darkMode) => darkMode ? dark : light;
}

const chartSurfaceDark = Color(0xFF0F172A);

const chartSeries = <ChartSeries>[
  ChartSeries('Выручка', '●', 8, Color(0xFF2563EB), Color(0xFF60A5FA)),
  ChartSeries('Чеки', '■', 6, Color(0xFFEA580C), Color(0xFFFB923C)),
  ChartSeries('Маржа', '▲', 7, Color(0xFF16A34A), Color(0xFF4ADE80)),
  ChartSeries('Налог', '◆', 4, Color(0xFF9333EA), Color(0xFFC4B5FD)),
  ChartSeries('Платежи', '✦', 5, Color(0xFF0EA5E9), Color(0xFF38BDF8)),
  ChartSeries('Возвраты', '✕', 2, Color(0xFFDB2777), Color(0xFFF472B6)),
  ChartSeries('Остаток', '⬟', 6, Color(0xFFCA8A04), Color(0xFFFACC15)),
  ChartSeries('Прочее', '◇', 3, Color(0xFF64748B), Color(0xFFCBD5E1)),
];

const sequentialDark = <Color>[
  Color(0xFFBFDBFE),
  Color(0xFF93C5FD),
  Color(0xFF60A5FA),
  Color(0xFF3B82F6),
  Color(0xFF2563EB),
];

const divergingDark = <Color>[
  Color(0xFFF87171),
  Color(0xFFCBD5E1),
  Color(0xFF60A5FA),
];

double contrastRatio(Color a, Color b) {
  double luminance(Color value) {
    double channel(double c) => c <= 0.04045
        ? c / 12.92
        : math.pow((c + 0.055) / 1.055, 2.4).toDouble();
    final r = channel(value.r);
    final g = channel(value.g);
    final blue = channel(value.b);
    return 0.2126 * r + 0.7152 * g + 0.0722 * blue;
  }

  final aLum = luminance(a);
  final bLum = luminance(b);
  final high = math.max(aLum, bLum);
  final low = math.min(aLum, bLum);
  return (high + 0.05) / (low + 0.05);
}

class CalibrationChart extends StatefulWidget {
  const CalibrationChart({super.key, required this.dark});

  final bool dark;

  @override
  State<CalibrationChart> createState() => _CalibrationChartState();
}

class _CalibrationChartState extends State<CalibrationChart> {
  bool showTable = false;

  @override
  Widget build(BuildContext context) {
    final background = widget.dark ? chartSurfaceDark : Colors.white;
    final foreground = widget.dark
        ? const Color(0xFFF1F5F9)
        : const Color(0xFF1E293B);
    return Card(
      color: background,
      child: SingleChildScrollView(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Серии · цвет + маркер + подпись',
                style: TextStyle(color: foreground),
              ),
              TextButton(
                onPressed: () => setState(() => showTable = !showTable),
                child: Text(
                  showTable ? 'Показать график' : 'Показать таблицей',
                ),
              ),
              if (showTable)
                DataTable(
                  columns: const [
                    DataColumn(label: Text('Серия')),
                    DataColumn(label: Text('Значение')),
                  ],
                  rows: [
                    for (final series in chartSeries)
                      DataRow(
                        cells: [
                          DataCell(Text('${series.marker} ${series.label}')),
                          DataCell(Text('${series.value.toInt()}')),
                        ],
                      ),
                  ],
                )
              else ...[
                SizedBox(
                  height: 180,
                  child: Semantics(
                    label: 'Диаграмма восьми серий; доступна табличная версия',
                    child: BarChart(
                      BarChartData(
                        maxY: 10,
                        barGroups: [
                          for (var i = 0; i < chartSeries.length; i++)
                            BarChartGroupData(
                              x: i,
                              barRods: [
                                BarChartRodData(
                                  toY: chartSeries[i].value,
                                  color: chartSeries[i].color(widget.dark),
                                  width: 26,
                                  borderRadius: BorderRadius.zero,
                                ),
                              ],
                            ),
                        ],
                        titlesData: FlTitlesData(
                          topTitles: const AxisTitles(
                            sideTitles: SideTitles(showTitles: false),
                          ),
                          rightTitles: const AxisTitles(
                            sideTitles: SideTitles(showTitles: false),
                          ),
                          leftTitles: const AxisTitles(
                            sideTitles: SideTitles(showTitles: false),
                          ),
                          bottomTitles: AxisTitles(
                            sideTitles: SideTitles(
                              showTitles: true,
                              reservedSize: 22,
                              getTitlesWidget: (value, meta) => Text(
                                '${value.toInt() + 1}',
                                style: TextStyle(
                                  color: foreground,
                                  fontSize: 12,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                Wrap(
                  spacing: 12,
                  children: [
                    for (var i = 0; i < chartSeries.length; i++)
                      Text(
                        '${i + 1} ${chartSeries[i].marker} ${chartSeries[i].label}: ${chartSeries[i].value.toInt()}',
                        style: TextStyle(color: foreground),
                      ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
