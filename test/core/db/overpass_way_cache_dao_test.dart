import 'dart:typed_data';

import 'package:auto_explore/core/db/app_database.dart';
import 'package:auto_explore/core/db/daos/overpass_way_cache_dao.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

/// Fake gzip payload of exactly [bytes] bytes. Not real gzip — the DAO only
/// stores the blob and its length, so any Uint8List works for size-budget
/// exercises.
Uint8List _fakePayload(int bytes) => Uint8List(bytes);

void main() {
  late AppDatabase db;
  late OverpassWayCacheDao dao;

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    dao = OverpassWayCacheDao(db);
  });

  tearDown(() async {
    await db.close();
  });

  group('OverpassWayCacheDao', () {
    test('put + getByTile round-trip', () async {
      final payload = Uint8List.fromList([1, 2, 3, 4, 5]);
      final now = DateTime(2026, 7, 8, 12);
      await dao.put(
        z: 12,
        x: 2200,
        y: 1345,
        payloadGzip: payload,
        wayCount: 42,
        now: now,
      );

      final row = await dao.getByTile(12, 2200, 1345);
      expect(row, isNotNull);
      expect(row!.tileZ, 12);
      expect(row.tileX, 2200);
      expect(row.tileY, 1345);
      expect(row.wayCount, 42);
      expect(row.payloadGzip, payload);
      expect(row.payloadBytes, 5);
      expect(
        row.fetchedAt.millisecondsSinceEpoch,
        now.millisecondsSinceEpoch,
      );
    });

    test('put upsert overwrites on same tile ID', () async {
      final first = Uint8List.fromList([1, 1, 1]);
      final second = Uint8List.fromList([9, 9, 9, 9, 9]);
      await dao.put(
        z: 12,
        x: 2200,
        y: 1345,
        payloadGzip: first,
        wayCount: 10,
      );
      await dao.put(
        z: 12,
        x: 2200,
        y: 1345,
        payloadGzip: second,
        wayCount: 99,
      );

      final rows = await db
          .customSelect('SELECT COUNT(*) AS c FROM overpass_way_cache')
          .getSingle();
      expect(rows.read<int>('c'), 1);

      final row = await dao.getByTile(12, 2200, 1345);
      expect(row!.payloadGzip, second);
      expect(row.wayCount, 99);
    });

    test('budget: eviction keeps the total within 24–30 MB', () async {
      const rowBytes = 2 * 1024 * 1024; // 2 MB
      final now = DateTime(2026, 12, 13);
      for (var i = 0; i < 20; i++) {
        await dao.put(
          z: 12,
          x: 1000 + i,
          y: 500,
          payloadGzip: _fakePayload(rowBytes),
          wayCount: 100,
          now: now.add(Duration(minutes: i)),
        );
      }

      final total = await dao.totalBytes();
      expect(
        total,
        lessThanOrEqualTo(OverpassWayCacheDao.kOverpassCacheHighWaterBytes),
      );
      expect(
        total,
        greaterThanOrEqualTo(OverpassWayCacheDao.kOverpassCacheLowWaterBytes),
      );
      expect(await dao.getByTile(12, 1000, 500), isNull, reason: 'oldest');
      expect(await dao.getByTile(12, 1019, 500), isNotNull, reason: 'newest');
    });

    test('eviction is least-recently-USED, not oldest-fetched', () async {
      const rowBytes = 2 * 1024 * 1024;
      final start = DateTime(2026, 12, 13);
      // 15 rows = 30 MB (exactly at the high-water mark, no eviction yet).
      for (var i = 0; i < 15; i++) {
        await dao.put(
          z: 12,
          x: 1000 + i,
          y: 500,
          payloadGzip: _fakePayload(rowBytes),
          wayCount: 1,
          now: start.add(Duration(minutes: i)),
        );
      }
      // The OLDEST-fetched tile is used again → must survive eviction.
      await dao.touch([
        (z: 12, x: 1000, y: 500),
      ], now: start.add(const Duration(hours: 1)));

      // 16th row pushes the total over 30 MB → evict down to 24 MB.
      await dao.put(
        z: 12,
        x: 2000,
        y: 500,
        payloadGzip: _fakePayload(rowBytes),
        wayCount: 1,
        now: start.add(const Duration(hours: 2)),
      );

      expect(
        await dao.getByTile(12, 1000, 500),
        isNotNull,
        reason: 'recently used tile kept although fetched first',
      );
      expect(
        await dao.getByTile(12, 1001, 500),
        isNull,
        reason: 'least recently used tile evicted',
      );
      expect(await dao.getByTile(12, 2000, 500), isNotNull);
    });

    test(
      'pre-v14 rows without last_used_at fall back to fetched_at order',
      () async {
        const rowBytes = 2 * 1024 * 1024;
        final start = DateTime(2026, 12, 13);
        for (var i = 0; i < 16; i++) {
          await dao.put(
            z: 12,
            x: 1000 + i,
            y: 500,
            payloadGzip: _fakePayload(rowBytes),
            wayCount: 1,
            now: start.add(Duration(minutes: i)),
          );
          if (i == 0) {
            // Simulate a legacy row: no last_used_at.
            await db.customStatement(
              'UPDATE overpass_way_cache SET last_used_at = NULL '
              'WHERE tile_x = 1000',
            );
          }
        }
        expect(await dao.getByTile(12, 1000, 500), isNull);
        expect(await dao.getByTile(12, 1015, 500), isNotNull);
      },
    );

    test(
      'put stamps last_used_at; touch updates only the given tiles',
      () async {
        final t0 = DateTime(2026, 12, 13);
        for (final x in [1, 2]) {
          await dao.put(
            z: 12,
            x: x,
            y: 1,
            payloadGzip: Uint8List(4),
            wayCount: 1,
            now: t0,
          );
        }
        expect((await dao.getByTile(12, 1, 1))!.lastUsedAt, t0);

        final t1 = t0.add(const Duration(days: 3));
        await dao.touch([(z: 12, x: 1, y: 1)], now: t1);

        final touched = await dao.getByTile(12, 1, 1);
        expect(touched!.lastUsedAt, t1);
        expect(touched.fetchedAt, t0, reason: 'touch never changes fetched_at');
        expect((await dao.getByTile(12, 2, 1))!.lastUsedAt, t0);
      },
    );

    test(
      'replacePayloadIfUnchanged skips a concurrently re-fetched tile',
      () async {
        final t0 = DateTime(2026, 12, 13);
        await dao.put(
          z: 12,
          x: 1,
          y: 1,
          payloadGzip: Uint8List(100),
          wayCount: 7,
          now: t0,
        );

        final updated = await dao.replacePayloadIfUnchanged(
          z: 12,
          x: 1,
          y: 1,
          expectedFetchedAt: t0,
          payloadGzip: Uint8List(10),
          wayCount: 7,
        );
        expect(updated, 1);
        final row = await dao.getByTile(12, 1, 1);
        expect(row!.payloadBytes, 10);
        expect(row.fetchedAt, t0);

        // Re-fetched meanwhile → stale compaction result must not overwrite it.
        await dao.put(
          z: 12,
          x: 1,
          y: 1,
          payloadGzip: Uint8List(50),
          wayCount: 8,
          now: t0.add(const Duration(minutes: 1)),
        );
        final skipped = await dao.replacePayloadIfUnchanged(
          z: 12,
          x: 1,
          y: 1,
          expectedFetchedAt: t0,
          payloadGzip: Uint8List(5),
          wayCount: 7,
        );
        expect(skipped, 0);
        expect((await dao.getByTile(12, 1, 1))!.payloadBytes, 50);
      },
    );

    test('listKeys returns every tile without payloads', () async {
      final t0 = DateTime(2026, 12, 13);
      await dao.put(
        z: 12,
        x: 3,
        y: 4,
        payloadGzip: Uint8List(4),
        wayCount: 1,
        now: t0,
      );
      expect(await dao.listKeys(), [(z: 12, x: 3, y: 4, fetchedAt: t0)]);
    });

    test('totalBytes returns 0 on empty table', () async {
      expect(await dao.totalBytes(), 0);
    });

    test('deleteZeroWayTiles removes only way_count==0 rows', () async {
      final payload = Uint8List.fromList([1, 2, 3]);
      // Two poisoned (0-way) tiles + one real tile.
      await dao.put(z: 12, x: 1, y: 1, payloadGzip: payload, wayCount: 0);
      await dao.put(z: 12, x: 2, y: 2, payloadGzip: payload, wayCount: 0);
      await dao.put(z: 12, x: 3, y: 3, payloadGzip: payload, wayCount: 17);

      final deleted = await dao.deleteZeroWayTiles();

      expect(deleted, 2, reason: 'both 0-way tiles purged');
      expect(await dao.getByTile(12, 1, 1), isNull);
      expect(await dao.getByTile(12, 2, 2), isNull);
      expect(
        await dao.getByTile(12, 3, 3),
        isNotNull,
        reason: 'the real (17-way) tile survives',
      );
    });
  });
}
