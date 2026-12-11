import 'package:auto_explore/features/vehicles/domain/calendar_month.dart';
import 'package:auto_explore/features/vehicles/presentation/widgets/stats/chart_style.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';

/// One bar per month (km, € or consumption). A null value is a gap (no bar);
/// partial months are drawn lighter.
class MonthlyBarChart extends StatelessWidget {
  const MonthlyBarChart({
    required this.months,
    required this.values,
    required this.formatValue,
    this.partialMonths,
    super.key,
  });

  final List<CalendarMonth> months;

  /// Same length as [months]; null = no bar.
  final List<double?> values;

  /// Same length as [months]; true = lighter bar. Null = all complete.
  final List<bool>? partialMonths;

  /// Tooltip value text, e.g. `1.234 km`.
  final String Function(double value) formatValue;

  @override
  Widget build(BuildContext context) {
    final style = ChartStyle.of(context);
    final presentValues = values.whereType<double>();
    if (months.isEmpty || presentValues.every((value) => value == 0)) {
      return style.emptyPlaceholder();
    }
    final scale = niceAxisScale(
      dataMinimum: 0,
      dataMaximum: presentValues.reduce(
        (first, second) => first > second ? first : second,
      ),
    );
    return SizedBox(
      height: ChartStyle.chartHeight,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final barWidth = ChartStyle.barWidth(
            constraints.maxWidth - ChartStyle.leftAxisReservedSize,
            months.length,
          );
          return BarChart(
            BarChartData(
              minY: scale.minimum,
              maxY: scale.maximum,
              alignment: BarChartAlignment.spaceAround,
              borderData: FlBorderData(show: false),
              gridData: style.horizontalGrid(scale),
              titlesData: style.titles(
                left: style.leftValueTitles(scale),
                bottom: style.bottomMonthTitles(months),
              ),
              barTouchData: style.barTouch((index) {
                final value = values[index];
                if (value == null) return null;
                return '${monthTooltipLabel(months[index])}\n'
                    '${formatValue(value)}';
              }),
              barGroups: [
                for (var index = 0; index < months.length; index++)
                  BarChartGroupData(
                    x: index,
                    barRods: [
                      BarChartRodData(
                        toY: values[index] ?? 0,
                        width: barWidth,
                        borderRadius: ChartStyle.rodBorderRadius,
                        // A gap keeps its slot (equal spacing) but is
                        // invisible.
                        color: values[index] == null
                            ? Colors.transparent
                            : (partialMonths?[index] ?? false)
                            ? style.barColor.withValues(
                                alpha: ChartStyle.partialAlpha,
                              )
                            : style.barColor,
                      ),
                    ],
                  ),
              ],
            ),
          );
        },
      ),
    );
  }
}
