// v12 → v13 migration (2026-12-10): vehicles.acquisition_date and
// vehicles.initial_mileage become optional. The vehicles table is rebuilt;
// every vehicle (and everything referencing it) must survive unchanged.

import 'package:auto_explore/core/db/app_database.dart';
import 'package:auto_explore/features/vehicles/domain/propulsion_type.dart';
import 'package:drift/drift.dart' hide isNull;
import 'package:drift_dev/api/migrations_native.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../generated_migrations/schema.dart';

void main() {
  final verifier = SchemaVerifier(GeneratedHelper());

  test('database upgrades from v12 to v13 and matches the snapshot', () async {
    final connection = await verifier.startAt(12);
    final db = AppDatabase(connection);
    addTearDown(db.close);
    await verifier.migrateAndValidate(db, 13);
  });

  test('keeps vehicles, the active flag and dependent data; the two columns '
      'accept null afterwards', () async {
    final schema = await verifier.schemaAt(12);
    schema.rawDatabase
      ..execute(
        'INSERT INTO vehicles (id, name, propulsion_type, acquisition_date, '
        'initial_mileage, is_archived, is_active, odostat_source_id) VALUES '
        "(1, 'Opel Astra', 'petrol', 20210204, 123100, 0, 1, 1), "
        "(2, 'Mercedes CLA 250+', 'electric', 20260826, 0, 0, 0, 2)",
      )
      ..execute(
        'INSERT INTO trips (id, started_at, status, vehicle_id) '
        "VALUES (1, 1000, 'matched', 1)",
      )
      ..execute(
        'INSERT INTO refuels (date, vehicle_id, cost, amount, fuel_type) '
        "VALUES (20260905, 1, 38.97, 17.1, 'superE10')",
      );

    final db = AppDatabase(schema.newConnection());
    addTearDown(db.close);
    await verifier.migrateAndValidate(db, 13);

    final vehicles = await (db.select(
      db.vehicles,
    )..orderBy([(v) => OrderingTerm.asc(v.id)])).get();
    expect(vehicles.map((v) => v.name), ['Opel Astra', 'Mercedes CLA 250+']);
    expect(vehicles.first.acquisitionDate, 20210204);
    expect(vehicles.first.initialMileage, 123100);
    expect(vehicles.first.isActive, isTrue);
    expect(vehicles.first.odostatSourceId, 1);
    expect((await db.select(db.trips).get()).single.vehicleId, 1);
    expect(await db.select(db.refuels).get(), hasLength(1));

    // Optional now.
    final papaId = await db
        .into(db.vehicles)
        .insert(
          VehiclesCompanion.insert(
            name: 'Papas Auto',
            propulsionType: PropulsionType.diesel,
          ),
        );
    final papa = await (db.select(
      db.vehicles,
    )..where((v) => v.id.equals(papaId))).getSingle();
    expect(papa.acquisitionDate, isNull);
    expect(papa.initialMileage, isNull);

    // The single-active-vehicle index survived the table rebuild.
    expect(
      () => db
          .into(db.vehicles)
          .insert(
            VehiclesCompanion.insert(
              name: 'Zweites aktives',
              propulsionType: PropulsionType.petrol,
              isActive: const Value(true),
            ),
          ),
      throwsA(isA<Exception>()),
    );
  });
}
