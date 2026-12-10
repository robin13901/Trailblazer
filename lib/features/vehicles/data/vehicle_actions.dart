// VehicleActions — the user-facing vehicle operations that must respect the
// recording state and keep coverage in sync (schema v12).

import 'dart:async';

import 'package:auto_explore/features/regions/data/coverage_compute_providers.dart';
import 'package:auto_explore/features/trips/domain/tracking_state.dart';
import 'package:auto_explore/features/trips/presentation/providers/tracking_state_provider.dart';
import 'package:auto_explore/features/vehicles/data/vehicle_providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Outcome of a guarded vehicle action.
enum VehicleActionOutcome {
  done,

  /// Refused: a trip is recording (it belongs to the current vehicle).
  blockedByRecording;

  /// German hint for a refused action, or null on success.
  String? get userHint => switch (this) {
    VehicleActionOutcome.done => null,
    VehicleActionOutcome.blockedByRecording =>
      'Während einer Aufzeichnung kann das Fahrzeug nicht gewechselt oder '
          'gelöscht werden.',
  };
}

/// Guarded vehicle operations. Coverage is recomputed (all vehicles, fire-and-
/// forget) whenever trips change owner or disappear.
class VehicleActions {
  VehicleActions(this._ref);

  final Ref _ref;

  bool get _isRecording =>
      _ref.read(trackingStateProvider) is TrackingRecording;

  /// Makes [vehicleId] the active vehicle. Refused while recording.
  Future<VehicleActionOutcome> setActive(int vehicleId) async {
    if (_isRecording) return VehicleActionOutcome.blockedByRecording;
    await _ref.read(vehiclesDaoProvider).setActive(vehicleId);
    return VehicleActionOutcome.done;
  }

  /// Deletes [vehicleId] with ALL of its data. Refused while recording.
  Future<VehicleActionOutcome> deleteVehicle(
    int vehicleId, {
    int? newActiveVehicleId,
  }) async {
    if (_isRecording) return VehicleActionOutcome.blockedByRecording;
    await _ref
        .read(vehiclesDaoProvider)
        .deleteVehicleWithData(
          vehicleId,
          newActiveVehicleId: newActiveVehicleId,
        );
    _recomputeCoverage();
    return VehicleActionOutcome.done;
  }

  /// Vehicle setup: assigns every trip without a vehicle to [vehicleId] and
  /// makes it active, then rebuilds the per-vehicle coverage.
  Future<int> assignLegacyTripsAndActivate(int vehicleId) async {
    final dao = _ref.read(vehiclesDaoProvider);
    final assigned = await dao.transaction(() async {
      final count = await dao.assignUnassignedTrips(vehicleId);
      await dao.setActive(vehicleId);
      return count;
    });
    _recomputeCoverage();
    return assigned;
  }

  void _recomputeCoverage() {
    unawaited(_ref.read(coverageComputeServiceProvider).recompute());
  }
}

final vehicleActionsProvider = Provider<VehicleActions>(VehicleActions.new);
