import 'package:auto_explore/features/vehicles/domain/calendar_month.dart';
import 'package:auto_explore/features/vehicles/domain/odometer_timeline.dart';
import 'package:auto_explore/features/vehicles/domain/stats_range.dart';
import 'package:auto_explore/features/vehicles/domain/vehicle_stats_calculator.dart';
import 'package:flutter_test/flutter_test.dart';

OdometerTimeline timelineOf(List<(int, int)> readings) =>
    OdometerTimeline.fromPoints([
      for (final (date, value) in readings)
        OdometerPoint(date: date, value: value),
    ]);

RefuelPoint refuel(int date, {double cost = 50, double amount = 30}) =>
    RefuelPoint(date: date, cost: cost, amount: amount);

void main() {
  group('monthlyDistances', () {
    test('complete only when both month bounds are covered', () {
      final timeline = timelineOf([(20260115, 0), (20260415, 3000)]);
      final distances = monthlyDistances(timeline, [
        const CalendarMonth(2026, 1),
        const CalendarMonth(2026, 2),
        const CalendarMonth(2026, 3),
        const CalendarMonth(2026, 4),
      ]);
      expect(distances.map((distance) => distance.isComplete), [
        false,
        true,
        true,
        false,
      ]);
      // 90 days for 3000 km → 33.33 km/day; February has 28 days.
      expect(distances[1].kilometers, closeTo(28 * 3000 / 90, 1e-9));
      // January: 15 Jan → 1 Feb = 17 days, clamped at the first reading.
      expect(distances[0].kilometers, closeTo(17 * 3000 / 90, 1e-9));
    });
  });

  group('averageKilometersPerMonth', () {
    test('null below 28 covered days', () {
      final timeline = timelineOf([(20260101, 0), (20260125, 1000)]);
      const window = StatsDateWindow(firstDate: 20250201, lastDate: 20260131);
      expect(averageKilometersPerMonth(timeline, window), isNull);
    });

    test('km per covered day × average month length', () {
      final timeline = timelineOf([(20260101, 0), (20260301, 5900)]);
      // 59 covered days, 5900 km → 100 km/day.
      const window = StatsDateWindow(firstDate: 20250401, lastDate: 20260331);
      expect(
        averageKilometersPerMonth(timeline, window),
        closeTo(100 * kAverageDaysPerMonth, 1e-9),
      );
    });
  });

  group('totalKilometersSinceAcquisition', () {
    final timeline = timelineOf([(20260101, 1000), (20260301, 5000)]);

    test('latest − initial mileage', () {
      expect(totalKilometersSinceAcquisition(timeline, 800), 4200);
    });

    test('null without start mileage, readings, or when negative', () {
      expect(totalKilometersSinceAcquisition(timeline, null), isNull);
      expect(totalKilometersSinceAcquisition(timelineOf([]), 0), isNull);
      expect(totalKilometersSinceAcquisition(timeline, 9000), isNull);
    });
  });

  group('consumption', () {
    // 1 Jan → 1 Apr; January 3100 km (100/day), February 28 km
    // (1/day), March 3100 km (100/day) — piecewise segments.
    final timeline = timelineOf([
      (20260101, 0),
      (20260201, 3100),
      (20260301, 3128),
      (20260401, 6228),
    ]);
    final months = [
      const CalendarMonth(2025, 12),
      const CalendarMonth(2026, 1),
      const CalendarMonth(2026, 2),
      const CalendarMonth(2026, 3),
      const CalendarMonth(2026, 4),
    ];

    test('only complete months with ≥ 50 km and fuel', () {
      final distances = monthlyDistances(timeline, months);
      final consumption = monthlyConsumption(distances, [
        refuel(20251215, amount: 40),
        refuel(20260110, amount: 155),
        refuel(20260215, amount: 20),
        refuel(20260420, amount: 40),
      ]);
      expect(consumption[0], isNull, reason: 'partial (before coverage)');
      expect(consumption[1], closeTo(5, 1e-9), reason: '155 l / 3100 km');
      expect(consumption[2], isNull, reason: '28 km < 50 km');
      expect(consumption[3], isNull, reason: 'no refuel');
      expect(consumption[4], isNull, reason: 'partial (after coverage)');
    });

    test('range average uses the same rule; null when none qualifies', () {
      final distances = monthlyDistances(timeline, months);
      expect(
        averageConsumption(distances, [
          refuel(20260110, amount: 155),
          refuel(20260310, amount: 217),
          refuel(20260215, amount: 999),
        ]),
        closeTo((155 + 217) / 6200 * 100, 1e-9),
      );
      expect(averageConsumption(distances, const []), isNull);
    });
  });

  group('refuelKpis', () {
    test('empty', () {
      final kpis = refuelKpis(const []);
      expect(kpis.count, 0);
      expect(kpis.totalCost, 0);
      expect(kpis.averageDaysBetween, isNull);
    });

    test('one refuel has no interval', () {
      final kpis = refuelKpis([refuel(20260101, cost: 40, amount: 25)]);
      expect(kpis.count, 1);
      expect(kpis.totalCost, 40);
      expect(kpis.totalAmount, 25);
      expect(kpis.averageDaysBetween, isNull);
    });

    test('n refuels: span / (n − 1), same-day duplicates count', () {
      final kpis = refuelKpis([
        refuel(20260101),
        refuel(20260111),
        refuel(20260111),
        refuel(20260131),
      ]);
      expect(kpis.count, 4);
      expect(kpis.totalCost, 200);
      expect(kpis.averageDaysBetween, closeTo(10, 1e-9));
    });
  });

  group('refuel charts', () {
    final months = [const CalendarMonth(2026, 1), const CalendarMonth(2026, 2)];

    test('price points: one per refuel with amount, fractional x', () {
      final points = pricePoints([
        refuel(20260201, cost: 60),
        refuel(20260101, amount: 25),
        refuel(20260110, cost: 10, amount: 0),
      ], months);
      expect(points.map((point) => point.unitPrice), [2, 2]);
      expect(points.first.monthPosition, 0);
      expect(points.last.monthPosition, 1);
    });

    test('cost per month has a value for every month', () {
      expect(
        costPerMonth([
          refuel(20260105, cost: 10),
          refuel(20260120, cost: 15),
        ], months),
        [25, 0],
      );
    });

    test('weekday histogram Mo–So', () {
      expect(
        weekdayHistogram([
          refuel(20261207), // Monday
          refuel(20261207),
          refuel(20261213), // Sunday
        ]),
        [2, 0, 0, 0, 0, 0, 1],
      );
    });

    test('computeRefuelStats filters to the window', () {
      final stats = computeRefuelStats(
        refuels: [
          refuel(20240101, cost: 99),
          refuel(20260105, cost: 10),
          refuel(20260301, cost: 7),
        ],
        range: StatsRange.months12,
        today: DateTime(2026, 2, 15),
      );
      expect(stats.kpis.count, 1);
      expect(stats.kpis.totalCost, 10);
      expect(stats.months, hasLength(12));
      final allTime = computeRefuelStats(
        refuels: [refuel(20240101, cost: 99), refuel(20260105, cost: 10)],
        range: StatsRange.all,
        today: DateTime(2026, 2, 15),
      );
      expect(allTime.kpis.count, 2);
      expect(allTime.months.first, const CalendarMonth(2024, 1));
    });
  });
}
