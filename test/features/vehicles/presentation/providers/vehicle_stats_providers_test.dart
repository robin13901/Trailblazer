// ProviderContainer tests for the analysis / interpolation providers
// (2026-12-11): real in-memory Drift + in-memory SharedPreferences.

import 'package:auto_explore/core/db/app_database.dart';
import 'package:auto_explore/core/db/app_database_providers.dart';
import 'package:auto_explore/core/prefs/app_prefs.dart';
import 'package:auto_explore/features/vehicles/data/vehicles_dao.dart';
import 'package:auto_explore/features/vehicles/domain/fuel_type.dart';
import 'package:auto_explore/features/vehicles/domain/stats_range.dart';
import 'package:auto_explore/features/vehicles/presentation/providers/vehicle_entry_providers.dart';
import 'package:auto_explore/features/vehicles/presentation/providers/vehicle_stats_providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import '../../../../helpers/test_database.dart';

void main() {
  late AppDatabase database;
  late VehiclesDao dao;
  late ProviderContainer container;
  late int vehicleId;

  ProviderContainer makeContainer() => ProviderContainer(
    overrides: [
      appDatabaseProvider.overrideWithValue(database),
      appPrefsProvider.overrideWith(
        (ref) => AppPrefs(SharedPreferencesAsync()),
      ),
      statsTodayProvider.overrideWithValue(DateTime(2026, 4, 15)),
    ],
  );

  /// Keeps the list provider alive and waits until Drift has emitted.
  Future<List<OdometerListEntry>> entriesAfterEmit() async {
    await container.read(activeVehicleOdometerReadingsProvider.future);
    await container.read(showInterpolatedOdometerProvider.future);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    return container.read(odometerListEntriesProvider);
  }

  setUp(() async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    database = createInMemoryDatabase();
    dao = VehiclesDao(database);
    vehicleId = await seedVehicle(database, name: 'Opel');
    container = makeContainer()..listen(odometerListEntriesProvider, (_, _) {});
  });

  tearDown(() async {
    container.dispose();
    await database.close();
  });

  Future<int> addReading(int date, int value) => dao.insertOdometerReading(
    OdometerReadingsCompanion.insert(
      date: date,
      vehicleId: vehicleId,
      value: value,
    ),
  );

  test(
    'interpolated month-starts merge newest first between real rows',
    () async {
      await addReading(20260115, 1000);
      await addReading(20260315, 3000);

      final entries = await entriesAfterEmit();
      expect(entries.map((entry) => entry.date), [
        20260315,
        20260301,
        20260201,
        20260115,
      ]);
      expect(entries[1], isA<InterpolatedOdometerEntry>());
      final newest = entries.first as RealOdometerEntry;
      expect(newest.previous?.date, 20260115, reason: 'previous REAL reading');
    },
  );

  test('adding and deleting a reading recalculates the rows', () async {
    await addReading(20260115, 1000);
    final laterId = await addReading(20260315, 3000);
    expect(await entriesAfterEmit(), hasLength(4));

    await addReading(20260301, 2500);
    var entries = await entriesAfterEmit();
    expect(entries.whereType<InterpolatedOdometerEntry>().map((e) => e.date), [
      20260201,
    ]);
    expect((entries[1] as RealOdometerEntry).isMonthStart, isTrue);

    await dao.deleteOdometerReading(laterId);
    entries = await entriesAfterEmit();
    expect(entries.whereType<InterpolatedOdometerEntry>(), hasLength(1));
    expect(entries.first.date, 20260301);
  });

  test('toggle hides interpolated rows and persists per device', () async {
    await addReading(20260115, 1000);
    await addReading(20260315, 3000);
    expect(
      await container.read(showInterpolatedOdometerProvider.future),
      isTrue,
    );

    await container
        .read(showInterpolatedOdometerProvider.notifier)
        .select(show: false);
    final entries = await entriesAfterEmit();
    expect(entries.whereType<InterpolatedOdometerEntry>(), isEmpty);
    expect(entries, hasLength(2));

    // A fresh container (≈ app restart) reads the stored value.
    final restarted = makeContainer();
    addTearDown(restarted.dispose);
    expect(
      await restarted.read(showInterpolatedOdometerProvider.future),
      isFalse,
    );
  });

  test('range selection is shared and drives the stats', () async {
    await addReading(20250101, 0);
    await addReading(20260401, 15000);
    await dao.insertRefuel(
      RefuelsCompanion.insert(
        date: 20240610,
        vehicleId: vehicleId,
        cost: 50,
        amount: 30,
        fuelType: FuelType.superE10,
      ),
    );
    await dao.insertRefuel(
      RefuelsCompanion.insert(
        date: 20260310,
        vehicleId: vehicleId,
        cost: 60,
        amount: 30,
        fuelType: FuelType.superE10,
      ),
    );
    final subscription = container.listen(refuelStatsProvider, (_, _) {});
    container.listen(odometerStatsProvider, (_, _) {});
    await container.read(activeVehicleRefuelsProvider.future);
    await entriesAfterEmit();

    expect(container.read(refuelStatsProvider).kpis.count, 1);
    expect(container.read(odometerStatsProvider).months, hasLength(12));

    container.read(statsRangeProvider.notifier).selectedRange = StatsRange.all;
    expect(subscription.read().kpis.count, 2);
    expect(
      container.read(odometerStatsProvider).months.first.year,
      2025,
      reason: 'Gesamt starts at the earliest odometer reading',
    );
  });
}
