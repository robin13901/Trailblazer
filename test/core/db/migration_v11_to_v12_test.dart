// v11 → v12 migration (vehicles / OdoStat merge, 2026-12-10).
//
// The user's production database is v11. These tests seed a v11 database the
// way production data looks (matched trips with points, driven intervals,
// coverage rows, the dead coverage_line_cache) and prove the upgrade keeps
// every trip, point and interval while adding the vehicle schema.
//
// Validated against the CURRENT schema (13), not the frozen v12 snapshot: the
// v12 step creates `vehicles` from the current Dart definition, whose
// acquisition_date / initial_mileage became nullable in v13 — so a v11 DB
// migrated in one go matches v13, not v12 (same pattern as the v3→v4 test).

import 'package:auto_explore/core/db/app_database.dart';
import 'package:drift_dev/api/migrations_native.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../generated_migrations/schema.dart';

void main() {
  final verifier = SchemaVerifier(GeneratedHelper());

  group('v11 → v12 migration (vehicles)', () {
    test(
      'database upgrades from v11 to v12 and matches the snapshot',
      () async {
        final connection = await verifier.startAt(11);
        final db = AppDatabase(connection);
        addTearDown(db.close);
        await verifier.migrateAndValidate(db, 13);
      },
    );

    test('every v4..v10 database also upgrades cleanly to current', () async {
      for (final fromVersion in [4, 5, 6, 7, 8, 9, 10]) {
        final connection = await verifier.startAt(fromVersion);
        final db = AppDatabase(connection);
        await verifier.migrateAndValidate(db, 13);
        await db.close();
      }
    });

    test('keeps all trips, points and intervals; trips have no vehicle yet; '
        'derived caches are reset', () async {
      final schema = await verifier.schemaAt(11);
      final raw = schema.rawDatabase;
      for (var tripId = 1; tripId <= 3; tripId++) {
        raw.execute(
          'INSERT INTO trips (id, started_at, ended_at, status, '
          'distance_meters, elevation_gain_m) '
          "VALUES (?, ?, ?, 'matched', ?, 12.5)",
          [tripId, 1000 * tripId, 1000 * tripId + 600, 1500.0 * tripId],
        );
        for (var seq = 0; seq < 4; seq++) {
          raw.execute(
            'INSERT INTO trip_points (trip_id, seq, ts, lat, lon) '
            'VALUES (?, ?, ?, 49.8, 9.2)',
            [tripId, seq, 1000 * tripId + seq],
          );
        }
        raw.execute(
          'INSERT INTO driven_way_intervals '
          '(way_id, trip_id, start_meters, end_meters) VALUES (?, ?, 0, 100)',
          [500 + tripId, tripId],
        );
      }
      raw
        ..execute(
          'INSERT INTO coverage_cache (region_id, driven_length_m, '
          'total_length_m) VALUES (?, 300, 1000)',
          ['62422'],
        )
        ..execute(
          'INSERT INTO coverage_line_cache (id, lines_json, '
          "intervals_revision) VALUES (1, '[]', 7)",
        );

      final db = AppDatabase(schema.newConnection());
      addTearDown(db.close);
      await verifier.migrateAndValidate(db, 13);

      final trips = await db.select(db.trips).get();
      expect(trips, hasLength(3));
      expect(trips.every((trip) => trip.vehicleId == null), isTrue);
      expect(trips.map((trip) => trip.distanceMeters), [1500, 3000, 4500]);
      expect(trips.every((trip) => trip.elevationGainM == 12.5), isTrue);
      expect(await db.select(db.tripPoints).get(), hasLength(12));
      expect(await db.select(db.drivenWayIntervals).get(), hasLength(3));

      // Derived coverage is rebuilt per vehicle after the vehicle setup.
      expect(await db.select(db.coverageCache).get(), isEmpty);
      final tables =
          (await db
                  .customSelect(
                    "SELECT name FROM sqlite_schema WHERE type = 'table'",
                  )
                  .get())
              .map((row) => row.read<String>('name'))
              .toSet();
      expect(tables, isNot(contains('coverage_line_cache')));
      expect(
        tables,
        containsAll(<String>['vehicles', 'refuels', 'odometer_readings']),
      );
      expect(await db.select(db.vehicles).get(), isEmpty);
    });

    test('the single-active-vehicle index exists after the upgrade', () async {
      final connection = await verifier.startAt(11);
      final db = AppDatabase(connection);
      addTearDown(db.close);
      await verifier.migrateAndValidate(db, 13);

      final indexes = await db
          .customSelect(
            "SELECT name FROM sqlite_schema WHERE type = 'index' "
            "AND tbl_name = 'vehicles'",
          )
          .get();
      expect(
        indexes.map((row) => row.read<String>('name')),
        contains('vehicles_single_active'),
      );
    });
  });
}
