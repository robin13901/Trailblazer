// Trailblazer DEV TOOL (not a CI test): verifies the OdoStat merge against the
// user's REAL data before shipping (2026-12-10).
//
// GATED: skips entirely unless both backups exist in [_backupDirectory]. Works
// on TEMP COPIES only — the originals are never opened for writing.
//
//   flutter test test/tools/odostat_merge_real_data_test.dart
//
// Checks:
//   1. The Trailblazer v11 backup migrates to v12 with every trip, point and
//      driven interval intact.
//   2. The OdoStat backup imports 1:1 (incl. the identical refuel pairs); a
//      second import adds nothing.
//   3. After assigning all trips to "Opel Astra", the per-vehicle recompute
//      reproduces the OLD global coverage exactly (same regions, same driven
//      metres); the second vehicle has no coverage and no trips.
//   4. Deleting the other vehicle leaves the Opel untouched.
//   5. Analysis stats (interpolated month-starts, Ø km, refuel KPIs) compute
//      sanely on the Opel's real entries — printed for a manual check.

@Timeout(Duration(minutes: 10))
library;

import 'dart:io';

import 'package:auto_explore/core/db/app_database.dart';
import 'package:auto_explore/core/db/daos/driven_way_intervals_dao.dart';
import 'package:auto_explore/core/db/daos/way_region_attribution_dao.dart';
import 'package:auto_explore/features/coverage/data/coverage_cache_dao.dart';
import 'package:auto_explore/features/matching/data/tile_bbox_math.dart';
import 'package:auto_explore/features/matching/data/way_candidate_source.dart';
import 'package:auto_explore/features/matching/domain/way_candidate.dart';
import 'package:auto_explore/features/regions/data/coverage_compute_service.dart';
import 'package:auto_explore/features/regions/data/region_totals_lookup.dart';
import 'package:auto_explore/features/settings/data/drift_backup_service.dart'
    show kCurrentSchemaVersion;
import 'package:auto_explore/features/trips/data/trips_dao.dart';
import 'package:auto_explore/features/vehicles/data/odostat_import_service.dart';
import 'package:auto_explore/features/vehicles/data/vehicles_dao.dart';
import 'package:auto_explore/features/vehicles/domain/calendar_month.dart';
import 'package:auto_explore/features/vehicles/domain/odometer_timeline.dart';
import 'package:auto_explore/features/vehicles/domain/stats_range.dart';
import 'package:auto_explore/features/vehicles/domain/vehicle_stats_calculator.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

const _backupDirectory =
    'C:/Users/I551358/Downloads/tmp-db-backups-trailblazer-odostat';

File? _findBackup(String extension) {
  final directory = Directory(_backupDirectory);
  if (!directory.existsSync()) return null;
  for (final entity in directory.listSync()) {
    if (entity is File && entity.path.endsWith(extension)) return entity;
  }
  return null;
}

/// No network: every driven way of a production DB is already attributed, so
/// STAGE 1 must never need tiles. Returning none keeps the test offline.
class _OfflineWaySource implements WayCandidateSource {
  @override
  Future<List<WayCandidate>> fetchWaysInBbox({
    required double minLat,
    required double minLon,
    required double maxLat,
    required double maxLon,
    bool throwOnError = true,
    Set<TileId>? restrictTiles,
    bool cacheOnly = false,
    void Function(int done, int total)? onTileProgress,
  }) async => const [];

  @override
  Future<List<RawTilePayload>> fetchRawTilesInBbox({
    required double minLat,
    required double minLon,
    required double maxLat,
    required double maxLon,
    bool throwOnError = true,
    Set<TileId>? restrictTiles,
    bool cacheOnly = false,
    void Function(int done, int total)? onTileProgress,
  }) async => const [];
}

class _NoTotals extends RegionTotalsLookup {
  @override
  Future<void> ensureLoaded() async {}

  @override
  double? totalFor(String osmId) => null;
}

void main() {
  final trailblazerBackup = _findBackup('.trailblazer');
  final odoStatBackup = _findBackup('.odostat');
  if (trailblazerBackup == null || odoStatBackup == null) {
    test(
      'OdoStat merge on real data (skipped — backups absent)',
      () {},
      skip: true,
    );
    return;
  }

  late Directory workDirectory;
  late AppDatabase db;
  late Map<String, ({double driven, double total})> oldCoverage;
  late Map<String, int> oldCounts;

  setUpAll(() async {
    workDirectory = Directory.systemTemp.createTempSync('odostat_merge_');
    final copyPath = p.join(workDirectory.path, 'app_db.sqlite');
    trailblazerBackup.copySync(copyPath);

    // Read the pre-migration truth straight from the untouched copy.
    final raw = sqlite3.open(copyPath, mode: OpenMode.readOnly);
    expect(raw.select('PRAGMA user_version').first.values.first, 11);
    oldCounts = {
      for (final table in ['trips', 'trip_points', 'driven_way_intervals'])
        table:
            raw.select('SELECT COUNT(*) AS c FROM $table').first['c']! as int,
    };
    oldCoverage = {
      for (final row in raw.select(
        'SELECT region_id, driven_length_m, total_length_m FROM coverage_cache '
        'WHERE driven_length_m > 0',
      ))
        row['region_id']! as String: (
          driven: (row['driven_length_m']! as num).toDouble(),
          total: (row['total_length_m']! as num).toDouble(),
        ),
    };
    raw.close();

    db = AppDatabase(NativeDatabase(File(copyPath)));
  });

  tearDownAll(() async {
    await db.close();
    workDirectory.deleteSync(recursive: true);
  });

  test('1. v11 → current keeps every trip, point and interval', () async {
    final row = await db
        .customSelect('PRAGMA user_version')
        .getSingle(); // opening runs the migration
    expect(row.data.values.first, kCurrentSchemaVersion);
    for (final entry in oldCounts.entries) {
      final count = await db
          .customSelect('SELECT COUNT(*) AS c FROM ${entry.key}')
          .getSingle();
      expect(count.read<int>('c'), entry.value, reason: entry.key);
    }
    expect(await VehiclesDao(db).countUnassignedTrips(), oldCounts['trips']);
    // Dev tool: progress output for the manual run.
    // ignore: avoid_print
    print('migrated: $oldCounts, ${oldCoverage.length} covered regions');
  });

  test('2. OdoStat import is 1:1 and idempotent', () async {
    final service = OdoStatImportService(db);
    final first = await service.importFile(odoStatBackup.path);
    final summary = first.when(ok: (s) => s, err: (e) => fail('$e'));
    // Dev tool: progress output for the manual run.
    // ignore: avoid_print
    print(
      'imported: vehicles ${summary.vehiclesCreated}, refuels '
      '${summary.refuelsImported}, odometer ${summary.odometerReadingsImported}',
    );

    final source = sqlite3.open(odoStatBackup.path, mode: OpenMode.readOnly);
    int sourceCount(String table) =>
        source.select('SELECT COUNT(*) AS c FROM $table').first['c']! as int;
    expect(summary.vehiclesCreated, sourceCount('vehicles'));
    expect(summary.refuelsImported, sourceCount('refuels'));
    expect(summary.odometerReadingsImported, sourceCount('odometer_readings'));
    source.close();

    final second = await service.importFile(odoStatBackup.path);
    expect(second.when(ok: (s) => s.nothingNew, err: (_) => false), isTrue);
  });

  test(
    '3. all trips → Opel: per-vehicle coverage == old global coverage',
    () async {
      final vehiclesDao = VehiclesDao(db);
      final opel = await vehiclesDao.getByName('Opel Astra');
      expect(opel, isNotNull);
      await vehiclesDao.assignUnassignedTrips(opel!.id);
      await vehiclesDao.setActive(opel.id);

      final service = CoverageComputeService(
        intervalsDao: DrivenWayIntervalsDao(db),
        waySource: _OfflineWaySource(),
        cacheDao: CoverageCacheDao(db),
        tripsDao: TripsDao(db),
        totalsLookup: _NoTotals(),
        attributionDao: WayRegionAttributionDao(db),
        compute: (tiles, bboxes, already) async => const [],
      );
      final result = await service.recompute();
      expect(result.isOk, isTrue);

      final cacheDao = CoverageCacheDao(db);
      final newRows = {
        for (final row in await cacheDao.getAllWithCoverage(opel.id))
          row.regionId: row,
      };
      expect(newRows.keys.toSet(), oldCoverage.keys.toSet());
      for (final entry in oldCoverage.entries) {
        final row = newRows[entry.key]!;
        expect(row.drivenLengthM, closeTo(entry.value.driven, 0.01));
        expect(row.totalLengthM, closeTo(entry.value.total, 0.01));
      }

      for (final other in await vehiclesDao.getAll()) {
        if (other.id == opel.id) continue;
        expect(await cacheDao.getAllWithCoverage(other.id), isEmpty);
        expect((await vehiclesDao.countData(other.id)).trips, 0);
      }
    },
  );

  test('4. deleting another vehicle leaves the Opel untouched', () async {
    final vehiclesDao = VehiclesDao(db);
    final opel = (await vehiclesDao.getByName('Opel Astra'))!;
    final before = await vehiclesDao.countData(opel.id);
    for (final other in await vehiclesDao.getAll()) {
      if (other.id != opel.id) {
        await vehiclesDao.deleteVehicleWithData(other.id);
      }
    }
    expect(await vehiclesDao.countData(opel.id), before);
    expect(
      await CoverageCacheDao(db).getAllWithCoverage(opel.id),
      hasLength(oldCoverage.length),
    );
  });

  test('5. analysis stats on the real entries', () async {
    final vehiclesDao = VehiclesDao(db);
    final opel = (await vehiclesDao.getByName('Opel Astra'))!;
    final readings = await (db.select(
      db.odometerReadings,
    )..where((row) => row.vehicleId.equals(opel.id))).get();
    final refuels = await (db.select(
      db.refuels,
    )..where((row) => row.vehicleId.equals(opel.id))).get();
    final timeline = OdometerTimeline.fromPoints([
      for (final reading in readings)
        OdometerPoint(date: reading.date, value: reading.value),
    ]);
    final refuelPoints = [
      for (final refuel in refuels)
        RefuelPoint(
          date: refuel.date,
          cost: refuel.cost,
          amount: refuel.amount,
        ),
    ];
    final realDates = {for (final reading in readings) reading.date};
    final monthStarts = timeline.monthStarts();
    for (final start in monthStarts) {
      expect(isMonthStartDate(start.date), isTrue);
      expect(realDates.contains(start.date), isFalse);
      expect(start.date, greaterThan(timeline.firstDate!));
    }
    // Dev tool: manual sanity output.
    // ignore: avoid_print
    print(
      'odometer: ${readings.length} readings '
      '(${readings.where((reading) => isMonthStartDate(reading.date)).length}'
      ' on the 1st), ${monthStarts.length} interpolated month-starts: '
      '${monthStarts.map((start) => '${start.date}=${start.value}').join(', ')}',
    );
    final today = DateTime.now();
    for (final range in StatsRange.values) {
      final odometerStats = computeOdometerStats(
        timeline: timeline,
        refuels: refuelPoints,
        range: range,
        today: today,
        initialMileage: opel.initialMileage,
      );
      final refuelStats = computeRefuelStats(
        refuels: refuelPoints,
        range: range,
        today: today,
      );
      final kpis = refuelStats.kpis;
      // Dev tool: manual sanity output.
      // ignore: avoid_print
      print(
        '${range.label}: ${odometerStats.months.length} months, '
        'Ø km/Monat ${odometerStats.averageKilometersPerMonth?.round()}, '
        'seit Erwerb ${odometerStats.totalKilometersSinceAcquisition}, '
        'Ø Verbrauch ${odometerStats.averageConsumption?.toStringAsFixed(2)} '
        '| refuels ${kpis.count}, ${kpis.totalCost.toStringAsFixed(2)} €, '
        '${kpis.totalAmount.toStringAsFixed(2)} l, Ø Tage '
        '${kpis.averageDaysBetween?.toStringAsFixed(1)}, weekdays '
        '${refuelStats.weekdayCounts}',
      );
      // Dev tool: manual sanity output.
      // ignore: avoid_print
      print(
        '  km/Monat: ${[for (final distance in odometerStats.distances) '${distance.month.year % 100}/${distance.month.month}:${distance.kilometers.round()}${distance.isComplete ? '' : '*'}'].join(' ')}',
      );
      // Dev tool: manual sanity output.
      // ignore: avoid_print
      print(
        '  l/100km: ${[for (final value in odometerStats.consumptionPerMonth) value?.toStringAsFixed(1) ?? '-'].join(' ')}',
      );
      expect(refuelStats.costPerMonth, hasLength(refuelStats.months.length));
    }
  });
}
