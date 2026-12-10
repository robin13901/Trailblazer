// Trailblazer coverage recompute service tests — integration-style against an
// in-memory Drift database + fake collaborators.
//
// 2026-07-25 DURABLE CLIP-PER-REGION REWORK (#7): recompute() is now two-stage.
// These tests inject the REAL STAGE-1 clip (computeCoverageAttribution) as the
// off-isolate runner over a fake WayCandidateSource that returns a gzipped tile,
// and assert the STAGE-2 DB aggregation writes the correct driven/total lengths.
//
// Test inventory:
//  1. Empty DB (no intervals, null bbox) → recompute() == Ok(0), cache empty.
//  2. Trips exist but none matched → null bbox → Ok(0).
//  3. No matching admin region → Ok(0), no rows written.
//  4. One driven way inside a region → row with totalLengthM > 0 AND
//     drivenLengthM > 0 (overlap of the driven interval with the in-region range).
//  5. Un-driven way in region (attribution survives, intervals gone) → no row
//     for the vehicle.
//  6. Re-population after simulated invalidation → row reappears (attribution
//     rows are durable; STAGE-1 is skipped, STAGE-2 rebuilds).
//  7. Level 2 is never written.
//  8. Bundled real total written from RegionTotalsLookup.
//  9. Missing bundled total → real_total_length_m null.
// 10. Per vehicle (schema v12): two vehicles on the same way get their own
//     driven length; totals are shared.
// 11. A legacy trip without a vehicle contributes to no vehicle.
// 12. Monotonic clip: driven interval covering only ONE region's range credits
//     only that region (boundary-crossing way, no double count).
// 13. Eviction-proof: attribution rows present but tile cache empty → coverage
//     still computed from durable rows.

import 'dart:convert';
import 'dart:io' show gzip;

import 'package:auto_explore/core/db/app_database.dart';
import 'package:auto_explore/core/db/daos/driven_way_intervals_dao.dart';
import 'package:auto_explore/core/db/daos/way_region_attribution_dao.dart';
import 'package:auto_explore/features/admin/data/admin_region.dart';
import 'package:auto_explore/features/coverage/data/coverage_cache_dao.dart';
import 'package:auto_explore/features/matching/data/tile_bbox_math.dart';
import 'package:auto_explore/features/matching/data/way_candidate_source.dart';
import 'package:auto_explore/features/matching/domain/way_candidate.dart';
import 'package:auto_explore/features/regions/data/coverage_attribution.dart';
import 'package:auto_explore/features/regions/data/coverage_compute_service.dart';
import 'package:auto_explore/features/regions/data/region_totals_lookup.dart';
import 'package:auto_explore/features/trips/data/trips_dao.dart';
import 'package:auto_explore/features/trips/domain/haversine.dart';
import 'package:auto_explore/features/trips/domain/trip_status.dart';
import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:maplibre_gl/maplibre_gl.dart' show LatLng;

import '../../../helpers/test_database.dart';

// ---------------------------------------------------------------------------
// Fakes
// ---------------------------------------------------------------------------

/// Gzip a single-tile Overpass envelope wrapping [ways].
Uint8List _gzTile(List<WayCandidate> ways) {
  final env = {
    'version': 0.6,
    'elements': [
      for (final w in ways)
        {
          'type': 'way',
          'id': w.wayId,
          'geometry': [
            for (final p in w.geometry) {'lat': p.latitude, 'lon': p.longitude},
          ],
          'tags': {'highway': w.highwayClass},
        },
    ],
  };
  return Uint8List.fromList(gzip.encode(utf8.encode(jsonEncode(env))));
}

/// Fake WayCandidateSource — returns a fixed way list. Its raw-tiles path
/// gzips those ways into one tile (so STAGE-1 clip runs) unless [emptyRawTiles]
/// is set (to exercise the eviction-proof STAGE-2-only path).
///
/// Records the `cacheOnly` flag and `restrictTiles` set passed to
/// `fetchRawTilesInBbox` so tests can assert that recompute() passes
/// cacheOnly:false (the LRU-eviction fix) and scopes the fetch to the new ways'
/// corridor tiles (the full-bbox-hang fix). Invokes `onTileProgress` so the
/// onTileFetch forwarding can be asserted.
class _FixedWayCandidateSource implements WayCandidateSource {
  _FixedWayCandidateSource(this.ways, {this.emptyRawTiles = false});
  final List<WayCandidate> ways;
  final bool emptyRawTiles;

  /// Last cacheOnly value received by fetchRawTilesInBbox. Null before first call.
  bool? lastCacheOnly;

  /// Last restrictTiles value received by fetchRawTilesInBbox. Stays null until
  /// the first call; distinguishes "never called" (null) from "called with no
  /// restriction" via [restrictTilesCallCount].
  Set<TileId>? lastRestrictTiles;

  /// Number of times fetchRawTilesInBbox has been invoked.
  int restrictTilesCallCount = 0;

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
  }) async => ways;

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
  }) async {
    lastCacheOnly = cacheOnly;
    lastRestrictTiles = restrictTiles;
    restrictTilesCallCount++;
    if (emptyRawTiles || ways.isEmpty) {
      onTileProgress?.call(0, 0);
      return const [];
    }
    final tiles = [
      RawTilePayload(
        payloadGzip: _gzTile(ways),
        bbox: LatLonBbox(
          minLat: minLat,
          minLon: minLon,
          maxLat: maxLat,
          maxLon: maxLon,
        ),
      ),
    ];
    onTileProgress?.call(tiles.length, tiles.length);
    return tiles;
  }
}

/// Fake WayCandidateSource that returns MANY raw tiles (one per way) so the
/// chunked STAGE-1 clip reports progress across multiple chunks. Each way is
/// wrapped in its own gzipped tile with a bbox matching the fetch window.
class _MultiTileWayCandidateSource implements WayCandidateSource {
  _MultiTileWayCandidateSource(this.ways);
  final List<WayCandidate> ways;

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
  }) async => ways;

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
  }) async {
    return [
      for (final w in ways)
        RawTilePayload(
          payloadGzip: _gzTile([w]),
          bbox: LatLonBbox(
            minLat: minLat,
            minLon: minLon,
            maxLat: maxLat,
            maxLon: maxLon,
          ),
        ),
    ];
  }
}

/// Fake RegionTotalsLookup backed by a fixed map (osm_id string → meters).
class _FakeRegionTotalsLookup extends RegionTotalsLookup {
  _FakeRegionTotalsLookup([this._totals]);

  final Map<String, double>? _totals;

  @override
  Future<void> ensureLoaded() async {}

  @override
  double? totalFor(String osmId) => _totals?[osmId];
}

// ---------------------------------------------------------------------------
// Helpers
// ---------------------------------------------------------------------------

/// One AdminRegion covering a tiny bbox around Kleinheubach, level 8.
AdminRegion _regionLevel8({int osmId = 151999}) => AdminRegion(
  osmId: osmId,
  adminLevel: 8,
  name: 'Kleinheubach',
  bboxMinLat: 49.78,
  bboxMinLon: 9.17,
  bboxMaxLat: 49.82,
  bboxMaxLon: 9.22,
  polygons: const [
    [
      [
        [49.78, 9.17],
        [49.82, 9.17],
        [49.82, 9.22],
        [49.78, 9.22],
        [49.78, 9.17],
      ],
    ],
  ],
  areaKm2: 0,
);

/// One AdminRegion at level 2 (Germany). Used to assert level 2 is excluded.
AdminRegion _regionLevel2({int osmId = 51477}) => AdminRegion(
  osmId: osmId,
  adminLevel: 2,
  name: 'Deutschland',
  bboxMinLat: 47,
  bboxMinLon: 5,
  bboxMaxLat: 55.1,
  bboxMaxLon: 15.1,
  polygons: const [
    [
      [
        [47.0, 5.0],
        [55.1, 5.0],
        [55.1, 15.1],
        [47.0, 15.1],
        [47.0, 5.0],
      ],
    ],
  ],
  areaKm2: 0,
);

/// Straight 3-point way at ~(49.80, 9.19) — inside `_regionLevel8`. Length
/// ~222 m (0.002° lat).
WayCandidate _fixtureWay({int wayId = 100001}) => WayCandidate(
  wayId: wayId,
  highwayClass: 'residential',
  geometry: const [
    LatLng(49.799, 9.190),
    LatLng(49.800, 9.190),
    LatLng(49.801, 9.190),
  ],
);

double _wayLen(WayCandidate w) {
  final g = w.geometry;
  var total = 0.0;
  for (var i = 0; i < g.length - 1; i++) {
    total += haversineMeters(
      g[i].latitude,
      g[i].longitude,
      g[i + 1].latitude,
      g[i + 1].longitude,
    );
  }
  return total;
}

/// Seed a matched trip with a bbox covering Kleinheubach in [db].
Future<int> _seedMatchedTrip(AppDatabase db, {required int vehicleId}) async {
  return db
      .into(db.trips)
      .insert(
        TripsCompanion.insert(
          startedAt: DateTime(2026, 7, 11, 8),
          endedAt: Value(DateTime(2026, 7, 11, 9)),
          durationSeconds: const Value(3600),
          distanceMeters: const Value(5000),
          avgSpeedKmh: const Value(5),
          maxSpeedKmh: const Value(50),
          pointCount: const Value(20),
          bboxMinLat: const Value(49.78),
          bboxMinLon: const Value(9.17),
          bboxMaxLat: const Value(49.82),
          bboxMaxLon: const Value(9.22),
          autoStopped: const Value(false),
          status: const Value(TripStatus.matched),
          manuallyStarted: const Value(true),
          vehicleId: Value(vehicleId),
        ),
      );
}

/// Seed a driven interval for [wayId] on [tripId] in [db].
Future<void> _seedInterval(
  AppDatabase db, {
  required int tripId,
  required int wayId,
  double startMeters = 0,
  double endMeters = 100,
}) {
  return db
      .into(db.drivenWayIntervals)
      .insert(
        DrivenWayIntervalsCompanion.insert(
          wayId: wayId,
          tripId: Value(tripId),
          startMeters: startMeters,
          endMeters: endMeters,
          matchedAt: Value(DateTime(2026, 7, 11, 9, 30)),
        ),
      );
}

/// Seed a durable geometry row for [wayId] in [db] so recompute() can derive
/// the way's corridor tiles for the scoped STAGE-1 fetch.
Future<void> _seedGeometry(
  AppDatabase db,
  int wayId,
  List<LatLng> geometry,
) {
  final json = jsonEncode([
    for (final p in geometry) [p.latitude, p.longitude],
  ]);
  return db
      .into(db.drivenWayGeometry)
      .insert(
        DrivenWayGeometryCompanion.insert(
          wayId: Value(wayId),
          geometryJson: json,
        ),
      );
}

// ---------------------------------------------------------------------------
// Tests
// ---------------------------------------------------------------------------

void main() {
  late AppDatabase db;
  late TripsDao tripsDao;
  late DrivenWayIntervalsDao intervalsDao;
  late CoverageCacheDao cacheDao;
  late WayRegionAttributionDao attributionDao;
  late int vehicleId;

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    tripsDao = TripsDao(db);
    intervalsDao = DrivenWayIntervalsDao(db);
    cacheDao = CoverageCacheDao(db);
    attributionDao = WayRegionAttributionDao(db);
    // Trigger beforeOpen PRAGMAs (foreign_keys=ON, journal_mode=WAL).
    await db.customSelect('SELECT 1').getSingle();
    vehicleId = await seedVehicle(db);
  });

  tearDown(() async {
    await db.close();
  });

  // Builds a service whose off-isolate STAGE-1 runner is the REAL clip
  // (computeCoverageAttribution) over the provided regionsByLevel. STAGE-2 (DB
  // aggregation) runs unchanged inside the service. Returns the source alongside
  // the service so tests can inspect recorded call arguments (e.g. cacheOnly).
  ({CoverageComputeService service, _FixedWayCandidateSource source})
  buildServiceWithSource({
    required Map<int, AdminRegion?> byLevel,
    List<WayCandidate> ways = const [],
    _FakeRegionTotalsLookup? totalsLookup,
    bool emptyRawTiles = false,
  }) {
    final totals = totalsLookup ?? _FakeRegionTotalsLookup();
    final regionsByLevel = <int, List<AdminRegion>>{
      for (final e in byLevel.entries)
        if (e.value != null) e.key: [e.value!],
    };
    final waySource = _FixedWayCandidateSource(
      ways,
      emptyRawTiles: emptyRawTiles,
    );
    final service = CoverageComputeService(
      intervalsDao: intervalsDao,
      waySource: waySource,
      cacheDao: cacheDao,
      tripsDao: tripsDao,
      totalsLookup: totals,
      attributionDao: attributionDao,
      compute: (gzippedTiles, tileBboxes, alreadyAttributedWayIds) async =>
          computeCoverageAttribution(
            regionsByLevel: regionsByLevel,
            gzippedTiles: gzippedTiles,
            tileBboxes: tileBboxes,
            alreadyAttributedWayIds: alreadyAttributedWayIds,
          ),
    );
    return (service: service, source: waySource);
  }

  CoverageComputeService buildService({
    required Map<int, AdminRegion?> byLevel,
    List<WayCandidate> ways = const [],
    _FakeRegionTotalsLookup? totalsLookup,
    bool emptyRawTiles = false,
  }) => buildServiceWithSource(
    byLevel: byLevel,
    ways: ways,
    totalsLookup: totalsLookup,
    emptyRawTiles: emptyRawTiles,
  ).service;

  group('CoverageComputeService.recompute', () {
    test(
      'empty DB (no trips, no intervals) → Ok(0), getAllWithCoverage empty',
      () async {
        final service = buildService(byLevel: {8: _regionLevel8()});

        final result = await service.recompute();
        expect(result.isOk, isTrue);
        expect(result.when(ok: (v) => v, err: (_) => -1), 0);
        expect(await cacheDao.getAllWithCoverage(vehicleId), isEmpty);
      },
    );

    test(
      'trips exist but none matched → null bbox → Ok(0), cache cleared',
      () async {
        await db
            .into(db.trips)
            .insert(
              TripsCompanion.insert(
                startedAt: DateTime(2026, 7, 11, 8),
                status: const Value(TripStatus.recording),
                manuallyStarted: const Value(true),
              ),
            );
        final service = buildService(byLevel: {8: _regionLevel8()});

        final result = await service.recompute();
        expect(result.when(ok: (v) => v, err: (_) => -1), 0);
      },
    );

    test(
      'regionAt returns null for all levels → Ok(0), no cache rows',
      () async {
        final tripId = await _seedMatchedTrip(db, vehicleId: vehicleId);
        await _seedInterval(db, tripId: tripId, wayId: 100001);
        final service = buildService(
          byLevel: {4: null, 6: null, 8: null, 9: null, 10: null},
          ways: [_fixtureWay()],
        );

        final result = await service.recompute();
        expect(result.when(ok: (v) => v, err: (_) => -1), 0);
        expect(await cacheDao.getAllWithCoverage(vehicleId), isEmpty);
      },
    );

    test(
      'one driven way in level-8 region → totalLengthM > 0, drivenLengthM > 0',
      () async {
        final tripId = await _seedMatchedTrip(db, vehicleId: vehicleId);
        await _seedInterval(db, tripId: tripId, wayId: 100001);

        final service = buildService(
          byLevel: {4: null, 6: null, 8: _regionLevel8(), 9: null, 10: null},
          ways: [_fixtureWay()],
        );

        final result = await service.recompute();
        expect(result.when(ok: (v) => v, err: (_) => -1), 1);

        final regionId = _regionLevel8().osmId.toString();
        final row = await cacheDao.getByRegionId(
          vehicleId: vehicleId,
          regionId: regionId,
        );
        expect(row, isNotNull);
        expect(row!.totalLengthM, greaterThan(0));
        expect(row.drivenLengthM, greaterThan(0));
        expect(row.drivenLengthM, lessThanOrEqualTo(row.totalLengthM));
        // Driven == overlap([0,100], [0, wayLen]) == 100 m.
        expect(row.drivenLengthM, closeTo(100, 0.5));

        final allWithCoverage = await cacheDao.getAllWithCoverage(vehicleId);
        expect(allWithCoverage.any((r) => r.regionId == regionId), isTrue);
      },
    );

    test(
      'un-driven way (attribution survives, intervals gone) → no row for the '
      'vehicle',
      () async {
        final tripId = await _seedMatchedTrip(db, vehicleId: vehicleId);
        await _seedInterval(db, tripId: tripId, wayId: 100001);

        final service = buildService(
          byLevel: {4: null, 6: null, 8: _regionLevel8(), 9: null, 10: null},
          ways: [_fixtureWay()],
        );

        // First pass: attributes the way (Stage 1). Attribution is durable.
        await service.recompute();

        // Remove the interval to simulate "way known but not driven".
        await (db.delete(
          db.drivenWayIntervals,
        )..where((t) => t.wayId.equals(100001))).go();

        // Second pass: missingWayIds empty → Stage 1 skipped (fast-path).
        // Schema v12: rows are per vehicle and only written for regions the
        // vehicle actually drove in — with no intervals left, nothing is
        // written (the durable attribution row is untouched).
        final result = await service.recompute();
        expect(result.when(ok: (v) => v, err: (_) => -1), 0);

        final regionId = _regionLevel8().osmId.toString();
        final row = await cacheDao.getByRegionId(
          vehicleId: vehicleId,
          regionId: regionId,
        );
        expect(row, isNull);
        expect(await attributionDao.getAllRows(), isNotEmpty);
        expect(await cacheDao.getAllWithCoverage(vehicleId), isEmpty);
      },
    );

    test(
      're-population: deleteByRegionIds then recompute() → row reappears '
      '(attribution rows durable)',
      () async {
        final tripId = await _seedMatchedTrip(db, vehicleId: vehicleId);
        await _seedInterval(db, tripId: tripId, wayId: 100001);

        final service = buildService(
          byLevel: {4: null, 6: null, 8: _regionLevel8(), 9: null, 10: null},
          ways: [_fixtureWay()],
        );

        await service.recompute();
        final regionId = _regionLevel8().osmId.toString();
        expect(
          await cacheDao.getByRegionId(
            vehicleId: vehicleId,
            regionId: regionId,
          ),
          isNotNull,
        );
        // Attribution row persisted.
        expect(await attributionDao.getAllRows(), isNotEmpty);

        await cacheDao.deleteAll();
        expect(
          await cacheDao.getByRegionId(
            vehicleId: vehicleId,
            regionId: regionId,
          ),
          isNull,
        );

        final result2 = await service.recompute();
        expect(result2.when(ok: (v) => v, err: (_) => -1), 1);
        expect(
          await cacheDao.getByRegionId(
            vehicleId: vehicleId,
            regionId: regionId,
          ),
          isNotNull,
        );
      },
    );

    test('level 2 region is never written', () async {
      final tripId = await _seedMatchedTrip(db, vehicleId: vehicleId);
      await _seedInterval(db, tripId: tripId, wayId: 100001);

      final l2Region = _regionLevel2();
      final l8Region = _regionLevel8();
      final service = buildService(
        byLevel: {
          2: l2Region,
          4: null,
          6: null,
          8: l8Region,
          9: null,
          10: null,
        },
        ways: [_fixtureWay()],
      );

      await service.recompute();

      expect(
        await cacheDao.getByRegionId(
          vehicleId: vehicleId,
          regionId: l2Region.osmId.toString(),
        ),
        isNull,
      );
      expect(
        await cacheDao.getByRegionId(
          vehicleId: vehicleId,
          regionId: l8Region.osmId.toString(),
        ),
        isNotNull,
      );
    });

    test(
      'bundled total → real_total_length_m written from RegionTotalsLookup',
      () async {
        final tripId = await _seedMatchedTrip(db, vehicleId: vehicleId);
        await _seedInterval(db, tripId: tripId, wayId: 100001);

        final regionId = _regionLevel8().osmId.toString();
        const bundledTotal = 62638.0;

        final service = buildService(
          byLevel: {4: null, 6: null, 8: _regionLevel8(), 9: null, 10: null},
          ways: [_fixtureWay()],
          totalsLookup: _FakeRegionTotalsLookup({regionId: bundledTotal}),
        );

        await service.recompute();

        final row = await cacheDao.getByRegionId(
          vehicleId: vehicleId,
          regionId: regionId,
        );
        expect(row, isNotNull);
        expect(row!.realTotalLengthM, bundledTotal);
        expect(row.totalLengthM, greaterThan(0));
      },
    );

    test('bundled total absent → real_total_length_m null', () async {
      final tripId = await _seedMatchedTrip(db, vehicleId: vehicleId);
      await _seedInterval(db, tripId: tripId, wayId: 100001);

      final service = buildService(
        byLevel: {4: null, 6: null, 8: _regionLevel8(), 9: null, 10: null},
        ways: [_fixtureWay()],
      );

      await service.recompute();

      final regionId = _regionLevel8().osmId.toString();
      final row = await cacheDao.getByRegionId(
        vehicleId: vehicleId,
        regionId: regionId,
      );
      expect(row, isNotNull);
      expect(row!.realTotalLengthM, isNull);
      expect(row.totalLengthM, greaterThan(0));
    });

    // -----------------------------------------------------------------------
    // (b) Monotonic clip: an interval covering only ONE region's range credits
    //     only that region — a boundary-crossing way, no double count.
    // -----------------------------------------------------------------------
    test(
      'boundary-crossing way: interval in region A only credits A, not B',
      () async {
        // Two level-8 regions split at lon 9.195.
        const west = AdminRegion(
          osmId: 111,
          adminLevel: 8,
          name: 'West',
          bboxMinLat: 49.78,
          bboxMinLon: 9.17,
          bboxMaxLat: 49.82,
          bboxMaxLon: 9.195,
          polygons: [
            [
              [
                [49.78, 9.17],
                [49.82, 9.17],
                [49.82, 9.195],
                [49.78, 9.195],
                [49.78, 9.17],
              ],
            ],
          ],
          areaKm2: 0,
        );
        const east = AdminRegion(
          osmId: 222,
          adminLevel: 8,
          name: 'East',
          bboxMinLat: 49.78,
          bboxMinLon: 9.195,
          bboxMaxLat: 49.82,
          bboxMaxLon: 9.22,
          polygons: [
            [
              [
                [49.78, 9.195],
                [49.82, 9.195],
                [49.82, 9.22],
                [49.78, 9.22],
                [49.78, 9.195],
              ],
            ],
          ],
          areaKm2: 0,
        );
        // Horizontal way crossing the boundary.
        const way = WayCandidate(
          wayId: 500,
          highwayClass: 'residential',
          geometry: [
            LatLng(49.80, 9.180),
            LatLng(49.80, 9.190),
            LatLng(49.80, 9.200),
            LatLng(49.80, 9.210),
          ],
        );

        final tripId = await _seedMatchedTrip(db, vehicleId: vehicleId);
        // Drive ONLY the first 200 m — falls in the WEST region's range.
        await _seedInterval(
          db,
          tripId: tripId,
          wayId: 500,
          endMeters: 200,
        );

        // Multi-level fake: return west OR east by level probe not needed;
        // regionsByLevel holds both at level 8 (clip picks by midpoint).
        final service = CoverageComputeService(
          intervalsDao: intervalsDao,
          waySource: _FixedWayCandidateSource([way]),
          cacheDao: cacheDao,
          tripsDao: tripsDao,
          totalsLookup: _FakeRegionTotalsLookup(),
          attributionDao: attributionDao,
          compute: (gz, bboxes, already) async => computeCoverageAttribution(
            regionsByLevel: {
              8: [west, east],
            },
            gzippedTiles: gz,
            tileBboxes: bboxes,
            alreadyAttributedWayIds: already,
          ),
        );

        await service.recompute();

        final wRow = await cacheDao.getByRegionId(
          vehicleId: vehicleId,
          regionId: '111',
        );
        final eRow = await cacheDao.getByRegionId(
          vehicleId: vehicleId,
          regionId: '222',
        );
        expect(wRow, isNotNull);
        expect(eRow, isNotNull);
        // West credited (driven interval [0,200] falls in its range); East not.
        expect(wRow!.drivenLengthM, greaterThan(0));
        expect(
          eRow!.drivenLengthM,
          0,
          reason: 'the driven half does not spill into region B',
        );
        // Totals split the way length across both regions (no double count).
        expect(
          wRow.totalLengthM + eRow.totalLengthM,
          closeTo(_wayLen(way), 1.0),
        );
      },
    );

    // -----------------------------------------------------------------------
    // (d) Eviction-proof: attribution rows already present but the tile cache
    //     is empty → coverage is still computed from the durable rows.
    // -----------------------------------------------------------------------
    test(
      'eviction-proof: attribution rows present, empty tile cache → still '
      'computes coverage from durable rows',
      () async {
        final tripId = await _seedMatchedTrip(db, vehicleId: vehicleId);
        await _seedInterval(db, tripId: tripId, wayId: 100001);

        final regionId = _regionLevel8().osmId.toString();
        final wayLen = _wayLen(_fixtureWay());
        // Pre-seed a durable attribution row (simulating a prior STAGE-1 pass).
        await attributionDao.upsertBatch([
          WayRegionAttributionCompanion.insert(
            wayId: 100001,
            regionId: regionId,
            adminLevel: 8,
            rangeStartM: 0,
            rangeEndM: wayLen,
          ),
        ]);

        // Tile cache is EMPTY (emptyRawTiles) → STAGE-1 is skipped entirely.
        final service = buildService(
          byLevel: {4: null, 6: null, 8: _regionLevel8(), 9: null, 10: null},
          ways: [_fixtureWay()],
          emptyRawTiles: true,
        );

        final result = await service.recompute();
        expect(result.when(ok: (v) => v, err: (_) => -1), 1);

        final row = await cacheDao.getByRegionId(
          vehicleId: vehicleId,
          regionId: regionId,
        );
        expect(row, isNotNull);
        expect(row!.totalLengthM, closeTo(wayLen, 0.01));
        expect(
          row.drivenLengthM,
          closeTo(100, 0.5),
          reason: 'driven from overlap of [0,100] with [0, wayLen]',
        );
      },
    );

    // -----------------------------------------------------------------------
    // Per-vehicle coverage (schema v12)
    // -----------------------------------------------------------------------
    test(
      'two vehicles on the same way: driven is per vehicle, total is shared',
      () async {
        final otherVehicleId = await seedVehicle(db, name: 'Zweitwagen');
        final firstTripId = await _seedMatchedTrip(db, vehicleId: vehicleId);
        final secondTripId = await _seedMatchedTrip(
          db,
          vehicleId: otherVehicleId,
        );
        await _seedInterval(db, tripId: firstTripId, wayId: 100001);
        await _seedInterval(
          db,
          tripId: secondTripId,
          wayId: 100001,
          startMeters: 20,
          endMeters: 60,
        );

        final service = buildService(
          byLevel: {4: null, 6: null, 8: _regionLevel8(), 9: null, 10: null},
          ways: [_fixtureWay()],
        );
        final result = await service.recompute();
        expect(result.when(ok: (v) => v, err: (_) => -1), 2);

        final regionId = _regionLevel8().osmId.toString();
        final firstRow = await cacheDao.getByRegionId(
          vehicleId: vehicleId,
          regionId: regionId,
        );
        final secondRow = await cacheDao.getByRegionId(
          vehicleId: otherVehicleId,
          regionId: regionId,
        );
        expect(firstRow!.drivenLengthM, closeTo(100, 0.5));
        expect(secondRow!.drivenLengthM, closeTo(40, 0.5));
        expect(firstRow.totalLengthM, secondRow.totalLengthM);
      },
    );

    test('a vehicle without trips gets no rows', () async {
      final emptyVehicleId = await seedVehicle(db, name: 'Neu');
      final tripId = await _seedMatchedTrip(db, vehicleId: vehicleId);
      await _seedInterval(db, tripId: tripId, wayId: 100001);

      final service = buildService(
        byLevel: {4: null, 6: null, 8: _regionLevel8(), 9: null, 10: null},
        ways: [_fixtureWay()],
      );
      await service.recompute();

      expect(await cacheDao.getAllWithCoverage(emptyVehicleId), isEmpty);
      expect(await cacheDao.getAllWithCoverage(vehicleId), hasLength(1));
    });

    test('legacy trip without a vehicle contributes to no vehicle', () async {
      final legacyTripId = await db
          .into(db.trips)
          .insert(
            TripsCompanion.insert(
              startedAt: DateTime(2026, 7, 11, 8),
              status: const Value(TripStatus.matched),
              bboxMinLat: const Value(49.78),
              bboxMinLon: const Value(9.17),
              bboxMaxLat: const Value(49.82),
              bboxMaxLon: const Value(9.22),
            ),
          );
      await _seedInterval(db, tripId: legacyTripId, wayId: 100001);

      final service = buildService(
        byLevel: {4: null, 6: null, 8: _regionLevel8(), 9: null, 10: null},
        ways: [_fixtureWay()],
      );
      final result = await service.recompute();

      expect(result.when(ok: (v) => v, err: (_) => -1), 0);
      expect(await db.select(db.coverageCache).get(), isEmpty);
    });

    test('recompute invokes onProgress with rising done up to total', () async {
      final tripId = await _seedMatchedTrip(db, vehicleId: vehicleId);
      // Enough ways that the clip spans multiple progress chunks.
      final ways = [
        for (var i = 0; i < 20; i++) _fixtureWay(wayId: 100001 + i),
      ];
      for (final w in ways) {
        await _seedInterval(db, tripId: tripId, wayId: w.wayId);
      }

      final regionsByLevel = <int, List<AdminRegion>>{
        8: [_regionLevel8()],
      };
      final service = CoverageComputeService(
        intervalsDao: intervalsDao,
        waySource: _MultiTileWayCandidateSource(ways),
        cacheDao: cacheDao,
        tripsDao: tripsDao,
        totalsLookup: _FakeRegionTotalsLookup(),
        attributionDao: attributionDao,
        compute: (gz, bboxes, already) async => computeCoverageAttribution(
          regionsByLevel: regionsByLevel,
          gzippedTiles: gz,
          tileBboxes: bboxes,
          alreadyAttributedWayIds: already,
        ),
      );

      final events = <(int, int)>[];
      final result = await service.recompute(
        onProgress: (done, total) => events.add((done, total)),
      );
      expect(result.isOk, isTrue);

      // At least the initial (0, N) and terminal (N, N) plus intermediate steps.
      expect(events, isNotEmpty);
      final total = events.last.$2;
      expect(total, greaterThan(0));
      // Every event shares the same fixed total and done never exceeds it.
      for (final e in events) {
        expect(e.$2, total);
        expect(e.$1, lessThanOrEqualTo(total));
      }
      // done is monotonic non-decreasing.
      for (var i = 1; i < events.length; i++) {
        expect(events[i].$1, greaterThanOrEqualTo(events[i - 1].$1));
      }
      // Ends at 100%.
      expect(events.last.$1, total);
      // Rose above the start (real progress, not a single jump).
      expect(events.first.$1, 0);
      expect(
        events.any((e) => e.$1 > 0 && e.$1 < total) || events.length == 2,
        isTrue,
      );
    });

    // onProgress with no tiles to clip → a single (1, 1) so the banner is never
    // stranded at 0% (eviction-proof / empty-cache path).
    test('recompute reports (1,1) when there are no tiles to clip', () async {
      final tripId = await _seedMatchedTrip(db, vehicleId: vehicleId);
      await _seedInterval(db, tripId: tripId, wayId: 100001);
      // Pre-seed a durable row so STAGE-2 still writes coverage.
      await attributionDao.upsertBatch([
        WayRegionAttributionCompanion.insert(
          wayId: 100001,
          regionId: _regionLevel8().osmId.toString(),
          adminLevel: 8,
          rangeStartM: 0,
          rangeEndM: _wayLen(_fixtureWay()),
        ),
      ]);

      final service = buildService(
        byLevel: {4: null, 6: null, 8: _regionLevel8(), 9: null, 10: null},
        ways: [_fixtureWay()],
        emptyRawTiles: true,
      );

      final events = <(int, int)>[];
      await service.recompute(
        onProgress: (done, total) => events.add((done, total)),
      );
      expect(events, contains((1, 1)));
    });

    // -----------------------------------------------------------------------
    // Regression: recompute() must pass cacheOnly:false to fetchRawTilesInBbox
    // so that LRU-evicted tiles for new ways are re-fetched from the network.
    // Before the fix, cacheOnly:true silently skipped evicted tiles and left
    // new regions permanently at 0% coverage (trips 32/33 bug, 2026-08-13).
    // -----------------------------------------------------------------------
    test(
      'Stage-1 tile fetch uses cacheOnly:false so evicted tiles are re-fetched',
      () async {
        final tripId = await _seedMatchedTrip(db, vehicleId: vehicleId);
        await _seedInterval(db, tripId: tripId, wayId: 100001);

        final (:service, :source) = buildServiceWithSource(
          byLevel: {4: null, 6: null, 8: _regionLevel8(), 9: null, 10: null},
          ways: [_fixtureWay()],
        );

        await service.recompute();

        expect(
          source.lastCacheOnly,
          isFalse,
          reason:
              'recompute Stage-1 must not restrict to cache-only so that '
              'LRU-evicted tiles for new regions are re-fetched',
        );
      },
    );

    // -----------------------------------------------------------------------
    // Regression: recompute() must scope the Stage-1 fetch to the NEW ways'
    // corridor tiles (derived from durable geometry), NOT the whole all-trips
    // union bbox. Fetching the full rectangle on a cold cache enumerates dozens
    // of never-driven tiles and hangs awaiting their throttled Overpass fetches
    // (the recurring full-bbox hang; regressed in the 2026-07-25 two-stage
    // rework, re-fixed 2026-10-19).
    // -----------------------------------------------------------------------
    test(
      'Stage-1 fetch is scoped to the new ways corridor tiles (restrictTiles)',
      () async {
        final tripId = await _seedMatchedTrip(db, vehicleId: vehicleId);
        await _seedInterval(db, tripId: tripId, wayId: 100001);
        // Durable geometry for the new way → recompute can derive its tiles.
        await _seedGeometry(db, 100001, _fixtureWay().geometry);

        final (:service, :source) = buildServiceWithSource(
          byLevel: {4: null, 6: null, 8: _regionLevel8(), 9: null, 10: null},
          ways: [_fixtureWay()],
        );

        await service.recompute();

        // The fetch was scoped (non-null) to exactly the tiles the fixture
        // way's geometry touches — not a full-bbox fetch (null).
        final expectedTiles = const TileBboxMath().tilesForPath([
          for (final p in _fixtureWay().geometry)
            (lat: p.latitude, lon: p.longitude),
        ]);
        expect(source.lastRestrictTiles, isNotNull);
        expect(source.lastRestrictTiles, isNotEmpty);
        expect(source.lastRestrictTiles, equals(expectedTiles));
      },
    );

    // Fallback: with NO durable geometry for the new ways, recompute cannot
    // derive a corridor, so it falls back to the full-bbox fetch
    // (restrictTiles:null) rather than fetching nothing — attribution must
    // still proceed.
    test(
      'no durable geometry → Stage-1 falls back to full-bbox (restrictTiles '
      'null)',
      () async {
        final tripId = await _seedMatchedTrip(db, vehicleId: vehicleId);
        await _seedInterval(db, tripId: tripId, wayId: 100001);
        // Deliberately NO _seedGeometry call.

        final (:service, :source) = buildServiceWithSource(
          byLevel: {4: null, 6: null, 8: _regionLevel8(), 9: null, 10: null},
          ways: [_fixtureWay()],
        );

        await service.recompute();

        expect(source.restrictTilesCallCount, greaterThan(0));
        expect(
          source.lastRestrictTiles,
          isNull,
          reason:
              'no geometry for the new ways → no corridor derivable → full '
              'bbox fetch so attribution is not silently skipped',
        );
      },
    );

    // onTileFetch surfaces the Stage-1 per-tile fetch progress (the phase that
    // stalls on a cold cache) so the banner shows a live N/M instead of a
    // frozen-looking spinner.
    test(
      'recompute forwards Stage-1 tile fetch progress via onTileFetch',
      () async {
        final tripId = await _seedMatchedTrip(db, vehicleId: vehicleId);
        await _seedInterval(db, tripId: tripId, wayId: 100001);
        await _seedGeometry(db, 100001, _fixtureWay().geometry);

        final service = buildService(
          byLevel: {4: null, 6: null, 8: _regionLevel8(), 9: null, 10: null},
          ways: [_fixtureWay()],
        );

        final events = <(int, int)>[];
        await service.recompute(
          onTileFetch: (done, total) => events.add((done, total)),
        );
        // The fake reports (n, n) for its single returned tile.
        expect(events, isNotEmpty);
        expect(events.last.$1, events.last.$2);
        expect(events.last.$2, greaterThan(0));
      },
    );
  });
}
