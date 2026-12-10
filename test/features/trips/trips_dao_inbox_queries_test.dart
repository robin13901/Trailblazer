// Trailblazer Phase 6, Plan 06-02 Task 2 tests:
// TripsInboxDao inbox / history / in-flight streams + Keep flip + single-row
// lookup, against an in-memory Drift database.

import 'package:auto_explore/core/db/app_database.dart';
import 'package:auto_explore/features/trips/data/trips_dao.dart';
import 'package:auto_explore/features/trips/data/trips_dao_inbox_queries.dart';
import 'package:auto_explore/features/trips/domain/trip_status.dart';
import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/test_database.dart';

void main() {
  late AppDatabase db;
  late TripsInboxDao inboxDao;
  late TripsDao tripsDao;
  late int vehicleId;

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    inboxDao = TripsInboxDao(db);
    tripsDao = TripsDao(db);
    // Trigger beforeOpen PRAGMAs (foreign_keys=ON).
    await db.customSelect('SELECT 1').getSingle();
    vehicleId = await seedVehicle(db);
  });

  tearDown(() async {
    await db.close();
  });

  /// Insert a trip with the given status + endedAt; returns its id.
  Future<int> seedTrip({
    required TripStatus status,
    DateTime? startedAt,
    DateTime? endedAt,
    double? distanceMeters,
    int? durationSeconds,
    double? elevationGainM,
    int? forVehicleId,
  }) {
    return db
        .into(db.trips)
        .insert(
          TripsCompanion.insert(
            startedAt: startedAt ?? DateTime(2026, 7, 9, 8),
            endedAt: Value(endedAt ?? DateTime(2026, 7, 9, 9)),
            distanceMeters: Value(distanceMeters),
            durationSeconds: Value(durationSeconds),
            elevationGainM: Value(elevationGainM),
            status: Value(status),
            manuallyStarted: const Value(false),
            vehicleId: Value(forVehicleId ?? vehicleId),
          ),
        );
  }

  /// Insert [count] trip_points for [tripId] starting at seq 1.
  Future<void> seedPoints(
    int tripId, {
    int count = 3,
    double baseLat = 49.79,
    double baseLon = 9.18,
  }) async {
    final now = DateTime(2026, 7, 9, 8);
    await tripsDao.appendPointsBatch(
      tripId,
      List.generate(
        count,
        (i) => TripPointsCompanion.insert(
          tripId: tripId,
          seq: i + 1,
          ts: now.add(Duration(seconds: i)),
          lat: baseLat + i * 0.001,
          lon: baseLon + i * 0.001,
        ),
      ),
    );
  }

  Future<void> seedIntervals(int tripId, int count) async {
    for (var i = 0; i < count; i++) {
      await db
          .into(db.drivenWayIntervals)
          .insert(
            DrivenWayIntervalsCompanion.insert(
              wayId: 1000 + i,
              tripId: Value(tripId),
              startMeters: 0,
              endMeters: 100,
              matchedAt: Value(DateTime(2026, 7, 9, 10)),
            ),
          );
    }
  }

  group('watchInboxTrips', () {
    test('yields only matched trips, newest ended_at first', () async {
      await seedTrip(
        status: TripStatus.matched,
        endedAt: DateTime(2026, 7, 9, 9),
      );
      await seedTrip(
        status: TripStatus.matched,
        endedAt: DateTime(2026, 7, 9, 11),
      );
      await seedTrip(status: TripStatus.confirmed);
      await seedTrip(status: TripStatus.pending);
      await seedTrip(status: TripStatus.rejected);

      final items = await inboxDao.watchInboxTrips(vehicleId).first;
      expect(items, hasLength(2));
      expect(
        items.every((i) => i.status == TripStatus.matched),
        isTrue,
      );
      // Newest ended_at first.
      expect(items.first.endedAt, DateTime(2026, 7, 9, 11));
      expect(items.last.endedAt, DateTime(2026, 7, 9, 9));
    });
  });

  group('watchHistoryTrips', () {
    test('yields matched + confirmed + pending + pendingRoadData', () async {
      await seedTrip(status: TripStatus.matched);
      await seedTrip(status: TripStatus.matched);
      await seedTrip(status: TripStatus.confirmed);
      await seedTrip(status: TripStatus.pending);
      await seedTrip(status: TripStatus.rejected);

      final items = await inboxDao.watchHistoryTrips(vehicleId).first;
      expect(items, hasLength(4));
      expect(
        items.any((i) => i.status == TripStatus.rejected),
        isFalse,
      );
    });
  });

  group('watchInFlightCount', () {
    test('counts pending + pendingRoadData and reacts to new rows', () async {
      await seedTrip(status: TripStatus.pending);
      await seedTrip(status: TripStatus.matched);

      expect(await inboxDao.watchInFlightCount(vehicleId).first, 1);

      await seedTrip(status: TripStatus.pendingRoadData);
      expect(await inboxDao.watchInFlightCount(vehicleId).first, 2);
    });
  });

  group('transitionToConfirmed', () {
    test('flips matched → confirmed: leaves inbox, enters history', () async {
      final id = await seedTrip(status: TripStatus.matched);

      expect(await inboxDao.watchInboxTrips(vehicleId).first, hasLength(1));

      await inboxDao.transitionToConfirmed(id);

      final inbox = await inboxDao.watchInboxTrips(vehicleId).first;
      expect(inbox.any((i) => i.id == id), isFalse);

      final history = await inboxDao.watchHistoryTrips(vehicleId).first;
      final row = history.firstWhere((i) => i.id == id);
      expect(row.status, TripStatus.confirmed);
    });
  });

  group('getTripWithIntervalCount', () {
    test(
      'returns intervalCount == 3 for a matched trip with 3 intervals',
      () async {
        final id = await seedTrip(status: TripStatus.matched);
        await seedIntervals(id, 3);

        final item = await inboxDao.getTripWithIntervalCount(id);
        expect(item, isNotNull);
        expect(item!.intervalCount, 3);
        expect(item.isFailMatched, isFalse);
      },
    );

    test('fail-matched trip (0 intervals) → isFailMatched true', () async {
      final id = await seedTrip(status: TripStatus.matched);

      final item = await inboxDao.getTripWithIntervalCount(id);
      expect(item!.intervalCount, 0);
      expect(item.isFailMatched, isTrue);
    });

    test('missing trip → null', () async {
      expect(await inboxDao.getTripWithIntervalCount(999999), isNull);
    });
  });

  group('derived start/end coordinates', () {
    test('populate from first/last trip_points row by seq', () async {
      final id = await seedTrip(status: TripStatus.matched);
      await seedPoints(id);

      final item = await inboxDao.getTripWithIntervalCount(id);
      expect(item!.startLat, closeTo(49.79, 1e-9));
      expect(item.startLon, closeTo(9.18, 1e-9));
      // Last of 3 points: base + 2 * 0.001.
      expect(item.endLat, closeTo(49.792, 1e-9));
      expect(item.endLon, closeTo(9.182, 1e-9));
    });

    test('zero-point trip → null coordinates', () async {
      final id = await seedTrip(status: TripStatus.matched);

      final item = await inboxDao.getTripWithIntervalCount(id);
      expect(item!.startLat, isNull);
      expect(item.endLat, isNull);
    });
  });

  group('ordering', () {
    test('history rows returned newest-first by ended_at', () async {
      await seedTrip(
        status: TripStatus.confirmed,
        endedAt: DateTime(2026, 7, 9, 8),
      );
      await seedTrip(
        status: TripStatus.confirmed,
        endedAt: DateTime(2026, 7, 9, 12),
      );
      await seedTrip(
        status: TripStatus.confirmed,
        endedAt: DateTime(2026, 7, 9, 10),
      );

      final items = await inboxDao.watchHistoryTrips(vehicleId).first;
      final endedAts = items.map((i) => i.endedAt).toList();
      expect(endedAts, [
        DateTime(2026, 7, 9, 12),
        DateTime(2026, 7, 9, 10),
        DateTime(2026, 7, 9, 8),
      ]);
    });
  });

  group('sequenceNumber (#N chronological ordinal)', () {
    test('ranks by started_at ascending over ALL trips', () async {
      // Insert out of chronological order; ordinal must follow started_at.
      final second = await seedTrip(
        status: TripStatus.confirmed,
        startedAt: DateTime(2026, 7, 9, 10),
        endedAt: DateTime(2026, 7, 9, 11),
      );
      final first = await seedTrip(
        status: TripStatus.confirmed,
        startedAt: DateTime(2026, 7, 9, 8),
        endedAt: DateTime(2026, 7, 9, 9),
      );
      final third = await seedTrip(
        status: TripStatus.confirmed,
        startedAt: DateTime(2026, 7, 9, 12),
        endedAt: DateTime(2026, 7, 9, 13),
      );

      final items = await inboxDao.watchHistoryTrips(vehicleId).first;
      final ordinalById = {for (final i in items) i.id: i.sequenceNumber};
      expect(ordinalById[first], 1);
      expect(ordinalById[second], 2);
      expect(ordinalById[third], 3);
    });

    test('ordinal counts trips OUTSIDE the status filter too', () async {
      // An in-flight (pending) trip is oldest; a confirmed trip follows. The
      // confirmed trip's ordinal must be 2 — the ranking spans all trips, not
      // just the filtered set.
      await seedTrip(
        status: TripStatus.pending,
        startedAt: DateTime(2026, 7, 9, 8),
      );
      final confirmed = await seedTrip(
        status: TripStatus.confirmed,
        startedAt: DateTime(2026, 7, 9, 10),
      );

      final items = await inboxDao.watchHistoryTrips(vehicleId).first;
      final row = items.firstWhere((i) => i.id == confirmed);
      expect(row.sequenceNumber, 2);
    });

    test('single-row lookup carries the ordinal', () async {
      await seedTrip(
        status: TripStatus.confirmed,
        startedAt: DateTime(2026, 7, 9, 8),
      );
      final target = await seedTrip(
        status: TripStatus.matched,
        startedAt: DateTime(2026, 7, 9, 10),
      );

      final item = await inboxDao.getTripWithIntervalCount(target);
      expect(item!.sequenceNumber, 2);
    });
  });

  group('elevationGainM', () {
    test('surfaces the stored elevation gain in list + single-row', () async {
      final id = await seedTrip(
        status: TripStatus.confirmed,
        elevationGainM: 324.5,
      );

      final listItem =
          (await inboxDao.watchHistoryTrips(vehicleId).first).single;
      expect(listItem.elevationGainM, closeTo(324.5, 1e-9));

      final single = await inboxDao.getTripWithIntervalCount(id);
      expect(single!.elevationGainM, closeTo(324.5, 1e-9));
    });

    test('null elevation gain stays null', () async {
      final id = await seedTrip(status: TripStatus.confirmed);
      final single = await inboxDao.getTripWithIntervalCount(id);
      expect(single!.elevationGainM, isNull);
    });
  });

  group('per vehicle (schema v12)', () {
    test('lists and in-flight count only include the given vehicle', () async {
      final otherVehicleId = await seedVehicle(db, name: 'Zweitwagen');
      await seedTrip(status: TripStatus.matched);
      await seedTrip(status: TripStatus.pending);
      await seedTrip(status: TripStatus.matched, forVehicleId: otherVehicleId);
      await seedTrip(status: TripStatus.pending, forVehicleId: otherVehicleId);
      await seedTrip(status: TripStatus.pending, forVehicleId: otherVehicleId);

      expect(await inboxDao.watchInboxTrips(vehicleId).first, hasLength(1));
      expect(await inboxDao.watchHistoryTrips(vehicleId).first, hasLength(2));
      expect(await inboxDao.watchInFlightCount(vehicleId).first, 1);
      expect(await inboxDao.watchInFlightCount(otherVehicleId).first, 2);
    });

    test('trip number #N counts per vehicle', () async {
      final otherVehicleId = await seedVehicle(db, name: 'Zweitwagen');
      await seedTrip(
        status: TripStatus.confirmed,
        startedAt: DateTime(2026, 7),
        endedAt: DateTime(2026, 7, 1, 1),
      );
      final otherFirst = await seedTrip(
        status: TripStatus.confirmed,
        startedAt: DateTime(2026, 7, 2),
        endedAt: DateTime(2026, 7, 2, 1),
        forVehicleId: otherVehicleId,
      );
      final ownSecond = await seedTrip(
        status: TripStatus.confirmed,
        startedAt: DateTime(2026, 7, 3),
        endedAt: DateTime(2026, 7, 3, 1),
      );

      final own = await inboxDao.watchHistoryTrips(vehicleId).first;
      expect(own.firstWhere((t) => t.id == ownSecond).sequenceNumber, 2);
      final other = await inboxDao.watchHistoryTrips(otherVehicleId).first;
      expect(other.single.id, otherFirst);
      expect(other.single.sequenceNumber, 1);
      final single = await inboxDao.getTripWithIntervalCount(ownSecond);
      expect(single!.sequenceNumber, 2);
    });
  });
}
