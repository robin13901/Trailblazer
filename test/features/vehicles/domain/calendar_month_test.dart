import 'package:auto_explore/features/vehicles/domain/calendar_month.dart';
import 'package:auto_explore/features/vehicles/domain/stats_range.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('CalendarMonth', () {
    test('next / previous roll over the year', () {
      expect(const CalendarMonth(2025, 12).next, const CalendarMonth(2026, 1));
      expect(
        const CalendarMonth(2026, 1).previous,
        const CalendarMonth(2025, 12),
      );
    });

    test('first day packed, day count and ordering', () {
      expect(const CalendarMonth(2026, 3).firstDayPacked, 20260301);
      expect(const CalendarMonth(2024, 2).dayCount, 29);
      expect(const CalendarMonth(2026, 3).dayCount, 31, reason: 'DST month');
      expect(
        const CalendarMonth(2025, 12).compareTo(const CalendarMonth(2026, 1)),
        lessThan(0),
      );
      expect(
        CalendarMonth.ofPackedDate(20261015),
        const CalendarMonth(2026, 10),
      );
    });

    test('dayIndex is DST-safe (consecutive days differ by exactly 1)', () {
      // 2026-03-29 and 2026-10-25 are the German DST switch days.
      expect(dayIndex(20260330) - dayIndex(20260329), 1);
      expect(dayIndex(20261026) - dayIndex(20261025), 1);
      expect(dayIndex(20260401) - dayIndex(20260301), 31);
      expect(packedDateFromDayIndex(dayIndex(20261025)), 20261025);
    });

    test('weekdayIndex maps Monday to 0 and Sunday to 6', () {
      expect(weekdayIndex(20261207), 0, reason: 'Monday');
      expect(weekdayIndex(20261213), 6, reason: 'Sunday');
    });

    test('German month labels', () {
      expect(germanMonthAbbreviation(1), 'Jan.');
      expect(germanMonthAbbreviation(3), 'März');
      expect(germanMonthAbbreviation(6), 'Juni');
      expect(germanMonthAbbreviation(12), 'Dez.');
      expect(
        monthAxisLabel(const CalendarMonth(2025, 1), withYear: true),
        'Jan. 25',
      );
      expect(
        monthAxisLabel(const CalendarMonth(2025, 5), withYear: false),
        'Mai',
      );
      expect(monthTooltipLabel(const CalendarMonth(2026, 3)), 'März 2026');
    });
  });

  group('rangeMonths', () {
    final today = DateTime(2026, 2, 15);

    test('12 Monate = current month + 11 previous, across the year', () {
      final months = rangeMonths(
        StatsRange.months12,
        today: today,
        earliestDataDate: null,
      );
      expect(months, hasLength(12));
      expect(months.first, const CalendarMonth(2025, 3));
      expect(months.last, const CalendarMonth(2026, 2));
    });

    test('24 Monate', () {
      final months = rangeMonths(
        StatsRange.months24,
        today: today,
        earliestDataDate: 20260101,
      );
      expect(months, hasLength(24));
      expect(months.first, const CalendarMonth(2024, 3));
    });

    test('Gesamt runs from the earliest data month; empty without data', () {
      expect(
        rangeMonths(StatsRange.all, today: today, earliestDataDate: null),
        isEmpty,
      );
      final months = rangeMonths(
        StatsRange.all,
        today: today,
        earliestDataDate: 20231117,
      );
      expect(months.first, const CalendarMonth(2023, 11));
      expect(months.last, const CalendarMonth(2026, 2));
      expect(months, hasLength(28));
      expect(
        rangeMonths(StatsRange.all, today: today, earliestDataDate: 20270101),
        [const CalendarMonth(2026, 2)],
      );
    });

    test('date window spans first day of the range to today', () {
      final window = StatsDateWindow.of(
        rangeMonths(StatsRange.months12, today: today, earliestDataDate: null),
        today,
      )!;
      expect(window.firstDate, 20250301);
      expect(window.lastDate, 20260215);
      expect(window.containsPackedDate(20260216), isFalse);
      expect(StatsDateWindow.of(const [], today), isNull);
    });
  });

  group('monthLabelIndices', () {
    test('at most four labels, the last month always labelled', () {
      for (final count in [1, 7, 12, 24, 120]) {
        final indices = monthLabelIndices(count);
        expect(indices.length, lessThanOrEqualTo(4), reason: 'count $count');
        expect(indices.last, count - 1, reason: 'count $count');
      }
    });

    test('concrete spacing', () {
      expect(monthLabelIndices(12), [2, 5, 8, 11]);
      expect(monthLabelIndices(24), [5, 11, 17, 23]);
      expect(monthLabelIndices(1), [0]);
      expect(monthLabelIndices(7), [0, 2, 4, 6]);
      expect(monthLabelIndices(120), [29, 59, 89, 119]);
      expect(monthLabelIndices(0), isEmpty);
    });

    test('year suffix only beyond 12 months', () {
      expect(monthLabelsNeedYear(12), isFalse);
      expect(monthLabelsNeedYear(13), isTrue);
    });
  });
}
