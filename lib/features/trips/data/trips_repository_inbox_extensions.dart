// Trailblazer Phase 6, Plan 06-02 Task 3:
// TripsInboxRepository — inbox-facing repository wrapping TripsInboxDao +
// DrivenWayIntervalsDao + the coverage recompute at the Result<T> boundary.
//
// Shipped as a companion class (NOT modifying `trips_repository.dart`) to
// keep file ownership clean across the wave.
//
// Ordering rules:
//   * confirmTrip: flip status, then recompute coverage.
//   * discardTrip: delete intervals FIRST (FK is ON DELETE SET NULL, not
//     CASCADE), THEN delete the trip row (which cascades trip_points), then
//     recompute coverage from the intervals that remain.
//
// 2026-12-10 (schema v12): the bbox-probe CoverageInvalidator was removed —
// recompute() rebuilds coverage_cache for ALL vehicles in one transaction, so
// pre-deleting rows was redundant. List streams are scoped to one vehicle.

import 'dart:async';

import 'package:auto_explore/core/db/app_database_providers.dart';
import 'package:auto_explore/core/db/daos/driven_way_intervals_dao.dart';
import 'package:auto_explore/core/errors/domain_error.dart';
import 'package:auto_explore/core/errors/result.dart';
import 'package:auto_explore/features/regions/data/coverage_compute_providers.dart';
import 'package:auto_explore/features/regions/data/coverage_compute_service.dart';
import 'package:auto_explore/features/trips/data/trips_dao.dart';
import 'package:auto_explore/features/trips/data/trips_dao_inbox_queries.dart';
import 'package:auto_explore/features/trips/data/trips_repository_providers.dart';
import 'package:auto_explore/features/trips/domain/trip_list_item.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Repository for the Phase-6 inbox Keep/Discard flows and list streams.
class TripsInboxRepository {
  TripsInboxRepository({
    required TripsInboxDao inboxDao,
    required TripsDao tripsDao,
    required DrivenWayIntervalsDao intervalsDao,
    required CoverageComputeService computeService,
  }) : _inboxDao = inboxDao,
       _tripsDao = tripsDao,
       _intervalsDao = intervalsDao,
       _computeService = computeService;

  final TripsInboxDao _inboxDao;
  final TripsDao _tripsDao;
  final DrivenWayIntervalsDao _intervalsDao;
  final CoverageComputeService _computeService;

  /// Keep (INB-03): flip status matched → confirmed, then recompute coverage.
  ///
  /// The status flip is idempotent (a no-op on non-matched trips). The
  /// recompute is fire-and-forget: the user's Keep must never be blocked on
  /// it, and recompute() never throws (it returns Err internally).
  Future<Result<void>> confirmTrip(int tripId) async {
    try {
      await _inboxDao.transitionToConfirmed(tripId);
      unawaited(_computeService.recompute());
      return const Ok(null);
      // Catches all throwables (Error + Exception) for DomainError.wrap.
      // ignore: avoid_catches_without_on_clauses
    } catch (e, st) {
      return Err(DomainError.wrap(e, st));
    }
  }

  /// Discard (INB-04 + INB-08): hard delete in strict order.
  ///
  /// 1. Delete `driven_way_intervals` explicitly — the FK is
  ///    ON DELETE SET NULL, so deleting the trip would orphan them.
  /// 2. Delete the trip row (cascades `trip_points`).
  /// 3. Recompute coverage (fire-and-forget) from the intervals that REMAIN
  ///    (other trips over the same roads survive).
  Future<Result<void>> discardTrip(int tripId) async {
    try {
      await _intervalsDao.deleteByTrip(tripId);
      await _tripsDao.deleteTrip(tripId);
      unawaited(_computeService.recompute());
      return const Ok(null);
      // Catches all throwables (Error + Exception) for DomainError.wrap.
      // ignore: avoid_catches_without_on_clauses
    } catch (e, st) {
      return Err(DomainError.wrap(e, st));
    }
  }

  /// Inbox list stream (status == matched) of [vehicleId]'s trips.
  Stream<List<TripListItem>> watchInboxItems(int vehicleId) =>
      _inboxDao.watchInboxTrips(vehicleId);

  /// History list stream (matched + confirmed + pending + pendingRoadData) of
  /// [vehicleId]'s trips.
  Stream<List<TripListItem>> watchHistoryItems(int vehicleId) =>
      _inboxDao.watchHistoryTrips(vehicleId);

  /// In-flight queue count (pending + pendingRoadData) of [vehicleId]'s trips.
  Stream<int> watchInFlightCount(int vehicleId) =>
      _inboxDao.watchInFlightCount(vehicleId);
}

/// Singleton [TripsInboxRepository] — plain `Provider<T>` per STATE 01-01.
final tripsInboxRepositoryProvider = Provider<TripsInboxRepository>((ref) {
  final db = ref.watch(appDatabaseProvider);
  return TripsInboxRepository(
    inboxDao: TripsInboxDao(db),
    tripsDao: ref.watch(tripsDaoProvider),
    intervalsDao: DrivenWayIntervalsDao(db),
    computeService: ref.watch(coverageComputeServiceProvider),
  );
});
