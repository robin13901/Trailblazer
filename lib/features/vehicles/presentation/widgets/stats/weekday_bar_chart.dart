import 'package:auto_explore/features/vehicles/presentation/widgets/stats/chart_style.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';

const List<String> _weekdayLabels = ['Mo', 'Di', 'Mi', 'Do', 'Fr', 'Sa', 'So'];

const List<String> _weekdayNames = [
  'Montag',
  'Dienstag',
  'Mittwoch',
  'Donnerstag',
  'Freitag',
  'Samstag',
  'Sonntag',
];

/// Refuels per weekday, Mo–So.
class WeekdayBarChart extends StatelessWidget {
  const WeekdayBarChart({
    required this.counts,
    required this.countLabel,
    super.key,
  });

  /// Seven counts, Monday first.
  final List<int> counts;

  /// Tooltip noun for a count, e.g. `3 Tankvorgänge`.
  final String Function(int count) countLabel;

  @override
  Widget build(BuildContext context) {
    final style = ChartStyle.of(context);
    if (counts.every((count) => count == 0)) return style.emptyPlaceholder();
    final scale = niceAxisScale(
      dataMinimum: 0,
      dataMaximum: counts
          .reduce((first, second) => first > second ? first : second)
          .toDouble(),
      minimumInterval: 1,
    );
    return SizedBox(
      height: ChartStyle.chartHeight,
      child: BarChart(
        BarChartData(
          minY: scale.minimum,
          maxY: scale.maximum,
          alignment: BarChartAlignment.spaceAround,
          borderData: FlBorderData(show: false),
          gridData: style.horizontalGrid(scale),
          titlesData: style.titles(
            left: style.leftValueTitles(scale),
            bottom: AxisTitles(
              sideTitles: SideTitles(
                showTitles: true,
                reservedSize: 24,
                getTitlesWidget: (value, meta) => SideTitleWidget(
                  meta: meta,
                  child: Text(
                    _weekdayLabels[value.toInt()],
                    style: style.axisLabelStyle,
                  ),
                ),
              ),
            ),
          ),
          barTouchData: style.barTouch(
            (index) => '${_weekdayNames[index]}\n${countLabel(counts[index])}',
          ),
          barGroups: [
            for (var index = 0; index < counts.length; index++)
              BarChartGroupData(
                x: index,
                barRods: [
                  BarChartRodData(
                    toY: counts[index].toDouble(),
                    width: 14,
                    borderRadius: ChartStyle.rodBorderRadius,
                    color: style.barColor,
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}
