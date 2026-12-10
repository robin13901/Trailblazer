// Presentation providers for the Tanken / Kilometer screens (OdoStat merge).
// Plain providers — no codegen. Both lists follow the ACTIVE vehicle.

import 'package:auto_explore/core/db/app_database.dart';
import 'package:auto_explore/features/trips/domain/tracking_state.dart';
import 'package:auto_explore/features/trips/presentation/providers/tracking_state_provider.dart';
import 'package:auto_explore/features/vehicles/data/vehicle_providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// The active vehicle's refuels / charges, newest first. Empty without one.
final activeVehicleRefuelsProvider = StreamProvider<List<Refuel>>((ref) {
  final vehicleId = ref.watch(activeVehicleIdProvider);
  if (vehicleId == null) return Stream.value(const <Refuel>[]);
  return ref.watch(vehiclesDaoProvider).watchRefuels(vehicleId);
});

/// The active vehicle's odometer readings, newest first. Empty without one.
final activeVehicleOdometerReadingsProvider =
    StreamProvider<List<OdometerReading>>((ref) {
      final vehicleId = ref.watch(activeVehicleIdProvider);
      if (vehicleId == null) return Stream.value(const <OdometerReading>[]);
      return ref.watch(vehiclesDaoProvider).watchOdometerReadings(vehicleId);
    });

/// Vehicles that can receive new entries / trips (not archived).
final writableVehiclesProvider = Provider<List<Vehicle>>((ref) {
  final vehicles = ref.watch(vehiclesProvider).value ?? const <Vehicle>[];
  return [
    for (final vehicle in vehicles)
      if (!vehicle.isArchived) vehicle,
  ];
});

/// True while a trip is recording — switching or deleting vehicles is blocked
/// then (the recording trip belongs to the current vehicle).
final isRecordingProvider = Provider<bool>((ref) {
  return ref.watch(trackingStateProvider) is TrackingRecording;
});
