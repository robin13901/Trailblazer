import 'package:auto_explore/core/db/app_database.dart';
import 'package:drift_dev/api/migrations_native.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../generated_migrations/schema.dart';

void main() {
  final verifier = SchemaVerifier(GeneratedHelper());

  group('v10 → v11 migration (cumulative elevation gain)', () {
    test('database upgrades from v10 to v11 without errors', () async {
      final connection = await verifier.startAt(10);
      final db = AppDatabase(connection);
      addTearDown(db.close);
      await verifier.migrateAndValidate(db, 11);
    });

    test('adds the nullable elevation_gain_m column to trips', () async {
      final connection = await verifier.startAt(10);
      final db = AppDatabase(connection);
      addTearDown(db.close);
      await verifier.migrateAndValidate(db, 11);

      final cols = await db
          .customSelect("SELECT name FROM pragma_table_info('trips')")
          .get();
      final colNames = cols.map((r) => r.read<String>('name')).toSet();
      expect(colNames, contains('elevation_gain_m'));
    });

    test('backfills cumulative ascent from surviving trip_points', () async {
      // Seed at v10 via the raw schema DB so the insert does not open
      // AppDatabase and prematurely run the v11 migration.
      final schema = await verifier.schemaAt(10);

      // Trip 1: altitudes 100 → 150 → 100 (a climb then descent). Ascent-only
      // gain = 50 (the descent is never subtracted). Points inserted out of
      // seq order to prove the backfill orders by seq.
      schema.rawDatabase.execute(
        'INSERT INTO trips (id, started_at, status) '
        "VALUES (1, 1000, 'confirmed')",
      );
      schema.rawDatabase.execute(
        'INSERT INTO trip_points (trip_id, seq, ts, lat, lon, altitude_meters) '
        'VALUES '
        '(1, 2, 1200, 49.9, 9.2, 100.0), '
        '(1, 0, 1000, 49.7, 9.0, 100.0), '
        '(1, 1, 1100, 49.8, 9.1, 150.0)',
      );

      // Trip 2: points but NO altitude readings → gain stays null.
      schema.rawDatabase.execute(
        'INSERT INTO trips (id, started_at, status) '
        "VALUES (2, 2000, 'matched')",
      );
      schema.rawDatabase.execute(
        'INSERT INTO trip_points (trip_id, seq, ts, lat, lon) '
        'VALUES (2, 0, 2000, 50.0, 9.0), (2, 1, 2100, 50.1, 9.1)',
      );

      // Trip 3: no points at all (e.g. already swept) → gain stays null.
      schema.rawDatabase.execute(
        'INSERT INTO trips (id, started_at, status) '
        "VALUES (3, 3000, 'confirmed')",
      );

      final db = AppDatabase(schema.newConnection());
      addTearDown(db.close);

      await verifier.migrateAndValidate(db, 11);

      final rows = await db
          .customSelect(
            'SELECT id, elevation_gain_m FROM trips ORDER BY id',
          )
          .get();
      expect(rows, hasLength(3));

      // Trip 1: 50 m total ascent (climb counted, descent floored to 0).
      expect(rows[0].read<double?>('elevation_gain_m'), closeTo(50, 1e-9));
      // Trip 2: points but no altitude → null.
      expect(rows[1].read<double?>('elevation_gain_m'), isNull);
      // Trip 3: no points → null.
      expect(rows[2].read<double?>('elevation_gain_m'), isNull);
    });
  });
}
