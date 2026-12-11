// Providers for the Tanken / Kilometer analysis pages and the interpolated
// month-start rows of the Kilometer list (2026-12-11). Plain providers — no
// codegen. Everything is derived live from the active vehicle's entries, so
// inserting / editing / deleting an entry recalculates automatically;
// interpolated values are never persisted.

import 'package:auto_explore/core/db/app_database.dart';
import 'package:auto_explore/core/prefs/app_prefs.dart';
import 'package:auto_explore/features/vehicles/data/vehicle_providers.dart';
import 'package:auto_explore/features/vehicles/domain/calendar_month.dart';
import 'package:auto_explore/features/vehicles/domain/odometer_timeline.dart';
import 'package:auto_explore/features/vehicles/domain/stats_range.dart';
import 'package:auto_explore/features/vehicles/domain/vehicle_stats_calculator.dart';
import 'package:auto_explore/features/vehicles/presentation/providers/vehicle_entry_providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// "Today" for the analysis ranges. Overridable in tests.
final statsTodayProvider = Provider<DateTime>((ref) => DateTime.now());

/// The selected range of the analysis pages — shared by both pages, not
/// persisted (resets to 12 Monate on app start).
class StatsRangeNotifier extends Notifier<StatsRange> {
  @override
  StatsRange build() => StatsRange.months12;

  /// The selected range (same as `state`).
  StatsRange get selectedRange => state;

  /// Selects [selectedRange].
  set selectedRange(StatsRange selectedRange) => state = selectedRange;
}

final statsRangeProvider = NotifierProvider<StatsRangeNotifier, StatsRange>(
  StatsRangeNotifier.new,
);

/// The active vehicle's odometer timeline (real readings only).
final activeOdometerTimelineProvider = Provider<OdometerTimeline>((ref) {
  final readings =
      ref.watch(activeVehicleOdometerReadingsProvider).value ??
      const <OdometerReading>[];
  return OdometerTimeline.fromPoints([
    for (final reading in readings)
      OdometerPoint(date: reading.date, value: reading.value),
  ]);
});

/// The active vehicle's refuels as plain [RefuelPoint]s.
final activeRefuelPointsProvider = Provider<List<RefuelPoint>>((ref) {
  final refuels =
      ref.watch(activeVehicleRefuelsProvider).value ?? const <Refuel>[];
  return [
    for (final refuel in refuels)
      RefuelPoint(date: refuel.date, cost: refuel.cost, amount: refuel.amount),
  ];
});

/// Kilometer analysis for the selected range.
final odometerStatsProvider = Provider<OdometerStats>((ref) {
  final vehicle = ref.watch(activeVehicleProvider).value;
  return computeOdometerStats(
    timeline: ref.watch(activeOdometerTimelineProvider),
    refuels: ref.watch(activeRefuelPointsProvider),
    range: ref.watch(statsRangeProvider),
    today: ref.watch(statsTodayProvider),
    initialMileage: vehicle?.initialMileage,
  );
});

/// Tanken analysis for the selected range.
final refuelStatsProvider = Provider<RefuelStats>((ref) {
  return computeRefuelStats(
    refuels: ref.watch(activeRefuelPointsProvider),
    range: ref.watch(statsRangeProvider),
    today: ref.watch(statsTodayProvider),
  );
});

/// Show / hide the interpolated month-start rows in the Kilometer list,
/// remembered per device (SharedPreferences). Defaults to shown.
class ShowInterpolatedOdometerNotifier extends AsyncNotifier<bool> {
  @override
  Future<bool> build() =>
      ref.watch(appPrefsProvider).getShowInterpolatedOdometer();

  /// Persists [show] and updates the state immediately.
  Future<void> select({required bool show}) async {
    state = AsyncData(show);
    await ref.read(appPrefsProvider).setShowInterpolatedOdometer(show: show);
  }
}

final showInterpolatedOdometerProvider =
    AsyncNotifierProvider<ShowInterpolatedOdometerNotifier, bool>(
      ShowInterpolatedOdometerNotifier.new,
    );

/// One row of the Kilometer list.
sealed class OdometerListEntry {
  const OdometerListEntry();

  /// Packed `yyyyMMdd`.
  int get date;
}

/// A stored reading. [previous] is the previous REAL reading in time (for the
/// "+x km" delta); [isMonthStart] highlights readings on the 1st.
class RealOdometerEntry extends OdometerListEntry {
  const RealOdometerEntry({required this.reading, required this.previous});

  final OdometerReading reading;
  final OdometerReading? previous;

  @override
  int get date => reading.date;

  bool get isMonthStart => isMonthStartDate(reading.date);
}

/// A computed month-start value — read-only, never persisted.
class InterpolatedOdometerEntry extends OdometerListEntry {
  const InterpolatedOdometerEntry({required this.date, required this.value});

  @override
  final int date;
  final int value;
}

/// The Kilometer list: real readings plus (unless toggled off) interpolated
/// month-starts, newest first.
final odometerListEntriesProvider = Provider<List<OdometerListEntry>>((ref) {
  final readings =
      ref.watch(activeVehicleOdometerReadingsProvider).value ??
      const <OdometerReading>[];
  final showInterpolated =
      ref.watch(showInterpolatedOdometerProvider).value ?? true;
  final interpolated = showInterpolated
      ? ref.watch(activeOdometerTimelineProvider).monthStarts().reversed
      : const <InterpolatedMonthStart>[];

  final entries = <OdometerListEntry>[];
  final interpolatedIterator = interpolated.iterator;
  var pendingInterpolated = interpolatedIterator.moveNext()
      ? interpolatedIterator.current
      : null;
  // Readings arrive newest first; interpolated dates never equal a real date.
  for (var index = 0; index < readings.length; index++) {
    final reading = readings[index];
    while (pendingInterpolated != null &&
        pendingInterpolated.date > reading.date) {
      entries.add(
        InterpolatedOdometerEntry(
          date: pendingInterpolated.date,
          value: pendingInterpolated.value,
        ),
      );
      pendingInterpolated = interpolatedIterator.moveNext()
          ? interpolatedIterator.current
          : null;
    }
    entries.add(
      RealOdometerEntry(
        reading: reading,
        previous: index + 1 < readings.length ? readings[index + 1] : null,
      ),
    );
  }
  return entries;
});
