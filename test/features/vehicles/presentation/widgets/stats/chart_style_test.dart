import 'package:auto_explore/features/vehicles/domain/calendar_month.dart';
import 'package:auto_explore/features/vehicles/presentation/widgets/stats/chart_style.dart';
import 'package:auto_explore/features/vehicles/presentation/widgets/stats/monthly_bar_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('niceAxisScale', () {
    test('bars start at zero with at most three steps', () {
      final scale = niceAxisScale(dataMinimum: 0, dataMaximum: 2730);
      expect(scale.minimum, 0);
      expect(scale.interval, 1000);
      expect(scale.maximum, 3000);
    });

    test('price axis hugs the data range', () {
      final scale = niceAxisScale(dataMinimum: 1.62, dataMaximum: 1.94);
      expect(scale.interval, closeTo(0.2, 1e-9));
      expect(scale.minimum, closeTo(1.6, 1e-9));
      expect(scale.maximum, closeTo(2.0, 1e-9));
      expect(
        (scale.maximum - scale.minimum) / scale.interval,
        lessThanOrEqualTo(3.0001),
      );
    });

    test('counts never step below 1; flat data is padded', () {
      expect(
        niceAxisScale(
          dataMinimum: 0,
          dataMaximum: 2,
          minimumInterval: 1,
        ).interval,
        1,
      );
      final flat = niceAxisScale(dataMinimum: 1.8, dataMaximum: 1.8);
      expect(flat.maximum, greaterThan(flat.minimum));
      expect(niceAxisScale(dataMinimum: 0, dataMaximum: 0).maximum, 1);
    });
  });

  test('formatAxisValue is compact German', () {
    expect(formatAxisValue(1500, 500), '1.500');
    expect(formatAxisValue(1.6, 0.2), '1,6');
    expect(formatAxisValue(1.75, 0.25), '1,75');
  });

  test('barWidth is clamped between 2 and 14 dp', () {
    expect(ChartStyle.barWidth(300, 12), 14);
    expect(ChartStyle.barWidth(300, 120), 2);
    expect(ChartStyle.barWidth(300, 24), closeTo(7.5, 1e-9));
  });

  testWidgets('24 months render at most four month labels with years', (
    tester,
  ) async {
    var month = const CalendarMonth(2025, 1);
    final months = <CalendarMonth>[];
    for (var index = 0; index < 24; index++) {
      months.add(month);
      month = month.next;
    }
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 360,
            child: MonthlyBarChart(
              months: months,
              values: [for (var index = 0; index < 24; index++) 100.0 + index],
              formatValue: (value) => '$value',
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final monthLabels = find.byWidgetPredicate(
      (widget) =>
          widget is Text && RegExp(r' \d\d$').hasMatch(widget.data ?? ''),
    );
    expect(monthLabels, findsNWidgets(4));
    expect(find.text('Dez. 26'), findsOneWidget, reason: 'last month labelled');
  });
}
