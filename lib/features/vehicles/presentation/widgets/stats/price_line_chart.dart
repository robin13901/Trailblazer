import 'package:auto_explore/features/vehicles/domain/calendar_month.dart';
import 'package:auto_explore/features/vehicles/domain/entry_formatting.dart';
import 'package:auto_explore/features/vehicles/domain/vehicle_stats_calculator.dart';
import 'package:auto_explore/features/vehicles/presentation/widgets/stats/chart_style.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';

/// Above this many points the dots are hidden (the line alone reads better).
const int _maximumPointsWithDots = 60;

/// Unit price (€/l or €/kWh), one point per refuel, over the range months.
class PriceLineChart extends StatelessWidget {
  const PriceLineChart({
    required this.months,
    required this.points,
    required this.electric,
    super.key,
  });

  final List<CalendarMonth> months;
  final List<PricePoint> points;
  final bool electric;

  @override
  Widget build(BuildContext context) {
    final style = ChartStyle.of(context);
    if (months.isEmpty || points.isEmpty) return style.emptyPlaceholder();
    var lowest = points.first.unitPrice;
    var highest = points.first.unitPrice;
    for (final point in points) {
      if (point.unitPrice < lowest) lowest = point.unitPrice;
      if (point.unitPrice > highest) highest = point.unitPrice;
    }
    final scale = niceAxisScale(dataMinimum: lowest, dataMaximum: highest);
    final color = style.barColor;
    return SizedBox(
      height: ChartStyle.chartHeight,
      child: LineChart(
        LineChartData(
          minX: 0,
          maxX: months.length.toDouble(),
          minY: scale.minimum,
          maxY: scale.maximum,
          borderData: FlBorderData(show: false),
          gridData: style.horizontalGrid(scale),
          titlesData: style.titles(
            left: style.leftValueTitles(scale),
            bottom: style.bottomMonthTitles(months),
          ),
          lineTouchData: LineTouchData(
            touchTooltipData: LineTouchTooltipData(
              getTooltipColor: (_) => style.tooltipBackgroundColor,
              tooltipBorderRadius: BorderRadius.circular(8),
              fitInsideHorizontally: true,
              fitInsideVertically: true,
              getTooltipItems: (touchedSpots) => [
                for (final spot in touchedSpots)
                  LineTooltipItem(
                    '${formatPackedDate(points[spot.spotIndex].date)}\n'
                    '${formatUnitPrice(spot.y, electric: electric)}',
                    style.tooltipTextStyle,
                  ),
              ],
            ),
          ),
          lineBarsData: [
            LineChartBarData(
              spots: [
                for (final point in points)
                  FlSpot(point.monthPosition, point.unitPrice),
              ],
              isCurved: true,
              preventCurveOverShooting: true,
              isStrokeCapRound: true,
              barWidth: 2.5,
              color: color,
              dotData: FlDotData(
                show: points.length <= _maximumPointsWithDots,
                getDotPainter: (spot, percent, bar, index) =>
                    FlDotCirclePainter(
                      radius: 2.5,
                      color: color,
                      strokeColor: color,
                    ),
              ),
              belowBarData: BarAreaData(
                show: true,
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    color.withValues(alpha: 0.18),
                    color.withValues(alpha: 0),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
