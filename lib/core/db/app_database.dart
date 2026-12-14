import 'package:auto_explore/core/db/converters/trip_status_converter.dart';
import 'package:auto_explore/core/db/converters/vehicle_enum_converters.dart';
import 'package:auto_explore/core/db/daos/driven_way_geometry_dao.dart';
import 'package:auto_explore/core/db/daos/driven_way_intervals_dao.dart';
import 'package:auto_explore/core/db/daos/overpass_way_cache_dao.dart';
import 'package:auto_explore/core/db/daos/pending_road_fetches_dao.dart';
import 'package:auto_explore/core/db/daos/way_region_attribution_dao.dart';
import 'package:auto_explore/core/db/tables/app_prefs_table.dart';
import 'package:auto_explore/core/db/tables/coverage_cache_table.dart';
import 'package:auto_explore/core/db/tables/driven_intervals_table.dart';
import 'package:auto_explore/core/db/tables/driven_way_geometry_table.dart';
import 'package:auto_explore/core/db/tables/odometer_readings_table.dart';
import 'package:auto_explore/core/db/tables/overpass_way_cache_table.dart';
import 'package:auto_explore/core/db/tables/pending_road_fetches_table.dart';
import 'package:auto_explore/core/db/tables/refuels_table.dart';
import 'package:auto_explore/core/db/tables/trip_points_table.dart';
import 'package:auto_explore/core/db/tables/trips_table.dart';
import 'package:auto_explore/core/db/tables/vehicles_table.dart';
import 'package:auto_explore/core/db/tables/way_region_attribution_table.dart';
import 'package:auto_explore/features/trips/domain/elevation.dart';
// TripStatus is referenced by the Drift-generated app_database.g.dart (part of
// this library) — the type must be in scope for the part file to compile.
import 'package:auto_explore/features/trips/domain/trip_status.dart';
// Vehicle enums are referenced by the generated companions (via the .map()
// converters), so they must be in scope for the part file to compile.
import 'package:auto_explore/features/vehicles/domain/fuel_type.dart';
import 'package:auto_explore/features/vehicles/domain/propulsion_type.dart';
import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';

part 'app_database.g.dart';

/// Denormalizes each trip's start/end coordinates onto the `trips` row from the
/// first/last `trip_points` fix (by `seq`). Shared by the v6→v7 migration
/// (bulk backfill of existing rows) and `TripsDao.backfillEndpoints` (single
/// trip, run right after `closeTrip` while its points still exist) so both use
/// identical logic. Only touches rows whose `trip_points` still exist; a trip
/// with no points is left null.
/// The exact CREATE statement Drift generated for the v9 `coverage_line_cache`
/// table (read back from a production v11 database). The table was removed in
/// v12; this keeps the historic v9 migration step reproducible.
const String _createCoverageLineCacheV9Sql = '''
CREATE TABLE IF NOT EXISTS "coverage_line_cache" ("id" INTEGER NOT NULL DEFAULT 1, "lines_json" TEXT NOT NULL, "intervals_revision" INTEGER NOT NULL, "computed_at" INTEGER NOT NULL DEFAULT (CAST(strftime('%s', CURRENT_TIMESTAMP) AS INTEGER)), PRIMARY KEY ("id"))''';

const String backfillTripEndpointsSql = '''
UPDATE trips SET
  start_lat = (SELECT lat FROM trip_points WHERE trip_id = trips.id ORDER BY seq ASC  LIMIT 1),
  start_lon = (SELECT lon FROM trip_points WHERE trip_id = trips.id ORDER BY seq ASC  LIMIT 1),
  end_lat   = (SELECT lat FROM trip_points WHERE trip_id = trips.id ORDER BY seq DESC LIMIT 1),
  end_lon   = (SELECT lon FROM trip_points WHERE trip_id = trips.id ORDER BY seq DESC LIMIT 1)
WHERE EXISTS (SELECT 1 FROM trip_points WHERE trip_id = trips.id)''';

@DriftDatabase(
  tables: [
    Trips,
    TripPoints,
    DrivenWayIntervals,
    CoverageCache,
    AppPrefs,
    OverpassWayCache,
    PendingRoadFetches,
    WayRegionAttribution,
    WayRegionSignatures,
    WholeWayAttributions,
    DrivenWayGeometry,
    Vehicles,
    Refuels,
    OdometerReadings,
  ],
  daos: [
    DrivenWayIntervalsDao,
    OverpassWayCacheDao,
    PendingRoadFetchesDao,
    WayRegionAttributionDao,
    DrivenWayGeometryDao,
  ],
)
class AppDatabase extends _$AppDatabase {
  AppDatabase([QueryExecutor? executor]) : super(executor ?? _openConnection());

  @override
  int get schemaVersion => 15;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (m) async {
      await m.createAll();
    },
    onUpgrade: (m, from, to) async {
      if (from < 2) {
        await m.addColumn(trips, trips.bboxMinLat);
        await m.addColumn(trips, trips.bboxMinLon);
        await m.addColumn(trips, trips.bboxMaxLat);
        await m.addColumn(trips, trips.bboxMaxLon);
        await m.addColumn(trips, trips.pointCount);
      }
      if (from < 3) {
        await m.createTable(overpassWayCache);
        await m.createTable(pendingRoadFetches);
      }
      if (from < 4 && to >= 4) {
        // v4: vehicle feature removed entirely. Drop the vehicles +
        // bt_fingerprints tables and the two now-orphaned trips columns
        // (vehicle_id, bluetooth_hint). All trip/point/coverage data is
        // preserved — TableMigration recreates `trips` copying only the
        // surviving columns.
        //
        // Guarded by `to >= 4` (not just `from < 4`) so the stepped-migration
        // verifier tests that upgrade an old DB only as far as v2/v3 do NOT
        // execute this destructive step — those intermediate snapshots still
        // contain the vehicle schema. The drop runs only when the migration
        // actually targets v4+.
        await customStatement('DROP TABLE IF EXISTS bt_fingerprints');
        await customStatement('DROP TABLE IF EXISTS vehicles');
        // `coveragePathJson` (added in the current Dart schema for v5), the
        // v7 endpoint columns (start/end lat/lon) and the v11 `elevationGainM`
        // column do not exist on a v3 `trips` table, so declare them as new
        // columns here — the rebuild creates them fresh (nullable, default
        // null) instead of trying to SELECT them from the old table. Drift
        // builds the copy statement from the CURRENT Dart column set, so every
        // current column that is NOT in the old table MUST appear here or the
        // INSERT fails "no such column". The `from < 5` / `from < 7` /
        // `from < 11` blocks below then skip their addColumn steps for any path
        // that ran this rebuild.
        await m.alterTable(
          TableMigration(
            trips,
            newColumns: [
              trips.coveragePathJson,
              trips.startLat,
              trips.startLon,
              trips.endLat,
              trips.endLon,
              trips.elevationGainM,
              // v12: the v3 `vehicle_id` pointed at the OLD (dropped) vehicles
              // table and was never written — recreate it fresh (null) so the
              // trip is assigned a real v12 vehicle in the vehicle setup.
              trips.vehicleId,
            ],
          ),
        );
      }
      if (from < 5 && to >= 5) {
        // v5: persistent per-trip coverage polyline (the on-road-trimmed raw
        // GPS trail). Only add the column when it doesn't already exist — the
        // v4 TableMigration above already creates it when upgrading through v4
        // (from < 4). So this runs only for a DB that is already at exactly v4.
        if (from == 4) {
          await m.addColumn(trips, trips.coveragePathJson);
        }
        // v5: real per-region total road length (tiled area-clipped Overpass
        // sum), computed once in the background and cached forever. Nullable
        // = not yet computed → the region browser shows a spinner.
        await m.addColumn(coverageCache, coverageCache.realTotalLengthM);
        await m.addColumn(coverageCache, coverageCache.realTotalUpdatedAt);
      }
      if (from < 6 && to >= 6) {
        // v6: resumable-compute accumulator for the tiled real-total pass —
        // stores per-cell sums so a killed / flaky Bundesland pass resumes
        // instead of restarting ~1600 cells. Nullable, cleared on completion.
        await m.addColumn(coverageCache, coverageCache.realTotalProgressJson);
      }
      if (from < 7 && to >= 7) {
        // v7 (2026-07-22): denormalize each trip's start/end coordinates onto
        // the trips row so reverse-geocoded place names survive raw-GPS
        // retention deletion of `trip_points`. Backfill from the surviving
        // first/last `trip_points` fix by seq.
        //
        // The four columns are only added here when the v4 `TableMigration`
        // above did NOT already create them — i.e. only for a DB already at
        // v4/v5/v6 (`from >= 4`). A v3→v7 path rebuilt `trips` with these
        // columns as `newColumns`, so re-adding would fail "duplicate column".
        //
        // Backfill only reaches trips whose `trip_points` still exist at
        // upgrade time — a trip whose points were already swept stays null.
        if (from >= 4) {
          await m.addColumn(trips, trips.startLat);
          await m.addColumn(trips, trips.startLon);
          await m.addColumn(trips, trips.endLat);
          await m.addColumn(trips, trips.endLon);
        }
        await customStatement(backfillTripEndpointsSql);
      }
      if (from < 8 && to >= 8) {
        // v8 (2026-07-25): direction-aware matching + durable coverage.
        //   * `trip_points.heading` — GPS course persisted so the matcher can
        //     pick the correct carriageway of a divided road (nullable; null on
        //     historical rows, which fall back to a derived bearing on
        //     re-match).
        //   * `way_region_attribution` — durable clip-per-region cache so
        //     coverage recompute is eviction-proof, monotonic, and fast.
        // Both are purely additive; guarded `to >= 8` per the destructive-step
        // convention even though neither is destructive.
        await m.addColumn(tripPoints, tripPoints.heading);
        await m.createTable(wayRegionAttribution);
      }
      if (from < 9 && to >= 9) {
        // v9 (2026-08-13): durable coverage-LINE geometry cache. The rendered
        // clipped line was re-parsed from the volatile 50 MB LRU tile cache on
        // every resolve; the ~144-tile union bbox never fit, so the line was
        // permanently gappy. `coverage_line_cache` stores the clipped line as
        // one JSON blob, computed once at match/re-match and read instantly on
        // launch — eviction-proof, like way_region_attribution for the %-math.
        // Purely additive; guarded `to >= 9` per the destructive-step convention.
        //
        // The table was removed again in v12 (it had no writers since the
        // per-way geometry cache in v10), so its Dart definition no longer
        // exists. The CREATE statement below is the exact SQL Drift generated
        // for it, so stepped migrations through v9..v11 still match the
        // recorded schema snapshots.
        await customStatement(_createCoverageLineCacheV9Sql);
      }
      if (from < 10 && to >= 10) {
        // v10 (2026-08-15): durable per-way OSM geometry cache. Resolving
        // the coverage line previously required the 50 MB LRU tile cache to
        // hold all driven-way tiles simultaneously (~144 tiles, ~47 MB), which
        // was never possible — LRU eviction caused permanent gaps. The raw OSM
        // geometry (static, ~4 MB for all ways) is now stored once per way at
        // match time and read directly by the resolver — no tiles, no network.
        await m.createTable(drivenWayGeometry);
      }
      if (from < 11 && to >= 11) {
        // v11 (2026-11-29): cumulative elevation gain per trip. Additive
        // column; backfilled in Dart (NOT SQL) so the one-time pass over
        // existing trips uses the EXACT same `elevationGainMeters` deadband
        // logic as the live close-time computation — no divergent second
        // implementation. Trips whose `trip_points` were already swept, or
        // which have no altitude samples, stay null ("—" in the UI).
        // Guarded `to >= 11` per the destructive-step convention (additive here).
        //
        // The column is only added here when the v4 `TableMigration` above did
        // NOT already create it — i.e. only for a DB already at v4+ (`from >= 4`).
        // A v3→v11 path rebuilt `trips` with `elevationGainM` as a newColumn, so
        // re-adding it would fail "duplicate column". The backfill runs on every
        // path.
        if (from >= 4) {
          await m.addColumn(trips, trips.elevationGainM);
        }
        await _backfillElevationGain();
      }
      if (from < 12 && to >= 12) {
        // v12 (2026-12-10): vehicles (OdoStat merge). Purely additive for user
        // data — every trip, point and driven interval is preserved.
        //   * New tables `vehicles`, `refuels`, `odometer_readings` (+ the
        //     single-active-vehicle partial unique index).
        //   * `trips.vehicle_id` (nullable FK, cascade). Existing trips keep a
        //     null vehicle until the first-launch vehicle setup assigns them.
        //     Only added here when the v4 `TableMigration` did NOT already
        //     create it (i.e. for a DB already at v4+).
        //   * `coverage_cache` is rebuilt with the `(vehicle_id, region_id)`
        //     key. Its content is derived data (recomputed from
        //     driven_way_intervals), so dropping it loses nothing.
        //   * `coverage_line_cache` is dropped (no writers since v10).
        await m.createTable(vehicles);
        await m.create(vehiclesSingleActive);
        await m.createTable(refuels);
        await m.createTable(odometerReadings);
        if (from >= 4) {
          await m.addColumn(trips, trips.vehicleId);
        }
        await customStatement('DROP TABLE IF EXISTS coverage_cache');
        await m.createTable(coverageCache);
        await customStatement('DROP TABLE IF EXISTS coverage_line_cache');
      }
      if (from < 13 && to >= 13) {
        // v13 (2026-12-10): `vehicles.acquisition_date` and
        // `vehicles.initial_mileage` become optional (unknown for cars whose
        // odometer is only read occasionally). SQLite cannot drop NOT NULL in
        // place, so the table is rebuilt; every row is copied unchanged.
        // Only needed for a DB already at v12 — a v11-or-older DB gets the
        // vehicles table created by the v12 block above from the CURRENT
        // (already nullable) definition.
        if (from >= 12) {
          await m.alterTable(TableMigration(vehicles));
        }
      }
      if (from < 14 && to >= 14) {
        // v14 (2026-12-13): `overpass_way_cache.last_used_at` — true LRU
        // eviction key. Purely additive. A pre-v3 DB gets the table created
        // by the v3 block from the CURRENT definition (column included), so
        // only DBs that already had the table add it here.
        if (from >= 3) {
          await m.addColumn(overpassWayCache, overpassWayCache.lastUsedAt);
        }
      }
      if (from < 15 && to >= 15) {
        // v15 (2026-12-13): compact attribution storage for "whole" ways.
        // Purely additive — both tables are new for every upgrade path. The
        // existing rows are moved over lazily by `AttributionCompactionService`
        // (background, chunked, transactional) so the upgrade itself stays
        // instant.
        await m.createTable(wayRegionSignatures);
        await m.createTable(wholeWayAttributions);
      }
    },
    beforeOpen: (details) async {
      // Enforce referential integrity — SQLite/Drift default is OFF.
      await customStatement('PRAGMA foreign_keys = ON');
      // WAL mode for concurrent reads (needed once OSM isolate exists).
      await customStatement('PRAGMA journal_mode = WAL');
    },
  );

  static QueryExecutor _openConnection() {
    return driftDatabase(name: 'app_db');
  }

  /// One-time v10→v11 backfill: compute each existing trip's cumulative
  /// elevation gain from its surviving `trip_points` altitudes and write it to
  /// `trips.elevation_gain_m`. Uses [elevationGainMeters] so the deadband logic
  /// matches the live close-time path exactly. Trips with no altitude samples
  /// (points swept, or never had altitude) keep a null gain.
  ///
  /// Runs inside the migration transaction. Streams points ordered by
  /// `(trip_id, seq)` and folds each trip in Dart — memory stays bounded to one
  /// trip's altitude list at a time.
  Future<void> _backfillElevationGain() async {
    final rows = await customSelect(
      'SELECT trip_id, altitude_meters FROM trip_points '
      'WHERE altitude_meters IS NOT NULL ORDER BY trip_id, seq',
    ).get();

    final altitudesByTrip = <int, List<double>>{};
    for (final row in rows) {
      final tripId = row.read<int>('trip_id');
      final altitude = row.read<double>('altitude_meters');
      altitudesByTrip.putIfAbsent(tripId, () => <double>[]).add(altitude);
    }

    for (final entry in altitudesByTrip.entries) {
      final gain = elevationGainMeters(entry.value);
      await customStatement(
        'UPDATE trips SET elevation_gain_m = ? WHERE id = ?',
        [gain, entry.key],
      );
    }
  }
}
