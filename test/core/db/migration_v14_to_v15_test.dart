// v14 → v15 migration (2026-12-13): compact attribution tables. Purely
// additive — existing attribution rows stay readable until compacted.

import 'package:auto_explore/core/db/app_database.dart';
import 'package:auto_explore/core/db/daos/way_region_attribution_dao.dart';
import 'package:drift_dev/api/migrations_native.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../generated_migrations/schema.dart';

void main() {
  final verifier = SchemaVerifier(GeneratedHelper());

  test('database upgrades from v14 to v15 and matches the snapshot', () async {
    final connection = await verifier.startAt(14);
    final db = AppDatabase(connection);
    addTearDown(db.close);
    await verifier.migrateAndValidate(db, 15);
  });

  test('legacy attribution rows survive and compact losslessly', () async {
    final schema = await verifier.schemaAt(14);
    schema.rawDatabase.execute(
      'INSERT INTO way_region_attribution (way_id, region_id, admin_level, '
      'range_start_m, range_end_m, computed_at) VALUES '
      "(7, '62428', 4, 0, 88.125, 1797000000), "
      "(7, '1021111', 8, 0, 88.125, 1797000000), "
      "(8, '1021111', 8, 0, 10.5, 1797000000), "
      "(8, '1022222', 8, 10.5, 30.0, 1797000000)",
    );

    final db = AppDatabase(schema.newConnection());
    addTearDown(db.close);
    await verifier.migrateAndValidate(db, 15);
    final dao = WayRegionAttributionDao(db);
    String key(WayRegionAttributionData r) =>
        '${r.wayId}|${r.regionId}|${r.adminLevel}|${r.rangeStartM}|'
        '${r.rangeEndM}';
    final before = (await dao.getAllRows()).map(key).toList()..sort();

    expect(await dao.compactStoredWholeWays(), 1, reason: 'only way 7');

    expect((await dao.getAllRows()).map(key).toList()..sort(), before);
    expect(before, hasLength(4));
  });
}
