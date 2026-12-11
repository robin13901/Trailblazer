// Linear odometer timeline for the Kilometer page + analysis (2026-12-11).
// Pure Dart. Interpolated values are computed live from the REAL readings and
// never persisted — editing a reading changes them automatically.
//
// Rules (user decisions 2026-12-11):
// - linear between the two nearest REAL readings, no gap limit;
// - NEVER extrapolate before the first / after the last reading;
// - a decreasing segment (typo, odometer swap) yields no values / 0 km.

import 'dart:math' as math;

import 'package:auto_explore/features/vehicles/domain/calendar_month.dart';
import 'package:meta/meta.dart';

/// One real odometer reading: packed `yyyyMMdd` [date] and [value] in km.
class OdometerPoint {
  const OdometerPoint({required this.date, required this.value});

  final int date;
  final int value;
}

/// An interpolated reading on the 1st of a month that has no real reading.
@immutable
class InterpolatedMonthStart {
  const InterpolatedMonthStart({required this.date, required this.value});

  /// Packed `yyyyMMdd`, always the 1st of a month.
  final int date;

  /// Rounded km.
  final int value;

  @override
  bool operator ==(Object other) =>
      other is InterpolatedMonthStart &&
      other.date == date &&
      other.value == value;

  @override
  int get hashCode => Object.hash(date, value);

  @override
  String toString() => 'InterpolatedMonthStart($date, $value)';
}

class _TimelinePoint {
  const _TimelinePoint(this.date, this.day, this.value);

  final int date;
  final int day;
  final int value;
}

/// Real readings sorted by date (one point per date) with linear
/// interpolation between neighbours.
class OdometerTimeline {
  OdometerTimeline._(this._points);

  /// Builds the timeline from readings in any order. Several readings on the
  /// same date collapse to the highest value.
  factory OdometerTimeline.fromPoints(Iterable<OdometerPoint> points) {
    final maxValueByDate = <int, int>{};
    for (final point in points) {
      final existing = maxValueByDate[point.date];
      if (existing == null || point.value > existing) {
        maxValueByDate[point.date] = point.value;
      }
    }
    final dates = maxValueByDate.keys.toList()..sort();
    return OdometerTimeline._([
      for (final date in dates)
        _TimelinePoint(date, dayIndex(date), maxValueByDate[date]!),
    ]);
  }

  final List<_TimelinePoint> _points;

  bool get isEmpty => _points.isEmpty;

  /// Number of distinct reading dates.
  int get length => _points.length;

  /// Packed date of the earliest reading, null when empty.
  int? get firstDate => _points.isEmpty ? null : _points.first.date;

  /// The latest reading's value, null when empty.
  int? get latestValue => _points.isEmpty ? null : _points.last.value;

  /// Day index of the first / last reading (coverage bounds).
  int? get firstDay => _points.isEmpty ? null : _points.first.day;
  int? get lastDay => _points.isEmpty ? null : _points.last.day;

  /// True when [day] lies inside `[first reading, last reading]`.
  bool covers(int day) =>
      _points.isNotEmpty && day >= _points.first.day && day <= _points.last.day;

  /// The odometer value on [day] (a [dayIndex]): exact on a reading day,
  /// linear in between. Null outside the covered span (never extrapolates) or
  /// inside a decreasing segment.
  double? valueAtDay(int day) {
    if (!covers(day)) return null;
    for (var index = 0; index < _points.length; index++) {
      final point = _points[index];
      if (point.day == day) return point.value.toDouble();
      if (point.day > day) {
        final before = _points[index - 1];
        if (point.value < before.value) return null;
        final fraction = (day - before.day) / (point.day - before.day);
        return before.value + (point.value - before.value) * fraction;
      }
    }
    return null;
  }

  /// Days of `[fromDay, toDay]` inside the covered span.
  int coveredDaysBetween(int fromDay, int toDay) {
    if (_points.isEmpty) return 0;
    final start = math.max(fromDay, _points.first.day);
    final end = math.min(toDay, _points.last.day);
    return math.max(0, end - start);
  }

  /// Kilometres driven between [fromDay] and [toDay], clamped to the covered
  /// span. Decreasing segments contribute 0.
  double distanceBetween(int fromDay, int toDay) {
    var distance = 0.0;
    for (var index = 1; index < _points.length; index++) {
      final before = _points[index - 1];
      final after = _points[index];
      final segmentDelta = after.value - before.value;
      if (segmentDelta <= 0) continue;
      final overlapStart = math.max(fromDay, before.day);
      final overlapEnd = math.min(toDay, after.day);
      if (overlapEnd <= overlapStart) continue;
      distance +=
          segmentDelta * (overlapEnd - overlapStart) / (after.day - before.day);
    }
    return distance;
  }

  /// Interpolated readings for every 1st of a month strictly between the
  /// first and last reading that has no real reading, oldest first. Values
  /// are rounded km; decreasing segments are skipped.
  List<InterpolatedMonthStart> monthStarts() {
    final monthStarts = <InterpolatedMonthStart>[];
    for (var index = 1; index < _points.length; index++) {
      final before = _points[index - 1];
      final after = _points[index];
      if (after.value < before.value) continue;
      // The first 1st after `before` — readings are on distinct dates, so a
      // 1st strictly inside the segment never has a real reading.
      for (
        var month = CalendarMonth.ofPackedDate(before.date).next;
        month.firstDayPacked < after.date;
        month = month.next
      ) {
        final day = dayIndex(month.firstDayPacked);
        final fraction = (day - before.day) / (after.day - before.day);
        monthStarts.add(
          InterpolatedMonthStart(
            date: month.firstDayPacked,
            value: (before.value + (after.value - before.value) * fraction)
                .round(),
          ),
        );
      }
    }
    return monthStarts;
  }
}
