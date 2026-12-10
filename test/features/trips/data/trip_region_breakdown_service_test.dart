import 'package:auto_explore/core/db/app_database.dart';
import 'package:auto_explore/core/db/daos/driven_way_intervals_dao.dart';
import 'package:auto_explore/core/db/daos/way_region_attribution_dao.dart';
import 'package:auto_explore/features/admin/data/admin_region.dart';
import 'package:auto_explore/features/admin/data/admin_region_lookup.dart';
import 'package:auto_explore/features/trips/data/trip_region_breakdown_service.dart';
import 'package:auto_explore/features/trips/data/trips_dao.dart';
import 'package:drift/drift.dart' hide isNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../helpers/test_database.dart';

/// Minimal in-memory [AdminRegionLookup] fake — resolves names from a map and
/// skips the asset load. Only [ensureLoaded] + [regionByOsmId] are exercised by
/// the breakdown service.
class _FakeAdminRegionLookup extends AdminRegionLookup {
  _FakeAdminRegionLookup(this._byOsmId);

  final Map<int, AdminRegion> _byOsmId;

  @override
  Future<void> ensureLoaded() async {}

  @override
  AdminRegion? regionByOsmId(int osmId) => _byOsmId[osmId];
}

AdminRegion _region(int osmId, int level, String name) => AdminRegion(
  osmId: osmId,
  adminLevel: level,
  name: name,
  nameDe: name,
  bboxMinLat: 0,
  bboxMinLon: 0,
  bboxMaxLat: 1,
  bboxMaxLon: 1,
  polygons: const [],
  areaKm2: 1,
);

void main() {
  late AppDatabase db;
  late DrivenWayIntervalsDao intervalsDao;
  late WayRegionAttributionDao attributionDao;
  late TripsDao tripsDao;

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    intervalsDao = DrivenWayIntervalsDao(db);
    attributionDao = WayRegionAttributionDao(db);
    tripsDao = TripsDao(db);
    await db.customSelect('SELECT 1').getSingle(); // beforeOpen PRAGMAs
  });

  tearDown(() async => db.close());

  Future<int> seedTrip({int? vehicleId}) async => tripsDao.openTrip(
    startedAt: DateTime.now(),
    manuallyStarted: true,
    vehicleId: vehicleId ?? await ensureActiveVehicle(db),
  );

  Future<void> insertInterval({
    required int wayId,
    required int tripId,
    required double start,
    required double end,
  }) => intervalsDao.insertBatch([
    DrivenWayIntervalsCompanion.insert(
      wayId: wayId,
      tripId: Value(tripId),
      startMeters: start,
      endMeters: end,
    ),
  ]);

  Future<void> attribute({
    required int wayId,
    required String regionId,
    required int level,
    required double start,
    required double end,
  }) => attributionDao.upsertBatch([
    WayRegionAttributionCompanion.insert(
      wayId: wayId,
      regionId: regionId,
      adminLevel: level,
      rangeStartM: start,
      rangeEndM: end,
    ),
  ]);

  group('loadTripRegionBreakdown', () {
    test('trip with no intervals → empty breakdown', () async {
      final trip = await seedTrip();
      final result = await loadTripRegionBreakdown(
        tripId: trip,
        intervalsDao: intervalsDao,
        attributionDao: attributionDao,
        regionLookup: _FakeAdminRegionLookup(const {}),
      );
      expect(result.isEmpty, isTrue);
      expect(result.regionCount, 0);
    });

    test('credits km only to the FINEST admin level per way', () async {
      final trip = await seedTrip();
      // Way 1 driven fully [0,1000].
      await insertInterval(wayId: 1, tripId: trip, start: 0, end: 1000);
      // Attributed at three levels — only the finest (10) must count.
      await attribute(wayId: 1, regionId: '100', level: 4, start: 0, end: 1000);
      await attribute(wayId: 1, regionId: '200', level: 6, start: 0, end: 1000);
      await attribute(wayId: 1, regionId: '300', level: 10, start: 0, end: 1000);

      final result = await loadTripRegionBreakdown(
        tripId: trip,
        intervalsDao: intervalsDao,
        attributionDao: attributionDao,
        regionLookup: _FakeAdminRegionLookup({
          100: _region(100, 4, 'Hessen'),
          200: _region(200, 6, 'Main-Kinzig'),
          300: _region(300, 10, 'Dorf A'),
        }),
      );

      expect(result.regionCount, 1);
      expect(result.shares.single.regionId, '300');
      expect(result.shares.single.name, 'Dorf A');
      expect(result.shares.single.drivenMeters, closeTo(1000, 1e-6));
      expect(result.totalDrivenMeters, closeTo(1000, 1e-6));
    });

    test('splits km across two finest-level regions on a boundary way',
        () async {
      // One way crossing from village A [0,600] into village B [600,1000],
      // driven fully. Each village (level 10) gets its clipped share.
      final trip = await seedTrip();
      await insertInterval(wayId: 1, tripId: trip, start: 0, end: 1000);
      await attribute(
        wayId: 1,
        regionId: '10',
        level: 10,
        start: 0,
        end: 600,
      );
      await attribute(
        wayId: 1,
        regionId: '20',
        level: 10,
        start: 600,
        end: 1000,
      );

      final result = await loadTripRegionBreakdown(
        tripId: trip,
        intervalsDao: intervalsDao,
        attributionDao: attributionDao,
        regionLookup: _FakeAdminRegionLookup({
          10: _region(10, 10, 'Dorf A'),
          20: _region(20, 10, 'Dorf B'),
        }),
      );

      expect(result.regionCount, 2);
      // Sorted by driven meters desc → A (600) before B (400).
      expect(result.shares[0].regionId, '10');
      expect(result.shares[0].drivenMeters, closeTo(600, 1e-6));
      expect(result.shares[1].regionId, '20');
      expect(result.shares[1].drivenMeters, closeTo(400, 1e-6));
    });

    test('newMeters counts only stretches no EARLIER trip drove', () async {
      // Trip ids are chronological (autoincrement), so `older` precedes `newer`.
      final older = await seedTrip();
      final newer = await seedTrip();
      // Older trip drove [0,400] of way 1.
      await insertInterval(wayId: 1, tripId: older, start: 0, end: 400);
      // Newer trip drove [0,1000] — overlaps the older [0,400], new = [400,1000].
      await insertInterval(wayId: 1, tripId: newer, start: 0, end: 1000);
      await attribute(wayId: 1, regionId: '1', level: 8, start: 0, end: 1000);

      final lookup = _FakeAdminRegionLookup({1: _region(1, 8, 'Gemeinde')});

      final newerResult = await loadTripRegionBreakdown(
        tripId: newer,
        intervalsDao: intervalsDao,
        attributionDao: attributionDao,
        regionLookup: lookup,
      );
      expect(newerResult.shares.single.drivenMeters, closeTo(1000, 1e-6));
      expect(newerResult.shares.single.newMeters, closeTo(600, 1e-6));

      // The EARLIER trip opened its whole stretch (nothing preceded it).
      final olderResult = await loadTripRegionBreakdown(
        tripId: older,
        intervalsDao: intervalsDao,
        attributionDao: attributionDao,
        regionLookup: lookup,
      );
      expect(olderResult.shares.single.drivenMeters, closeTo(400, 1e-6));
      expect(olderResult.shares.single.newMeters, closeTo(400, 1e-6));
    });

    test('a pure repeat drive opens zero new meters', () async {
      final first = await seedTrip();
      final second = await seedTrip();
      await insertInterval(wayId: 1, tripId: first, start: 0, end: 500);
      await insertInterval(wayId: 1, tripId: second, start: 0, end: 500);
      await attribute(wayId: 1, regionId: '1', level: 8, start: 0, end: 500);

      final result = await loadTripRegionBreakdown(
        tripId: second,
        intervalsDao: intervalsDao,
        attributionDao: attributionDao,
        regionLookup: _FakeAdminRegionLookup({1: _region(1, 8, 'Gemeinde')}),
      );
      expect(result.shares.single.drivenMeters, closeTo(500, 1e-6));
      expect(result.shares.single.newMeters, closeTo(0, 1e-6));
    });

    test(
      'per vehicle: an earlier trip of ANOTHER vehicle does not mask new meters',
      () async {
        await ensureActiveVehicle(db); // own (active) vehicle first
        final otherVehicleId = await seedVehicle(db, name: 'Zweitwagen');
        final otherVehicleTrip = await seedTrip(vehicleId: otherVehicleId);
        final ownTrip = await seedTrip();
        await insertInterval(
          wayId: 1,
          tripId: otherVehicleTrip,
          start: 0,
          end: 500,
        );
        await insertInterval(wayId: 1, tripId: ownTrip, start: 0, end: 500);
        await attribute(wayId: 1, regionId: '1', level: 8, start: 0, end: 500);

        final result = await loadTripRegionBreakdown(
          tripId: ownTrip,
          intervalsDao: intervalsDao,
          attributionDao: attributionDao,
          regionLookup: _FakeAdminRegionLookup({1: _region(1, 8, 'Gemeinde')}),
        );
        // The road is new for THIS vehicle even though another one drove it.
        expect(result.shares.single.newMeters, closeTo(500, 1e-6));
      },
    );

    test('way with no attribution row is skipped (no crash)', () async {
      final trip = await seedTrip();
      await insertInterval(wayId: 99, tripId: trip, start: 0, end: 100);
      // No attribution rows at all.
      final result = await loadTripRegionBreakdown(
        tripId: trip,
        intervalsDao: intervalsDao,
        attributionDao: attributionDao,
        regionLookup: _FakeAdminRegionLookup(const {}),
      );
      expect(result.isEmpty, isTrue);
    });
  });
}
