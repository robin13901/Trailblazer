// Trailblazer Phase 6, Plan 06-04 Task 1:
// Presentation-layer providers exposing the inbox / history / in-flight
// streams from 06-02's TripsInboxRepository.
//
// Thin StreamProvider wrappers — no logic beyond watching the repository and
// forwarding its Drift-backed streams. Riverpod codegen is OFF (STATE 01-01),
// so these are plain `StreamProvider<T>` fields.

import 'package:auto_explore/features/trips/data/trips_repository_inbox_extensions.dart';
import 'package:auto_explore/features/trips/domain/trip_list_item.dart';
import 'package:auto_explore/features/vehicles/data/vehicle_providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Inbox list stream — the ACTIVE vehicle's matched trips awaiting
/// Keep/Discard (Q8). Empty when there is no vehicle.
final inboxTripsProvider = StreamProvider<List<TripListItem>>((ref) {
  final vehicleId = ref.watch(activeVehicleIdProvider);
  if (vehicleId == null) return Stream.value(const <TripListItem>[]);
  return ref.watch(tripsInboxRepositoryProvider).watchInboxItems(vehicleId);
});

/// History list stream — the ACTIVE vehicle's confirmed + matched + in-flight
/// trips (Q8). Empty when there is no vehicle.
final historyTripsProvider = StreamProvider<List<TripListItem>>((ref) {
  final vehicleId = ref.watch(activeVehicleIdProvider);
  if (vehicleId == null) return Stream.value(const <TripListItem>[]);
  return ref.watch(tripsInboxRepositoryProvider).watchHistoryItems(vehicleId);
});

/// In-flight matcher-queue count of the ACTIVE vehicle — pending +
/// pendingRoadData (Q8). 0 when there is no vehicle.
///
/// Consumed by `MatchingQueuePill` to render the "N trips matching…"
/// indicator after Keep (CONTEXT post-Keep UX).
final inFlightCountProvider = StreamProvider<int>((ref) {
  final vehicleId = ref.watch(activeVehicleIdProvider);
  if (vehicleId == null) return Stream.value(0);
  return ref.watch(tripsInboxRepositoryProvider).watchInFlightCount(vehicleId);
});
