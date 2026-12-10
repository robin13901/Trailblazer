// Riverpod wiring for vehicles (schema v12). Plain providers — no codegen.

import 'package:auto_explore/core/db/app_database.dart';
import 'package:auto_explore/core/db/app_database_providers.dart';
import 'package:auto_explore/features/vehicles/data/odostat_import_service.dart';
import 'package:auto_explore/features/vehicles/data/vehicles_dao.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Singleton [VehiclesDao].
final vehiclesDaoProvider = Provider<VehiclesDao>((ref) {
  return VehiclesDao(ref.watch(appDatabaseProvider));
});

/// All vehicles (incl. archived), in display order.
final vehiclesProvider = StreamProvider<List<Vehicle>>((ref) {
  return ref.watch(vehiclesDaoProvider).watchAll();
});

/// The active vehicle (the one new trips are recorded for and whose coverage,
/// regions and trips are shown). Null when no vehicle exists.
final activeVehicleProvider = StreamProvider<Vehicle?>((ref) {
  return ref.watch(vehiclesDaoProvider).watchActive();
});

/// The active vehicle's id — the key every per-vehicle provider watches.
///
/// Derived (not a stream) so dependents only rebuild when the id actually
/// changes (Riverpod dedups equal values), not on every edit of the vehicle
/// row. Null while loading and when no vehicle exists.
final activeVehicleIdProvider = Provider<int?>((ref) {
  return ref.watch(activeVehicleProvider.select((value) => value.value?.id));
});

/// Number of legacy trips without a vehicle (drives the setup gate's
/// assignment step).
final unassignedTripCountProvider = StreamProvider<int>((ref) {
  return ref.watch(vehiclesDaoProvider).watchUnassignedTripCount();
});

/// Singleton [OdoStatImportService].
final odoStatImportServiceProvider = Provider<OdoStatImportService>((ref) {
  return OdoStatImportService(ref.watch(appDatabaseProvider));
});
