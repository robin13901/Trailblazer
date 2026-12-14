// AttributionCompactionService: runs the DAO compaction to completion.

import 'package:auto_explore/core/db/app_database.dart';
import 'package:auto_explore/core/db/daos/way_region_attribution_dao.dart';
import 'package:auto_explore/features/regions/data/attribution_compaction_service.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late AppDatabase db;
  setUp(() => db = AppDatabase(NativeDatabase.memory()));
  tearDown(() => db.close());

  test('moves every legacy whole way, then is a no-op', () async {
    await db.batch(
      (b) => b.insertAll(db.wayRegionAttribution, [
        for (var wayId = 1; wayId <= 25; wayId++)
          for (final (region, level) in [('62428', 4), ('1021111', 8)])
            WayRegionAttributionCompanion.insert(
              wayId: wayId,
              regionId: region,
              adminLevel: level,
              rangeStartM: 0,
              rangeEndM: wayId * 3.25,
            ),
      ]),
    );
    final dao = WayRegionAttributionDao(db);
    final service = AttributionCompactionService(
      attributionDao: dao,
      waysPerChunk: 4,
    );

    expect(await service.run(), 25);
    expect(await service.run(), 0);
    expect(await dao.getAllRows(), hasLength(50));
  });
}
