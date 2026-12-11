import 'package:auto_explore/features/vehicles/domain/calendar_month.dart';
import 'package:auto_explore/features/vehicles/domain/odometer_timeline.dart';
import 'package:flutter_test/flutter_test.dart';

OdometerTimeline timelineOf(List<(int, int)> readings) =>
    OdometerTimeline.fromPoints([
      for (final (date, value) in readings)
        OdometerPoint(date: date, value: value),
    ]);

void main() {
  group('monthStarts', () {
    test('a reading exactly on the 1st yields no interpolated row', () {
      final timeline = timelineOf([(20260101, 1000), (20260201, 2000)]);
      expect(timeline.monthStarts(), isEmpty);
    });

    test('nothing before the first or after the last reading', () {
      final timeline = timelineOf([(20260115, 1000), (20260315, 3000)]);
      final starts = timeline.monthStarts();
      expect(starts.map((start) => start.date), [20260201, 20260301]);
    });

    test('linear value, rounded km', () {
      // 10 Jan → 10 Feb is 31 days; 1 Feb is day 22 → 1000 + 22/31 × 100.
      final timeline = timelineOf([(20260110, 1000), (20260210, 1100)]);
      expect(timeline.monthStarts(), [
        const InterpolatedMonthStart(date: 20260201, value: 1071),
      ]);
    });

    test('a two-year gap interpolates every month (no gap limit)', () {
      final timeline = timelineOf([(20210201, 10000), (20221101, 30000)]);
      final starts = timeline.monthStarts();
      expect(starts, hasLength(20));
      expect(starts.first.date, 20210301);
      expect(starts.last.date, 20221001);
      for (var index = 1; index < starts.length; index++) {
        expect(starts[index].value, greaterThan(starts[index - 1].value));
      }
    });

    test('duplicate dates collapse to the highest value', () {
      final timeline = timelineOf([
        (20260110, 1000),
        (20260110, 900),
        (20260210, 1100),
      ]);
      expect(timeline.length, 2);
      expect(timeline.monthStarts().single.value, 1071);
    });

    test('a decreasing segment is skipped', () {
      final timeline = timelineOf([
        (20260115, 5000),
        (20260215, 4000),
        (20260315, 4500),
      ]);
      expect(timeline.monthStarts().map((start) => start.date), [20260301]);
    });

    test('a single reading yields nothing', () {
      expect(timelineOf([(20260115, 5000)]).monthStarts(), isEmpty);
      expect(timelineOf([]).monthStarts(), isEmpty);
    });

    test('DST months interpolate on whole days', () {
      // 1 Mar → 1 May, 61 days, 6100 km → exactly 100 km/day; 1 Apr = day 31.
      final timeline = timelineOf([(20260301, 0), (20260501, 6100)]);
      expect(
        timeline.monthStarts().single,
        const InterpolatedMonthStart(date: 20260401, value: 3100),
      );
    });
  });

  group('valueAtDay', () {
    final timeline = timelineOf([(20260101, 1000), (20260111, 2000)]);

    test('exact, linear, never extrapolated', () {
      expect(timeline.valueAtDay(dayIndex(20260101)), 1000);
      expect(timeline.valueAtDay(dayIndex(20260106)), 1500);
      expect(timeline.valueAtDay(dayIndex(20251231)), isNull);
      expect(timeline.valueAtDay(dayIndex(20260112)), isNull);
    });

    test('null on a decreasing segment', () {
      final decreasing = timelineOf([(20260101, 2000), (20260111, 1000)]);
      expect(decreasing.valueAtDay(dayIndex(20260105)), isNull);
      expect(decreasing.valueAtDay(dayIndex(20260111)), 1000);
    });
  });

  group('distanceBetween', () {
    final timeline = timelineOf([(20260101, 1000), (20260111, 2000)]);

    test('clamped to coverage', () {
      expect(
        timeline.distanceBetween(dayIndex(20251201), dayIndex(20260201)),
        1000,
      );
      expect(
        timeline.distanceBetween(dayIndex(20260106), dayIndex(20260201)),
        500,
      );
      expect(
        timeline.distanceBetween(dayIndex(20260201), dayIndex(20260301)),
        0,
      );
    });

    test('decreasing segments count 0', () {
      final withDrop = timelineOf([
        (20260101, 1000),
        (20260111, 2000),
        (20260121, 500),
        (20260131, 1500),
      ]);
      expect(
        withDrop.distanceBetween(dayIndex(20260101), dayIndex(20260131)),
        2000,
      );
    });
  });
}
