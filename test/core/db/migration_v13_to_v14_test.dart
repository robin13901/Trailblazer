// v13 → v14 migration (2026-12-13): overpass_way_cache.last_used_at (true LRU
// eviction key). Purely additive — cached tiles must survive unchanged.

import 'package:auto_explore/core/db/app_database.dart';
import 'package:drift_dev/api/migrations_native.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../generated_migrations/schema.dart';

void main() {
  final verifier = SchemaVerifier(GeneratedHelper());

  test('database upgrades from v13 to v14 and matches the snapshot', () async {
    final connection = await verifier.startAt(13);
    final db = AppDatabase(connection);
    addTearDown(db.close);
    await verifier.migrateAndValidate(db, 14);
  });

  test(
    'keeps cached tiles; last_used_at starts null and is writable',
    () async {
      final schema = await verifier.schemaAt(13);
      schema.rawDatabase.execute(
        'INSERT INTO overpass_way_cache (tile_z, tile_x, tile_y, fetched_at, '
        'way_count, payload_gzip, payload_bytes) '
        "VALUES (12, 2145, 1387, 1797000000, 2224, x'0102', 2)",
      );

      final db = AppDatabase(schema.newConnection());
      addTearDown(db.close);
      await verifier.migrateAndValidate(db, 14);

      final row = await db.overpassWayCacheDao.getByTile(12, 2145, 1387);
      expect(row, isNotNull);
      expect(row!.wayCount, 2224);
      expect(row.payloadGzip, [1, 2]);
      expect(row.lastUsedAt, isNull);

      await db.overpassWayCacheDao.touch([
        (z: 12, x: 2145, y: 1387),
      ], now: DateTime(2026, 12, 13));
      expect(
        (await db.overpassWayCacheDao.getByTile(12, 2145, 1387))!.lastUsedAt,
        DateTime(2026, 12, 13),
      );
    },
  );
}
