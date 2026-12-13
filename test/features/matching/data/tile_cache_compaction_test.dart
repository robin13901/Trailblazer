// Tests for the one-shot local tile-cache compaction.

import 'dart:convert';
import 'dart:io' show gzip;
import 'dart:typed_data';

import 'package:auto_explore/core/db/app_database.dart';
import 'package:auto_explore/core/db/daos/overpass_way_cache_dao.dart';
import 'package:auto_explore/features/matching/data/overpass_payload_compactor.dart';
import 'package:auto_explore/features/matching/data/tile_cache_compaction.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

Uint8List _gzipJson(Object json) =>
    Uint8List.fromList(gzip.encode(utf8.encode(jsonEncode(json))));

Map<String, Object?> _tileBody(int wayId) => {
  'version': 0.6,
  'elements': [
    {
      'type': 'way',
      'id': wayId,
      'geometry': [
        {'lat': 50.0, 'lon': 8.0},
        {'lat': 50.001, 'lon': 8.0},
      ],
      'tags': {'highway': 'residential', 'surface': 'asphalt' * 50},
    },
    for (var i = 0; i < 50; i++)
      {
        'type': 'way',
        'id': 1000 + i,
        'geometry': [
          {'lat': 50.0, 'lon': 8.0 + i * 1e-4},
          {'lat': 50.001, 'lon': 8.0 + i * 1e-4},
        ],
        'tags': {'highway': 'footway'},
      },
  ],
};

void main() {
  late AppDatabase database;
  late OverpassWayCacheDao cacheDao;

  setUp(() {
    database = AppDatabase(NativeDatabase.memory());
    cacheDao = OverpassWayCacheDao(database);
  });
  tearDown(() => database.close());

  TileCacheCompactionService service() => TileCacheCompactionService(
    cacheDao: cacheDao,
    compactor: (payload) async => compactGzippedOverpassBody(payload),
  );

  test(
    'compacts every tile in place, keeping timestamps and way counts',
    () async {
      final fetchedAt = DateTime(2026, 7, 2);
      for (final x in [1, 2]) {
        await cacheDao.put(
          z: 12,
          x: x,
          y: 1,
          payloadGzip: _gzipJson(_tileBody(x)),
          wayCount: 1,
          now: fetchedAt,
        );
      }
      final before = await cacheDao.totalBytes();

      final result = await service().run();

      expect(result.tilesCompacted, 2);
      expect(result.bytesBefore, before);
      expect(result.bytesAfter, lessThan(before));
      final row = await cacheDao.getByTile(12, 1, 1);
      expect(row!.fetchedAt, fetchedAt);
      expect(row.lastUsedAt, fetchedAt);
      expect(row.wayCount, 1);
      final elements =
          (jsonDecode(utf8.decode(gzip.decode(row.payloadGzip)))
                  as Map<String, dynamic>)['elements']
              as List;
      expect(elements, hasLength(1), reason: 'footways dropped');
    },
  );

  test('second run is a no-op (already compact)', () async {
    await cacheDao.put(
      z: 12,
      x: 1,
      y: 1,
      payloadGzip: _gzipJson(_tileBody(1)),
      wayCount: 1,
    );
    await service().run();

    final second = await service().run();

    expect(second.tilesCompacted, 0);
    expect(second.bytesAfter, second.bytesBefore);
  });

  test('a tile that fails to compact is left untouched', () async {
    await cacheDao.put(
      z: 12,
      x: 1,
      y: 1,
      payloadGzip: Uint8List.fromList([1, 2, 3]),
      wayCount: 0,
    );

    final result = await TileCacheCompactionService(
      cacheDao: cacheDao,
      compactor: (_) async => throw const FormatException('not gzip'),
    ).run();

    expect(result.tilesCompacted, 0);
    expect((await cacheDao.getByTile(12, 1, 1))!.payloadBytes, 3);
  });
}
