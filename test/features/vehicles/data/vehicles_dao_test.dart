// VehiclesDao — active-vehicle invariant, cascade delete, legacy trip
// assignment, refuel/odometer CRUD (schema v12).

import 'package:auto_explore/core/db/app_database.dart';
import 'package:auto_explore/features/vehicles/data/vehicles_dao.dart';
import 'package:auto_explore/features/vehicles/domain/fuel_type.dart';
import 'package:auto_explore/features/vehicles/domain/propulsion_type.dart';
import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:flutter_test/flutter_test.dart';

import '../../../helpers/test_database.dart';

VehiclesCompanion _vehicle(String name) => VehiclesCompanion.insert(
  name: name,
  propulsionType: PropulsionType.petrol,
  acquisitionDate: const Value(20210204),
);

void main() {
  late AppDatabase db;
  late VehiclesDao dao;

  setUp(() async {
    db = createInMemoryDatabase();
    dao = VehiclesDao(db);
    await db.customSelect('SELECT 1').getSingle(); // foreign_keys = ON
  });

  tearDown(() async => db.close());

  Future<int> insertTrip(int? vehicleId) => db
      .into(db.trips)
      .insert(
        TripsCompanion.insert(
          startedAt: DateTime(2026, 12),
          vehicleId: Value(vehicleId),
        ),
      );

  group('active vehicle', () {
    test('the first vehicle becomes active, later ones do not', () async {
      final firstId = await dao.insertVehicle(_vehicle('Opel'));
      final secondId = await dao.insertVehicle(_vehicle('Mercedes'));

      expect((await dao.getActive())!.id, firstId);
      expect((await dao.getById(secondId))!.isActive, isFalse);
    });

    test('setActive switches the single active vehicle', () async {
      await dao.insertVehicle(_vehicle('Opel'));
      final secondId = await dao.insertVehicle(_vehicle('Mercedes'));

      await dao.setActive(secondId);

      final active = await (db.select(
        db.vehicles,
      )..where((v) => v.isActive.equals(true))).get();
      expect(active.map((v) => v.id), [secondId]);
    });

    test('the database rejects a second active vehicle', () async {
      await dao.insertVehicle(_vehicle('Opel'));
      expect(
        () => db
            .into(db.vehicles)
            .insert(
              _vehicle('Mercedes').copyWith(isActive: const Value(true)),
            ),
        throwsA(isA<Exception>()),
      );
    });

    test('updateVehicle never changes is_active', () async {
      final opelId = await dao.insertVehicle(_vehicle('Opel'));
      await dao.updateVehicle(
        opelId,
        const VehiclesCompanion(
          name: Value('Opel Astra'),
          isActive: Value(false),
        ),
      );
      final opel = await dao.getById(opelId);
      expect(opel!.name, 'Opel Astra');
      expect(opel.isActive, isTrue);
    });

    test('vehicle names are unique', () async {
      await dao.insertVehicle(_vehicle('Opel'));
      expect(
        () => dao.insertVehicle(_vehicle('Opel')),
        throwsA(isA<Exception>()),
      );
    });
  });

  group('deleteVehicleWithData', () {
    test('removes trips, points, intervals, refuels and odometer readings of '
        'that vehicle only', () async {
      final opelId = await dao.insertVehicle(_vehicle('Opel'));
      final mercedesId = await dao.insertVehicle(_vehicle('Mercedes'));
      for (final vehicleId in [opelId, mercedesId]) {
        final tripId = await insertTrip(vehicleId);
        await db
            .into(db.tripPoints)
            .insert(
              TripPointsCompanion.insert(
                tripId: tripId,
                seq: 0,
                ts: DateTime(2026, 12),
                lat: 49.8,
                lon: 9.2,
              ),
            );
        await db
            .into(db.drivenWayIntervals)
            .insert(
              DrivenWayIntervalsCompanion.insert(
                wayId: 1,
                tripId: Value(tripId),
                startMeters: 0,
                endMeters: 10,
              ),
            );
        await dao.insertRefuel(
          RefuelsCompanion.insert(
            date: 20261201,
            vehicleId: vehicleId,
            cost: 50,
            amount: 30,
            fuelType: FuelType.superE10,
          ),
        );
        await dao.insertOdometerReading(
          OdometerReadingsCompanion.insert(
            date: 20261201,
            vehicleId: vehicleId,
            value: 1000,
          ),
        );
      }

      final counts = await dao.countData(opelId);
      expect(counts, (trips: 1, refuels: 1, odometerReadings: 1));

      await dao.deleteVehicleWithData(opelId, newActiveVehicleId: mercedesId);

      expect((await dao.getAll()).map((v) => v.id), [mercedesId]);
      expect((await dao.getActive())!.id, mercedesId);
      expect(await db.select(db.trips).get(), hasLength(1));
      expect(await db.select(db.tripPoints).get(), hasLength(1));
      final intervals = await db.select(db.drivenWayIntervals).get();
      expect(intervals, hasLength(1));
      expect(intervals.single.tripId, isNotNull, reason: 'no orphans');
      expect(await db.select(db.refuels).get(), hasLength(1));
      expect(await db.select(db.odometerReadings).get(), hasLength(1));
    });

    test('deleting the last vehicle leaves an empty app', () async {
      final opelId = await dao.insertVehicle(_vehicle('Opel'));
      final tripId = await insertTrip(opelId);
      await db
          .into(db.drivenWayIntervals)
          .insert(
            DrivenWayIntervalsCompanion.insert(
              wayId: 1,
              tripId: Value(tripId),
              startMeters: 0,
              endMeters: 10,
            ),
          );

      await dao.deleteVehicleWithData(opelId);

      expect(await dao.getAll(), isEmpty);
      expect(await dao.getActive(), isNull);
      expect(await db.select(db.trips).get(), isEmpty);
      expect(await db.select(db.drivenWayIntervals).get(), isEmpty);
    });

    test('deleting an inactive vehicle keeps the active one', () async {
      final opelId = await dao.insertVehicle(_vehicle('Opel'));
      final mercedesId = await dao.insertVehicle(_vehicle('Mercedes'));

      await dao.deleteVehicleWithData(mercedesId);

      expect((await dao.getActive())!.id, opelId);
    });
  });

  group('legacy trips without a vehicle', () {
    test('count + assign every unassigned trip to one vehicle', () async {
      final opelId = await dao.insertVehicle(_vehicle('Opel'));
      final mercedesId = await dao.insertVehicle(_vehicle('Mercedes'));
      await insertTrip(null);
      await insertTrip(null);
      await insertTrip(mercedesId);

      expect(await dao.countUnassignedTrips(), 2);
      expect(await dao.watchUnassignedTripCount().first, 2);

      expect(await dao.assignUnassignedTrips(opelId), 2);

      expect(await dao.countUnassignedTrips(), 0);
      final trips = await db.select(db.trips).get();
      expect(trips.where((t) => t.vehicleId == opelId), hasLength(2));
      expect(trips.where((t) => t.vehicleId == mercedesId), hasLength(1));
    });
  });

  group('refuels and odometer readings', () {
    test(
      'listed per vehicle, newest first; last fuel type preselect',
      () async {
        final opelId = await dao.insertVehicle(_vehicle('Opel'));
        final mercedesId = await dao.insertVehicle(_vehicle('Mercedes'));
        await dao.insertRefuel(
          RefuelsCompanion.insert(
            date: 20261101,
            vehicleId: opelId,
            cost: 40,
            amount: 25,
            fuelType: FuelType.superE5,
          ),
        );
        final newestId = await dao.insertRefuel(
          RefuelsCompanion.insert(
            date: 20261201,
            vehicleId: opelId,
            cost: 50,
            amount: 30,
            fuelType: FuelType.superE10,
          ),
        );
        await dao.insertRefuel(
          RefuelsCompanion.insert(
            date: 20261215,
            vehicleId: mercedesId,
            cost: 20,
            amount: 40,
            fuelType: FuelType.electric,
          ),
        );

        final opelRefuels = await dao.watchRefuels(opelId).first;
        expect(opelRefuels.map((r) => r.id).first, newestId);
        expect(opelRefuels, hasLength(2));
        expect(await dao.lastFuelType(opelId), FuelType.superE10);
        expect(await dao.lastFuelType(mercedesId), FuelType.electric);
      },
    );

    test('identical refuels are both kept (never deduplicated)', () async {
      final opelId = await dao.insertVehicle(_vehicle('Opel'));
      for (var i = 0; i < 2; i++) {
        await dao.insertRefuel(
          RefuelsCompanion.insert(
            date: 20260905,
            vehicleId: opelId,
            cost: 38.97,
            amount: 17.1,
            fuelType: FuelType.superE10,
          ),
        );
      }
      expect(await dao.watchRefuels(opelId).first, hasLength(2));
    });

    test('update + delete of entries', () async {
      final opelId = await dao.insertVehicle(_vehicle('Opel'));
      final refuelId = await dao.insertRefuel(
        RefuelsCompanion.insert(
          date: 20261201,
          vehicleId: opelId,
          cost: 50,
          amount: 30,
          fuelType: FuelType.superE10,
        ),
      );
      final readingId = await dao.insertOdometerReading(
        OdometerReadingsCompanion.insert(
          date: 20261201,
          vehicleId: opelId,
          value: 1000,
        ),
      );

      await dao.updateRefuel(refuelId, const RefuelsCompanion(cost: Value(55)));
      await dao.updateOdometerReading(
        readingId,
        const OdometerReadingsCompanion(value: Value(1200)),
      );
      expect((await dao.watchRefuels(opelId).first).single.cost, 55);
      expect(
        (await dao.watchOdometerReadings(opelId).first).single.value,
        1200,
      );

      await dao.deleteRefuel(refuelId);
      await dao.deleteOdometerReading(readingId);
      expect(await dao.watchRefuels(opelId).first, isEmpty);
      expect(await dao.watchOdometerReadings(opelId).first, isEmpty);
    });
  });
}
