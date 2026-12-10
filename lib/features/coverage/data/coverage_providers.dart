// Trailblazer Phase 6, Plan 06-01 (Wave 1 Task 3):
// Riverpod wiring for the coverage-cache DAO.

import 'package:auto_explore/core/db/app_database.dart';
import 'package:auto_explore/core/db/app_database_providers.dart';
import 'package:auto_explore/features/coverage/data/coverage_cache_dao.dart';
import 'package:auto_explore/features/vehicles/data/vehicle_providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Singleton [CoverageCacheDao] — plain `Provider<T>` per STATE 01-01.
final coverageCacheDaoProvider = Provider<CoverageCacheDao>((ref) {
  return CoverageCacheDao(ref.watch(appDatabaseProvider));
});

/// Reactive stream of the ACTIVE vehicle's `coverage_cache` rows with driven
/// coverage. Re-emits on ANY write to the table (recompute deleteAll+upsert)
/// and when the active vehicle changes; empty when there is no vehicle.
///
/// Exposed here (2026-07-25 #8) so the live focus pill can react to coverage
/// recompute without a camera move — it `ref.listen`s this to refresh the
/// shown region's % as soon as new numbers land. The regions tab keeps its own
/// private copy of the same watch.
final coverageCacheStreamProvider = StreamProvider<List<CoverageCacheData>>((
  ref,
) {
  final vehicleId = ref.watch(activeVehicleIdProvider);
  if (vehicleId == null) return Stream.value(const <CoverageCacheData>[]);
  return ref.watch(coverageCacheDaoProvider).watchAllWithCoverage(vehicleId);
});
