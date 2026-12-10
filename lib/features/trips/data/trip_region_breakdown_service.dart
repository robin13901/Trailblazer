// Trailblazer trips — per-trip region breakdown service.
//
// Computes how one trip's driven meters split across the admin regions it
// passed through, on the FINEST admin level available per way (a way that lies
// in village → Landkreis → Bundesland is credited once, to the village — the
// deepest level — not three times up the hierarchy; user spec 2026-11-29).
//
// Fully local: joins `driven_way_intervals` (this trip + all trips, for the
// marginal "newly opened" math) against the durable `way_region_attribution`
// rows and resolves display names via the in-memory `AdminRegionLookup`. No
// Overpass, no isolate — a few ms over a few thousand local rows.

import 'package:auto_explore/core/db/app_database.dart';
import 'package:auto_explore/core/db/daos/driven_way_intervals_dao.dart';
import 'package:auto_explore/core/db/daos/way_region_attribution_dao.dart';
import 'package:auto_explore/features/admin/data/admin_region_lookup.dart';
import 'package:auto_explore/features/coverage/domain/interval_union.dart';
import 'package:auto_explore/features/trips/domain/trip_region_breakdown.dart';

/// Loads the [TripRegionBreakdown] for [tripId].
///
/// Extracted as a pure function (DAOs + lookup injected) so it can be unit-
/// tested with an in-memory DB and no Riverpod. Returns [TripRegionBreakdown.empty]
/// when the trip has no stored intervals (in-flight, or matched-but-zero).
Future<TripRegionBreakdown> loadTripRegionBreakdown({
  required int tripId,
  required DrivenWayIntervalsDao intervalsDao,
  required WayRegionAttributionDao attributionDao,
  required AdminRegionLookup regionLookup,
}) async {
  final thisTripRows = await intervalsDao.getByTrip(tripId);
  if (thisTripRows.isEmpty) return TripRegionBreakdown.empty;

  await regionLookup.ensureLoaded();

  // This trip's driven intervals, unioned per way.
  final thisByWay = <int, List<Interval>>{};
  for (final row in thisTripRows) {
    thisByWay
        .putIfAbsent(row.wayId, () => <Interval>[])
        .add(Interval(row.startMeters, row.endMeters));
  }
  final thisUnionByWay = {
    for (final entry in thisByWay.entries)
      entry.key: unionIntervals(entry.value),
  };

  // EARLIER trips' intervals per way — the "already driven before this trip"
  // mask for the marginal newly-opened computation. "Earlier" = a smaller
  // trip id (autoincrement is chronological, matching the #N ordinal), so a
  // trip only claims the stretches no PRECEDING trip had driven. Built only
  // for the ways this trip touched.
  //
  // Schema v12: "new" is per vehicle — only earlier trips of the SAME vehicle
  // mask a stretch (a road first driven with another car is still new for this
  // one). A trip without a vehicle (legacy, pre-setup) falls back to all
  // intervals, where a SET-NULL tripId row counts as earlier context too.
  final touchedWays = thisUnionByWay.keys.toSet();
  final earlierByWay = <int, List<Interval>>{};
  final db = intervalsDao.attachedDatabase;
  final tripRow = await (db.select(
    db.trips,
  )..where((t) => t.id.equals(tripId))).getSingleOrNull();
  final tripVehicleId = tripRow?.vehicleId;
  final candidateRows = tripVehicleId == null
      ? await intervalsDao.getAllIntervals()
      : await intervalsDao.getIntervalsForVehicle(tripVehicleId);
  for (final row in candidateRows) {
    if (!touchedWays.contains(row.wayId)) continue;
    final otherTripId = row.tripId;
    // Keep only rows from strictly-earlier trips (or orphaned rows). The
    // current trip's own rows are excluded (otherTripId == tripId).
    if (otherTripId != null && otherTripId >= tripId) continue;
    earlierByWay
        .putIfAbsent(row.wayId, () => <Interval>[])
        .add(Interval(row.startMeters, row.endMeters));
  }

  // Attribution rows for the touched ways, grouped by way so we can pick the
  // finest admin level per way.
  final attributionByWay = <int, List<WayRegionAttributionData>>{};
  for (final row in await attributionDao.getAllRows()) {
    if (!touchedWays.contains(row.wayId)) continue;
    attributionByWay.putIfAbsent(row.wayId, () => []).add(row);
  }

  // Accumulate driven + new meters per region (at the finest level per way).
  final driven = <String, double>{};
  final newMeters = <String, double>{};
  final levelByRegion = <String, int>{};

  for (final wayId in touchedWays) {
    final attributions = attributionByWay[wayId];
    if (attributions == null || attributions.isEmpty) continue;

    // Finest level present for this way (10 > 9 > 8 > 6 > 4). Only rows at that
    // level are credited — this is the "lowest level only" partition.
    var finestLevel = attributions.first.adminLevel;
    for (final a in attributions) {
      if (a.adminLevel > finestLevel) finestLevel = a.adminLevel;
    }

    final thisUnion = thisUnionByWay[wayId]!;
    final newUnion = subtractIntervals(
      thisUnion,
      earlierByWay[wayId] ?? const [],
    );

    for (final a in attributions) {
      if (a.adminLevel != finestLevel) continue;
      final drivenOverlap = overlapLengthMeters(
        thisUnion,
        a.rangeStartM,
        a.rangeEndM,
      );
      if (drivenOverlap <= 0) continue;
      driven[a.regionId] = (driven[a.regionId] ?? 0) + drivenOverlap;
      final newOverlap = overlapLengthMeters(
        newUnion,
        a.rangeStartM,
        a.rangeEndM,
      );
      if (newOverlap > 0) {
        newMeters[a.regionId] = (newMeters[a.regionId] ?? 0) + newOverlap;
      }
      levelByRegion[a.regionId] = a.adminLevel;
    }
  }

  final shares = <TripRegionShare>[];
  for (final entry in driven.entries) {
    final regionId = entry.key;
    final osmId = int.tryParse(regionId);
    final region = osmId == null ? null : regionLookup.regionByOsmId(osmId);
    shares.add(
      TripRegionShare(
        regionId: regionId,
        adminLevel: levelByRegion[regionId] ?? 0,
        name: region?.nameDe ?? region?.name ?? 'Unbekannt',
        drivenMeters: entry.value,
        newMeters: newMeters[regionId] ?? 0,
      ),
    );
  }
  shares.sort((a, b) => b.drivenMeters.compareTo(a.drivenMeters));
  return TripRegionBreakdown(shares: shares);
}
