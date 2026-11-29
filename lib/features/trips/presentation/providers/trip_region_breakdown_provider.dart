// Trailblazer trips — per-trip region breakdown provider.
//
// Thin FutureProvider.family wrapper over `loadTripRegionBreakdown`. Computed
// once when the detail sheet opens (intervals change only on re-match, which
// reopens the sheet) — no reactivity needed. Riverpod codegen is OFF
// (STATE 01-01), so this is a plain `FutureProvider.family`.

import 'package:auto_explore/core/db/app_database_providers.dart';
import 'package:auto_explore/core/db/daos/driven_way_intervals_dao.dart';
import 'package:auto_explore/core/db/daos/way_region_attribution_dao.dart';
import 'package:auto_explore/features/admin/data/admin_region_providers.dart';
import 'package:auto_explore/features/trips/data/trip_region_breakdown_service.dart';
import 'package:auto_explore/features/trips/domain/trip_region_breakdown.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// The region breakdown (km + newly-opened km per finest-level region) for a
/// trip id. The `FutureProviderFamily` concrete type is internal to Riverpod,
/// so the type is left inferred.
// ignore: specify_nonobvious_property_types
final tripRegionBreakdownProvider =
    FutureProvider.family<TripRegionBreakdown, int>((ref, tripId) async {
      final db = ref.watch(appDatabaseProvider);
      return loadTripRegionBreakdown(
        tripId: tripId,
        intervalsDao: DrivenWayIntervalsDao(db),
        attributionDao: WayRegionAttributionDao(db),
        regionLookup: ref.watch(adminRegionLookupProvider),
      );
    });
