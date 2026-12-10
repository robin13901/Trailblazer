import 'package:auto_explore/core/db/app_database.dart';
import 'package:auto_explore/features/vehicles/domain/propulsion_type.dart';
import 'package:drift/drift.dart';
import 'package:drift/native.dart';

AppDatabase createInMemoryDatabase() {
  return AppDatabase(NativeDatabase.memory());
}

/// Inserts a vehicle (schema v12) and returns its id. The first vehicle in a
/// database becomes active automatically; pass [active] to force it.
Future<int> seedVehicle(
  AppDatabase db, {
  String name = 'Testauto',
  PropulsionType propulsionType = PropulsionType.petrol,
  bool active = false,
  bool archived = false,
}) async {
  final hasActive = await (db.select(
    db.vehicles,
  )..where((v) => v.isActive.equals(true))).getSingleOrNull();
  if (active && hasActive != null) {
    await (db.update(db.vehicles)..where((v) => v.isActive.equals(true))).write(
      const VehiclesCompanion(isActive: Value(false)),
    );
  }
  return db
      .into(db.vehicles)
      .insert(
        VehiclesCompanion.insert(
          name: name,
          propulsionType: propulsionType,
          acquisitionDate: const Value(20240101),
          isArchived: Value(archived),
          isActive: Value(active || hasActive == null),
        ),
      );
}

/// Returns the active vehicle's id, creating a default vehicle first when the
/// database has none. Lets legacy single-vehicle tests stay vehicle-agnostic.
Future<int> ensureActiveVehicle(AppDatabase db) async {
  final active = await (db.select(
    db.vehicles,
  )..where((v) => v.isActive.equals(true))).getSingleOrNull();
  return active?.id ?? seedVehicle(db, active: true);
}
