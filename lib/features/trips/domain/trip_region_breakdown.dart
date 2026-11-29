// Trailblazer trips — per-trip region breakdown value types.
//
// Immutable result of attributing ONE trip's driven meters to the admin
// regions it passed through, on the FINEST admin level available per way (so a
// drive through two villages inside one Landkreis inside one Bundesland counts
// its kilometers once, against the villages — not three times up the hierarchy;
// user spec 2026-11-29).
//
// Pure — no Riverpod, no Drift, no generated code. Built by the breakdown
// service from `driven_way_intervals` (this trip + all trips) joined against
// the durable `way_region_attribution` rows.

import 'package:meta/meta.dart';

/// One region's share of a single trip.
@immutable
class TripRegionShare {
  const TripRegionShare({
    required this.regionId,
    required this.adminLevel,
    required this.name,
    required this.drivenMeters,
    required this.newMeters,
  });

  /// OSM relation id (as a string, matching `way_region_attribution.regionId`).
  final String regionId;

  /// Admin level this share was attributed at (the finest level the trip's
  /// ways resolved to — one of 10/9/8/6/4).
  final int adminLevel;

  /// Display name (German preferred) resolved via `AdminRegionLookup`.
  final String name;

  /// Meters of THIS trip driven inside this region (total, regardless of
  /// whether other trips also covered them).
  final double drivenMeters;

  /// Meters of this share that NO OTHER trip had driven before — the trip's
  /// marginal "newly opened" contribution inside this region.
  final double newMeters;

  double get drivenKm => drivenMeters / 1000.0;
  double get newKm => newMeters / 1000.0;
}

/// The full breakdown for one trip: per-region shares plus derived totals.
@immutable
class TripRegionBreakdown {
  const TripRegionBreakdown({required this.shares});

  /// Empty breakdown — a trip with no matched road intervals (in-flight,
  /// or matched-but-zero). The UI shows a hint instead of the chart.
  static const TripRegionBreakdown empty = TripRegionBreakdown(shares: []);

  /// Per-region shares, sorted by [TripRegionShare.drivenMeters] descending.
  final List<TripRegionShare> shares;

  bool get isEmpty => shares.isEmpty;

  /// Count of distinct regions the trip touched (at the finest level).
  int get regionCount => shares.length;

  /// Total driven meters attributed across all regions (≈ the trip's matched
  /// on-road length, since each way contributes at exactly one finest level).
  double get totalDrivenMeters {
    var sum = 0.0;
    for (final s in shares) {
      sum += s.drivenMeters;
    }
    return sum;
  }

  /// Total newly-opened meters across all regions.
  double get totalNewMeters {
    var sum = 0.0;
    for (final s in shares) {
      sum += s.newMeters;
    }
    return sum;
  }
}
