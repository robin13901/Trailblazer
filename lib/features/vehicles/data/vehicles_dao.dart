// VehiclesDao — vehicles, refuels and odometer readings (schema v12).
//
// Plain `DatabaseAccessor<AppDatabase>` (no codegen) like `TripsDao`.

import 'package:auto_explore/core/db/app_database.dart';
import 'package:auto_explore/core/db/daos/driven_way_intervals_dao.dart';
import 'package:auto_explore/features/vehicles/domain/fuel_type.dart';
import 'package:drift/drift.dart';

/// How much data deleting a vehicle would remove — shown in the confirmation
/// dialog so the user sees exactly what is lost.
typedef VehicleDataCounts = ({int trips, int refuels, int odometerReadings});

/// CRUD over `vehicles`, `refuels` and `odometer_readings`, plus the
/// cross-table operations that keep the "every trip has a vehicle" and
/// "at most one active vehicle" invariants.
class VehiclesDao extends DatabaseAccessor<AppDatabase> {
  VehiclesDao(super.attachedDatabase);

  $VehiclesTable get _vehicles => attachedDatabase.vehicles;
  $RefuelsTable get _refuels => attachedDatabase.refuels;
  $OdometerReadingsTable get _odometerReadings =>
      attachedDatabase.odometerReadings;
  $TripsTable get _trips => attachedDatabase.trips;

  List<OrderingTerm Function($VehiclesTable)> get _vehicleOrder => [
    (v) => OrderingTerm.asc(v.sortOrder, nulls: NullsOrder.last),
    (v) => OrderingTerm.asc(v.name),
  ];

  // ---------------------------------------------------------------------------
  // Vehicles
  // ---------------------------------------------------------------------------

  /// All vehicles (incl. archived), in display order.
  Stream<List<Vehicle>> watchAll() =>
      (select(_vehicles)..orderBy(_vehicleOrder)).watch();

  /// All vehicles (incl. archived), in display order.
  Future<List<Vehicle>> getAll() =>
      (select(_vehicles)..orderBy(_vehicleOrder)).get();

  /// The active vehicle, or null when none is active (no vehicles yet).
  Stream<Vehicle?> watchActive() => (select(
    _vehicles,
  )..where((v) => v.isActive.equals(true))).watchSingleOrNull();

  /// The active vehicle, or null when none is active.
  Future<Vehicle?> getActive() => (select(
    _vehicles,
  )..where((v) => v.isActive.equals(true))).getSingleOrNull();

  Future<Vehicle?> getById(int vehicleId) => (select(
    _vehicles,
  )..where((v) => v.id.equals(vehicleId))).getSingleOrNull();

  Future<Vehicle?> getByName(String name) =>
      (select(_vehicles)..where((v) => v.name.equals(name))).getSingleOrNull();

  /// Inserts [vehicle] and returns its id. The very first vehicle becomes
  /// active automatically so there is always an active vehicle once any exists.
  Future<int> insertVehicle(VehiclesCompanion vehicle) {
    return transaction(() async {
      final hasActive = await getActive() != null;
      return into(_vehicles).insert(
        hasActive ? vehicle : vehicle.copyWith(isActive: const Value(true)),
      );
    });
  }

  /// Updates the editable fields of [vehicleId] (never `is_active`).
  Future<void> updateVehicle(int vehicleId, VehiclesCompanion changes) {
    return (update(_vehicles)..where((v) => v.id.equals(vehicleId))).write(
      changes.copyWith(isActive: const Value.absent()),
    );
  }

  /// Makes [vehicleId] the single active vehicle. Clears the previous one
  /// first inside one transaction — the partial unique index would reject two
  /// active rows even transiently.
  Future<void> setActive(int vehicleId) {
    return transaction(() async {
      await (update(_vehicles)..where((v) => v.isActive.equals(true))).write(
        const VehiclesCompanion(isActive: Value(false)),
      );
      await (update(_vehicles)..where((v) => v.id.equals(vehicleId))).write(
        const VehiclesCompanion(isActive: Value(true)),
      );
    });
  }

  Future<void> setArchived(int vehicleId, {required bool archived}) {
    return (update(_vehicles)..where((v) => v.id.equals(vehicleId))).write(
      VehiclesCompanion(isArchived: Value(archived)),
    );
  }

  /// Counts the trips, refuels and odometer readings owned by [vehicleId].
  Future<VehicleDataCounts> countData(int vehicleId) async {
    final row = await customSelect(
      'SELECT '
      '(SELECT COUNT(*) FROM trips WHERE vehicle_id = ?1) AS trip_count, '
      '(SELECT COUNT(*) FROM refuels WHERE vehicle_id = ?1) AS refuel_count, '
      '(SELECT COUNT(*) FROM odometer_readings WHERE vehicle_id = ?1) '
      'AS odometer_count',
      variables: [Variable.withInt(vehicleId)],
      readsFrom: {_trips, _refuels, _odometerReadings},
    ).getSingle();
    return (
      trips: row.read<int>('trip_count'),
      refuels: row.read<int>('refuel_count'),
      odometerReadings: row.read<int>('odometer_count'),
    );
  }

  /// Deletes [vehicleId] and ALL of its data in one transaction: its trips'
  /// driven intervals (explicitly — that FK is SET NULL), then the vehicle row,
  /// whose cascade removes its trips (→ trip_points, pending_road_fetches),
  /// refuels, odometer readings and coverage_cache rows.
  ///
  /// When the deleted vehicle was active, [newActiveVehicleId] becomes active
  /// (pass null only when no other vehicle remains — the app is then empty).
  /// Caller must make sure the vehicle is not currently recording.
  Future<void> deleteVehicleWithData(
    int vehicleId, {
    int? newActiveVehicleId,
  }) {
    return transaction(() async {
      await DrivenWayIntervalsDao(attachedDatabase).deleteForVehicle(vehicleId);
      await (delete(_vehicles)..where((v) => v.id.equals(vehicleId))).go();
      if (newActiveVehicleId != null && await getActive() == null) {
        await setActive(newActiveVehicleId);
      }
    });
  }

  // ---------------------------------------------------------------------------
  // Legacy trips without a vehicle (pre-v12 data, restored v11 backups)
  // ---------------------------------------------------------------------------

  /// Number of trips that have no vehicle yet.
  Stream<int> watchUnassignedTripCount() => customSelect(
    'SELECT COUNT(*) AS c FROM trips WHERE vehicle_id IS NULL',
    readsFrom: {_trips},
  ).watchSingle().map((row) => row.read<int>('c'));

  /// Number of trips that have no vehicle yet.
  Future<int> countUnassignedTrips() async {
    final row = await customSelect(
      'SELECT COUNT(*) AS c FROM trips WHERE vehicle_id IS NULL',
      readsFrom: {_trips},
    ).getSingle();
    return row.read<int>('c');
  }

  /// Assigns every trip without a vehicle to [vehicleId]. Returns the number
  /// of trips updated.
  Future<int> assignUnassignedTrips(int vehicleId) {
    return (update(_trips)..where((t) => t.vehicleId.isNull())).write(
      TripsCompanion(vehicleId: Value(vehicleId)),
    );
  }

  // ---------------------------------------------------------------------------
  // Refuels
  // ---------------------------------------------------------------------------

  /// [vehicleId]'s refuels, newest first.
  Stream<List<Refuel>> watchRefuels(int vehicleId) =>
      (select(_refuels)
            ..where((r) => r.vehicleId.equals(vehicleId))
            ..orderBy([
              (r) => OrderingTerm.desc(r.date),
              (r) => OrderingTerm.desc(r.id),
            ]))
          .watch();

  /// The fuel type of [vehicleId]'s most recent refuel (for preselection).
  Future<FuelType?> lastFuelType(int vehicleId) async {
    final row =
        await (select(_refuels)
              ..where((r) => r.vehicleId.equals(vehicleId))
              ..orderBy([
                (r) => OrderingTerm.desc(r.date),
                (r) => OrderingTerm.desc(r.id),
              ])
              ..limit(1))
            .getSingleOrNull();
    return row?.fuelType;
  }

  Future<int> insertRefuel(RefuelsCompanion refuel) =>
      into(_refuels).insert(refuel);

  Future<void> updateRefuel(int refuelId, RefuelsCompanion changes) =>
      (update(_refuels)..where((r) => r.id.equals(refuelId))).write(changes);

  Future<int> deleteRefuel(int refuelId) =>
      (delete(_refuels)..where((r) => r.id.equals(refuelId))).go();

  // ---------------------------------------------------------------------------
  // Odometer readings
  // ---------------------------------------------------------------------------

  /// [vehicleId]'s odometer readings, newest first.
  Stream<List<OdometerReading>> watchOdometerReadings(int vehicleId) =>
      (select(_odometerReadings)
            ..where((r) => r.vehicleId.equals(vehicleId))
            ..orderBy([
              (r) => OrderingTerm.desc(r.date),
              (r) => OrderingTerm.desc(r.id),
            ]))
          .watch();

  Future<int> insertOdometerReading(OdometerReadingsCompanion reading) =>
      into(_odometerReadings).insert(reading);

  Future<void> updateOdometerReading(
    int readingId,
    OdometerReadingsCompanion changes,
  ) => (update(
    _odometerReadings,
  )..where((r) => r.id.equals(readingId))).write(changes);

  Future<int> deleteOdometerReading(int readingId) => (delete(
    _odometerReadings,
  )..where((r) => r.id.equals(readingId))).go();
}
