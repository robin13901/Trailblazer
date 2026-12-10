// Trailblazer trips — TripsDao.backfillElevationGain: computes + persists a
// trip's cumulative elevation gain from its trip_points altitudes.

import 'package:auto_explore/core/db/app_database.dart';
import 'package:auto_explore/features/trips/data/trips_dao.dart';
import 'package:drift/drift.dart' hide isNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late AppDatabase db;
  late TripsDao dao;

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    dao = TripsDao(db);
    await db.customSelect('SELECT 1').getSingle(); // beforeOpen PRAGMAs
  });

  tearDown(() async => db.close());

  Future<int> seedTrip() =>
      dao.openTrip(startedAt: DateTime(2026, 7, 9, 8), manuallyStarted: true, vehicleId: null);

  Future<void> seedPoints(int tripId, List<double?> altitudes) async {
    final base = DateTime(2026, 7, 9, 8);
    await dao.appendPointsBatch(tripId, [
      for (var i = 0; i < altitudes.length; i++)
        TripPointsCompanion.insert(
          tripId: tripId,
          seq: i,
          ts: base.add(Duration(seconds: i)),
          lat: 49.7 + i * 0.001,
          lon: 9.0 + i * 0.001,
          altitudeMeters: Value(altitudes[i]),
        ),
    ]);
  }

  Future<double?> readGain(int tripId) async {
    final row = await (db.select(db.trips)
          ..where((t) => t.id.equals(tripId)))
        .getSingle();
    return row.elevationGainM;
  }

  group('backfillElevationGain', () {
    test('writes the cumulative ascent (descents never subtracted)', () async {
      final trip = await seedTrip();
      await seedPoints(trip, const [100, 150, 100]); // climb 50, descend 50
      await dao.backfillElevationGain(trip);
      expect(await readGain(trip), closeTo(50, 1e-9));
    });

    test('same climb twice counts twice', () async {
      final trip = await seedTrip();
      await seedPoints(trip, const [100, 150, 100, 150, 100]); // 2 × 50
      await dao.backfillElevationGain(trip);
      expect(await readGain(trip), closeTo(100, 1e-9));
    });

    test('no altitude samples → gain stays null', () async {
      final trip = await seedTrip();
      await seedPoints(trip, const [null, null]);
      await dao.backfillElevationGain(trip);
      expect(await readGain(trip), isNull);
    });

    test('no points at all → gain stays null', () async {
      final trip = await seedTrip();
      await dao.backfillElevationGain(trip);
      expect(await readGain(trip), isNull);
    });

    test('orders by seq, not insertion order', () async {
      final trip = await seedTrip();
      final base = DateTime(2026, 7, 9, 8);
      // Insert out of seq order: the climb only reads correctly if ordered.
      await dao.appendPointsBatch(trip, [
        TripPointsCompanion.insert(
          tripId: trip,
          seq: 2,
          ts: base.add(const Duration(seconds: 2)),
          lat: 49.7,
          lon: 9.01,
          altitudeMeters: const Value(200),
        ),
        TripPointsCompanion.insert(
          tripId: trip,
          seq: 0,
          ts: base,
          lat: 49.7,
          lon: 9.01,
          altitudeMeters: const Value(100),
        ),
        TripPointsCompanion.insert(
          tripId: trip,
          seq: 1,
          ts: base.add(const Duration(seconds: 1)),
          lat: 49.7,
          lon: 9.01,
          altitudeMeters: const Value(150),
        ),
      ]);
      await dao.backfillElevationGain(trip);
      // Monotone 100 → 150 → 200 → 100 m gain.
      expect(await readGain(trip), closeTo(100, 1e-9));
    });
  });
}
