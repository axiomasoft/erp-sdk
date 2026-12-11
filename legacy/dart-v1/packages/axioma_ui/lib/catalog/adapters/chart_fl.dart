import 'package:axioma_ui/catalog/data_catalog.dart';
import 'package:axioma_ui/theme/generated/ax_tokens.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';

/// OSS chart backend isolated behind the semantic catalog interface.
final class FlChartAdapter implements AxChartAdapter {
  /// Creates a fl chart adapter from host inputs.
  const FlChartAdapter();
  @override
  Widget build(List<CatalogPoint> points, {required String semanticLabel}) =>
      Builder(
        builder: (context) {
          final tokens = Theme.of(context).extension<AxTokens>()!;
          return Semantics(
            label: semanticLabel,
            child: LineChart(
              LineChartData(
                lineBarsData: [
                  LineChartBarData(
                    spots: [for (final p in points) FlSpot(p.x, p.y)],
                    color: tokens.primary,
                  ),
                ],
              ),
            ),
          );
        },
      );
}
