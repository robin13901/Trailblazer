// CoverageCacheDao — per-vehicle coverage rows (schema v12).

import 'package:auto_explore/core/db/app_database.dart';
import 'package:auto_explore/features/coverage/data/coverage_cache_dao.dart';
import 'package:auto_explore/features/vehicles/data/vehicles_dao.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/test_database.dart';

void main() {
  late AppDatabase db;
  late CoverageCacheDao dao;
  late int opelId;
  late int mercedesId;
  final now = DateTime(2026, 7, 9, 12);

  setUp(() async {
    db = createInMemoryDatabase();
    dao = CoverageCacheDao(db);
    opelId = await seedVehicle(db, name: 'Opel');
    mercedesId = await seedVehicle(db, name: 'Mercedes');
  });

  tearDown(() async {
    await db.close();
  });

  group('CoverageCacheDao', () {
    test('upsert + getByRegionId round-trips all fields', () async {
      await dao.upsert(
        vehicleId: opelId,
        regionId: '62422',
        drivenLengthM: 123.4,
        totalLengthM: 5678.9,
        updatedAt: now,
        extractVersion: 'admin-v1',
        realTotalLengthM: 9000,
      );

      final row = await dao.getByRegionId(
        vehicleId: opelId,
        regionId: '62422',
      );
      expect(row, isNotNull);
      expect(row!.vehicleId, opelId);
      expect(row.regionId, '62422');
      expect(row.drivenLengthM, 123.4);
      expect(row.totalLengthM, 5678.9);
      expect(row.realTotalLengthM, 9000);
      expect(row.extractVersion, 'admin-v1');
      expect(
        row.updatedAt.millisecondsSinceEpoch,
        now.millisecondsSinceEpoch,
      );
    });

    test(
      'upsert replaces the existing row for the same vehicle+region',
      () async {
        await dao.upsert(
          vehicleId: opelId,
          regionId: 'DE-BY',
          drivenLengthM: 100,
          totalLengthM: 1000,
          updatedAt: now,
        );
        await dao.upsert(
          vehicleId: opelId,
          regionId: 'DE-BY',
          drivenLengthM: 250,
          totalLengthM: 1200,
          updatedAt: now,
        );

        final rows = await db.select(db.coverageCache).get();
        expect(rows, hasLength(1));
        expect(rows.single.drivenLengthM, 250);
        expect(rows.single.totalLengthM, 1200);
      },
    );

    test('the same region is stored independently per vehicle', () async {
      await dao.upsert(
        vehicleId: opelId,
        regionId: 'R1',
        drivenLengthM: 500,
        totalLengthM: 1000,
        updatedAt: now,
      );
      await dao.upsert(
        vehicleId: mercedesId,
        regionId: 'R1',
        drivenLengthM: 20,
        totalLengthM: 1000,
        updatedAt: now,
      );

      final opelRow = await dao.getByRegionId(
        vehicleId: opelId,
        regionId: 'R1',
      );
      final mercedesRow = await dao.getByRegionId(
        vehicleId: mercedesId,
        regionId: 'R1',
      );
      expect(opelRow!.drivenLengthM, 500);
      expect(mercedesRow!.drivenLengthM, 20);
    });

    test(
      'getByRegionId returns null on miss and for another vehicle',
      () async {
        await dao.upsert(
          vehicleId: opelId,
          regionId: 'R1',
          drivenLengthM: 1,
          totalLengthM: 1,
          updatedAt: now,
        );
        expect(
          await dao.getByRegionId(vehicleId: opelId, regionId: 'missing'),
          isNull,
        );
        expect(
          await dao.getByRegionId(vehicleId: mercedesId, regionId: 'R1'),
          isNull,
        );
      },
    );

    test(
      'getAllWithCoverage is vehicle-scoped and skips driven == 0',
      () async {
        await dao.upsert(
          vehicleId: opelId,
          regionId: 'driven',
          drivenLengthM: 10,
          totalLengthM: 100,
          updatedAt: now,
        );
        await dao.upsert(
          vehicleId: opelId,
          regionId: 'zero',
          drivenLengthM: 0,
          totalLengthM: 100,
          updatedAt: now,
        );
        await dao.upsert(
          vehicleId: mercedesId,
          regionId: 'other',
          drivenLengthM: 10,
          totalLengthM: 100,
          updatedAt: now,
        );

        final opelRows = await dao.getAllWithCoverage(opelId);
        expect(opelRows.map((r) => r.regionId), ['driven']);
        final mercedesRows = await dao.getAllWithCoverage(mercedesId);
        expect(mercedesRows.map((r) => r.regionId), ['other']);
      },
    );

    test('watchAllWithCoverage re-emits on writes', () async {
      final emissions = <List<String>>[];
      final subscription = dao
          .watchAllWithCoverage(opelId)
          .listen((rows) => emissions.add([for (final r in rows) r.regionId]));
      await pumpEventQueue();
      await dao.upsert(
        vehicleId: opelId,
        regionId: 'R1',
        drivenLengthM: 5,
        totalLengthM: 50,
        updatedAt: now,
      );
      await pumpEventQueue();
      await subscription.cancel();

      expect(emissions.first, isEmpty);
      expect(emissions.last, ['R1']);
    });

    test('deleteAll clears every vehicle and reports the count', () async {
      for (final vehicleId in [opelId, mercedesId]) {
        await dao.upsert(
          vehicleId: vehicleId,
          regionId: 'R1',
          drivenLengthM: 1,
          totalLengthM: 1,
          updatedAt: now,
        );
      }
      expect(await dao.deleteAll(), 2);
      expect(await db.select(db.coverageCache).get(), isEmpty);
    });

    test('deleting a vehicle cascades its coverage rows only', () async {
      for (final vehicleId in [opelId, mercedesId]) {
        await dao.upsert(
          vehicleId: vehicleId,
          regionId: 'R1',
          drivenLengthM: 1,
          totalLengthM: 1,
          updatedAt: now,
        );
      }
      await VehiclesDao(db).deleteVehicleWithData(
        mercedesId,
        newActiveVehicleId: opelId,
      );

      final rows = await db.select(db.coverageCache).get();
      expect(rows.map((r) => r.vehicleId), [opelId]);
    });
  });
}
