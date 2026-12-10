import 'package:auto_explore/core/db/app_database.dart';
import 'package:drift_dev/api/migrations_native.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../generated_migrations/schema.dart';

void main() {
  final verifier = SchemaVerifier(GeneratedHelper());

  group('v3 → v4 migration (old Vehicles + Bluetooth removal)', () {
    // Note: validates at the CURRENT schema version (12), not 4. The v4 step
    // rebuilds `trips` via TableMigration from the current Dart definition,
    // which now includes later columns (`coverage_path_json` from v5, the v7
    // start/end endpoint columns, `elevation_gain_m` from v11 and the v12
    // `vehicle_id`) — so the migrated schema only matches the current
    // snapshot, not the frozen v4…v11 ones. Migrating straight to the current
    // version still exercises the from<4 drop path and its assertions.
    test(
      'database upgrades from v3 through to current schema without errors',
      () async {
        final connection = await verifier.startAt(3);
        final db = AppDatabase(connection);
        addTearDown(db.close);
        await verifier.migrateAndValidate(db, 12);
      },
    );

    test(
      'trip data survives; the stale v3 vehicle link is NOT carried over',
      () async {
        // Seed at v3 via the raw schema DB (NOT the full AppDatabase) so the
        // insert does not open AppDatabase and prematurely run the migration.
        final schema = await verifier.schemaAt(3);

        // Seed an OLD (v3) vehicle and a trip pointing at it. The old vehicles
        // table is dropped in v4; the v12 vehicles table is a fresh one, so
        // the trip must come out with NO vehicle (to be assigned in the
        // vehicle setup) — never pointing at a non-existent / wrong vehicle.
        schema.rawDatabase.execute(
          'INSERT INTO trips '
          '(started_at, status, manually_started, auto_stopped, '
          'vehicle_id, bluetooth_hint, distance_meters) '
          "VALUES (strftime('%s', 'now'), 'confirmed', 1, 0, 7, 'AA:BB', 1234.5)",
        );

        final db = AppDatabase(schema.newConnection());
        addTearDown(db.close);

        await verifier.migrateAndValidate(db, 12);

        final rows = await db.customSelect('SELECT * FROM trips').get();
        expect(rows, hasLength(1));
        expect(rows.first.read<double?>('distance_meters'), 1234.5);
        expect(rows.first.read<int?>('vehicle_id'), isNull);

        final tripCols = await db
            .customSelect("SELECT name FROM pragma_table_info('trips')")
            .get();
        final colNames = tripCols.map((r) => r.read<String>('name')).toSet();
        expect(colNames, isNot(contains('bluetooth_hint')));
      },
    );

    test(
      'bt_fingerprints is dropped; vehicles is the fresh (empty) v12 table',
      () async {
        final connection = await verifier.startAt(3);
        final db = AppDatabase(connection);
        addTearDown(db.close);

        await verifier.migrateAndValidate(db, 12);

        final tables = await db
            .customSelect(
              "SELECT name FROM sqlite_schema WHERE type = 'table'",
            )
            .get();
        final tableNames = tables.map((r) => r.read<String>('name')).toSet();
        expect(tableNames, isNot(contains('bt_fingerprints')));
        expect(tableNames, contains('vehicles'));
        expect(await db.select(db.vehicles).get(), isEmpty);
      },
    );
  });
}
