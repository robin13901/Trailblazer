import 'package:auto_explore/core/db/app_database.dart';
import 'package:drift_dev/api/migrations_native.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../generated_migrations/schema.dart';

void main() {
  final verifier = SchemaVerifier(GeneratedHelper());

  // Validates at the CURRENT schema version (14), not 3: the v3 step creates
  // `overpass_way_cache` from the current Dart definition, which since v14
  // includes `last_used_at` — so the result only matches the current
  // snapshot (same pattern as migration_v3_to_v4_test).

  group('v2 → v3 migration', () {
    test('database upgrades from v2 to v3 without errors', () async {
      final connection = await verifier.startAt(2);
      final db = AppDatabase(connection);
      addTearDown(db.close);
      await verifier.migrateAndValidate(db, 14);
    });

    test('v2 trip row survives upgrade unchanged', () async {
      // Seed at v2 via the raw schema DB (NOT the full AppDatabase) — see the
      // v1→v2 test for why: opening AppDatabase here would run onUpgrade to the
      // current schemaVersion (v4, destructive) before migrateAndValidate can
      // compare against the v3 snapshot. Uses drift `schemaAt`.
      final schema = await verifier.schemaAt(2);

      // Seed a trips row at schema v2 (includes v2 bbox/pointCount columns).
      schema.rawDatabase.execute(
        'INSERT INTO trips (started_at, status, manually_started, auto_stopped) '
        "VALUES (strftime('%s', 'now'), 'pending', 0, 0)",
      );

      final db = AppDatabase(schema.newConnection());
      addTearDown(db.close);

      await verifier.migrateAndValidate(db, 14);

      // Existing v2 row must still be there.
      final rows = await db.customSelect('SELECT * FROM trips').get();
      expect(rows, hasLength(1));
    });

    test('new tables exist and are empty post-migration', () async {
      final connection = await verifier.startAt(2);
      final db = AppDatabase(connection);
      addTearDown(db.close);

      await verifier.migrateAndValidate(db, 14);

      final cache = await db
          .customSelect('SELECT COUNT(*) AS c FROM overpass_way_cache')
          .getSingle();
      expect(cache.read<int>('c'), 0);

      final pending = await db
          .customSelect('SELECT COUNT(*) AS c FROM pending_road_fetches')
          .getSingle();
      expect(pending.read<int>('c'), 0);
    });

    test(
      'overpass_way_cache accepts inserts on the composite (z,x,y) primary key',
      () async {
        final connection = await verifier.startAt(2);
        final db = AppDatabase(connection);
        addTearDown(db.close);

        await verifier.migrateAndValidate(db, 14);

        await db.customStatement(
          'INSERT INTO overpass_way_cache '
          '(tile_z, tile_x, tile_y, fetched_at, way_count, payload_gzip, '
          'payload_bytes) '
          "VALUES (12, 100, 200, strftime('%s', 'now'), 5, X'0102', 2)",
        );
        final rows = await db
            .customSelect('SELECT * FROM overpass_way_cache')
            .get();
        expect(rows, hasLength(1));
        expect(rows.first.read<int>('tile_z'), 12);
        expect(rows.first.read<int>('way_count'), 5);
      },
    );
  });
}
