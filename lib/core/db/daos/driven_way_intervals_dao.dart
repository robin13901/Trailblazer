import 'package:auto_explore/core/db/app_database.dart';
import 'package:auto_explore/core/db/tables/driven_intervals_table.dart';
import 'package:auto_explore/core/db/tables/trips_table.dart';
import 'package:drift/drift.dart';

part 'driven_way_intervals_dao.g.dart';

/// DAO for the `driven_way_intervals` table (schema v3).
///
/// Consumed by the Phase 5 matcher isolate coordinator (Plan 05-07):
/// * [insertBatch] — bulk-write the intervals produced by one HmmMatcher run.
/// * [getByTrip] — read intervals for a trip (used by the golden corpus
///   test harness + Phase 6 inbox).
/// * [deleteByTrip] — cancel path: user deletes an in-flight trip; the
///   coordinator drops any intervals already written.
///
/// FK on `trip_id` is `ON DELETE SET NULL` (Phase-1 decision), so
/// deleting a Trip row does NOT cascade to intervals; the coordinator
/// must call [deleteByTrip] explicitly when cleaning up cancelled trips.
@DriftAccessor(tables: [DrivenWayIntervals, Trips])
class DrivenWayIntervalsDao extends DatabaseAccessor<AppDatabase>
    with _$DrivenWayIntervalsDaoMixin {
  DrivenWayIntervalsDao(super.attachedDatabase);

  Future<void> insertBatch(List<DrivenWayIntervalsCompanion> rows) {
    if (rows.isEmpty) return Future.value();
    return batch((b) => b.insertAll(drivenWayIntervals, rows));
  }

  Future<List<DrivenWayInterval>> getByTrip(int tripId) {
    return (select(drivenWayIntervals)
          ..where((t) => t.tripId.equals(tripId))
          ..orderBy([(t) => OrderingTerm.asc(t.matchedAt)]))
        .get();
  }

  Future<int> deleteByTrip(int tripId) {
    return (delete(
      drivenWayIntervals,
    )..where((t) => t.tripId.equals(tripId))).go();
  }

  /// Returns ALL driven-way interval rows, ordered by `wayId` ascending.
  ///
  /// Used by the Phase-7 geometry resolver to compute per-way coverage
  /// across ALL driven trips (not just one trip). The resolver groups
  /// rows by `wayId` in Dart — avoids a fragile GROUP_CONCAT aggregate.
  ///
  /// No JOIN on trips.status: Phase 6 only writes intervals for trips
  /// that reached the matcher, and both `matched` and `confirmed` statuses
  /// represent "driven" for rendering purposes. Rows whose `tripId` was
  /// SET NULL (after a trip deletion) are included — the driven geometry
  /// is way-centric and survives trip lifecycle events by design
  /// (Plan 01-02 FK cascade policy: driven_intervals -> trips SET NULL).
  Future<List<DrivenWayInterval>> getAllIntervals() {
    return (select(
      drivenWayIntervals,
    )..orderBy([(t) => OrderingTerm.asc(t.wayId)])).get();
  }

  /// Every interval whose trip belongs to a vehicle, tagged with that
  /// `vehicle_id` (schema v12). Used by the per-vehicle coverage recompute.
  /// Intervals of trips without a vehicle (legacy trips not yet assigned by
  /// the vehicle setup) and with a SET-NULL `trip_id` are excluded — they
  /// belong to no vehicle.
  Future<List<VehicleDrivenInterval>> getAllIntervalsWithVehicle() async {
    final rows = await customSelect(
      'SELECT d.way_id, d.start_meters, d.end_meters, t.vehicle_id '
      'FROM driven_way_intervals d '
      'JOIN trips t ON t.id = d.trip_id '
      'WHERE t.vehicle_id IS NOT NULL '
      'ORDER BY d.way_id',
      readsFrom: {drivenWayIntervals, trips},
    ).get();
    return [
      for (final row in rows)
        (
          wayId: row.read<int>('way_id'),
          startMeters: row.read<double>('start_meters'),
          endMeters: row.read<double>('end_meters'),
          vehicleId: row.read<int>('vehicle_id'),
        ),
    ];
  }

  /// The interval rows of all trips driven with [vehicleId], ordered by
  /// `wayId` — the per-vehicle counterpart of [getAllIntervals] used by the
  /// coverage line resolver and the undriven-roads overlay.
  Future<List<DrivenWayInterval>> getIntervalsForVehicle(int vehicleId) {
    final query =
        select(drivenWayIntervals).join([
            innerJoin(trips, trips.id.equalsExp(drivenWayIntervals.tripId)),
          ])
          ..where(trips.vehicleId.equals(vehicleId))
          ..orderBy([OrderingTerm.asc(drivenWayIntervals.wayId)]);
    return query.map((row) => row.readTable(drivenWayIntervals)).get();
  }

  /// Deletes the intervals of every trip driven with [vehicleId]. Needed
  /// before deleting the vehicle because the `trip_id` FK is SET NULL (not
  /// cascade) — without this the intervals would survive as orphans.
  Future<int> deleteForVehicle(int vehicleId) {
    return customUpdate(
      'DELETE FROM driven_way_intervals WHERE trip_id IN '
      '(SELECT id FROM trips WHERE vehicle_id = ?)',
      variables: [Variable<int>(vehicleId)],
      updates: {drivenWayIntervals},
      updateKind: UpdateKind.delete,
    );
  }

  /// A strictly-changing revision number that advances on ANY write to
  /// `driven_way_intervals` (insert, delete, re-match).
  ///
  /// `MAX(id)` uses the table's autoincrement PK, which is monotonic and never
  /// reuses ids — so every insert bumps it, INCLUDING a re-match's delete-then-
  /// insert (the new rows get fresh higher ids). `COUNT(*)` is added so a pure
  /// delete (e.g. a trip removed, no reinsert) also changes the value.
  ///
  /// **Why this exists (2026-07-30):** the coverage overlay's reactive trigger
  /// was keyed on `TripsDao.watchUnionBbox()`, whose emitted `LatLngBounds` has
  /// VALUE equality. A trip driven WITHIN the already-covered union bbox
  /// re-emits an EQUAL bounds; Riverpod's `ref.watch` then deduplicates it and
  /// the overlay `async*` never re-resolves — so freshly matched roads did not
  /// repaint until an app restart (coverage % still updated, because that path
  /// watches `coverage_cache` directly). Watching THIS monotonic revision
  /// alongside the bounds guarantees the observed value changes on every
  /// interval write, closing the dedup gap. Table-write invalidation via
  /// `readsFrom` is the mechanism — do NOT collapse it to a value-diff.
  Stream<int> watchRevision() {
    return customSelect(
      'SELECT COALESCE(MAX(id), 0) + COUNT(*) AS rev FROM driven_way_intervals',
      readsFrom: {drivenWayIntervals},
    ).watchSingle().map((row) => row.read<int>('rev'));
  }

  /// One-shot read of the current revision (same expression as [watchRevision]).
  /// Used by the durable coverage-line cache to decide whether the stored blob
  /// is still current without re-clipping geometry.
  Future<int> getRevision() async {
    final row = await customSelect(
      'SELECT COALESCE(MAX(id), 0) + COUNT(*) AS rev FROM driven_way_intervals',
      readsFrom: {drivenWayIntervals},
    ).getSingle();
    return row.read<int>('rev');
  }

  /// Returns a deduplicated list of all driven way IDs, sorted ascending.
  ///
  /// Convenience query when only the set of wayIds is needed (e.g. to
  /// decide whether to trigger a geometry resolution pass without reading
  /// the full interval payload). The resolver can also derive distinct ids
  /// from `getAllIntervals`, but this avoids materialising row payloads.
  Future<List<int>> getDistinctWayIds() async {
    final rows = await customSelect(
      'SELECT DISTINCT way_id FROM driven_way_intervals ORDER BY way_id',
      readsFrom: {drivenWayIntervals},
    ).get();
    return rows.map((r) => r.read<int>('way_id')).toList();
  }

  /// Returns the distinct non-null `trip_id`s that currently have stored
  /// intervals, sorted ascending. Used by the one-shot re-match migration
  /// (`TripMatchCoordinator.rematchAllStoredTrips`) to find which already-
  /// matched trips need reprocessing after a matcher-algorithm change. Rows
  /// whose `trip_id` was SET NULL (trip deleted) are excluded — there is no
  /// trip left to re-match.
  Future<List<int>> getDistinctTripIds() async {
    final rows = await customSelect(
      'SELECT DISTINCT trip_id FROM driven_way_intervals '
      'WHERE trip_id IS NOT NULL ORDER BY trip_id',
      readsFrom: {drivenWayIntervals},
    ).get();
    return rows.map((r) => r.read<int>('trip_id')).toList();
  }
}

/// One driven interval tagged with the vehicle of its trip.
typedef VehicleDrivenInterval = ({
  int wayId,
  double startMeters,
  double endMeters,
  int vehicleId,
});
