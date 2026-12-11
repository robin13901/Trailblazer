// Calendar-month helpers for the Tanken / Kilometer analysis pages
// (2026-12-11). Pure Dart — no Flutter imports.
//
// Dates are packed `yyyyMMdd` ints (OdoStat convention, see
// `entry_formatting.dart`). Day arithmetic goes through [dayIndex], which uses
// UTC so a DST switch inside a month never shifts a day boundary.

import 'package:meta/meta.dart';

/// Milliseconds per day.
const int _millisecondsPerDay = 86400000;

/// Days since the Unix epoch for the packed `yyyyMMdd` [packedDate] (UTC, so
/// daylight-saving switches cannot make a day 23 or 25 hours long).
int dayIndex(int packedDate) =>
    DateTime.utc(
      packedDate ~/ 10000,
      (packedDate % 10000) ~/ 100,
      packedDate % 100,
    ).millisecondsSinceEpoch ~/
    _millisecondsPerDay;

/// Inverse of [dayIndex]: days since the epoch → packed `yyyyMMdd`.
int packedDateFromDayIndex(int day) {
  final date = DateTime.fromMillisecondsSinceEpoch(
    day * _millisecondsPerDay,
    isUtc: true,
  );
  return date.year * 10000 + date.month * 100 + date.day;
}

/// True when the packed `yyyyMMdd` [packedDate] is the 1st of a month.
bool isMonthStartDate(int packedDate) => packedDate % 100 == 1;

/// Weekday of [packedDate], 0 = Monday … 6 = Sunday.
int weekdayIndex(int packedDate) =>
    DateTime.utc(
      packedDate ~/ 10000,
      (packedDate % 10000) ~/ 100,
      packedDate % 100,
    ).weekday -
    1;

/// A calendar month (year + month 1–12), ordered chronologically.
@immutable
class CalendarMonth implements Comparable<CalendarMonth> {
  const CalendarMonth(this.year, this.month)
    : assert(month >= 1 && month <= 12, 'month must be 1..12');

  /// The month containing the packed `yyyyMMdd` [packedDate].
  factory CalendarMonth.ofPackedDate(int packedDate) =>
      CalendarMonth(packedDate ~/ 10000, (packedDate % 10000) ~/ 100);

  /// The month containing [date] (its local calendar date).
  factory CalendarMonth.ofDate(DateTime date) =>
      CalendarMonth(date.year, date.month);

  final int year;
  final int month;

  /// Months since year 0 — consecutive months differ by exactly 1.
  int get absoluteIndex => year * 12 + month - 1;

  CalendarMonth get next =>
      month == 12 ? CalendarMonth(year + 1, 1) : CalendarMonth(year, month + 1);

  CalendarMonth get previous =>
      month == 1 ? CalendarMonth(year - 1, 12) : CalendarMonth(year, month - 1);

  /// The 1st of this month, packed `yyyyMMdd`.
  int get firstDayPacked => year * 10000 + month * 100 + 1;

  /// Number of days in this month (leap years included).
  int get dayCount => dayIndex(next.firstDayPacked) - dayIndex(firstDayPacked);

  /// True when the packed [packedDate] falls inside this month.
  bool containsPackedDate(int packedDate) =>
      packedDate ~/ 100 == year * 100 + month;

  @override
  int compareTo(CalendarMonth other) =>
      absoluteIndex.compareTo(other.absoluteIndex);

  @override
  bool operator ==(Object other) =>
      other is CalendarMonth && other.year == year && other.month == month;

  @override
  int get hashCode => Object.hash(year, month);

  @override
  String toString() => 'CalendarMonth($year-$month)';
}

/// Consecutive months from [first] to [last] (both inclusive). Empty when
/// [last] is before [first].
List<CalendarMonth> monthsBetween(CalendarMonth first, CalendarMonth last) {
  final months = <CalendarMonth>[];
  for (var month = first; month.compareTo(last) <= 0; month = month.next) {
    months.add(month);
  }
  return months;
}

const List<String> _germanMonthAbbreviations = [
  'Jan.',
  'Feb.',
  'März',
  'Apr.',
  'Mai',
  'Juni',
  'Juli',
  'Aug.',
  'Sep.',
  'Okt.',
  'Nov.',
  'Dez.',
];

const List<String> _germanMonthNames = [
  'Januar',
  'Februar',
  'März',
  'April',
  'Mai',
  'Juni',
  'Juli',
  'August',
  'September',
  'Oktober',
  'November',
  'Dezember',
];

/// German month abbreviation (Duden style): 1 → `Jan.`, 3 → `März`.
String germanMonthAbbreviation(int month) =>
    _germanMonthAbbreviations[month - 1];

/// Full German month name: 3 → `März`.
String germanMonthName(int month) => _germanMonthNames[month - 1];

/// Chart axis label: `Jan.` or, with [withYear], `Jan. 25`.
String monthAxisLabel(CalendarMonth month, {required bool withYear}) {
  final abbreviation = germanMonthAbbreviation(month.month);
  if (!withYear) return abbreviation;
  final shortYear = (month.year % 100).toString().padLeft(2, '0');
  return '$abbreviation $shortYear';
}

/// Tooltip label: `März 2026`.
String monthTooltipLabel(CalendarMonth month) =>
    '${germanMonthName(month.month)} ${month.year}';
