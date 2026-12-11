// Range selection of the analysis pages (2026-12-11). Pure Dart.

import 'package:auto_explore/features/vehicles/domain/calendar_month.dart';

/// The range switcher of the Tanken / Kilometer analysis pages.
enum StatsRange {
  months12('12 Monate'),
  months24('24 Monate'),
  all('Gesamt');

  const StatsRange(this.label);

  /// German segment label.
  final String label;
}

/// The months shown for [range], oldest first.
///
/// 12 / 24 Monate: the current month (of [today]) plus the 11 / 23 previous
/// ones. Gesamt: the month of [earliestDataDate] (packed `yyyyMMdd`) up to the
/// current month — empty without data; a future-dated earliest entry yields
/// just the current month.
List<CalendarMonth> rangeMonths(
  StatsRange range, {
  required DateTime today,
  required int? earliestDataDate,
}) {
  final currentMonth = CalendarMonth.ofDate(today);
  switch (range) {
    case StatsRange.months12:
    case StatsRange.months24:
      final count = range == StatsRange.months12 ? 12 : 24;
      var first = currentMonth;
      for (var step = 1; step < count; step++) {
        first = first.previous;
      }
      return monthsBetween(first, currentMonth);
    case StatsRange.all:
      if (earliestDataDate == null) return const [];
      final first = CalendarMonth.ofPackedDate(earliestDataDate);
      if (first.compareTo(currentMonth) > 0) return [currentMonth];
      return monthsBetween(first, currentMonth);
  }
}

/// The inclusive date window `[first day of the first month, today]` of a
/// range, as packed `yyyyMMdd` ints.
class StatsDateWindow {
  const StatsDateWindow({required this.firstDate, required this.lastDate});

  /// Window for [months] ending [today]; null when [months] is empty.
  static StatsDateWindow? of(List<CalendarMonth> months, DateTime today) {
    if (months.isEmpty) return null;
    return StatsDateWindow(
      firstDate: months.first.firstDayPacked,
      lastDate: today.year * 10000 + today.month * 100 + today.day,
    );
  }

  final int firstDate;
  final int lastDate;

  bool containsPackedDate(int packedDate) =>
      packedDate >= firstDate && packedDate <= lastDate;
}

/// Indices (into a list of [count] months) that get an x-axis label: at most
/// [maxLabels], evenly spaced and anchored on the LAST (current) month so it
/// is always labelled. Ascending.
List<int> monthLabelIndices(int count, {int maxLabels = 4}) {
  if (count <= 0) return const [];
  final step = (count / maxLabels).ceil();
  return [
    for (var index = 0; index < count; index++)
      if ((count - 1 - index) % step == 0) index,
  ];
}

/// Axis labels carry a year suffix once a range spans more than 12 months.
bool monthLabelsNeedYear(int count) => count > 12;
