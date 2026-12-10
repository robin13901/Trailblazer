// Trailblazer Phase 6, Plan 06-02 Task 2:
// TripsInboxDao — custom Drift queries backing the inbox / history / in-flight
// streams and the Keep status-flip.
//
// Lives alongside `TripsDao` (does NOT modify it — file-ownership hygiene)
// and reuses the same tables via a plain `DatabaseAccessor<AppDatabase>`.
//
// The list queries use `customSelect(...).watch()` because they subquery
// `trip_points` (first/last by seq) and `driven_way_intervals` (count) —
// cleaner as raw SQL than the fluent join API (which would fan out).

import 'package:auto_explore/core/db/app_database.dart';
import 'package:auto_explore/core/db/converters/trip_status_converter.dart';
import 'package:auto_explore/features/trips/domain/trip_list_item.dart';
import 'package:auto_explore/features/trips/domain/trip_status.dart';
import 'package:drift/drift.dart';

/// Read/flip queries for the Phase-6 inbox and history lists.
class TripsInboxDao extends DatabaseAccessor<AppDatabase> {
  TripsInboxDao(super.attachedDatabase);

  static const TripStatusConverter _statusConverter = TripStatusConverter();

  $TripsTable get _trips => attachedDatabase.trips;
  $TripPointsTable get _points => attachedDatabase.tripPoints;
  $DrivenWayIntervalsTable get _intervals =>
      attachedDatabase.drivenWayIntervals;

  /// Shared SELECT — trip columns + derived start/end coords + interval
  /// count. `:statuses` placeholder is expanded by the caller; the LAST
  /// variable is the vehicle id (schema v12: lists are per vehicle and the
  /// trip number `#N` counts per vehicle — `PARTITION BY vehicle_id`).
  ///
  /// Start/end coords prefer the denormalized `trips` columns (v7), falling
  /// back to the live first/last `trip_points` subquery for rows not yet
  /// backfilled — so a trip whose raw points were swept still shows its place
  /// names.
  String _listQuery(String statusPlaceholders) =>
      '''
WITH trip_ordinals AS (
  SELECT id, ROW_NUMBER() OVER (
    PARTITION BY vehicle_id ORDER BY started_at ASC, id ASC
  ) AS ordinal
  FROM trips
)
SELECT
  t.id                AS id,
  t.status            AS status,
  t.started_at        AS started_at,
  t.ended_at          AS ended_at,
  t.distance_meters   AS distance_meters,
  t.duration_seconds  AS duration_seconds,
  t.elevation_gain_m  AS elevation_gain_m,
  t.bbox_min_lat      AS bbox_min_lat,
  t.bbox_min_lon      AS bbox_min_lon,
  t.bbox_max_lat      AS bbox_max_lat,
  t.bbox_max_lon      AS bbox_max_lon,
  (SELECT ordinal FROM trip_ordinals WHERE trip_ordinals.id = t.id) AS ordinal,
  COALESCE(t.start_lat, (SELECT lat FROM trip_points WHERE trip_id = t.id ORDER BY seq ASC  LIMIT 1)) AS start_lat,
  COALESCE(t.start_lon, (SELECT lon FROM trip_points WHERE trip_id = t.id ORDER BY seq ASC  LIMIT 1)) AS start_lon,
  COALESCE(t.end_lat,   (SELECT lat FROM trip_points WHERE trip_id = t.id ORDER BY seq DESC LIMIT 1)) AS end_lat,
  COALESCE(t.end_lon,   (SELECT lon FROM trip_points WHERE trip_id = t.id ORDER BY seq DESC LIMIT 1)) AS end_lon,
  (SELECT COUNT(*) FROM driven_way_intervals WHERE trip_id = t.id) AS interval_count
FROM trips t
WHERE t.status IN ($statusPlaceholders) AND t.vehicle_id = ?
ORDER BY t.ended_at DESC''';

  /// Inbox = [vehicleId]'s trips awaiting a Keep/Discard decision
  /// (status == matched), newest first (INB-01, INB-06).
  Stream<List<TripListItem>> watchInboxTrips(int vehicleId) {
    return _watchByStatuses(const [TripStatus.matched], vehicleId);
  }

  /// History = confirmed trips + in-flight matching trips (Q8, INB-06):
  /// matched + confirmed + pending + pendingRoadData, newest first.
  Stream<List<TripListItem>> watchHistoryTrips(int vehicleId) {
    return _watchByStatuses(const [
      TripStatus.matched,
      TripStatus.confirmed,
      TripStatus.pending,
      TripStatus.pendingRoadData,
    ], vehicleId);
  }

  /// Queue indicator (Q8): count of [vehicleId]'s pending + pendingRoadData
  /// trips.
  Stream<int> watchInFlightCount(int vehicleId) {
    return customSelect(
      'SELECT COUNT(*) AS c FROM trips '
      "WHERE status IN ('pending', 'pendingRoadData') AND vehicle_id = ?",
      variables: [Variable.withInt(vehicleId)],
      readsFrom: {_trips},
    ).watchSingle().map((row) => row.read<int>('c'));
  }

  /// Keep action (INB-03) — status flip matched → confirmed only.
  /// Cache invalidation is orchestrated by `TripsInboxRepository` (Task 3).
  Future<void> transitionToConfirmed(int tripId) {
    return (update(_trips)..where((t) => t.id.equals(tripId))).write(
      const TripsCompanion(status: Value(TripStatus.confirmed)),
    );
  }

  /// Single-row lookup with intervalCount — for the Trip detail screen.
  Future<TripListItem?> getTripWithIntervalCount(int tripId) async {
    final rows = await customSelect(
      '''
WITH trip_ordinals AS (
  SELECT id, ROW_NUMBER() OVER (
    PARTITION BY vehicle_id ORDER BY started_at ASC, id ASC
  ) AS ordinal
  FROM trips
)
SELECT
  t.id                AS id,
  t.status            AS status,
  t.started_at        AS started_at,
  t.ended_at          AS ended_at,
  t.distance_meters   AS distance_meters,
  t.duration_seconds  AS duration_seconds,
  t.elevation_gain_m  AS elevation_gain_m,
  t.bbox_min_lat      AS bbox_min_lat,
  t.bbox_min_lon      AS bbox_min_lon,
  t.bbox_max_lat      AS bbox_max_lat,
  t.bbox_max_lon      AS bbox_max_lon,
  (SELECT ordinal FROM trip_ordinals WHERE trip_ordinals.id = t.id) AS ordinal,
  COALESCE(t.start_lat, (SELECT lat FROM trip_points WHERE trip_id = t.id ORDER BY seq ASC  LIMIT 1)) AS start_lat,
  COALESCE(t.start_lon, (SELECT lon FROM trip_points WHERE trip_id = t.id ORDER BY seq ASC  LIMIT 1)) AS start_lon,
  COALESCE(t.end_lat,   (SELECT lat FROM trip_points WHERE trip_id = t.id ORDER BY seq DESC LIMIT 1)) AS end_lat,
  COALESCE(t.end_lon,   (SELECT lon FROM trip_points WHERE trip_id = t.id ORDER BY seq DESC LIMIT 1)) AS end_lon,
  (SELECT COUNT(*) FROM driven_way_intervals WHERE trip_id = t.id) AS interval_count
FROM trips t
WHERE t.id = ?''',
      variables: [Variable.withInt(tripId)],
      readsFrom: {_trips, _points, _intervals},
    ).get();
    if (rows.isEmpty) return null;
    return _mapRow(rows.first);
  }

  Stream<List<TripListItem>> _watchByStatuses(
    List<TripStatus> statuses,
    int vehicleId,
  ) {
    final placeholders = List.filled(statuses.length, '?').join(', ');
    return customSelect(
      _listQuery(placeholders),
      variables: [
        for (final s in statuses)
          Variable.withString(_statusConverter.toSql(s)),
        Variable.withInt(vehicleId),
      ],
      readsFrom: {_trips, _points, _intervals},
    ).watch().map((rows) => rows.map(_mapRow).toList());
  }

  TripListItem _mapRow(QueryRow row) {
    return TripListItem(
      id: row.read<int>('id'),
      status: _statusConverter.fromSql(row.read<String>('status')),
      startedAt: row.read<DateTime>('started_at'),
      endedAt: row.readNullable<DateTime>('ended_at'),
      distanceMeters: row.readNullable<double>('distance_meters'),
      durationSeconds: row.readNullable<int>('duration_seconds'),
      startLat: row.readNullable<double>('start_lat'),
      startLon: row.readNullable<double>('start_lon'),
      endLat: row.readNullable<double>('end_lat'),
      endLon: row.readNullable<double>('end_lon'),
      intervalCount: row.read<int>('interval_count'),
      sequenceNumber: row.readNullable<int>('ordinal'),
      elevationGainM: row.readNullable<double>('elevation_gain_m'),
      bboxMinLat: row.readNullable<double>('bbox_min_lat'),
      bboxMinLon: row.readNullable<double>('bbox_min_lon'),
      bboxMaxLat: row.readNullable<double>('bbox_max_lat'),
      bboxMaxLon: row.readNullable<double>('bbox_max_lon'),
    );
  }
}
