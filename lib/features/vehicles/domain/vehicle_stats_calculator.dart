// Pure statistics for the Tanken / Kilometer analysis pages (2026-12-11).
// No Flutter, no Drift: the providers map database rows to [RefuelPoint] /
// [OdometerTimeline] and call [computeOdometerStats] / [computeRefuelStats].

import 'package:auto_explore/features/vehicles/domain/calendar_month.dart';
import 'package:auto_explore/features/vehicles/domain/odometer_timeline.dart';
import 'package:auto_explore/features/vehicles/domain/stats_range.dart';

/// Average month length in days (365.2425 / 12) — scales km/day to km/month.
const double kAverageDaysPerMonth = 30.436875;

/// Below this many covered days the "Ø km pro Monat" KPI is not meaningful.
const int kMinimumCoveredDaysForAverage = 28;

/// Months with less driving are left out of the consumption chart: a single
/// refuel spread over a few km would show absurd l/100 km values.
const double kMinimumKilometersForConsumption = 50;

/// One refuel / charge: packed `yyyyMMdd` [date], [cost] in €, [amount] in
/// litres or kWh.
class RefuelPoint {
  const RefuelPoint({
    required this.date,
    required this.cost,
    required this.amount,
  });

  final int date;
  final double cost;
  final double amount;
}

/// Kilometres driven in [month]. [isComplete] when the whole month lies inside
/// the odometer coverage (no clamping at either end).
class MonthlyDistance {
  const MonthlyDistance({
    required this.month,
    required this.kilometers,
    required this.isComplete,
  });

  final CalendarMonth month;
  final double kilometers;
  final bool isComplete;
}

/// Kilometres driven per month of [months].
List<MonthlyDistance> monthlyDistances(
  OdometerTimeline timeline,
  List<CalendarMonth> months,
) {
  return [
    for (final month in months)
      () {
        final startDay = dayIndex(month.firstDayPacked);
        final endDay = dayIndex(month.next.firstDayPacked);
        return MonthlyDistance(
          month: month,
          kilometers: timeline.distanceBetween(startDay, endDay),
          isComplete: timeline.covers(startDay) && timeline.covers(endDay),
        );
      }(),
  ];
}

/// Ø km per month inside [window] ∩ odometer coverage, or null when fewer
/// than [kMinimumCoveredDaysForAverage] days are covered.
double? averageKilometersPerMonth(
  OdometerTimeline timeline,
  StatsDateWindow window,
) {
  final fromDay = dayIndex(window.firstDate);
  final toDay = dayIndex(window.lastDate);
  final coveredDays = timeline.coveredDaysBetween(fromDay, toDay);
  if (coveredDays < kMinimumCoveredDaysForAverage) return null;
  final kilometers = timeline.distanceBetween(fromDay, toDay);
  return kilometers / coveredDays * kAverageDaysPerMonth;
}

/// Kilometres since acquisition: latest reading − [initialMileage]. Null
/// without a start mileage, without readings, or when negative. Independent
/// of the selected range.
int? totalKilometersSinceAcquisition(
  OdometerTimeline timeline,
  int? initialMileage,
) {
  final latest = timeline.latestValue;
  if (initialMileage == null || latest == null) return null;
  final total = latest - initialMileage;
  return total < 0 ? null : total;
}

/// Sum of refuel amounts per month of [months] (same order).
List<double> _amountPerMonth(
  List<RefuelPoint> refuels,
  List<CalendarMonth> months,
) {
  final indexByMonth = {
    for (var index = 0; index < months.length; index++) months[index]: index,
  };
  final amounts = List<double>.filled(months.length, 0);
  for (final refuel in refuels) {
    final index = indexByMonth[CalendarMonth.ofPackedDate(refuel.date)];
    if (index != null) amounts[index] += refuel.amount;
  }
  return amounts;
}

/// Whether a month qualifies for the consumption figure.
bool _qualifiesForConsumption(MonthlyDistance distance, double amount) =>
    distance.isComplete &&
    distance.kilometers >= kMinimumKilometersForConsumption &&
    amount > 0;

/// Consumption per 100 km for each month: refuel amount in the month / km in
/// the month × 100. Null (a gap) for partial months, months under
/// [kMinimumKilometersForConsumption] km and months without refuels.
List<double?> monthlyConsumption(
  List<MonthlyDistance> distances,
  List<RefuelPoint> refuels,
) {
  final amounts = _amountPerMonth(refuels, [
    for (final distance in distances) distance.month,
  ]);
  return [
    for (var index = 0; index < distances.length; index++)
      _qualifiesForConsumption(distances[index], amounts[index])
          ? amounts[index] / distances[index].kilometers * 100
          : null,
  ];
}

/// Range average consumption over the qualifying months only (same rule as
/// [monthlyConsumption]); null when none qualifies.
double? averageConsumption(
  List<MonthlyDistance> distances,
  List<RefuelPoint> refuels,
) {
  final amounts = _amountPerMonth(refuels, [
    for (final distance in distances) distance.month,
  ]);
  var amountSum = 0.0;
  var kilometerSum = 0.0;
  for (var index = 0; index < distances.length; index++) {
    if (!_qualifiesForConsumption(distances[index], amounts[index])) continue;
    amountSum += amounts[index];
    kilometerSum += distances[index].kilometers;
  }
  return kilometerSum == 0 ? null : amountSum / kilometerSum * 100;
}

/// Everything the Kilometer analysis page shows for one range.
class OdometerStats {
  const OdometerStats({
    required this.months,
    required this.distances,
    required this.averageKilometersPerMonth,
    required this.totalKilometersSinceAcquisition,
    required this.consumptionPerMonth,
    required this.averageConsumption,
  });

  final List<CalendarMonth> months;
  final List<MonthlyDistance> distances;
  final double? averageKilometersPerMonth;
  final int? totalKilometersSinceAcquisition;

  /// Litres (or kWh) per 100 km per month; null = gap.
  final List<double?> consumptionPerMonth;
  final double? averageConsumption;
}

/// Kilometer page statistics. Gesamt starts at the earliest odometer reading.
OdometerStats computeOdometerStats({
  required OdometerTimeline timeline,
  required List<RefuelPoint> refuels,
  required StatsRange range,
  required DateTime today,
  required int? initialMileage,
}) {
  final months = rangeMonths(
    range,
    today: today,
    earliestDataDate: timeline.firstDate,
  );
  final window = StatsDateWindow.of(months, today);
  final distances = monthlyDistances(timeline, months);
  return OdometerStats(
    months: months,
    distances: distances,
    averageKilometersPerMonth: window == null
        ? null
        : averageKilometersPerMonth(timeline, window),
    totalKilometersSinceAcquisition: totalKilometersSinceAcquisition(
      timeline,
      initialMileage,
    ),
    consumptionPerMonth: monthlyConsumption(distances, refuels),
    averageConsumption: averageConsumption(distances, refuels),
  );
}

/// The four KPI tiles of the Tanken page.
class RefuelKpis {
  const RefuelKpis({
    required this.totalCost,
    required this.totalAmount,
    required this.count,
    required this.averageDaysBetween,
  });

  final double totalCost;
  final double totalAmount;
  final int count;

  /// (last − first refuel day) / (count − 1); null below two refuels.
  /// Same-day duplicates count as separate refuels.
  final double? averageDaysBetween;
}

/// KPIs over [refuels] (already filtered to the window).
RefuelKpis refuelKpis(List<RefuelPoint> refuels) {
  var totalCost = 0.0;
  var totalAmount = 0.0;
  int? firstDay;
  int? lastDay;
  for (final refuel in refuels) {
    totalCost += refuel.cost;
    totalAmount += refuel.amount;
    final day = dayIndex(refuel.date);
    if (firstDay == null || day < firstDay) firstDay = day;
    if (lastDay == null || day > lastDay) lastDay = day;
  }
  return RefuelKpis(
    totalCost: totalCost,
    totalAmount: totalAmount,
    count: refuels.length,
    averageDaysBetween: refuels.length < 2
        ? null
        : (lastDay! - firstDay!) / (refuels.length - 1),
  );
}

/// One point of the unit-price line chart.
class PricePoint {
  const PricePoint({
    required this.date,
    required this.unitPrice,
    required this.monthPosition,
  });

  final int date;

  /// € per litre / kWh.
  final double unitPrice;

  /// Fractional month index relative to the first range month: the 1st of
  /// month `i` is `i`, the middle of it ≈ `i + 0.5`.
  final double monthPosition;
}

/// One price point per refuel with a positive amount, oldest first.
List<PricePoint> pricePoints(
  List<RefuelPoint> refuels,
  List<CalendarMonth> months,
) {
  if (months.isEmpty) return const [];
  final firstIndex = months.first.absoluteIndex;
  final points = [
    for (final refuel in refuels)
      if (refuel.amount > 0)
        () {
          final month = CalendarMonth.ofPackedDate(refuel.date);
          final dayOfMonth = refuel.date % 100;
          return PricePoint(
            date: refuel.date,
            unitPrice: refuel.cost / refuel.amount,
            monthPosition:
                month.absoluteIndex -
                firstIndex +
                (dayOfMonth - 1) / month.dayCount,
          );
        }(),
  ]..sort((first, second) => first.date.compareTo(second.date));
  return points;
}

/// Total cost per month of [months] (0 for months without refuels).
List<double> costPerMonth(
  List<RefuelPoint> refuels,
  List<CalendarMonth> months,
) {
  final indexByMonth = {
    for (var index = 0; index < months.length; index++) months[index]: index,
  };
  final costs = List<double>.filled(months.length, 0);
  for (final refuel in refuels) {
    final index = indexByMonth[CalendarMonth.ofPackedDate(refuel.date)];
    if (index != null) costs[index] += refuel.cost;
  }
  return costs;
}

/// Number of refuels per weekday, index 0 = Monday … 6 = Sunday.
List<int> weekdayHistogram(List<RefuelPoint> refuels) {
  final counts = List<int>.filled(7, 0);
  for (final refuel in refuels) {
    counts[weekdayIndex(refuel.date)]++;
  }
  return counts;
}

/// Everything the Tanken analysis page shows for one range.
class RefuelStats {
  const RefuelStats({
    required this.months,
    required this.kpis,
    required this.pricePoints,
    required this.costPerMonth,
    required this.weekdayCounts,
  });

  final List<CalendarMonth> months;
  final RefuelKpis kpis;
  final List<PricePoint> pricePoints;
  final List<double> costPerMonth;
  final List<int> weekdayCounts;
}

/// Tanken page statistics; refuels outside `[first range day, today]` are
/// ignored. Gesamt starts at the earliest refuel.
RefuelStats computeRefuelStats({
  required List<RefuelPoint> refuels,
  required StatsRange range,
  required DateTime today,
}) {
  int? earliestDate;
  for (final refuel in refuels) {
    if (earliestDate == null || refuel.date < earliestDate) {
      earliestDate = refuel.date;
    }
  }
  final months = rangeMonths(
    range,
    today: today,
    earliestDataDate: earliestDate,
  );
  final window = StatsDateWindow.of(months, today);
  final inWindow = window == null
      ? const <RefuelPoint>[]
      : [
          for (final refuel in refuels)
            if (window.containsPackedDate(refuel.date)) refuel,
        ];
  return RefuelStats(
    months: months,
    kpis: refuelKpis(inWindow),
    pricePoints: pricePoints(inWindow, months),
    costPerMonth: costPerMonth(inWindow, months),
    weekdayCounts: weekdayHistogram(inWindow),
  );
}
