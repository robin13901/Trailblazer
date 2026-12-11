// Shared look of the analysis charts (2026-12-11): modern + minimal — primary
// colour, a few horizontal hairlines, no border, rounded bar tops, round line
// caps, at most 3 left labels and 4 month labels so nothing overlaps on a
// phone.

import 'dart:math' as math;

import 'package:auto_explore/features/vehicles/domain/calendar_month.dart';
import 'package:auto_explore/features/vehicles/domain/entry_formatting.dart';
import 'package:auto_explore/features/vehicles/domain/stats_range.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';

/// A value axis: `[minimum, maximum]` in steps of [interval].
class AxisScale {
  const AxisScale({
    required this.minimum,
    required this.maximum,
    required this.interval,
  });

  final double minimum;
  final double maximum;
  final double interval;
}

/// "Nice" value axis covering `[dataMinimum, dataMaximum]` with at most
/// [maximumSteps] steps of 1 / 2 / 2,5 / 5 × 10ⁿ, never finer than
/// [minimumInterval] (1 for counts).
AxisScale niceAxisScale({
  required double dataMinimum,
  required double dataMaximum,
  int maximumSteps = 3,
  double minimumInterval = 0,
}) {
  var low = dataMinimum;
  var high = dataMaximum;
  if (high <= low) {
    if (high == 0) {
      high = 1;
    } else {
      final padding = high.abs() * 0.05;
      low -= padding;
      high += padding;
    }
  }
  final rawInterval = (high - low) / maximumSteps;
  final magnitude = math
      .pow(10, (math.log(rawInterval) / math.ln10).floor())
      .toDouble();
  for (final multiplier in const [1.0, 2.0, 2.5, 5.0, 10.0, 20.0, 25.0, 50.0]) {
    final interval = math.max(multiplier * magnitude, minimumInterval);
    final minimum = (low / interval).floor() * interval;
    var maximum = (high / interval).ceil() * interval;
    if (maximum <= minimum) maximum = minimum + interval;
    if (((maximum - minimum) / interval).round() <= maximumSteps) {
      return AxisScale(minimum: minimum, maximum: maximum, interval: interval);
    }
  }
  return AxisScale(minimum: low, maximum: high, interval: high - low);
}

/// Compact German axis label for [value] on an axis stepping by [interval]:
/// `1500` → `1.500`, `1.6` → `1,6`, `1.75` → `1,75`.
String formatAxisValue(double value, double interval) {
  final fractionDigits = interval >= 1
      ? 0
      : interval >= 0.1 &&
            (interval * 10 - (interval * 10).round()).abs() < 1e-9
      ? 1
      : 2;
  return formatDecimalDe(value, fractionDigits: fractionDigits);
}

/// Colours, text styles and fl_chart building blocks shared by all charts.
class ChartStyle {
  const ChartStyle._({
    required this.barColor,
    required this.gridColor,
    required this.axisLabelStyle,
    required this.tooltipBackgroundColor,
    required this.tooltipTextStyle,
    required this.placeholderStyle,
  });

  factory ChartStyle.of(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    return ChartStyle._(
      barColor: colorScheme.primary,
      gridColor: colorScheme.onSurface.withValues(alpha: 0.08),
      axisLabelStyle: (theme.textTheme.labelSmall ?? const TextStyle())
          .copyWith(color: colorScheme.onSurfaceVariant),
      tooltipBackgroundColor: colorScheme.inverseSurface,
      tooltipTextStyle: (theme.textTheme.labelMedium ?? const TextStyle())
          .copyWith(color: colorScheme.onInverseSurface),
      placeholderStyle: (theme.textTheme.bodySmall ?? const TextStyle())
          .copyWith(color: colorScheme.onSurfaceVariant),
    );
  }

  /// Height of every chart area.
  static const double chartHeight = 180;

  /// Opacity of bars for months that are only partly covered.
  static const double partialAlpha = 0.45;

  /// Space reserved for the left value labels.
  static const double leftAxisReservedSize = 40;

  final Color barColor;
  final Color gridColor;
  final TextStyle axisLabelStyle;
  final Color tooltipBackgroundColor;
  final TextStyle tooltipTextStyle;
  final TextStyle placeholderStyle;

  /// Rounded top of a bar.
  static const BorderRadius rodBorderRadius = BorderRadius.vertical(
    top: Radius.circular(6),
  );

  /// Bar width for [count] bars across [availableWidth] (60 % of a slot,
  /// between 2 and 14 dp).
  static double barWidth(double availableWidth, int count) {
    if (count <= 0) return 14;
    return (availableWidth / count * 0.6).clamp(2, 14).toDouble();
  }

  /// Horizontal hairlines only, one per [AxisScale.interval].
  FlGridData horizontalGrid(AxisScale scale) => FlGridData(
    drawVerticalLine: false,
    horizontalInterval: scale.interval,
    getDrawingHorizontalLine: (_) => FlLine(color: gridColor, strokeWidth: 1),
  );

  /// Titles with the given left / bottom axes and nothing on top / right.
  FlTitlesData titles({
    required AxisTitles left,
    required AxisTitles bottom,
  }) => FlTitlesData(
    leftTitles: left,
    bottomTitles: bottom,
    topTitles: const AxisTitles(),
    rightTitles: const AxisTitles(),
  );

  /// Left value labels, the minimum (baseline) omitted → at most 3 labels.
  AxisTitles leftValueTitles(AxisScale scale) => AxisTitles(
    sideTitles: SideTitles(
      showTitles: true,
      reservedSize: leftAxisReservedSize,
      interval: scale.interval,
      minIncluded: false,
      getTitlesWidget: (value, meta) => SideTitleWidget(
        meta: meta,
        child: Text(
          formatAxisValue(value, scale.interval),
          style: axisLabelStyle,
        ),
      ),
    ),
  );

  /// Month labels under the chart at the [monthLabelIndices] positions
  /// (integer x = month index), with a year suffix beyond 12 months.
  AxisTitles bottomMonthTitles(List<CalendarMonth> months) {
    final labelledIndices = monthLabelIndices(months.length).toSet();
    final withYear = monthLabelsNeedYear(months.length);
    return AxisTitles(
      sideTitles: SideTitles(
        showTitles: true,
        reservedSize: 24,
        interval: 1,
        getTitlesWidget: (value, meta) {
          final index = value.round();
          if ((value - index).abs() > 1e-6 ||
              !labelledIndices.contains(index) ||
              index >= months.length) {
            return const SizedBox.shrink();
          }
          return SideTitleWidget(
            meta: meta,
            child: Text(
              monthAxisLabel(months[index], withYear: withYear),
              style: axisLabelStyle,
            ),
          );
        },
      ),
    );
  }

  /// Bar tooltips; [textForGroup] returns null for bars without a tooltip.
  BarTouchData barTouch(String? Function(int groupIndex) textForGroup) =>
      BarTouchData(
        touchTooltipData: BarTouchTooltipData(
          getTooltipColor: (_) => tooltipBackgroundColor,
          tooltipBorderRadius: BorderRadius.circular(8),
          tooltipPadding: const EdgeInsets.symmetric(
            horizontal: 10,
            vertical: 6,
          ),
          fitInsideHorizontally: true,
          fitInsideVertically: true,
          getTooltipItem: (group, groupIndex, rod, rodIndex) {
            final text = textForGroup(groupIndex);
            return text == null ? null : BarTooltipItem(text, tooltipTextStyle);
          },
        ),
      );

  /// "Keine Daten" area of chart height.
  Widget emptyPlaceholder() => SizedBox(
    height: chartHeight,
    child: Center(child: Text('Keine Daten', style: placeholderStyle)),
  );
}
