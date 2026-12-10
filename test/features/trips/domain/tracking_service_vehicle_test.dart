// TrackingService ↔ vehicles (schema v12): a trip always belongs to the
// active, non-archived vehicle; a mid-trip split inherits the vehicle.

import 'package:auto_explore/core/db/app_database.dart' hide TripPoint;
import 'package:auto_explore/features/trips/data/trips_dao.dart';
import 'package:auto_explore/features/trips/data/trips_repository.dart';
import 'package:auto_explore/features/trips/data/trips_repository_points_sink.dart';
import 'package:auto_explore/features/trips/domain/tracking_service.dart';
import 'package:auto_explore/features/trips/domain/tracking_state.dart';
import 'package:auto_explore/features/trips/domain/trip_fix_input.dart';
import 'package:auto_explore/features/trips/domain/trip_start_outcome.dart';
import 'package:auto_explore/features/vehicles/data/vehicles_dao.dart';
import 'package:drift/drift.dart' show OrderingTerm;
import 'package:flutter_test/flutter_test.dart';

import '../../../helpers/fake_background_geolocation_facade.dart';
import '../../../helpers/test_database.dart';

void main() {
  late AppDatabase db;
  late TripsRepository repo;
  late FakeBackgroundGeolocationFacade facade;
  late VehiclesDao vehiclesDao;

  TrackingService makeService() => TrackingService(
    facade: facade,
    repository: repo,
    pointsSink: TripsRepositoryPointsSink(repo),
    recordingVehicle: vehiclesDao.getActive,
  );

  setUp(() async {
    db = createInMemoryDatabase();
    await db.customSelect('SELECT 1').getSingle();
    repo = TripsRepository(TripsDao(db));
    facade = FakeBackgroundGeolocationFacade();
    vehiclesDao = VehiclesDao(db);
  });

  tearDown(() async {
    facade.dispose();
    await db.close();
  });

  test('no vehicle → start refused before any GPS work, no trip row', () async {
    final service = makeService();
    await service.init();

    final outcome = await service.startManual();

    expect(outcome, TripStartOutcome.noVehicle);
    expect(outcome.userHint, isNotNull);
    expect(facade.startCalls, 0);
    expect(service.currentState, isA<TrackingIdle>());
    expect(await db.select(db.trips).get(), isEmpty);
    await service.dispose();
  });

  test('archived active vehicle → start refused', () async {
    await seedVehicle(db, archived: true);
    final service = makeService();
    await service.init();

    expect(await service.startManual(), TripStartOutcome.vehicleArchived);
    expect(await db.select(db.trips).get(), isEmpty);
    await service.dispose();
  });

  test('start records the trip for the active vehicle', () async {
    await seedVehicle(db, name: 'Opel');
    final mercedesId = await seedVehicle(db, name: 'Mercedes', active: true);
    final service = makeService();
    await service.init();

    expect(await service.startManual(), TripStartOutcome.started);
    expect(await service.startManual(), TripStartOutcome.alreadyRecording);

    final trip = (await db.select(db.trips).get()).single;
    expect(trip.vehicleId, mercedesId);
    await service.stopActive();
    await service.dispose();
  });

  test(
    'a split trip inherits the vehicle even if the active one changed',
    () async {
      final opelId = await seedVehicle(db, name: 'Opel');
      final mercedesId = await seedVehicle(db, name: 'Mercedes');
      final service = makeService();
      await service.init();
      await service.startManual();

      // Switch the active vehicle mid-trip (the UI blocks this; the service
      // must still never re-read it on a split).
      await vehiclesDao.setActive(mercedesId);

      final base = DateTime.now();
      for (var i = 0; i < 65; i++) {
        facade.emitFix(
          FixInput(
            ts: base.add(Duration(seconds: i)),
            lat: 50.3 + i * 0.00025,
            lon: 8.8,
            accuracyMeters: 8,
            speedMps: 10,
            activityType: 'in_vehicle',
            uuid: 'pre-$i',
          ),
        );
        await Future<void>.delayed(Duration.zero);
      }
      await Future<void>.delayed(const Duration(milliseconds: 50));
      // 6-minute gap ~800 m away → SplitRequired.
      facade.emitFix(
        FixInput(
          ts: base.add(const Duration(minutes: 6, seconds: 65)),
          lat: 50.3 + 64 * 0.00025 + 0.0072,
          lon: 8.801,
          accuracyMeters: 8,
          speedMps: 10,
          activityType: 'in_vehicle',
          uuid: 'after-gap',
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 100));

      final trips = await (db.select(
        db.trips,
      )..orderBy([(t) => OrderingTerm.asc(t.id)])).get();
      expect(trips, hasLength(2));
      expect(trips.map((t) => t.vehicleId), [opelId, opelId]);
      await service.stopActive();
      await service.dispose();
    },
  );
}
